local ADDON, ns = ...

local C, E, L, Perf = ns.C, ns.E, ns.L, ns.Perf

local floor, min, max = math.floor, math.min, math.max
local pcall, type, tostring, tonumber = pcall, type, tostring, tonumber
local debugprofilestop = debugprofilestop

-- In-game stress test (PERFORMANCE.md). The game does not let an addon fire real unit events, so the test drives
-- ZenialUI's own update code on simulated frames and measures it with debugprofilestop: the event handlers of the
-- preview frames of a 40-player raid, a pool of simulated nameplates and the action bar passes. It measures the cost
-- of this addon's code only, never the client's rendering or Blizzard's event delivery. The only OnUpdate script
-- exists while a run is going (the one allowed place besides drags, ARCHITECTURE 3.3).
local Stress = { running = false }
Perf.Stress = Stress

local MAX_RESULTS = 6
local MIN_SECONDS, MAX_SECONDS, DEFAULT_SECONDS = 3, 60, 10
local FPS_SAMPLE = 0.5
local MAX_STEP = 0.25 -- one frame never stands for more simulated time than this (a hitch must not snowball)
local PASS_INTERVAL = 0.25
local RAID_SIZES = { [10] = true, [25] = true, [40] = true }

-- Events per second and frame of the raid at "combat": 400 health, 100 power, 80 range and 20 aura updates over 40 frames.
local RAID_RATE = { health = 10, power = 2.5, range = 2, aura = 0.5 }
-- Per plate at "combat": 100 health updates per second over 20 plates, one threat update per plate.
local PLATE_RATE = { health = 5, threat = 1 }
local RATES = { combat = 1, heavy = 2 }

-- The targets of KONZEPT section 11 that apply to a run: raid CPU average, raid CPU peak, memory growth.
Stress.LIMITS = { cpuAvg = 0.80, cpuPeak = 3, growth = 100 }

local run, driver, platePool

local function module(id)
    return ns.Modules and ns.Modules.IsActive(id) == true
end

