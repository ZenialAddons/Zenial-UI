local ADDON, ns = ...

local C, E, DB, AB = ns.C, ns.E, ns.DB, ns.AB

-- "This ability pays off now" on the action buttons (setting modules.actionbars.finisherGlow), in combat only: at full combo points
-- every finisher that can be cast glows, and an ability with a condition of its own (after a parry, a dodge, a block, or on a target
-- with little health) glows as soon as the client allows it. The highlight is the one of a proc
-- (Display.lua, AB.PaintState), so both at once look like one.
--
-- What it reads: the combo points (GetComboPoints of the target, UnitPower for points without one), C_Spell.IsSpellUsable (energy,
-- the parry), isActive and isOnGCD of C_Spell.GetSpellCooldown, C_Spell.IsSpellInRange and the target. A secret or missing count is
-- not "full"; any other secret answer leaves the decision to the usable check. isOnGCD is only reliable inside
-- SPELL_UPDATE_COOLDOWN, so it is kept from there; after an own cast nothing on cooldown counts as ready until that event.
--
-- A finisher is a spell that costs a combo point: the ids below are the abilities of rogue and druid with PowerType 4 in the game
-- table SpellPower (build 1.60.1.71427), any other id is asked from the client (C_Spell.GetSpellPowerCost).
local Ready = {}
AB.Ready = Ready

local OWNER = "actionbars"
local KEY_PASS, KEY_TICK = "zui_ab_ready", "zui_ab_ready_tick"
local POLL = 0.25 -- seconds: range, energy and the end of the parry window do not always come with an event
local DEFAULT_MAX = 5
local FINISHERS = { ROGUE = true, DRUID = true } -- (the warrior's Overpower costs a combo point too, but it is no finisher)
local COST = type(Enum) == "table" and type(Enum.PowerType) == "table" and Enum.PowerType.ComboPoints or 4

-- Abilities the client allows only for a moment: CasterAuraState or TargetAuraState in the game table SpellAuraRestrictions
-- (same build), Overpower by its combo point.
local REACTIVE = {
    ROGUE = { 14251 }, -- Riposte
    WARRIOR = {
        7384, 7887, 11584, 11585, -- Overpower
        6572, 6574, 7379, 11600, 11601, 25288, -- Revenge
        5308, 20658, 20660, 20661, 20662, -- Execute
    },
    PALADIN = { 24275, 24274, 24239 }, -- Hammer of Wrath
    HUNTER = {
        1495, 14269, 14270, 14271, -- Mongoose Bite
        19306, 20909, 20910, 1242634, -- Counterattack
    },
    PRIEST = { 1277370, 1277371, 1277372, 1277374, 1277376, 1277377, 1277378 }, -- Divine Grace
}
local ON_FRIEND = {} -- cast on a friendly target
for _, id in ipairs(REACTIVE.PRIEST) do
    ON_FRIEND[id] = true
end
local NO_TARGET = { [5171] = true, [6774] = true } -- Slice and Dice needs the points only

local kinds = {} -- spell id -> "finisher", "reactive" or false
for _, id in ipairs({
    2098, 6760, 6761, 6762, 8623, 8624, 11299, 11300, 31016, -- Eviscerate
    5171, 6774, -- Slice and Dice
    1943, 8639, 8640, 11273, 11274, 11275, -- Rupture
    408, 8643, -- Kidney Shot
    8647, 8649, 8650, 11197, 11198, -- Expose Armor
    1316709, 1325756, 1325757, 1325758, -- Death Mark
    400009, 400012, -- Between the Eyes, Blade Dance
    22568, 22827, 22828, 22829, 31018, 1328618, -- Ferocious Bite
    1079, 9492, 9493, 9752, 9894, 9896, -- Rip
}) do
    kinds[id] = "finisher"
end
for _, ids in pairs(REACTIVE) do
    for _, id in ipairs(ids) do
        kinds[id] = "reactive"
    end
end

local UNIT_EVENTS = { "UNIT_POWER_UPDATE", "UNIT_SPELLCAST_SUCCEEDED" }
local running, ticking = false, false
local finishers = false -- the class has some
local frame
local onGcd = {} -- spell id -> true: its cooldown is only the global one

local secret = C.secret

local function costsPoints(id)
    local costs = C_Spell.GetSpellPowerCost(id)
    if type(costs) ~= "table" or secret(costs) then
        return false
    end
    for _, cost in ipairs(costs) do
        local kind = type(cost) == "table" and cost.type
        if not secret(kind) and kind == COST then
            return true
        end
    end
    return false
end

local function kindOf(id)
    local kind = kinds[id]
    if kind == nil and finishers then
        local ok, found = pcall(costsPoints, id)
        kind = ok and found and "finisher" or false
        kinds[id] = kind
    end
    return kind
end

local function plainNumber(fn, ...)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, ...)
    if ok and not secret(value) and type(value) == "number" then
        return value
    end
