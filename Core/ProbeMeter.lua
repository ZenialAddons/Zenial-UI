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
local shared = {} -- session read by P-70 for P-72 (first, list, n); reset per sample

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
    shared.first, shared.list, shared.n = first, list, n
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

-- P-72: what an own damage meter could use: API surface, per-skill breakdown of one source, the meter types, group order.
-- Only function and enum names, key names, counts and secrecy classes are stored.
local SPELL_FUNCTIONS = { "GetCombatSessionSourceFromType", "GetCombatSessionSourceFromID", "GetCombatSessionSourceFromSession" }

local function sortedNames(t, wanted)
    local names = {}
    local ok = pcall(function()
        for k, v in pairs(t) do
            if type(k) == "string" and (not wanted or wanted(k, v)) then
                names[#names + 1] = k
            end
        end
    end)
    if not ok then
        return nil
    end
    table.sort(names)
    return names
end

local function surface(r)
    local api = resolve("C_DamageMeter")
    if type(api) ~= "table" then
        return r:put("api", "missing")
    end
    local fns = sortedNames(api, function(_, v) return type(v) == "function" end)
    r:put("api", fns and ("fn:" .. table.concat(fns, ",")) or "error")
    local enum = resolve("Enum")
    local enums = type(enum) == "table" and sortedNames(enum, function(k, v) return k:find("^DamageMeter") and type(v) == "table" end)
    if not enums then
        return r:put("enums", "missing")
    end
    local parts = {}
    for _, name in pairs(enums) do
        local items = sortedNames(enum[name]) or {}
        for i, key in pairs(items) do
            local v = field(enum[name], key)
            items[i] = key .. "=" .. (type(v) == "number" and v or sec(v))
        end
        parts[#parts + 1] = name .. ":" .. table.concat(items, ",")
    end
    r:put("enums", table.concat(parts, ";"))
end

local function spells(r, sessionType, typeValue, first)
    local fn, found
    for _, name in pairs(SPELL_FUNCTIONS) do
        local f = resolve("C_DamageMeter." .. name)
        if type(f) == "function" then
            fn, found = f, name
            break
        end
    end
    if not fn then
        return r:put("spells", "missing")
    end
    r:put("spells.fn", found)
    local guid = field(first, "sourceGUID")
    r:put("spells.guid", sec(guid))
    local ok, result = pcall(fn, sessionType, typeValue, guid)
    if not ok then
        return r:put("spells", errValue(result))
    end
    r:put("spells", type(result) == "table" and "table" or sec(result))
    if type(result) ~= "table" or tableSecret(result) then
        return
    end
    local list = field(result, "combatSpells")
    if type(list) ~= "table" or tableSecret(list) then
        return r:put("spells.list", list == nil and "nil" or "secret")
    end
    local n = #list
    r:put("spells.count", n)
    if n == 0 then
        return
    end
    local one = list[1]
    if type(one) ~= "table" or tableSecret(one) then
        return r:put("spell1", sec(one))
    end
    local keys = sortedNames(one) or {}
    r:put("spell1.keys", table.concat(keys, ","))
    for _, key in pairs(keys) do
        r:put("spell1." .. key, sec(field(one, key)))
    end
    local anySecret = false
    for i = 1, n do
        if isSecret(field(list[i], "totalAmount")) then
            anySecret = true
            break
        end
    end
    r:put("spells.sorted", anySecret and "secret" or sortedDesc(list, n))
end

local function sample71(r, ctx)
    if r.tag == "after" then
        surface(r)
    end
    local get = resolve("C_DamageMeter.GetCombatSessionFromType")
    local enumSession, enumType = resolve("Enum.DamageMeterSessionType"), resolve("Enum.DamageMeterType")
    if type(get) ~= "function" or type(enumSession) ~= "table" or type(enumType) ~= "table" then
        return r:put("types", "missing")
    end
    for _, name in pairs(sortedNames(enumType, function(_, v) return type(v) == "number" end) or {}) do
        local ok, session = pcall(get, enumSession.Current, enumType[name])
        local word
        if not ok then
            word = errValue(session)
        elseif session == nil then
            word = "nil"
        elseif tableSecret(session) then
            word = "secret"
        else
            local list = field(session, "combatSources")
            if type(list) ~= "table" or tableSecret(list) then
                word = "ok;sources=" .. (list == nil and "nil" or "secret")
            else
                word = "ok;sources=" .. #list .. ";amount1=" .. sec(field(list[1], "totalAmount"))
            end
        end
        r:put("type." .. name, word)
    end
    if not ctx.first then
        return r:put("spells", "nosource")
    end
    spells(r, enumSession.Current, enumType.DamageDone, ctx.first)
    if ctx.n >= 2 then
        local word = "none"
        for i = 1, ctx.n do
            local flag = field(ctx.list[i], "isLocalPlayer")
            if isSecret(flag) then
                word = "secret"
                break
            elseif flag == true then
                word = "plain"
            end
        end
        r:put("localIndex", word)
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
    shared.first, shared.list, shared.n = nil, nil, 0
    local ok, err = pcall(sample, scoped)
    if not ok then
        run:put(prefix .. "error", errValue(err))
    end
    local prefix71 = "P-72." .. tag .. "."
    local scoped71 = { tag = tag }
    function scoped71:put(id, v) return run:put(prefix71 .. id, v) end
    ok, err = pcall(sample71, scoped71, shared)
    if not ok then
        run:put(prefix71 .. "error", errValue(err))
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