local function report(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end

-- Texts -----------------------------------------------------------------------------------------------------------------

local function num(value, decimals, signed)
    if type(value) ~= "number" then
        return "–"
    end
    local text = string.format((signed and "%+." or "%.") .. decimals .. "f", value)
    if GetLocale() == "deDE" then
        text = text:gsub("%.", ",")
    end
    return text
end

local function familyName(id)
    if id == "groupframes" then
        return L("Gruppenrahmen", "Group frames")
    elseif id == "nameplates" then
        return L("Namensplaketten", "Nameplates")
    end
    return L("Aktionsleisten", "Action bars")
end

local function skipText(code)
    local id, why = code:match("^(%w+):(%w+)$")
    if not id then
        return tostring(code)
    end
    local reason
    if why == "off" then
        reason = L("Modul ist aus", "module is off")
    elseif why == "preview" then
        reason = L("die Vorschau konnte nicht starten (Raid-Rahmen aus?)", "the preview could not start (raid frames off?)")
    else
        reason = L("keine simulierten Rahmen möglich", "no simulated frames possible")
    end
    return familyName(id) .. ": " .. reason
end

function Stress.RateLabel(rate)
    if rate == "heavy" then
        return L("Schwer", "Heavy")
    end
    return L("Kampf", "Combat")
end

local function mark(ok)
    if ok == nil then
        return "–"
    end
    return ok and L("im Ziel", "within target") or L("darüber", "above target")
end
Stress.Mark = mark

local ABORT_REASON = {
    combat = function() return L("der Kampf hat begonnen", "combat started") end,
    editor = function() return L("der Layout-Editor wurde geöffnet", "the layout editor was opened") end,
    error = function() return L("ein Fehler ist aufgetreten", "an error occurred") end,
    cancel = function() return L("vom Spieler abgebrochen", "cancelled by the player") end,
}

-- Verdict --------------------------------------------------------------------------------------------------------------------

-- Inside (true), outside (false) or not measured (nil) for each applicable target. A reading on the limit is inside.
function Stress.Verdict(cpuAvg, cpuPeak, growth)
    local limits = Stress.LIMITS
    local function judge(value, limit)
        if type(value) ~= "number" or value ~= value then
            return nil
        end
        return value <= limit
    end
    return { cpuAvg = judge(cpuAvg, limits.cpuAvg), cpuPeak = judge(cpuPeak, limits.cpuPeak),
        growth = judge(growth, limits.growth) }
end

-- Results -----------------------------------------------------------------------------------------------------------------------

local function list()
    local g = ns.DB and ns.DB.global
    if not g then
        return {}
    end
    local stored = g.perfStress
    if type(stored) ~= "table" then
        stored = {}
        g.perfStress = stored
    elseif not Stress.checked then
        -- stored data from an older or damaged file: keep only the entries that are tables
        local out = {}
        for i = 1, #stored do
            if type(stored[i]) == "table" and #out < MAX_RESULTS then
                out[#out + 1] = stored[i]
            end
        end
        stored = out
        g.perfStress = out
    end
    Stress.checked = true
    return stored
end

-- The stored runs, oldest first (at most six).
function Stress.Results()
    return list()
end

function Stress.Last()
    local results = list()
    return results[#results]
end

local function store(result)
    local results = list()
    results[#results + 1] = result
    while #results > MAX_RESULTS do
        table.remove(results, 1)
    end
end

-- Display lines of one result, localized now (the stored data carries no text).
function Stress.Lines(result)
    local lines = {}
    if type(result) ~= "table" then
        return lines
    end
    if result.aborted then
        local why = ABORT_REASON[result.reason]
        lines[#lines + 1] = string.format(L("Belastungstest abgebrochen: %s.", "Stress test aborted: %s."),
            why and why() or tostring(result.reason or "?"))
    else
        lines[#lines + 1] = string.format(L("Belastungstest: %s s, Raid %d, Rate %s, %d Bilder, FPS Ø %s.",
            "Stress test: %s s, raid %d, rate %s, %d frames, FPS avg %s."), num(result.seconds, 1), result.raid or 0,
            Stress.RateLabel(result.rate), result.frames or 0, num(result.fpsAvg, 0))
        lines[#lines + 1] = string.format(L("Rechenzeit je Bild: Ø %s ms (%s), Spitze %s ms (%s).",
            "Time per frame: avg %s ms (%s), peak %s ms (%s)."), num(result.cpuAvg, 3), mark(result.verdict and result.verdict.cpuAvg),
            num(result.cpuPeak, 2), mark(result.verdict and result.verdict.cpuPeak))
        lines[#lines + 1] = string.format(L("Speicherwachstum: %s KB/min (%s).", "Memory growth: %s KB/min (%s)."),
            num(result.growth, 0, true), mark(result.verdict and result.verdict.growth))
        lines[#lines + 1] = string.format(L("Anteile (gesamt): Gruppenrahmen %s ms, Namensplaketten %s ms, Aktionsleisten %s ms.",
            "Shares (total): group frames %s ms, nameplates %s ms, action bars %s ms."), num(result.groupMs, 1),
            num(result.platesMs, 1), num(result.barsMs, 1))
    end
    if type(result.skipped) == "table" then
        for i = 1, #result.skipped do
            lines[#lines + 1] = L("Übersprungen – ", "Skipped – ") .. skipText(result.skipped[i])
        end
    end
    if (result.errors or 0) > 0 then
        lines[#lines + 1] = string.format(L("Fehler in simulierten Aktualisierungen: %d.", "Errors in simulated updates: %d."),
            result.errors)
    end
    lines[#lines + 1] = L("Gemessen wird der eigene Aktualisierungscode von ZENIAL UI auf simulierten Rahmen, nicht das Zeichnen des Clients und nicht die Ereigniszustellung von Blizzard.",
        "This measures ZENIAL UI's own update code on simulated frames, not the client's rendering and not Blizzard's event delivery.")
    lines[#lines + 1] = L("Die Vorschaudaten sind einfache Werte: die Pfade für geheime Werte (Kampf im Spiel) prüft dieser Test nicht.",
        "The preview data are plain values: this test does not exercise the paths for secret values (real combat).")
    return lines
end

-- Whether a run may start now: true, or false with a code and the text for the player.
function Stress.CanRun()
    if Stress.running then
        return false, "running", L("Ein Belastungstest läuft bereits.", "A stress test is already running.")
    end
    if C.inCombat() or C.fighting() then
        return false, "combat", L("Im Kampf ist der Belastungstest nicht möglich.", "The stress test is not possible in combat.")
    end
    if ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() then
        return false, "editor", L("Schließe zuerst den Layout-Editor.", "Close the layout editor first.")
    end
    return true
end

function Stress.Progress()
    if run then
        return run.elapsed, run.seconds
    end
end

-- Simulated work ---------------------------------------------------------------------------------------------------------------------

local function memoryNow()
    if type(collectgarbage) == "function" then
        pcall(collectgarbage, "collect")
    end
    return Perf.Memory()
end

-- Runs the handlers a real unit event would reach on a preview frame (its per-event list of the element library).
-- The preview frame has no unit of its own: it borrows the key of its fake unit for the call, so the handlers read
-- the same unit API they read for a real frame.
local function fire(frame, unit, event)
    local lists = frame.zuiEvents
    local handlers = lists and lists[event]
    if not handlers then
        return
    end
    frame.unit = unit
    for i = 1, #handlers do
        local ok, err = pcall(handlers[i], frame, event)
        if not ok then
            run.errors = run.errors + 1
            run.firstError = run.firstError or tostring(err)
        end
    end
    frame.unit = nil
end

local AURA_KINDS = { "buffs", "debuffs", "dispel" }

-- Aura displays of a preview frame show a fixed list; the refresh is a re-render of that list.
local function refreshAuras(frame)
    local displays = frame.zuiAura
    local fake = frame.zuiPreview
    if not displays or not fake then
        return
    end
    for i = 1, #AURA_KINDS do
        local d = displays[AURA_KINDS[i]]
        if d and d.SetPreview then
            local ok, err = pcall(d.SetPreview, d, fake.auras)
            if not ok then
                run.errors = run.errors + 1
                run.firstError = run.firstError or tostring(err)
            end
        end
    end
end

local function take(acc, key, perSecond, elapsed)
    local value = acc[key] + perSecond * elapsed
    local n = floor(value)
    acc[key] = value - n
    return n
end

local function groupPart(r, elapsed)
    local frames, units, count = r.frames, r.units, r.count
    local acc, scale = r.acc, r.scale
    local n = take(acc, "health", RAID_RATE.health * count * scale, elapsed)
    for _ = 1, n do
        local i = r.cursor.health % count + 1
        r.cursor.health = r.cursor.health + 1
        fire(frames[i], units[i], "UNIT_HEALTH")
    end
    local total = n
    n = take(acc, "power", RAID_RATE.power * count * scale, elapsed)
    for _ = 1, n do
        local i = r.cursor.power % count + 1
        r.cursor.power = r.cursor.power + 1
        fire(frames[i], units[i], "UNIT_POWER_UPDATE")
    end
    total = total + n
    n = take(acc, "range", RAID_RATE.range * count * scale, elapsed)
    for _ = 1, n do
        local i = r.cursor.range % count + 1
        r.cursor.range = r.cursor.range + 1
        fire(frames[i], units[i], "UNIT_IN_RANGE_UPDATE")
    end
    total = total + n
    n = take(acc, "aura", RAID_RATE.aura * count * scale, elapsed)
    for _ = 1, n do
        local i = r.cursor.aura % count + 1
        r.cursor.aura = r.cursor.aura + 1
        refreshAuras(frames[i])
    end
    return total + n
end

local function platesPart(r, elapsed)
    local NP, plates, count = ns.NP, r.plates, r.plateCount
    local acc, scale = r.acc, r.scale
    local total = 0
    local n = take(acc, "plateHealth", PLATE_RATE.health * count * scale, elapsed)
    for _ = 1, n do
        local i = r.cursor.plateHealth % count + 1
        r.cursor.plateHealth = r.cursor.plateHealth + 1
        local ok, err = pcall(NP.HANDLER.UNIT_HEALTH, plates[i])
        if not ok then
            r.errors = r.errors + 1
            r.firstError = r.firstError or tostring(err)
        end
    end
    total = n
    n = take(acc, "plateThreat", PLATE_RATE.threat * count * scale, elapsed)
    for _ = 1, n do
        local i = r.cursor.plateThreat % count + 1
        r.cursor.plateThreat = r.cursor.plateThreat + 1
        local ok, err = pcall(NP.HANDLER.UNIT_THREAT_LIST_UPDATE, plates[i])
        if not ok then
            r.errors = r.errors + 1
            r.firstError = r.firstError or tostring(err)
        end
    end
    return total + n
end

local function barsPart(r, elapsed)
    local AB = ns.AB
    r.passClock = r.passClock + elapsed
    local passes = 0
    while r.passClock >= PASS_INTERVAL do
        r.passClock = r.passClock - PASS_INTERVAL
        local ok, err = pcall(AB.CooldownPass)
        if ok then
            ok, err = pcall(AB.UsablePass)
        end
        if not ok then
            r.errors = r.errors + 1
            r.firstError = r.firstError or tostring(err)
        end
        passes = passes + 1
    end
    return passes
end

-- Plates: one frame pool, created on first use and kept (frames cannot be destroyed); styled again for every run.
local function preparePlates(count)
    local NP = ns.NP
    if not (NP and NP.NewPlate and NP.Style and NP.HANDLER and NP.M and NP.M.db) then
        return nil
    end
    platePool = platePool or {}
    for i = 1, count do
        local P = platePool[i]
        if not P then
            local ok, made = pcall(NP.NewPlate)
            if not ok or not made then
                return nil
            end
            P = made
            platePool[i] = P
        end
        P.unit, P.hostile, P.mode = "nameplate" .. i, true, "bar"
        local ok = pcall(NP.Style, P)
        if not ok then
            return nil
        end
    end
    return platePool
end

-- The group frames: the preview frames of the raid, with the fake unit keys.
local function collectGroup(size)
    local GF, P = ns.GroupFrames, ns.Preview
    if not (GF and P and GF.previewActive and GF.previews and GF.previews.raid) then
        return nil
    end
    local keys = P.Units("raid")
    local frames, units, n = {}, {}, 0
    for i = 1, min(#keys, size) do
        local frame = GF.previews.raid[i]
        if frame and frame.zuiPreview and frame.zuiEvents then
            n = n + 1
            frames[n], units[n] = frame, keys[i]
        end
    end
    if n == 0 then
        return nil
    end
    return frames, units, n
end

-- One of every simulated update before the memory baseline, so lazily built caches are not counted as growth.
local function warmUp(r)
    if r.group then
        for i = 1, r.count do
            fire(r.frames[i], r.units[i], "UNIT_HEALTH")
            fire(r.frames[i], r.units[i], "UNIT_POWER_UPDATE")
            fire(r.frames[i], r.units[i], "UNIT_IN_RANGE_UPDATE")
            refreshAuras(r.frames[i])
        end
    end
    if r.plates then
        local NP = ns.NP
        for i = 1, r.plateCount do
            pcall(NP.HANDLER.UNIT_HEALTH, r.plates[i])
            pcall(NP.HANDLER.UNIT_THREAT_LIST_UPDATE, r.plates[i])
        end
    end
    if r.bars then
        pcall(ns.AB.CooldownPass)
        pcall(ns.AB.UsablePass)
    end
    r.errors, r.firstError = 0, nil
end

-- Run ------------------------------------------------------------------------------------------------------------------------------------

local function restorePreview(r, combat)
    if not r.startedPreview then
        return
    end
    local P = ns.Preview
    if not P then
        return
    end
    if r.previous and not combat then
        P.Set("group", r.previous.group)
    else
        P.Stop()
    end
end

local function finish(aborted, reason)
    local r = run
    if not r then
        return
    end
    run = nil
    Stress.running = false
    if driver then
        driver:SetScript("OnUpdate", nil)
        driver:Hide()
    end
    local memEnd
    if not aborted then
        memEnd = memoryNow() -- before the preview goes away: what the run itself kept
    end
    restorePreview(r, reason == "combat")

    local seconds = max(r.elapsed, 0.001)
    local frames = r.framesRun
    local cpuAvg = frames > 0 and r.workTotal / frames or 0
    local growth
    if memEnd and r.memStart and not aborted then
        growth = (memEnd - r.memStart) / (seconds / 60)
    end
    local result = {
        time = GetServerTime and GetServerTime() or 0,
        seconds = seconds, rate = r.rate, raid = r.group and r.count or 0, plates = r.plates and r.plateCount or 0,
        frames = frames,
        fpsAvg = r.fpsSamples > 0 and r.fpsSum / r.fpsSamples or (frames / seconds),
        fpsMin = r.fpsMin or 0,
        cpuAvg = cpuAvg, cpuPeak = r.workMax,
        groupMs = r.groupMs, platesMs = r.platesMs, barsMs = r.barsMs,
        groupEvents = r.groupEvents, platesEvents = r.platesEvents, barPasses = r.barPasses,
        memStart = r.memStart, memEnd = memEnd, growth = growth,
        errors = r.errors, firstError = r.firstError,
        aborted = aborted == true, reason = aborted and reason or nil,
        skipped = r.skipped,
    }
    if not aborted then
        result.verdict = Stress.Verdict(cpuAvg, result.cpuPeak, growth)
    end
    store(result)
    E.Fire("ZUI_STRESS_DONE", result)
    if r.onDone then
        local ok, err = pcall(r.onDone, result)
        if not ok then
            report(err)
        end
    end
end

local function step(elapsed)
    local r = run
    elapsed = min(elapsed or 0, MAX_STEP)
    r.elapsed = r.elapsed + elapsed
    r.framesRun = r.framesRun + 1
    local work = 0
    if r.group then
        local t0 = debugprofilestop()
        r.groupEvents = r.groupEvents + groupPart(r, elapsed)
        local dt = debugprofilestop() - t0
        r.groupMs, work = r.groupMs + dt, work + dt
    end
    if r.plates then
        local t0 = debugprofilestop()
        r.platesEvents = r.platesEvents + platesPart(r, elapsed)
        local dt = debugprofilestop() - t0
        r.platesMs, work = r.platesMs + dt, work + dt
    end
    if r.bars then
        local t0 = debugprofilestop()
        r.barPasses = r.barPasses + barsPart(r, elapsed)
        local dt = debugprofilestop() - t0
        r.barsMs, work = r.barsMs + dt, work + dt
    end
    r.workTotal = r.workTotal + work
    if work > r.workMax then
        r.workMax = work
    end
    r.fpsClock = r.fpsClock + elapsed
    if r.fpsClock >= FPS_SAMPLE then
        r.fpsClock = r.fpsClock - FPS_SAMPLE
        local fps = GetFramerate()
        if type(fps) == "number" then
            r.fpsSamples, r.fpsSum = r.fpsSamples + 1, r.fpsSum + fps
            if not r.fpsMin or fps < r.fpsMin then
                r.fpsMin = fps
            end
        end
    end
    if r.elapsed >= r.seconds then
        finish(false)
    end
end

local function onUpdate(_, elapsed)
    if not run then
        return
    end
    local ok, err = pcall(step, elapsed)
    if not ok then
        report(err)
        finish(true, "error")
    end
end

local function clampSeconds(value)
    value = tonumber(value)
    if not value then
        return DEFAULT_SECONDS
    end
    return max(MIN_SECONDS, min(MAX_SECONDS, floor(value)))
end

-- opts = { seconds = 10, raid = 40, plates = 20, rate = "combat" | "heavy" }. Returns true, or false and a text.
function Stress.Run(opts, onDone)
    local can, _, text = Stress.CanRun()
    if not can then
        return false, text
    end
    opts = type(opts) == "table" and opts or {}
    local rate = RATES[opts.rate] and opts.rate or "combat"
    local size = RAID_SIZES[opts.raid] and opts.raid or 40
    local plateCount = type(opts.plates) == "number" and max(0, min(40, floor(opts.plates))) or 20
    local skipped = {}

    local wantGroup = module("groupframes")
    if not wantGroup then
        skipped[#skipped + 1] = "groupframes:off"
    end
    local wantPlates = module("nameplates")
    if not wantPlates then
        skipped[#skipped + 1] = "nameplates:off"
    end
    local wantBars = module("actionbars") and ns.AB ~= nil and ns.AB.CooldownPass ~= nil and ns.AB.UsablePass ~= nil
    if not wantBars then
        skipped[#skipped + 1] = "actionbars:off"
    end
    if not (wantGroup or wantPlates or wantBars) then
        return false, L("Kein Modul ist aktiv, das der Test messen kann (Gruppenrahmen, Namensplaketten, Aktionsleisten).",
            "No module is active that the test can measure (group frames, nameplates, action bars).")
    end

    local r = { seconds = clampSeconds(opts.seconds), rate = rate, scale = RATES[rate], onDone = onDone, skipped = skipped,
        elapsed = 0, framesRun = 0, workTotal = 0, workMax = 0, groupMs = 0, platesMs = 0, barsMs = 0,
        groupEvents = 0, platesEvents = 0, barPasses = 0, errors = 0, fpsClock = 0, fpsSamples = 0, fpsSum = 0,
        passClock = 0, count = size,
        acc = { health = 0, power = 0, range = 0, aura = 0, plateHealth = 0, plateThreat = 0 },
        cursor = { health = 0, power = 0, range = 0, aura = 0, plateHealth = 0, plateThreat = 0 } }

    local P = ns.Preview
    if wantGroup and P then
        local active = P.active
        if active then
            r.previous = { group = active.group }
            r.startedPreview = P.Set("group", size)
        else
            r.startedPreview = P.Start({ group = size })
        end
        if r.startedPreview then
            r.frames, r.units, r.count = collectGroup(size)
            r.group = r.frames ~= nil
        end
        if not r.group then
            restorePreview(r, false)
            r.startedPreview = false
            skipped[#skipped + 1] = "groupframes:preview"
            r.count = size
        end
    elseif wantGroup then
        skipped[#skipped + 1] = "groupframes:preview"
    end
    if wantPlates and plateCount > 0 then
        r.plates = preparePlates(plateCount)
        r.plateCount = plateCount
        if not r.plates then
            skipped[#skipped + 1] = "nameplates:unavailable"
        end
    elseif wantPlates then
        skipped[#skipped + 1] = "nameplates:unavailable"
    end
    r.bars = wantBars or nil

    if not (r.group or r.plates or r.bars) then
        restorePreview(r, false)
        return false, L("Die Simulation konnte nicht aufgebaut werden.", "The simulation could not be set up.")
    end

    run = r
    warmUp(r)
    r.memStart = memoryNow()
    Stress.running = true
    if not driver then
        driver = CreateFrame("Frame")
        Stress.driver = driver
    end
    driver:SetScript("OnUpdate", onUpdate)
    driver:Show()
    return true
end

-- Cancels a running test (also for the page and the slash command); the partial run is stored as aborted.
function Stress.Cancel(reason)
    finish(true, reason or "cancel")
end

-- Combat or the layout editor end the run on the spot: inside the PLAYER_REGEN_DISABLED handler protected calls still
-- work, so the preview is taken down right here.
E.On("PLAYER_REGEN_DISABLED", function()
    if run then
        finish(true, "combat")
    end
end, "perf.stress")
E.On("ZUI_EDITOR", function(_, open)
    if run and open then
        finish(true, "editor")
    end
end, "perf.stress")

-- /zui stress [seconds] ----------------------------------------------------------------------------------------------------------------

ns.Slash.Register("stress", function(rest)
    local seconds = clampSeconds(rest and rest:match("%d+"))
    local ok, text = Stress.Run({ seconds = seconds }, function(result)
        local lines = Stress.Lines(result)
        for i = 1, #lines do
            ns.Print(lines[i])
        end
    end)
    if ok then
        ns.Print(string.format(L("Belastungstest läuft (%d s). Bleib außerhalb des Kampfes.",
            "Stress test running (%d s). Stay out of combat."), seconds))
    else
        ns.Print(text)
    end
end, "Belastungstest: stress [Sekunden]", "Stress test: stress [seconds]")