end

local function pointsFull()
    local points = plainNumber(UnitPower, "player", COST) or 0
    local onTarget = plainNumber(GetComboPoints, "player", "target") or 0
    local most = plainNumber(UnitPowerMax, "player", COST)
    if not most or most < 1 then
        most = DEFAULT_MAX
    end
    return (onTarget > points and onTarget or points) >= most
end

local function castable(id)
    local usable = C_Spell.IsSpellUsable(id)
    if secret(usable) or usable ~= true then
        return false
    end
    local info = C_Spell.GetSpellCooldown(id)
    if secret(info) or type(info) ~= "table" or secret(info.isActive) then
        return false
    end
    return info.isActive ~= true or onGcd[id] == true
end

local function aimed(id)
    if NO_TARGET[id] then
        return true
    end
    if not UnitExists("target") then
        return false
    end
    local attack, dead = UnitCanAttack("player", "target"), UnitIsDeadOrGhost("target")
    if ON_FRIEND[id] then
        attack = UnitCanAssist("player", "target")
    end
    if (not secret(attack) and not attack) or (not secret(dead) and dead) then
        return false
    end
    local range = C_Spell.IsSpellInRange(id, "target")
    return secret(range) or range ~= false
end

local function isReady(id, full)
    return (full or kinds[id] == "reactive") and castable(id) and aimed(id)
end

local function active()
    return running and C.fighting()
end

-- One button; `full` is the state of the combo points, asked here when the caller does not know it.
local function update(b, full)
    local id = b.zuiSpell
    local on = false
    if id and b.zuiHas and active() and kindOf(id) then
        if full == nil then
            full = finishers and pointsFull()
        end
        on = C.guard("actionbars.ready", isReady, id, full) == true
    end
    if (b.zuiReady == true) ~= on then
        b.zuiReady = on
        AB.PaintState(b)
    end
end

function Ready.Update(b)
    if running or b.zuiReady then
        update(b)
    end
end

function Ready.Pass()
    local list, full = AB.list, active() and finishers and pointsFull()
    for i = 1, #list do
        update(list[i], full)
    end
end

local function request()
    E.NextFrame(KEY_PASS, Ready.Pass)
end

local function tick()
    local on = active()
    if on ~= ticking then
        ticking = on
        if on then
            E.Every(KEY_TICK, POLL, Ready.Pass)
        else
            E.Cancel(KEY_TICK)
        end
    end
    request()
end

local function noteGcd(id)
    local info = C_Spell.GetSpellCooldown(id)
    if type(info) ~= "table" or secret(info) or secret(info.isOnGCD) then
        return nil
    end
    return info.isOnGCD == true or nil
end

local function onCooldown()
    if not active() then
        return
    end
    local list = AB.list
    for i = 1, #list do
        local id = list[i].zuiSpell
        if id and kindOf(id) then
            onGcd[id] = C.guard("actionbars.ready", noteGcd, id)
        end
    end
    request()
end

local function onUnit(_, event)
    if not active() then
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        for id in pairs(onGcd) do
            onGcd[id] = nil
        end
    end
    request()
end

local EVENTS = {
    PLAYER_REGEN_DISABLED = tick, PLAYER_REGEN_ENABLED = tick, PLAYER_ENTERING_WORLD = tick,
    PLAYER_TARGET_CHANGED = request, COMBO_TARGET_CHANGED = request, SPELL_UPDATE_USABLE = request,
    SPELL_UPDATE_COOLDOWN = onCooldown,
}

local function classToken()
    return ns.CBar and ns.CBar.Class() or ""
end

-- Does the class of the player have such abilities? (the settings page hides the switch otherwise)
function Ready.Applies()
    local class = classToken()
    return FINISHERS[class] == true or REACTIVE[class] ~= nil
end

-- Follows the setting: called whenever the shared values of the bars are applied.
function Ready.Sync()
    local on = DB.Get("modules.actionbars.finisherGlow") == true and Ready.Applies()
    if on == running then
        return
    end
    running = on
    finishers = FINISHERS[classToken()] == true
    if on then
        frame = frame or CreateFrame("Frame")
        E.UnitEvents(frame, OWNER, "player", UNIT_EVENTS, onUnit)
        for event, fn in pairs(EVENTS) do
            E.On(event, fn, OWNER)
        end
    else
        E.ReleaseUnitFrame(frame)
        for event, fn in pairs(EVENTS) do
            E.Off(event, fn)
        end
    end
    tick()
end
