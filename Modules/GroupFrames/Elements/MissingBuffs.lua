local ADDON, ns = ...

local C, E, UF = ns.C, ns.E, ns.UF
local GF = ns.GroupFrames

local pcall, type = pcall, type

-- Missing buffs of a group member (setting missingBuffs, off by default): a small icon in the bottom right corner for each
-- buff the player can cast and the member does not carry. The families come from ns.BuffData (the shared data file): the
-- group entries of the player's class and the paladin's blessings. A family is covered by an aura of any rank of any of its
-- chains or by its group version (`also`), cast by whoever, found by spell ID. The player can cast a family when the client
-- knows one of its spells.
-- Nothing is judged unless the auras are readable: only out of combat and only while C_Secrets.ShouldAurasBeSecret() reads
-- false (without that function: out of combat). Every doubt (an unreadable value, an error, a unit that is offline, dead, out
-- of sight or not friendly) shows no icon. Checks come in batches: a short delay after UNIT_AURA, a roster change, the end of
-- combat or a change of the spell book, never a clock. The icons are plain textures: they stay out of combat's way, and they
-- go away when combat starts.
-- The detection is separate from the painting and shared (GF.MissingBuffs, below): a three-valued answer before any display capacity
-- (nil: unknown, an empty list: nothing is missing, a list: the missing families). Two consumers use it, each switched on or off on
-- its own: these icons and the context buttons of the action row (ActionContext.lua, settings actions). One check serves both.

local DELAY = 0.4
local MAX_AURAS = 64
local ICON_GAP = 2
-- families that count besides the class entries of the group buffs
local EXTRA = { pala_blessing = true }

-- The families the player can cast ----------------------------------------------------------------------------------------

-- { { key, set = { [spellId] = true }, icon = spellId, cast = spellId | nil, ambiguous, chains = { [spellId] = chain }, chainSets,
-- alsoSet, bests = { [chain] = highest known rank of that chain or nil } }, ... } in the order of ns.BuffData, nil: to be built again. `cast` is the highest known rank of the single target chain
-- of a family that has exactly one: never the group version (`also`), never the pick among several chains (blessings, armors).
local families

local function known(id)
    local book = C_SpellBook
    if type(book) == "table" and type(book.IsSpellKnown) == "function" then
        return book.IsSpellKnown(id) == true
    end
    if type(IsSpellKnown) == "function" then
        return IsSpellKnown(id) == true
    end
    return false
end

local function isKnown(id)
    local ok, value = pcall(known, id)
    return ok and value == true
end

local function playerClass()
    if type(UnitClass) ~= "function" then
        return nil
    end
    local ok, _, token = pcall(UnitClass, "player")
    token = ok and C.plain(token) or nil
    return type(token) == "string" and token or nil
end

local function buildFamilies()
    local list = {}
    local data = ns.BuffData
    local entries = data and data.classes and data.classes[playerClass()]
    if type(entries) ~= "table" then
        return list
    end
    for i = 1, #entries do
        local entry = entries[i]
        -- only the default reminders: situational group buffs (shadow protection) would mark everyone
        if ((entry.group == true and entry.def == true) or EXTRA[entry.key]) and type(entry.ranks) == "table" then
            local set, icon, castable = {}, nil, false
            local chains, chainSets, alsoSet, cast, bests = {}, {}, {}, nil, {}
            for c = 1, #entry.ranks do
                local chain, best = entry.ranks[c], nil
                local own = {}
                chainSets[c] = own
                for r = 1, #chain do
                    set[chain[r]] = true
                    own[chain[r]] = true
                    chains[chain[r]] = c
                    if isKnown(chain[r]) then
                        best = chain[r]
                    end
                end
                bests[c] = best
                if best then
                    castable = true
                    icon = icon or best
                    if #entry.ranks == 1 then
                        cast = best
                    end
                end
            end
            local also = entry.also
            if type(also) == "table" then
                for a = 1, #also do
                    set[also[a]] = true
                    alsoSet[also[a]] = true
                    if isKnown(also[a]) then
                        castable = true
                        icon = icon or also[a]
                    end
                end
            end
            if castable then
                list[#list + 1] = { key = entry.key, set = set, icon = icon, cast = cast, ambiguous = #entry.ranks > 1,
                    chains = chains, chainSets = chainSets, alsoSet = alsoSet, bests = bests }
            end
        end
    end
    return list
