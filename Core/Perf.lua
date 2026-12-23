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
local run -- the running recording (Recorder below)

local function statsTotal()
    local total = 0
    for _, s in pairs(E.stats) do
        total = total + s.total
    end
    return total
end

-- A recording keeps its own sum: what the shared counters gained since `run.base`. Resetting the profiler table moves
-- that gain into `run.cpuMs` first; switching the profiler off stops the measuring itself, so the run is incomplete.
local function takeRunGain()
    if run and run.base then
        local gain = statsTotal() - run.base
        if gain < 0 then
            run.incomplete = true -- the counters were cleared behind the recorder's back
        else
            run.cpuMs = run.cpuMs + gain
        end
        run.base = nil
    end
end

function Perf.IsProfiling()
    return Perf.profiling == true
end

function Perf.SetProfiling(on)
    on = on and true or false
    if on == (Perf.profiling == true) then
        return
    end
    if not on and run and not run.finishing then
        takeRunGain()
        run.incomplete = true
    end
    Perf.profiling = on
    if on then
        Perf.ResetStats()
    end
    E.SetProfiling(on)
end

function Perf.ResetStats()
    takeRunGain()
    E.ResetStats()
    statsSince = GetTime()
    if run and Perf.profiling then
        run.base = 0
    end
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
local MODE_WITH, MODE_WITHOUT = "with", "without"

-- Comparison ids: "<character>#<server time>", shared by the runs with and without modules that belong together. A
-- new run joins the id of this character's newest stored run (pairFor), so the run before "measure without modules"
-- and the run after the reload carry the same id; the stored runs survive the reload, nothing else has to.
local function pairPrefix()
    return tostring(ns.DB.charKey or "?") .. "#"
end

