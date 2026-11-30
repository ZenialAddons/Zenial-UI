local ADDON, ns = ...

local C, E, DB, CBar = ns.C, ns.E, ns.DB, ns.CBar

local guard, secret = C.guard, C.secret
local type, pairs, sqrt = type, pairs, math.sqrt

-- Shaman totems out of range: which totem slot warns, never how it looks (TotemRangeMark.lua draws the outline, the
-- two displays attach marks). Two methods, per slot:
--   "buff"      the totem's buff is known (learned earlier, see learn below): the outline is always shown while the
--               totem stands, and the client's aura container covers it while the buff is on the player. Nothing is
--               read in combat; the client decides.
--   "far"/"near" no known buff: the player's position when the totem was placed against the position now, once a
--               second. UnitPosition("player") has no secret annotation (UnitDocumentation.lua) and returns nothing
--               where the client withholds it (instances); then the slot is unknown and nothing shows.
-- In combat GetTotemInfo is secret (SecretWhenTotemSlotSecret): the event still tells which slot changed, so the
-- position is stored for it, the identity of the totem is kept from before, and the displays hide the outline with the
-- client's own secret boolean while no totem stands.
local TR = { MESSAGE = "ZUI_TOTEM_RANGE", marks = {} }
ns.TotemRange = TR

local OWNER, TICK = "classbar.totemrange", "zui_totemrange_tick"
local INTERVAL, LEARN_TRIES = 1, 4
local MIN_RANGE, MAX_RANGE, DEFAULT_RANGE = 10, 40, 20

-- standing[slot]: true, "maybe" (the slot is secret) or nil. pos: where the player stood. buff: the learned buff
-- spell id of the standing totem. state: what is published (nil, "near", "far", "buff").
local run = { on = false, ticking = false, standing = {}, pos = {}, totem = {}, buff = {}, tries = {}, state = {},
    sets = {} }

local function slotCount()
    local n = _G.MAX_TOTEMS
    if type(n) ~= "number" or n < 1 then
        return 4
    end
    return n > 6 and 6 or n
end

local function cfg()
    return CBar.Cfg("totems")
end

local function enabled()
    local c = cfg()
    return c ~= nil and c.markRange == true
end

local function limit()
    local c = cfg()
    local v = c and c.range
    if type(v) ~= "number" or v ~= v then
        return DEFAULT_RANGE
    end
    return v < MIN_RANGE and MIN_RANGE or (v > MAX_RANGE and MAX_RANGE or v)
end

local function plainNumber(v)
    return type(v) == "number" and not secret(v)
end

local function plainString(v)
    return type(v) == "string" and not secret(v)
end

-- Position ----------------------------------------------------------------------------------------------------------

-- The player's place: x, y (yards) and the map they belong to; nil when the client gives none or a secret one.
local function here()
    if type(_G.UnitPosition) ~= "function" then
        return nil
    end
    local x, y, _, map = guard("classbar.totemrange.position", _G.UnitPosition, "player")
    if not plainNumber(x) or not plainNumber(y) then
        return nil
    end
    return { x = x, y = y, map = plainNumber(map) and map or 0 }
end

local function distance(a, b)
    if a.map ~= b.map then
        return nil
    end
    local dx, dy = a.x - b.x, a.y - b.y
    return sqrt(dx * dx + dy * dy)
end

-- Learned buffs -----------------------------------------------------------------------------------------------------

-- DB.global.totemBuffs[totem spell id] = { spell = buff spell id, slot = totem slot }: independent of the profile and
-- of the game language. Entries keyed by a localized totem name (older versions) are dropped once; they are learned
-- again with the next totem.
local checkedTable -- the saved table that was cleaned of name keys

local function learned()
    local g = DB.global
    if type(g) ~= "table" then
        return {}
    end
    if type(g.totemBuffs) ~= "table" then
        g.totemBuffs = {}
    end
    if checkedTable ~= g.totemBuffs then
        checkedTable = g.totemBuffs
        for key in pairs(g.totemBuffs) do
            if type(key) ~= "number" then
                g.totemBuffs[key] = nil
            end
        end
    end
    return g.totemBuffs
end

local function learnedBuff(totem)
    if not plainNumber(totem) or totem <= 0 then
        return nil
    end
    local e = learned()[totem]
    if type(e) == "table" and plainNumber(e.spell) and e.spell > 0 then
        return e.spell
    end
    return nil
end

