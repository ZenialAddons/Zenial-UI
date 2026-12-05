local ADDON, ns = ...

-- Capability probes P-39 to P-56 for the nameplate widget catalogue: what the client reveals about nameplate units, and which
-- events arrive for a nameplate token. Counters and the words plain / secret / nil / error / missing only, never a value, a name or a
-- GUID (privacy rule in ProbeChecks.lua). Nothing here changes what a plate shows; nothing runs while /zui probe is off.
--
-- Sampling: a plate is looked at once when the client adds it and then every PASS seconds while it exists (one shared ticker
-- that exists only while a plate does). The counters live in the context counters of ProbeContext.lua (Notify.counters), so
-- Reset, the context limit and the cap are shared. Result keys:
--   P-39 to P-48  <id>.<hostile|friendly>.<field>.<plain|secret|nil|error|missing> = number (error: the call raised, missing: no such function) of samples (a word with 0 is left out)
--   P-39.plates.<hostile|friendly|unknown> = sampled plates, P-39.state = on | off
--   P-49          P-49.event.<EVENT>.<nameplate|other> = arrivals, P-49.event.PLAYER_FOCUS_CHANGED
--   P-50 to P-55  what the later widget kinds read, same key form as P-39 to P-48: P-50 tooltip lines of the unit (questProgress),
--                 P-51 flags (combat, pvp, player), P-52 the unit's target (party, raid, role), P-53 the health percentage with a
--                 step curve (effectLowHealth), P-54 UnitChannelInfo, P-55 UnitIsUnit(unit, "mouseover"). P-50 also has
--                 P-50.<kind>.objectiveUnits = sampled units with at least one quest objective line (a counter, no word);
--                 P-50.<kind>.secretLines / .secretTypes = lines skipped because the line itself / its type is secret (counters).
--   P-56          P-56.event.<EVENT>.<nameplate|other> = arrivals, same form as P-49
-- Hostile means the unit can be attacked; a plate whose answer is secret or missing is counted as unknown and not sampled.

local C, E = ns.C, ns.E
local Checks = ns.ProbeChecks
local Notify = Checks.notify
local isSecret, exists = Checks.kit.isSecret, Checks.kit.exists

local pcall, type, select, pairs = pcall, type, select, pairs
local find = string.find

local PASS = 5
local TICK_KEY = "probePlates"
local WORDS = { "plain", "secret", "nil", "error", "missing" }
local KINDS = { "hostile", "friendly" }
local PLAIN, SECRET, NIL, ERROR, MISSING = 1, 2, 3, 4, 5

-- How a call is made: what its arguments are.
local UNIT, PLAYER_UNIT, UNIT_FOCUS, TARGET, TARGET_PLAYER, UNIT_INTERACT = 1, 2, 3, 4, 5, 6
local UNIT_MOUSEOVER, UNIT_CURVE, TOOLTIP = 7, 8, 9