end

local function getFamilies()
    if not families then
        families = buildFamilies()
    end
    return families
end

-- The state of the world --------------------------------------------------------------------------------------------------

local function fighting()
    return C.inCombat() or C.fighting()
end

-- Are the auras readable now? Only a readable false counts.
local function aurasReadable()
    if fighting() then
        return false
    end
    local secrets = C_Secrets
    if type(secrets) == "table" and type(secrets.ShouldAurasBeSecret) == "function" then
        local ok, value = pcall(secrets.ShouldAurasBeSecret)
        return ok and not C.secret(value) and value == false
    end
    return true
end

-- A yes/no question about a unit: true or false for a readable answer, false for an error or a secret, nil when the client
-- has no such function (no judgement).
local function ask(name, a, b)
    local fn = _G[name]
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, a, b)
    if not ok or C.secret(value) then
        return false
    end
    return value == true
end

local function judgeable(unit)
    if ask("UnitExists", unit) ~= true then
        return false
    end
    -- offline, dead, out of sight, or a unit the player cannot help (mind controlled, other faction): no judgement
    if ask("UnitIsConnected", unit) == false or ask("UnitIsDeadOrGhost", unit) ~= false then
        return false
    end
    if ask("UnitIsVisible", unit) == false or ask("UnitCanAssist", "player", unit) == false then
        return false
    end
    return true
end

-- Fills `set` with the spell IDs of the helpful auras of the unit (field "spellId", filter "HELPFUL") or with the dispel types of
-- the harmful ones (field "dispelName", filter "HARMFUL"); false when anything about them is not plain. The one reader of both.
local function readAuras(unit, set, filter, field)
    local api = C_UnitAuras
    if type(api) ~= "table" or type(api.GetAuraDataByIndex) ~= "function" then
        return false
    end
    filter = filter or "HELPFUL"
    field = field or "spellId"
    for i = 1, MAX_AURAS do
        local ok, aura = pcall(api.GetAuraDataByIndex, unit, i, filter)
        if not ok or C.secret(aura) then
            return false
        end
        if aura == nil then
            return true
        end
        if type(aura) ~= "table" then
            return false
        end
        local id = aura[field]
        if C.secret(id) then
            return false
        end
        if field == "spellId" then
            if type(id) ~= "number" then
                return false
            end
            set[id] = true
        elseif type(id) == "string" then
            if id ~= "" then
                set[id] = true
            end
        elseif id ~= nil then
            return false
        end
    end
    return true
end

local function textureOf(id)
    local fn = type(C_Spell) == "table" and C_Spell.GetSpellTexture or GetSpellTexture
    if type(fn) ~= "function" then
        return nil
    end
    local ok, tex = pcall(fn, id)
    if ok and not C.secret(tex) and tex ~= nil then
        return tex
    end
    return nil
end

-- The icons ---------------------------------------------------------------------------------------------------------------

local function size(frame)
    return math.min(14, math.max(9, math.floor(frame.zuiH * 0.34)))
end

-- Room for a second icon: a wide frame only.
local function capacity(frame)
    return frame.zuiW >= 100 and 2 or 1
end

local function iconAt(frame, n)
    local icons = frame.zuiMiss
    if not icons then
        icons = {}
        frame.zuiMiss = icons
    end
    local tex = icons[n]
    if not tex then
        tex = UF.TextLayer(frame):CreateTexture(nil, "OVERLAY", nil, 3)
        tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        tex:Hide()
        icons[n] = tex
    end
    return tex
end

-- The bottom right corner, inward past what the settings already put there.
local function place(frame)
    local icons = frame.zuiMiss
    if not icons then
        return
    end
    local s = size(frame)
    GF.IconSlots(frame)
    local reach = GF.CornerReach(frame, "bottomright")
    local x = reach > 0 and reach + ICON_GAP or 3
    local powerH = frame.zuiGeo and frame.zuiGeo.powerH or 0
    for n = 1, #icons do
        local tex = icons[n]
        tex:ClearAllPoints()
        tex:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(x + (n - 1) * (s + ICON_GAP)), 3 + (powerH > 0 and powerH + 1 or 0))
        tex:SetSize(s, s)
    end
