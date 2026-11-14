local ADDON, ns = ...

local C, E = ns.C, ns.E

local Perf = { profile = "balanced", recording = false }
ns.Perf = Perf

local PROFILES = {
    performance = { smooth = false, trail = "none", shadows = false, corners = false, glow = false,
        animLevel = 0, auraMaxUnit = 8, auraMaxGroup = 2, plateDetail = 1 },
    balanced = { smooth = true, trail = "focus", shadows = true, corners = true, glow = false,
        animLevel = 2, auraMaxUnit = 16, auraMaxGroup = 4, plateDetail = 2 },
    visual = { smooth = true, trail = "all", shadows = true, corners = true, glow = true,
        animLevel = 3, auraMaxUnit = 24, auraMaxGroup = 6, plateDetail = 3 },
}
local KEYS = { "smooth", "trail", "shadows", "corners", "glow", "animLevel", "auraMaxUnit", "auraMaxGroup",
    "plateDetail" }
local MAX_RUNS = 6

-- Stable table: consumers cache it once and always read current values.
Perf.k = {}
local k = Perf.k
for key, value in pairs(PROFILES.balanced) do
    k[key] = value
end

local function settings()
    local db = ns.DB and ns.DB.profile
    return db and db.general or {}
end

-- Returns true when a knob or the profile name changed.
function Perf.Recompute()
    local g = settings()
    local name = PROFILES[g.perfProfile] and g.perfProfile or "balanced"
    local base = PROFILES[name]
    local changed = name ~= Perf.profile
    Perf.profile = name
    local level = type(g.animLevel) == "number" and g.animLevel or base.animLevel
    level = math.max(0, math.min(3, math.floor(level)))
    level = math.min(level, base.animLevel)
    if g.reduceMotion == true then
        level = 0
    end
    for i = 1, #KEYS do
        local key = KEYS[i]
        local value = base[key]
        if key == "animLevel" then
            value = level
        end
        if k[key] ~= value then
            k[key] = value
            changed = true
        end
    end
    return changed
end

local WATCHED = {
    ["general.perfProfile"] = true,
    ["general.animLevel"] = true,
    ["general.reduceMotion"] = true,
}

local function refresh()
    if Perf.Recompute() then
        E.Fire("ZUI_PERF_CHANGED")
    end
end

function Perf.Init()
    Perf.Recompute()
    if Perf.inited then
        return
    end
    Perf.inited = true
    E.On("ZUI_SETTING_CHANGED", function(_, path)
        if WATCHED[path] then
            refresh()
        end
    end, "perf")
    E.On("ZUI_PROFILE_CHANGED", refresh, "perf")
end

-- Profiler -------------------------------------------------------------------------

local statsSince = 0

function Perf.IsProfiling()
    return Perf.profiling == true
end

function Perf.SetProfiling(on)
    on = on and true or false
    if on == (Perf.profiling == true) then
        return
    end
    Perf.profiling = on
    if on then
        Perf.ResetStats()
    end
    E.SetProfiling(on)
end

function Perf.ResetStats()
    E.ResetStats()
    statsSince = GetTime()
end

-- One row per owner, busiest first.
function Perf.Stats()
    local span = math.max(GetTime() - statsSince, 0.001)
    local rows = {}
    for owner, s in pairs(E.stats) do
        rows[#rows + 1] = { owner = owner, calls = s.calls, total = s.total, peak = s.peak,
            cps = s.calls / span, msps = s.total / span }
    end
    table.sort(rows, function(a, b)
        if a.msps ~= b.msps then
            return a.msps > b.msps
        end
        return a.owner < b.owner
    end)
    return rows
end

function Perf.Memory()
    if type(GetAddOnMemoryUsage) ~= "function" then
        return nil
    end
    if UpdateAddOnMemoryUsage then
        C.guard("perf.memUpdate", UpdateAddOnMemoryUsage)
    end
    return C.guard("perf.memory", GetAddOnMemoryUsage, ADDON)
end

function Perf.Fps()
    return GetFramerate()
end

-- Recorder ---------------------------------------------------------------------------

local SAMPLE_SECONDS = 0.5
local run

local function clientMetric()
    if not C.has.profiler then
        return nil
    end
    local metric = Enum.AddOnProfilerMetric.RecentAverageTime
    return C.guard("perf.clientMetric", C_AddOnProfiler.GetAddOnMetric, ADDON, metric)
end

local function finishRun()
    E.Cancel("ZUI_perfRecord")
    local seconds = math.max(GetTime() - run.startTime, 0.001)
    local totalMs = 0
    for _, s in pairs(E.stats) do
        totalMs = totalMs + s.total
    end
    local result = {
        label = run.label,
        time = GetServerTime and GetServerTime() or 0,
        seconds = seconds,
        fpsAvg = run.samples > 0 and run.fpsSum / run.samples or 0,
        fpsMin = run.fpsMin or 0,
        cpuMsPerSec = totalMs / seconds,
        memStart = run.memStart,
        memEnd = Perf.Memory(),
        clientMs = clientMetric(),
    }
    if not run.wasProfiling then
        Perf.SetProfiling(false)
    end
    local runs = ns.DB.global.perfRuns
    runs[#runs + 1] = result
    while #runs > MAX_RUNS do
        table.remove(runs, 1)
    end
    run = nil
    Perf.recording = false
end

local function sample()
    local fps = GetFramerate()
    run.samples = run.samples + 1
    run.fpsSum = run.fpsSum + fps
    if not run.fpsMin or fps < run.fpsMin then
        run.fpsMin = fps
    end
    if GetTime() - run.startTime >= run.seconds then
        finishRun()
    end
end

-- Returns false while another recording is running.
function Perf.Record(seconds, label)
    if run then
        return false
    end
    run = { seconds = seconds or 30, label = label or "", startTime = GetTime(), samples = 0, fpsSum = 0,
        memStart = Perf.Memory(), wasProfiling = Perf.profiling == true }
    Perf.recording = true
    if not run.wasProfiling then
        Perf.SetProfiling(true)
    else
        Perf.ResetStats()
    end
    E.Every("ZUI_perfRecord", SAMPLE_SECONDS, sample)
    return true
end