-- { field, global table (nil: _G), function, arguments, number of the return that is recorded }
local TOPICS = {
    { id = "P-39", { "simple", nil, "UnitThreatSituation", PLAYER_UNIT, 1 },
        { "isTanking", nil, "UnitDetailedThreatSituation", PLAYER_UNIT, 1 },
        { "status", nil, "UnitDetailedThreatSituation", PLAYER_UNIT, 2 },
        { "scaledPct", nil, "UnitDetailedThreatSituation", PLAYER_UNIT, 3 },
        { "rawPct", nil, "UnitDetailedThreatSituation", PLAYER_UNIT, 4 },
        { "value", nil, "UnitDetailedThreatSituation", PLAYER_UNIT, 5 } },
    { id = "P-40", { "power", nil, "UnitPower", UNIT, 1 }, { "powerMax", nil, "UnitPowerMax", UNIT, 1 },
        { "powerType", nil, "UnitPowerType", UNIT, 1 } },
    { id = "P-41", { "absorb", nil, "UnitGetTotalAbsorbs", UNIT, 1 } },
    { id = "P-42", { "isFocus", nil, "UnitIsUnit", UNIT_FOCUS, 1 } },
    { id = "P-43", { "exists", nil, "UnitExists", TARGET, 1 }, { "isPlayer", nil, "UnitIsUnit", TARGET_PLAYER, 1 },
        { "name", nil, "UnitName", TARGET, 1 } },
    { id = "P-44", { "guild", nil, "GetGuildInfo", UNIT, 1 } },
    { id = "P-45", { "inRange", nil, "UnitInRange", UNIT, 1 }, { "checkedRange", nil, "UnitInRange", UNIT, 2 },
        { "interact", nil, "CheckInteractDistance", UNIT_INTERACT, 1 } },
    { id = "P-46", { "role", nil, "UnitGroupRolesAssigned", UNIT, 1 }, { "classification", nil, "UnitClassification", UNIT, 1 } },
    { id = "P-47", { "name", nil, "UnitCastingInfo", UNIT, 1 }, { "notInterruptible", nil, "UnitCastingInfo", UNIT, 8 },
        { "duration", nil, "UnitCastingDuration", UNIT, 1 } },
    { id = "P-48", { "related", "C_QuestLog", "UnitIsRelatedToActiveQuest", UNIT, 1 } },
    -- P-50: fields of the tooltip data, read by sampleTooltip (not by the generic loop); objectiveUnits is a counter without a word
    { id = "P-50", counter = "objectiveUnits", extraCounters = { "secretLines", "secretTypes" }, { "data", "C_TooltipInfo", "GetUnit", TOOLTIP, 1 },
        { "lines", "C_TooltipInfo", "GetUnit", TOOLTIP, 1 }, { "enum", nil, "", TOOLTIP, 1 },
        { "completed", nil, "", TOOLTIP, 1 }, { "leftText", nil, "", TOOLTIP, 1 } },
    { id = "P-51", { "combat", nil, "UnitAffectingCombat", UNIT, 1 }, { "pvp", nil, "UnitIsPVP", UNIT, 1 },
        { "player", nil, "UnitIsPlayer", UNIT, 1 } },
    { id = "P-52", { "inParty", nil, "UnitInParty", TARGET, 1 }, { "inRaid", nil, "UnitInRaid", TARGET, 1 },
        { "role", nil, "UnitGroupRolesAssigned", TARGET, 1 } },
    { id = "P-53", { "curve", nil, "UnitHealthPercent", UNIT_CURVE, 1 } },
    { id = "P-54", { "name", nil, "UnitChannelInfo", UNIT, 1 }, { "notInterruptible", nil, "UnitChannelInfo", UNIT, 7 } },
    { id = "P-55", { "isMouseover", nil, "UnitIsUnit", UNIT_MOUSEOVER, 1 } },
}

-- Events of P-49: unit events counted by what the unit is, and the one without a unit.
local UNIT_EVENTS = { "UNIT_POWER_UPDATE", "UNIT_MAXPOWER", "UNIT_ABSORB_AMOUNT_CHANGED", "UNIT_TARGET", "UNIT_FLAGS",
    "UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" }
local FOCUS_EVENT = "PLAYER_FOCUS_CHANGED"
-- P-56: unit events the later widget kinds depend on
local UNIT_EVENTS_2 = { "UNIT_IN_RANGE_UPDATE", "UNIT_DISPLAYPOWER", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START",
    "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_THREAT_LIST_UPDATE",
    "UNIT_THREAT_SITUATION_UPDATE", "UNIT_CLASSIFICATION_CHANGED" }