-- The spell ids of every learned buff of the slot as a set, and a signature of the set.
function TR.Spells(slot)
    local cached = run.sets[slot]
    if cached then
        return cached.set, cached.sig
    end
    local set, ids = {}, {}
    for _, e in pairs(learned()) do
        if type(e) == "table" and e.slot == slot and plainNumber(e.spell) and e.spell > 0 and not set[e.spell] then
            set[e.spell] = true
            ids[#ids + 1] = e.spell
        end
    end
    table.sort(ids)
    cached = { set = set, sig = table.concat(ids, ",") }
    run.sets[slot] = cached
    return cached.set, cached.sig
end

-- Does a helpful aura on the player belong to the totem? By spell id or by icon, never by name. Pure: the arguments
-- are plain values.
function TR.Matches(totemIcon, totemSpell, aura)
    if type(aura) ~= "table" then
        return false
    end
    local id, icon = aura.spellId, aura.icon
    if secret(id) or secret(icon) then
        return false
    end
    if plainNumber(id) and id > 0 and totemSpell == id then
        return true
    end
    return plainNumber(icon) and icon ~= 0 and plainNumber(totemIcon) and icon == totemIcon
end

-- The player's helpful auras, or nil where they cannot be read (combat, restrictions).
local function helpfulAuras()
    if C.inCombat() then
        return nil
    end
    -- measured in the game: HasSecretRestrictions is true everywhere, even at rest; whether auras can be read is
    -- what ShouldAurasBeSecret says (false at rest, also in a dungeon)
    local secrets = _G.C_Secrets
    if type(secrets) == "table" and type(secrets.ShouldAurasBeSecret) == "function"
        and C.call(secrets.ShouldAurasBeSecret) ~= false then
        return nil
    end
    local api = _G.C_UnitAuras
    if type(api) ~= "table" or type(api.GetUnitAuras) ~= "function" then
        return nil
    end
    local list = C.call(api.GetUnitAuras, "player", "HELPFUL")
    return type(list) == "table" and list or nil
end

-- State -------------------------------------------------------------------------------------------------------------

local function coverUsable()
    return TR.coverBroken ~= true and type(_G.CustomAuraContainerSlotDefaultOptions) == "table"
end

function TR.State(slot)
    return run.state[slot]
end

local function compute(slot)
    if not enabled() or not run.standing[slot] then
        return nil
    end
    if run.buff[slot] and coverUsable() then
        return "buff"
    end
    local was = run.pos[slot]
    if not was then
        return nil
    end
    local now = here()
    local d = now and distance(was, now)
    if not d then
        return nil
    end
    return d > limit() and "far" or "near"
end

local function publish(slot, force)
    local state = compute(slot)
    if state ~= run.state[slot] or force then
        run.state[slot] = state
        E.Fire(TR.MESSAGE, slot, state)
    end
end

local function anyStanding()
    for slot = 1, slotCount() do
        if run.standing[slot] then
            return true
        end
    end
    return false
end

local tick

local function ensureTicker()
    local want = run.on and enabled() and anyStanding()
    if want and not run.ticking then
        run.ticking = true
        E.Every(TICK, INTERVAL, tick)
    elseif not want and run.ticking then
        run.ticking = false
        E.Cancel(TICK)
    end
end

function TR.Ticking()
    return run.ticking
end

-- Totem slots --------------------------------------------------------------------------------------------------------

-- GetTotemInfo without the name and in the order the guard can pass on (it returns six values): the totem's spell id
-- is the 7th value of the client's call.
local function totemInfo(slot)
    local have, _, _, duration, icon, _, spell = _G.GetTotemInfo(slot)
    return have, duration, icon, spell
end

-- true (a totem stands, plain values), false (no totem) or "secret".
local function readSlot(slot)
    local have, duration, icon, spell = guard("classbar.totemrange.info", totemInfo, slot)
    local stands = CBar.TotemStands(have, duration)
    if stands == nil then
        return "secret"
    end
    if stands then
        return true, spell, icon
    end
    return false
end

local function forget(slot)
    run.standing[slot], run.pos[slot], run.totem[slot], run.buff[slot], run.tries[slot] = nil, nil, nil, nil, nil
end

local function identify(slot, spell)
    run.totem[slot] = (plainNumber(spell) and spell > 0) and spell or nil
    run.buff[slot] = learnedBuff(run.totem[slot])
    run.tries[slot] = (run.buff[slot] == nil and run.totem[slot] ~= nil) and LEARN_TRIES or 0
end

-- Reads one slot. event: the slot changed just now (a totem placed, replaced or gone); otherwise it is a catch-up,
-- which keeps the place a totem was seen to be placed at and forgets it for a totem it did not see being placed.
local function sync(slot, event)
    local have, spell = readSlot(slot) -- spell: the totem's spell id
    if have == "secret" then
        if event then
            if not run.standing[slot] then
                forget(slot)
                run.standing[slot] = "maybe"
            end
            run.pos[slot] = here()
        end
    elseif have then
        local before = run.standing[slot]
        local replaced = before == true and run.totem[slot] ~= nil and plainNumber(spell) and run.totem[slot] ~= spell
        if event then
            run.pos[slot] = here()
            identify(slot, spell)
        elseif replaced or not before then
            run.pos[slot] = nil
            identify(slot, spell)
        elseif before == "maybe" or run.totem[slot] == nil then
            identify(slot, spell)
        end
        run.standing[slot] = true
    else
        forget(slot)
    end
    publish(slot)
end

local function onTotem(_, slot)
    if not run.on then
        return
    end
    if plainNumber(slot) then
        sync(slot, true)
    else
        for s = 1, slotCount() do
            sync(s, true)
        end
    end
    ensureTicker()
end

local function catchUp()
    if not run.on then
        return
    end
    for slot = 1, slotCount() do
        sync(slot, false)
    end
    ensureTicker()
end

-- Learning ----------------------------------------------------------------------------------------------------------

-- One attempt for a slot whose totem has no known buff: a helpful aura on the player that belongs to the totem. Only
-- where the auras are readable; an attempt in combat is not counted.
local function learnOnce(slot)
    local auras = helpfulAuras()
    if not auras then
        return
    end
    run.tries[slot] = run.tries[slot] - 1
    local totem = run.totem[slot]
    local have, current, icon = readSlot(slot) -- current: the totem's spell id
    -- a totem slot can be secret on its own (the documentation allows "always secret" slots): test before comparing
    if secret(have) or have ~= true or not plainNumber(current) or current ~= totem then
        return
    end
    for i = 1, #auras do
        local aura = auras[i]
        if TR.Matches(icon, totem, aura) and plainNumber(aura.spellId) and aura.spellId > 0 then
            learned()[totem] = { spell = aura.spellId, slot = slot }
            run.sets = {}
            run.buff[slot] = aura.spellId
            run.tries[slot] = 0
            publish(slot, true)
            return
        end
    end
end

-- Ticker -------------------------------------------------------------------------------------------------------------

tick = function()
    for slot = 1, slotCount() do
        if run.standing[slot] then
            if (run.tries[slot] or 0) > 0 then
                learnOnce(slot)
            end
            publish(slot)
        end
    end
    ensureTicker()
end

-- Start and stop ----------------------------------------------------------------------------------------------------

function TR.Start()
    if run.on then
        return
    end
    if CBar.Class() ~= "SHAMAN" or type(_G.GetTotemInfo) ~= "function" then
        return
    end
    run.on = true
    run.sets = {}
    E.On("PLAYER_TOTEM_UPDATE", onTotem, OWNER)
    E.On("PLAYER_REGEN_ENABLED", catchUp, OWNER)
    E.On("PLAYER_ENTERING_WORLD", catchUp, OWNER)
    if TR.Bar then
        TR.Bar.Start()
    end
    catchUp()
end

function TR.Stop()
    if not run.on then
        return
    end
    run.on = false
    E.Off("PLAYER_TOTEM_UPDATE", onTotem)
    E.Off("PLAYER_REGEN_ENABLED", catchUp)
    E.Off("PLAYER_ENTERING_WORLD", catchUp)
    for slot = 1, slotCount() do
        forget(slot)
        publish(slot)
    end
    ensureTicker()
    if TR.Bar then
        TR.Bar.Stop()
    end
end

-- The settings changed (switch or distance).
function TR.Refresh()
    if not run.on then
        return
    end
    for slot = 1, slotCount() do
        publish(slot)
    end
    ensureTicker()
end

-- A mark could not build the client's aura container: no slot uses the buff method any more.
function TR.CoverFailed()
    if TR.coverBroken then
        return
    end
    TR.coverBroken = true
    TR.Refresh()
end

function TR.Running()
    return run.on
end

-- Displays register their marks here; a mark follows the published state of its slot.
function TR.Register(mark)
    TR.marks[#TR.marks + 1] = mark
end

local function onMessage(_, slot)
    for i = 1, #TR.marks do
        local mark = TR.marks[i]
        if mark.slot == slot then
            mark:Refresh()
        end
    end
end
E.On(TR.MESSAGE, onMessage, OWNER)