end

local function hideIcons(frame)
    local icons = frame.zuiMiss
    if icons then
        for n = 1, #icons do
            icons[n]:Hide()
        end
    end
    frame.zuiMissShown = 0
end

-- The shared detection ----------------------------------------------------------------------------------------------------

local MB = {}
GF.MissingBuffs = MB

local function clear(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

local function any(set, have)
    for id in pairs(set) do
        if have[id] then
            return true
        end
    end
    return false
end

-- The families the player can cast (see above). The list belongs to the module: do not change it.
function MB.Families()
    return getFamilies()
end

function MB.Family(key)
    local list = getFamilies()
    for i = 1, #list do
        if list[i].key == key then
            return list[i]
        end
    end
    return nil
end

-- The families are built again at the next question (the spell book changed).
function MB.Reset()
    families = nil
end

-- A yes/no question about a unit, strictly: true or false for a readable boolean, nil for everything else (a missing function, an
-- error, a secret, another type). Unlike the questions above nothing is turned into false.
function MB.Ask(name, a, b)
    local fn = _G[name]
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, a, b)
    if not ok or C.secret(value) or type(value) ~= "boolean" then
        return nil
    end
    return value
end

-- The missing families of the unit before any display capacity: nil when unknown (combat, locked or unreadable auras, a unit that is
-- gone, offline, dead, out of sight or not helpable, a failing read), an empty list when nothing is missing, else the families in
-- the order of the data. `have` (the spell IDs of the helpful auras, filled here) and `out` (the list) belong to the caller and are
-- cleared; they are made when missing. The auras are read once.
function MB.Detect(unit, have, out)
    if unit == nil or not aurasReadable() or not judgeable(unit) then
        return nil
    end
    out = out or {}
    clear(out)
    local list = getFamilies()
    if #list == 0 then
        return out
    end
    have = have or {}
    clear(have)
    if not readAuras(unit, have, "HELPFUL", "spellId") then
        return nil
    end
    for i = 1, #list do
        if not any(list[i].set, have) then
            out[#out + 1] = list[i]
        end
    end
    return out
end

-- Is the family covered, as far as the choice of `spell` (the single target spell the user wants) goes? true, false, or nil when
-- that is unknown: a spell outside the single target chains of the family is no choice; a family of several chains (blessings) is
-- covered by an aura of the chosen chain only, and a group version of an unknown kind leaves the answer open.
function MB.Covered(fam, have, spell)
    local chain = fam.chains[spell]
    if chain == nil then
        return nil
    end
    if not fam.ambiguous then
        return any(fam.set, have)
    end
    if any(fam.chainSets[chain], have) then
        return true
    end
    if any(fam.alsoSet, have) then
        return nil
    end
    return false
end

-- The dispel types of the harmful auras of the unit as `set` ([name] = true): the same guards and the same reader as above. Returns
-- `set`, or nil when unknown (never a negative answer from data that could not be read).
function MB.Harmful(unit, set)
    if unit == nil or not aurasReadable() or not judgeable(unit) then
        return nil
    end
    clear(set)
    if not readAuras(unit, set, "HARMFUL", "dispelName") then
        return nil
    end
    return set
end

-- Judging ------------------------------------------------------------------------------------------------------------------

-- Does anything want this frame checked? The icons (setting missingBuffs) and the context buttons (Context.Wants: buffs, dispel,
-- revive, read at the last style) are two consumers, each on its own.
local function wanted(frame)
    return frame.zuiGS.missingBuffs == true or frame.zuiCtxB == true or frame.zuiCtxD == true or frame.zuiCtxR == true
end

local function paint(frame, list, skip)
    if list == nil then
        hideIcons(frame)
        return
    end
    local shown, room = 0, capacity(frame)
    for i = 1, #list do
        local fam = list[i]
        if shown < room and not (skip and skip[fam.key]) then
            local tex = textureOf(fam.icon)
            if tex then
                shown = shown + 1
                local icon = iconAt(frame, shown)
                icon:SetTexture(tex)
                icon:Show()
            end
        end
    end
    local icons = frame.zuiMiss
    for n = shown + 1, icons and #icons or 0 do
        icons[n]:Hide()
    end
    frame.zuiMissShown = shown
    if shown > 0 then
        place(frame)
    end
end

local function judge(frame)
    frame.zuiMissPending = false
    local Cx = GF.Context
    local icons = frame.zuiGS.missingBuffs == true and not frame.zuiPreview
    local ctx = Cx ~= nil and not frame.zuiPreview and (frame.zuiCtxB == true or frame.zuiCtxD == true or frame.zuiCtxR == true)
    local unit = frame.unit
    if frame.zuiPreview or unit == nil or not (icons or ctx) then
        hideIcons(frame)
        if ctx then
            Cx.Apply(frame, nil, nil)
        end
        return
    end
    local have, list = frame.zuiMissSet, nil
    if icons or frame.zuiCtxB == true then
        if not have then
            have = {}
            frame.zuiMissSet = have
        end
        local out = frame.zuiMissList
        if not out then
            out = {}
            frame.zuiMissList = out
        end
        list = MB.Detect(unit, have, out)
    end
    local skip = ctx and Cx.Apply(frame, list, have) or nil
    if icons then
        paint(frame, list, skip)
    else
        hideIcons(frame)
    end
end

-- One check per frame, a short moment after the first trigger; none in combat.
local function schedule(frame)
    if frame.zuiMissPending or not wanted(frame) or fighting() then
        return
    end
    frame.zuiMissPending = true
    local run = frame.zuiMissRun
    if not run then
        run = function()
            local ok, err = pcall(judge, frame)
            if not ok then
                GF.report(err)
            end
        end
        frame.zuiMissRun = run
    end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(DELAY, run)
    else
        E.NextFrame(frame.zuiMissKey, run)
    end
end

MB.Schedule = schedule

-- Revive follows the life of the member: a health tick only matters when the readable dead state changed.
local function onHealth(frame)
    if frame.zuiMissPending or fighting() or frame.unit == nil then
        return
    end
    local dead = MB.Ask("UnitIsDeadOrGhost", frame.unit)
    if dead ~= frame.zuiCtxDead then
        frame.zuiCtxDead = dead
        schedule(frame)
    end
end

local EVENTS = { "UNIT_AURA", "UNIT_CONNECTION" }
local EVENTS_REVIVE = { "UNIT_AURA", "UNIT_CONNECTION", "UNIT_HEALTH", "UNIT_FLAGS", "INCOMING_RESURRECT_CHANGED" }

UF.Element("groupmissing", {
    events = function(frame)
        return frame.zuiCtxR == true and EVENTS_REVIVE or EVENTS
    end,
    globalEvents = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED" },

    Enabled = function(frame)
        return wanted(frame)
    end,

    Update = function(frame)
        schedule(frame)
    end,

    on = {
        -- combat starts: the icons go, nothing is judged until it ends; the context holders are disarmed by the controller of the
        -- secure side, here only the addon's record of them is dropped (plain fields)
        PLAYER_REGEN_DISABLED = function(frame)
            hideIcons(frame)
            if GF.Context then
                GF.Context.CombatStart(frame)
            end
        end,
        -- the spell book changed: the families and the plan are built again
        SPELLS_CHANGED = function(frame)
            families = nil
            if GF.Context then
                GF.Context.Dirty()
            end
            schedule(frame)
        end,
        UNIT_HEALTH = onHealth,
    },

    Create = function(frame)
        frame.zuiMissKey = "zui_gf_miss_" .. frame.zuiKey
        frame.zuiMissShown = 0
    end,

    Style = function(frame)
        families = nil
        local Cx = GF.Context
        if Cx and frame.zuiIsGroup then
            frame.zuiCtxB, frame.zuiCtxD, frame.zuiCtxR = Cx.Wants(frame)
        else
            frame.zuiCtxB, frame.zuiCtxD, frame.zuiCtxR = false, false, false
        end
        if frame.zuiGS.missingBuffs ~= true then
            hideIcons(frame)
        end
    end,

    Layout = function(frame)
        place(frame)
    end,

    Retarget = function(frame)
        hideIcons(frame)
        frame.zuiCtxDead = nil
        if GF.Context then
            GF.Context.Retarget(frame)
        end
    end,

    Preview = function(frame)
        hideIcons(frame)
    end,
})