-- true when `r` is a run of this character that carries a comparison id
function Perf.OwnRun(r)
    local prefix = pairPrefix()
    return type(r) == "table" and type(r.pair) == "string" and r.pair:sub(1, #prefix) == prefix
end

local function newestOwnRun()
    local runs = ns.DB.global.perfRuns
    for i = #runs, 1, -1 do
        if Perf.OwnRun(runs[i]) then
            return runs[i]
        end
    end
end

local function newPairId()
    local base = pairPrefix() .. tostring(GetServerTime and GetServerTime() or time())
    local taken = {}
    for _, r in ipairs(ns.DB.global.perfRuns) do
        if type(r.pair) == "string" then
            taken[r.pair] = true
        end
    end
    local id, n = base, 1
    while taken[id] do
        n = n + 1
        id = base .. "-" .. n
    end
    return id
end

-- The comparison a new run of `mode` joins: the one of this character's newest run when that run has the other mode
-- or already a partner (a repeated run replaces the older one of its mode), else a new one.
local function pairFor(mode)
    local last = newestOwnRun()
    if last then
        if last.mode ~= mode then
            return last.pair
        end
        for _, r in ipairs(ns.DB.global.perfRuns) do
            if r.pair == last.pair and r.mode ~= mode then
                return last.pair
            end
        end
    end
    return newPairId()
end

-- "with" while at least one module is running, from the modules themselves (not from any label).
local function moduleMode()
    for _, m in ipairs(ns.Modules.List()) do
        if ns.Modules.IsActive(m.id) then
            return MODE_WITH
        end
    end
    return MODE_WITHOUT
end

-- The profile the run stands for: in the hidden measuring profile the player's own profile.
local function baseProfile()
    local DB = ns.DB
    local rec = Perf.WithoutRecord and Perf.WithoutRecord()
    if rec and type(rec.profile) == "string" then
        return rec.profile
    end
    return DB.profileName
end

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
    takeRunGain()
    local result = {
        label = run.label,
        time = GetServerTime and GetServerTime() or 0,
        seconds = seconds,
        fpsAvg = run.samples > 0 and run.fpsSum / run.samples or 0,
        fpsMin = run.fpsMin or 0,
        cpuMsPerSec = run.cpuMs / seconds,
        memStart = run.memStart,
        memEnd = Perf.Memory(),
        clientMs = clientMetric(),
        -- what the comparison needs (PagePerformance): the module state, whether the profiler ran throughout, and
        -- the context the other run must share
        mode = run.mode,
        complete = not run.incomplete,
        pair = pairFor(run.mode),
        -- a run that saw two situations matches none
        situation = run.situation and run.situation == (ns.Situation and ns.Situation.current) and run.situation
            or "mixed",
        profile = run.profile,
        version = run.version,
    }
    run.finishing = true
    if not run.wasProfiling then
        Perf.SetProfiling(false)
    end
    local runs = ns.DB.global.perfRuns
    runs[#runs + 1] = result
    while #runs > MAX_RUNS do
        table.remove(runs, 1)
    end
    local onDone = run.onDone
    run = nil
    Perf.recording = false
    if onDone then
        onDone(result)
    end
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

-- nil without a recording; false once the profiler was switched off during it (the run will be stored as incomplete).
function Perf.RecordingComplete()
    return run and not run.incomplete
end

-- Returns false while another recording is running. `label` is kept as given; without one the run is named after the
-- module state at its start ("with" / "without").
function Perf.Record(seconds, label, onDone)
    if run then
        return false
    end
    local mode = moduleMode()
    local situation = ns.Situation and ns.Situation.current
    run = { seconds = seconds or 30, label = label or mode, startTime = GetTime(), samples = 0, fpsSum = 0,
        memStart = Perf.Memory(), wasProfiling = Perf.profiling == true, onDone = onDone, cpuMs = 0, mode = mode,
        situation = type(situation) == "string" and situation or nil, profile = baseProfile(),
        version = type(ns.version) == "string" and ns.version or nil }
    Perf.recording = true
    if not run.wasProfiling then
        Perf.SetProfiling(true)
    else
        Perf.ResetStats()
    end
    E.Every("ZUI_perfRecord", SAMPLE_SECONDS, sample)
    return true
end

-- N3: there is one shared hidden profile; its module switches are off for every character that uses it.
-- Comparison "without modules" ----------------------------------------------------------------------------
-- The player's own profile is never touched: the character moves to a hidden profile, a copy of its profile with every
-- module off (DB.PrepareHiddenProfile). A record per character (DB.WithoutRecord) remembers the profile to go back to.
-- After the reload the measurement starts by itself; "Back to my profile" restores the character, clears the record and
-- reloads. Leaving the hidden profile any other way clears the record (DB.SetProfile).

Perf.RECORD_SECONDS = 60
Perf.LABEL_WITHOUT = "without"
local AUTO_DELAY = 5
local autoWaited

local function wayBack()
    return ns.L("zurück über /zui → Leistung → Zurück zu meinem Profil",
        "back via /zui → Performance → Back to my profile")
end

-- This character's record while it is in the hidden profile, else nil.
function Perf.WithoutRecord()
    local DB = ns.DB
    if not DB or DB.profileName ~= DB.hiddenProfile then
        return nil
    end
    return DB.WithoutRecord()
end

-- true, or false plus a reason code: "combat", "busy" (measurement or stress test running), "exists" (this character
-- is already in the measuring profile).
function Perf.StartWithout()
    if Perf.WithoutRecord() then
        return false, "exists"
    end
    if C.inCombat() then
        return false, "combat"
    end
    if Perf.recording or (Perf.Stress and Perf.Stress.running) then
        return false, "busy"
    end
    local DB = ns.DB
    local back = DB.profileName
    if back == DB.hiddenProfile then
        back = "Default"
    end
    -- the record first: if anything fails after this line, the way back exists
    DB.SetWithoutRecord({ profile = back, pending = true, started = GetServerTime and GetServerTime() or time() })
    local ids = {}
    for _, m in ipairs(ns.Modules.List()) do
        ids[#ids + 1] = m.id
    end
    DB.PrepareHiddenProfile(ids, back)
    DB.SetProfile(DB.hiddenProfile)
    if ReloadUI then
        ReloadUI()
    end
    return true
end

-- Back to the stored profile (the default profile when it is gone), record cleared, reload.
function Perf.RestoreWithout()
    local rec = Perf.WithoutRecord()
    if not rec then
        return false, "none"
    end
    if C.inCombat() then
        return false, "combat"
    end
    local DB = ns.DB
    local target = rec.profile
    if not ZenialUIDB.profiles[target] or target == DB.hiddenProfile then
        target = "Default"
    end
    DB.SetProfile(target) -- clears the record
    DB.SetWithoutRecord(nil)
    if ReloadUI then
        ReloadUI()
    end
    return true
end

local function autoTick()
    local rec = Perf.WithoutRecord()
    if not (rec and rec.pending) then
        E.Cancel("ZUI_perfWithout")
        return
    end
    autoWaited = (autoWaited or 0) + 1
    if autoWaited < AUTO_DELAY or C.inCombat() or Perf.recording or (Perf.Stress and Perf.Stress.running) then
        return
    end
    E.Cancel("ZUI_perfWithout")
    local started = Perf.Record(Perf.RECORD_SECONDS, Perf.LABEL_WITHOUT, function()
        local r = Perf.WithoutRecord()
        if r then
            r.pending, r.done = false, true
            ns.Print(ns.L("Die Messung ohne Module ist fertig. Das Ergebnis steht auf der Seite „Leistung“; ",
                "The measurement without modules is finished. The result is on the Performance page; ") .. wayBack() .. ".")
        end
    end)
    if started then
        ns.Print(string.format(ns.L("Messung ohne Module läuft (%d Sekunden). Bleib an derselben Stelle.",
            "Measuring without modules (%d seconds). Stay in the same place."), Perf.RECORD_SECONDS))
    end
end

E.On("PLAYER_ENTERING_WORLD", function(_, isInitialLogin, isReloadingUi)
    local rec = Perf.WithoutRecord()
    if not rec then
        return
    end
    -- the line only at login and /reload, not at every loading screen
    if isInitialLogin or isReloadingUi then
        ns.Print(ns.L("Messprofil aktiv – ", "Measuring profile active – ") .. wayBack())
    end
    if rec.pending then
        autoWaited = 0
        E.Every("ZUI_perfWithout", 1, autoTick)
    end
end, "perf")