-- Every key is built once here, so counting later builds no string.
local FIELDS, PLATE_KEYS, EVENT_KEYS = {}, {}, {}
local TOOLTIP_FIELDS, OBJECTIVE_KEYS = {}, {}
local SECRET_LINE_KEYS, SECRET_TYPE_KEYS = {}, {}
for t = 1, #TOPICS do
    local topic = TOPICS[t]
    for i = 1, #topic do
        local row = topic[i]
        local field = { name = row[1], tbl = row[2], fn = row[3], shape = row[4], ret = row[5], topic = topic.id, keys = {} }
        for k = 1, #KINDS do
            for w = 1, #WORDS do
                field.keys[(k - 1) * #WORDS + w] = topic.id .. "." .. KINDS[k] .. "." .. field.name .. "." .. WORDS[w]
            end
        end
        if field.shape == TOOLTIP then
            TOOLTIP_FIELDS[field.name] = field
        else
            FIELDS[#FIELDS + 1] = field
        end
        topic[i] = field
    end
    if topic.counter then
        topic.counterKeys = {}
        for k = 1, #KINDS do
            topic.counterKeys[k] = topic.id .. "." .. KINDS[k] .. "." .. topic.counter
        end
        OBJECTIVE_KEYS = topic.counterKeys
        if topic.extraCounters then
            for k = 1, #KINDS do
                SECRET_LINE_KEYS[k] = topic.id .. "." .. KINDS[k] .. "." .. topic.extraCounters[1]
                SECRET_TYPE_KEYS[k] = topic.id .. "." .. KINDS[k] .. "." .. topic.extraCounters[2]
                topic.counterKeys[#KINDS + 2 * k - 1] = SECRET_LINE_KEYS[k]
                topic.counterKeys[#KINDS + 2 * k] = SECRET_TYPE_KEYS[k]
            end
        end
    end
end
for k = 1, #KINDS do
    PLATE_KEYS[k] = "P-39.plates." .. KINDS[k]
end
PLATE_KEYS.unknown = "P-39.plates.unknown"
for i = 1, #UNIT_EVENTS do
    local event = UNIT_EVENTS[i]
    EVENT_KEYS[event] = { plate = "P-49.event." .. event .. ".nameplate", other = "P-49.event." .. event .. ".other" }
end
for i = 1, #UNIT_EVENTS_2 do
    local event = UNIT_EVENTS_2[i]
    EVENT_KEYS[event] = { plate = "P-56.event." .. event .. ".nameplate", other = "P-56.event." .. event .. ".other" }
end
local FOCUS_KEY = "P-49.event." .. FOCUS_EVENT

local Cat = {}
Checks.catalogue = Cat

local units, unitCount = {}, 0
local targetOf = {} -- "nameplate3" -> "nameplate3target", built on first use (the set of tokens is small)
local frame

local function isPlateToken(unit)
    return type(unit) == "string" and not isSecret(unit) and find(unit, "^nameplate%d+$") ~= nil
end

-- 1 hostile, 2 friendly, nil when the client does not say plainly
local function kindOf(unit)
    local ok, value = pcall(UnitCanAttack, "player", unit)
    if not ok or isSecret(value) then
        return nil
    end
    if value == true then
        return 1
    elseif value == false then
        return 2
    end
    return nil
end

local function lookup(field)
    local owner = _G
    if field.tbl then
        owner = _G[field.tbl]
        if type(owner) ~= "table" then
            return nil
        end
    end
    local fn = owner[field.fn]
    return type(fn) == "function" and fn or nil
end

-- The step curve of P-53, built once (the way the low health effect builds its curve); nil when the client has no curves.
local curve, curveTried
local function buildCurve()
    local has = C.has
    if not (has and has.curves and has.healthPercent) then
        return nil
    end
    local made = C_CurveUtil.CreateCurve()
    made:SetType(Enum.LuaCurveType.Step)
    made:AddPoint(0, 1)
    made:AddPoint(0.35, 0)
    return made
end

local function getCurve()
    if not curveTried then
        curveTried = true
        local ok, made = pcall(buildCurve)
        curve = ok and made or nil
    end
    return curve
end

local function call(shape, fn, unit, tunit)
    if shape == UNIT_MOUSEOVER then
        return pcall(fn, unit, "mouseover")
    elseif shape == UNIT_CURVE then
        return pcall(fn, unit, true, curve)
    elseif shape == UNIT then
        return pcall(fn, unit)
    elseif shape == PLAYER_UNIT then
        return pcall(fn, "player", unit)
    elseif shape == UNIT_FOCUS then
        return pcall(fn, unit, "focus")
    elseif shape == TARGET then
        return pcall(fn, tunit)
    elseif shape == TARGET_PLAYER then
        return pcall(fn, tunit, "player")
    end
    return pcall(fn, unit, 3)
end

-- The word of return value n of a pcall result; the value itself is never looked at beyond its secrecy.
local function wordOf(n, ok, ...)
    if not ok then
        return ERROR
    end
    local value = select(n, ...)
    if isSecret(value) then
        return SECRET
    end
    if value == nil then
        return NIL
    end
    return PLAIN
end

local function getField(t, key)
    return t[key]
end

local function wordOfValue(value)
    if isSecret(value) then
        return SECRET
    elseif value == nil then
        return NIL
    end
    return PLAIN
end

-- P-50: counts the words of the fields "completed" and "leftText" of the quest objective lines; never keeps a text.
local function readLines(lines, objective, c, base, plateKind)
    local completed, leftText = TOOLTIP_FIELDS.completed.keys, TOOLTIP_FIELDS.leftText.keys
    local count = 0
    for i = 1, #lines do
        local line = lines[i]
        if type(line) == "table" then
            if isSecret(line) then
                Notify.bumpKey(c.n, SECRET_LINE_KEYS[plateKind])
            else
                local kind = line.type
                if isSecret(kind) then
                    Notify.bumpKey(c.n, SECRET_TYPE_KEYS[plateKind])
                elseif kind == objective then
                    count = count + 1
                    Notify.bumpKey(c.n, completed[base + wordOfValue(line.completed)])
                    Notify.bumpKey(c.n, leftText[base + wordOfValue(line.leftText)])
                end
            end
        end
    end
    return count
end

local function sampleTooltip(c, kind, unit)
    local base = (kind - 1) * #WORDS
    local dataField, linesField = TOOLTIP_FIELDS.data, TOOLTIP_FIELDS.lines
    local objective
    local enums = _G.Enum
    local lineTypes = type(enums) == "table" and enums.TooltipDataLineType or nil
    if type(lineTypes) == "table" then
        objective = lineTypes.QuestObjective
    end
    Notify.bumpKey(c.n, TOOLTIP_FIELDS.enum.keys[base + (objective ~= nil and PLAIN or MISSING)])
    local fn = lookup(dataField)
    if not fn then
        Notify.bumpKey(c.n, dataField.keys[base + MISSING])
        Notify.bumpKey(c.n, linesField.keys[base + MISSING])
        return
    end
    local ok, data = pcall(fn, unit)
    local word = wordOf(1, ok, data)
    Notify.bumpKey(c.n, dataField.keys[base + word])
    if word ~= PLAIN or type(data) ~= "table" then
        return
    end
    local okLines, lines = pcall(getField, data, "lines")
    local linesWord = okLines and wordOfValue(lines) or ERROR
    if linesWord == PLAIN and type(lines) ~= "table" then
        linesWord = ERROR
    end
    Notify.bumpKey(c.n, linesField.keys[base + linesWord])
    if linesWord ~= PLAIN or objective == nil then
        return
    end
    local okRead, found = pcall(readLines, lines, objective, c, base, kind)
    if okRead and found > 0 then
        Notify.bumpKey(c.n, OBJECTIVE_KEYS[kind])
    end
end

local function sample(unit)
    local c = Notify.counters(Notify.keyOf and Notify.keyOf() or nil)
    if not c then
        return
    end
    local kind = kindOf(unit)
    if kind == nil then
        return Notify.bumpKey(c.n, PLATE_KEYS.unknown)
    end
    Notify.bumpKey(c.n, PLATE_KEYS[kind])
    local tunit = targetOf[unit]
    if tunit == nil then
        tunit = unit .. "target"
        targetOf[unit] = tunit
    end
    local base = (kind - 1) * #WORDS
    for i = 1, #FIELDS do
        local field = FIELDS[i]
        local fn = lookup(field)
        if fn and field.shape == UNIT_CURVE and getCurve() == nil then
            fn = nil
        end
        local word = fn and wordOf(field.ret, call(field.shape, fn, unit, tunit)) or MISSING
        Notify.bumpKey(c.n, field.keys[base + word])
    end
    sampleTooltip(c, kind, unit)
end

local function pass()
    for unit in pairs(units) do
        if exists(unit) then
            sample(unit)
        else
            units[unit] = nil
            unitCount = unitCount - 1
        end
    end
    if unitCount == 0 then
        E.Cancel(TICK_KEY)
    end
end

-- Called by Probe.lua for every plate the client adds while the probe is on.
function Cat.Added(unit)
    unit = C.plain(unit)
    if not isPlateToken(unit) then
        return
    end
    if units[unit] == nil then
        units[unit] = true
        unitCount = unitCount + 1
        if unitCount == 1 then
            E.Every(TICK_KEY, PASS, pass)
        end
    end
    sample(unit)
end

function Cat.Removed(unit)
    unit = C.plain(unit)
    if type(unit) == "string" and units[unit] then
        units[unit] = nil
        unitCount = unitCount - 1
        if unitCount == 0 then
            E.Cancel(TICK_KEY)
        end
    end
end

-- One arrival of one of the events; the unit is the first argument of a unit event.
local function onEvent(_, event, unit)
    local c = Notify.counters(Notify.keyOf and Notify.keyOf() or nil)
    if not c then
        return
    end
    if event == FOCUS_EVENT then
        return Notify.bumpKey(c.n, FOCUS_KEY)
    end
    local keys = EVENT_KEYS[event]
    if keys then
        Notify.bumpKey(c.n, isPlateToken(unit) and keys.plate or keys.other)
    end
end

-- The plates that already exist when the probe is switched on.
local function seed()
    local owner = _G.C_NamePlate
    local get = type(owner) == "table" and owner.GetNamePlates or nil
    if type(get) ~= "function" then
        return
    end
    local okList, list = pcall(get)
    if not okList or type(list) ~= "table" then
        return
    end
    for i = 1, #list do
        local plate = list[i]
        local ok, unit = pcall(function() return plate.namePlateUnitToken or plate:GetUnit() end)
        if ok then
            Cat.Added(unit)
        end
    end
end

function Cat.Start()
    if not frame then
        frame = CreateFrame("Frame", "ZenialUIProbePlates")
        frame:SetScript("OnEvent", onEvent)
    end
    for i = 1, #UNIT_EVENTS do
        C.event(frame, UNIT_EVENTS[i])
    end
    for i = 1, #UNIT_EVENTS_2 do
        C.event(frame, UNIT_EVENTS_2[i])
    end
    C.event(frame, FOCUS_EVENT)
    seed()
end

function Cat.Stop()
    if frame then
        frame:UnregisterAllEvents()
    end
    for unit in pairs(units) do
        units[unit] = nil
    end
    unitCount = 0
    E.Cancel(TICK_KEY)
end

-- Result groups --------------------------------------------------------------------------------------------------------------

local function writeTopic(r, topic, n)
    for i = 1, #topic do
        local keys = topic[i].keys
        for w = 1, #keys do
            local v = n[keys[w]]
            if v and v > 0 then
                r:put(keys[w], v)
            end
        end
    end
    if topic.counterKeys then
        for k = 1, #topic.counterKeys do
            local v = n[topic.counterKeys[k]]
            if v and v > 0 then
                r:put(topic.counterKeys[k], v)
            end
        end
    end
end

local function writeSamples(r, n)
    r:put("P-39.state", Notify.probeOn and "on" or "off")
    for k = 1, #KINDS do
        r:put(PLATE_KEYS[k], n[PLATE_KEYS[k]] or 0)
    end
    r:put(PLATE_KEYS.unknown, n[PLATE_KEYS.unknown] or 0)
end

local function writeEvents(r, n)
    for i = 1, #UNIT_EVENTS do
        local keys = EVENT_KEYS[UNIT_EVENTS[i]]
        r:put(keys.plate, n[keys.plate] or 0)
        r:put(keys.other, n[keys.other] or 0)
    end
    r:put(FOCUS_KEY, n[FOCUS_KEY] or 0)
end

local function writeEvents2(r, n)
    for i = 1, #UNIT_EVENTS_2 do
        local keys = EVENT_KEYS[UNIT_EVENTS_2[i]]
        r:put(keys.plate, n[keys.plate] or 0)
        r:put(keys.other, n[keys.other] or 0)
    end
end

local EMPTY = {}

-- Registered in Checks.NotifyContext (ProbeContext.lua): one group per topic, so a failing one leaves the others.
function Checks.PlateCatalogue(r)
    local c = Notify.byCtx[r.key]
    local n = c and c.n or EMPTY
    r:group("P-39", writeSamples, n)
    for i = 1, #TOPICS do
        r:group(TOPICS[i].id, writeTopic, TOPICS[i], n)
    end
    r:group("P-49", writeEvents, n)
    r:group("P-56", writeEvents2, n)
end

-- Contexts whose block was stored by a run of this session (Probe.RunContext): only those may be flushed, a block of an earlier
-- session is never touched (its counters belong to another measurement).
local stored = {}

function Cat.Stored(key)
    if type(key) == "string" then
        stored[key] = true
    end
end

function Cat.Reset()
    for key in pairs(stored) do
        stored[key] = nil
    end
end

local function isCatalogueId(id)
    local number = type(id) == "string" and tonumber(string.match(id, "^P%-(%d%d)%.")) or nil
    return number ~= nil and number >= 39 and number <= 56
end

-- The counters keep growing after a context was probed; on logout and reload the block stored in this session gets the final
-- numbers: every catalogue key is replaced (none of an older run stays), all other ids and P-39.state (as of the run) are kept.
function Checks.FlushCatalogue(contexts)
    if type(contexts) ~= "table" then
        return
    end
    for key in pairs(Notify.byCtx) do
        local entry = contexts[key]
        if stored[key] and type(entry) == "table" and type(entry.results) == "table" then
            local results = entry.results
            local state = results["P-39.state"]
            local actionsState = results["P-65.state"]
            local drop = {}
            for id in pairs(results) do
                if isCatalogueId(id) or (Checks.tools and Checks.tools.IsId(id)) or (Checks.actions and Checks.actions.IsId(id)) then
                    drop[#drop + 1] = id
                end
            end
            for i = 1, #drop do
                results[drop[i]] = nil
            end
            local run = Checks.NewRun()
            run.key = key
            Checks.PlateCatalogue(run)
            if Checks.ToolsCatalogue then -- P-57 to P-64 (ProbeTools.lua) keep growing the same way
                Checks.ToolsCatalogue(run)
            end
            if Checks.ActionsCatalogue then -- P-65 to P-69 (ProbeActions.lua)
                Checks.ActionsCatalogue(run)
            end
            for id, value in pairs(run.results) do
                results[id] = value
            end
            results["P-39.state"] = state
            if actionsState ~= nil then -- like P-39: the state of the run, not of the logout
                results["P-65.state"] = actionsState
            end
        end
    end
end
