local ADDON, ns = ...

-- P-70: is the data of Blizzard's damage meter (C_DamageMeter) secret in combat, and can it go into a StatusBar and a
-- FontString? Two samples per session while the automatic probe is on: 8 s into a fight ("combat") and 2 s after it ("after").
-- Stored in ZenialUIDB.probe.meter[tag] = { time, results }. Only secrecy classes are stored, never a name or GUID.
-- The test bar and text are created once, never shown, parented to a hidden frame.

local C, E = ns.C, ns.E
local Checks = ns.ProbeChecks
local kit = Checks.kit

local pcall, type, pairs = pcall, type, pairs
local isSecret, tableSecret, sec, errValue, index = kit.isSecret, kit.tableSecret, kit.sec, kit.errValue, kit.index
local resolve = kit.resolve

local Meter = {}
ns.ProbeMeter = Meter

local OWNER = "probeMeter"
local COMBAT_DELAY, AFTER_DELAY = 8, 2
local SECRET_FIELDS = { { "amount", "totalAmount" }, { "perSecond", "amountPerSecond" }, { "name", "name" },
    { "class", "classFilename" }, { "specIcon", "specIconID" }, { "local", "isLocalPlayer" }, { "guid", "sourceGUID" } }

local active = false
local done = {}    -- tag -> true, once per session
local pending = {} -- tag -> true while a timer runs
local sinkHost, sinkBar, sinkText

local function delay(seconds, fn)
    if C_Timer and C_Timer.After then
        C_Timer.After(seconds, fn)
    end
end

local function sinks()
    if not sinkBar then
        sinkHost = CreateFrame("Frame", "ZenialUIProbeMeterHost", UIParent)
        sinkHost:Hide()
        sinkBar = CreateFrame("StatusBar", nil, sinkHost)
        sinkText = sinkHost:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    end
    return sinkBar, sinkText
end

-- Field of a source without raising; the value stays as it is.
local function field(src, key)
    local ok, v = pcall(index, src, key)
    if ok then
        return v
    end
end

local function sortedDesc(list, n)
    local last
    for i = 1, n do
        local v = field(list[i], "totalAmount")
        if isSecret(v) then
            return "secret"
        elseif type(v) ~= "number" then
            return v == nil and "missing" or "type:" .. type(v)
        end
        if last and v > last then
            return false
        end
        last = v
    end
    return true
end

local function sample(r)
    local available = resolve("C_DamageMeter.IsDamageMeterAvailable")
    if type(available) == "function" then
        local ok, value = pcall(available)
        if not ok then
            r:put("available", errValue(value))
        elseif type(value) == "boolean" then
            r:put("available", value)
        else
            r:put("available", sec(value))
        end
    else
        r:put("available", "missing")
        if resolve("C_DamageMeter") == nil then
            return
        end
    end
    local get = resolve("C_DamageMeter.GetCombatSessionFromType")
    local enumSession, enumType = resolve("Enum.DamageMeterSessionType"), resolve("Enum.DamageMeterType")
    if type(get) ~= "function" or type(enumSession) ~= "table" or type(enumType) ~= "table" then
        return r:put("session", "missing")
    end
    local ok, session = pcall(get, enumSession.Current, enumType.DamageDone)
    if not ok then
        return r:put("session", errValue(session))
    end
    r:put("session", session ~= nil and "ok" or "nil")
    if tableSecret(session) or session == nil then
        return r:put("sources", session ~= nil and "secret" or "nil")
    end
    local list = field(session, "combatSources")
    if type(list) ~= "table" or tableSecret(list) then
        return r:put("sources", list == nil and "nil" or "secret")
    end
    local n = #list
    r:put("sources", n)
    if n == 0 then
        return
    end
    local first, last = list[1], list[n]
    for _, f in pairs(SECRET_FIELDS) do
        r:put("src1." .. f[1], sec(field(first, f[2])))
    end
    local bar, text = sinks()
    local amountFirst, amountLast = field(first, "totalAmount"), field(last, "totalAmount")
    r:accepts("sinkBar.minMax", bar, "SetMinMaxValues", 0, amountFirst)
    r:accepts("sinkBar.value", bar, "SetValue", amountLast)
    r:secOf("sinkBar.read", 1, bar.GetValue, bar)
    local okAbbr, text1 = pcall(AbbreviateNumbers, amountFirst)
    if okAbbr then
        r:put("abbrev", sec(text1))
        r:accepts("sinkText", text, "SetText", text1)
    else
        r:put("abbrev", errValue(text1))
        r:put("sinkText", errValue(text1))
    end
    local anySecret = false
    for i = 1, n do
        if isSecret(field(list[i], "totalAmount")) then
            anySecret = true
            break
        end
    end
    if not anySecret then
        r:put("sorted", sortedDesc(list, n))
    else
        r:put("sorted", "secret")
    end
end

-- Runs one sample and stores it under the tag; returns the number of results and the failed ones.
function Meter.Sample(tag)
    local Probe = ns.Probe
    local p = Probe and Probe.Store and Probe.Store()
    if not p then
        return 0, 0
    end
    local run = Checks.NewRun()
    local scoped = setmetatable({}, { __index = run })
    -- results are stored as P-70.<tag>.<key>
    local prefix = "P-70." .. tag .. "."
    function scoped:put(id, v) return run:put(prefix .. id, v) end
    function scoped:secOf(id, n, fn, ...) return run:secOf(prefix .. id, n, fn, ...) end
    function scoped:accepts(id, obj, name, ...) return run:accepts(prefix .. id, obj, name, ...) end
    local ok, err = pcall(sample, scoped)
    if not ok then
        run:put(prefix .. "error", errValue(err))
    end
    if type(p.meter) ~= "table" then
        p.meter = {}
    end
    local time = GetServerTime and GetServerTime() or GetTime()
    p.meter[tag] = { time = time, results = run.results }
    return run.n, run.failed
end

local function later(tag, seconds, wantCombat)
    if not active or done[tag] or pending[tag] then
        return
    end
    pending[tag] = true
    delay(seconds, function()
        pending[tag] = nil
        if not active or done[tag] or C.inCombat() ~= wantCombat then
            return
        end
        done[tag] = true
        Meter.Sample(tag)
    end)
end

local function onCombatStart()
    later("combat", COMBAT_DELAY, true)
end

local function onCombatEnd()
    if not done.combat then
        return -- a fight too short for the combat sample does not use up the after slot
    end
    later("after", AFTER_DELAY, false)
end

function Meter.Start()
    active = true
    E.On("PLAYER_REGEN_DISABLED", onCombatStart, OWNER)
    E.On("PLAYER_REGEN_ENABLED", onCombatEnd, OWNER)
end

function Meter.Stop()
    active = false
    E.OffAll(OWNER)
    for k in pairs(pending) do
        pending[k] = nil
    end
end

function Meter.Clear()
    for k in pairs(done) do
        done[k] = nil
    end
end
