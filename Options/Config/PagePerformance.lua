local ADDON, ns = ...

local C, E, DB, L, Config, Schema, Perf = ns.C, ns.E, ns.DB, ns.L, ns.Config, ns.Schema, ns.Perf
local Kit = Config.Kit

-- Performance: profile and animation level, live readout (once per second while the page is visible), the
-- profiler per owner, the targets of KONZEPT section 11 and the 60-second comparison measurement.

Schema.Page({ id = "performance", order = 400, group = "system", icon = "performance",
    title = L("Leistung", "Performance"),
    desc = L("Leistungsstufe, Messungen und Belastungstest.",
        "Performance level, measurements and stress test."),
})

local RECORD_SECONDS = Perf.RECORD_SECONDS
local MAX_OWNERS = 12
local GROWTH_AFTER = 10 -- seconds before the memory change per minute is shown
local TICK_KEY = "config.page.performance"
local LABEL_WITH, LABEL_WITHOUT = "with", Perf.LABEL_WITHOUT
local STRESS_SECONDS = 10
local LIMITS = { cpuSolo = 0.30, cpuRaid = 0.80, peak = 3, memory = 8 * 1024, growth = 100, fpsLoss = 2 }

local function labelName(label)
    if label == LABEL_WITH then
        return L("Mit ZenialUI-Modulen", "With ZenialUI modules")
    elseif label == LABEL_WITHOUT then
        return L("Ohne ZenialUI-Module", "Without ZenialUI modules")
    end
    return tostring(label or "")
end

-- The performance levels with their descriptions (the choice on this page, the name on "General" and "Diagnostics").
Config.PerfLevels = {
    { "performance", L("Schnell", "Fast"),
        L("Keine Animationen, Schatten oder gerundete Ecken.", "No animations, shadows or rounded corners.") },
    { "balanced", L("Ausgewogen", "Balanced"),
        L("Bewegte Balken an Spieler und Ziel, Schatten an.", "Moving bars on player and target, shadows on.") },
    { "visual", L("Mit Effekten", "Effects"),
        L("Zusätzlich Leuchteffekte und Schadensspur an allen Frames.",
            "Adds glow effects and damage trails on all frames.") },
}

function Config.PerfLevelName(key)
    for i = 1, #Config.PerfLevels do
        if Config.PerfLevels[i][1] == key then
            return Config.PerfLevels[i][2]
        end
    end
    return tostring(key)
end

local function settingValues(path)
    local _, def = Schema.Find(path)
    return def and def.values or {}
end

-- Why two runs of one comparison do not give a reliable number (nil when they do).
local function mismatch(with, without)
    if with.complete ~= true or without.complete ~= true then
        return L("Kein Vergleichswert: Eine der beiden Messungen wurde unterbrochen, weil der Profiler aus war.",
            "No comparison value: one of the two measurements was interrupted because the profiler was off.")
    elseif with.situation ~= without.situation or with.situation == "mixed" then
        return L("Kein Vergleichswert: Die beiden Messungen fanden in verschiedenen Situationen statt.",
            "No comparison value: the two measurements were taken in different situations.")
    elseif with.profile ~= without.profile then
        return L("Kein Vergleichswert: Die beiden Messungen gehören zu verschiedenen Profilen.",
            "No comparison value: the two measurements belong to different profiles.")
    elseif with.version ~= without.version then
        return L("Kein Vergleichswert: Die beiden Messungen stammen aus verschiedenen Versionen von ZENIAL UI.",
            "No comparison value: the two measurements come from different versions of ZENIAL UI.")
    end
end

-- The comparison of this character's newest runs that belong together (same comparison id, Core/Perf.lua): the newest
-- run with and without modules of that id. nil without both; `problem` instead of a percentage when they do not match.
-- Runs stored before the id existed are history only.
local function comparison()
    local runs = DB.global and DB.global.perfRuns or {}
    local pair
    for i = #runs, 1, -1 do
        if Perf.OwnRun(runs[i]) then
            pair = runs[i].pair
            break
        end
    end
    local with, without
    for i = #runs, 1, -1 do
        local r = runs[i]
        if pair and r.pair == pair then
            if r.mode == LABEL_WITH then
                with = with or r
            elseif r.mode == LABEL_WITHOUT then
                without = without or r
            end
        end
    end
    if not (with and without) then
        return nil
    end
    local problem = mismatch(with, without)
    if problem then
        return { with = with, without = without, problem = problem }
    end
    if not (with.fpsAvg and without.fpsAvg and without.fpsAvg > 0) then
        return nil
    end
    return { with = with, without = without,
        loss = (without.fpsAvg - with.fpsAvg) / without.fpsAvg * 100,
        fps = with.fpsAvg - without.fpsAvg,
        cpu = (with.cpuMsPerSec or 0) - (without.cpuMsPerSec or 0) }
end

-- nil when there is no reading to judge; otherwise whether it is inside the limit.
local function inside(reading, limit)
    if reading == nil then
        return nil
    end
    return reading <= limit
end

local function mark(ok)
    if ok == nil then
        return { "–", "muted" }
    end
    if ok then
        return { L("im Ziel", "within target"), "success" }
    end
    return { L("darüber", "above target"), "danger" }
end

local function clientMs()
    if not C.has.profiler then
        return nil
    end
    local metric = Enum.AddOnProfilerMetric.RecentAverageTime
    return C.guard("perf.clientMetric", C_AddOnProfiler.GetAddOnMetric, ns.addonName, metric)
end

local function timeText(stamp)
    if type(stamp) ~= "number" or stamp <= 0 then
        return "–"
    end
    return date("%d.%m. %H:%M", stamp)
end

local function build(content)
    local S = { rows = {} }
    local page = Kit.Page("performance", content)
    page.tickerKey = TICK_KEY
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local cards = Kit.Pool(function() return Kit.Card(child) end)
    local settings = Kit.Pool(function() return Kit.Setting(child) end)
    local profilerBar = Kit.Bar(child)
    local ownerTable = Kit.Table(child, { {}, { width = 90 }, { width = 90 }, { width = 90 } })
    local targetTable = Kit.Table(child, { {}, { width = 190, align = "LEFT" }, { width = 110 }, { width = 80 } })
    local recordBar = Kit.Bar(child)
    local withoutBar = Kit.Bar(child)
    local runTable = Kit.Table(child, { {}, { width = 78 }, { width = 52 }, { width = 52 }, { width = 62 },
        { width = 62 }, { width = 66 } })
    local stressRow = Kit.Setting(child)
    local stressBar = Kit.Bar(child)
    local stressTable = Kit.Table(child, { {}, { width = 64 }, { width = 70 }, { width = 70 }, { width = 78 },
        { width = 92 } })
    S.rate = "combat"

    local function header(text)
        local h = headers:Next()
        h:Set(text)
        page.flow:Row(h.frame, 38)
    end

    local function note(text, key)
        local n = notes:Next()
        local height = n:Set(text, key, page.flow.inner)
        page.flow:Row(n.frame, height + 4)
    end

    -- One reading per second: frame rate, memory, memory change and the client profiler.
    local function read()
        S.fps = Perf.Fps()
        S.mem = Perf.Memory()
        local now = GetTime()
        S.growth = nil
        if S.mem and S.baseMem and now - S.baseTime >= GROWTH_AFTER then
            S.growth = (S.mem - S.baseMem) / ((now - S.baseTime) / 60)
        end
        S.client = clientMs()
    end

    local function stats()
        S.rows = Perf.IsProfiling() and Perf.Stats() or {}
        S.totalMs, S.peak = 0, 0
        for i = 1, #S.rows do
            S.totalMs = S.totalMs + S.rows[i].msps
            if S.rows[i].peak > S.peak then
                S.peak = S.rows[i].peak
            end
        end
        S.cpu = nil
        if Perf.IsProfiling() and type(S.fps) == "number" and S.fps > 0 then
            S.cpu = S.totalMs / S.fps
        end
    end

    local function startRecording()
        -- the run is named after the module state at its start (Core/Perf.lua), not after a choice on this page
        if Perf.Record(RECORD_SECONDS) then
            S.recording, S.recordStart, S.recordDone = true, GetTime(), false
        end
        page:Refresh()
    end

    local function liveCards(flow)
        local items = {}
        local card = cards:Next()
        card:HideSelect()
        card:Set(L("Bilder pro Sekunde", "Frames per second"), type(S.fps) == "number" and Kit.Num(S.fps, 0) or "–",
            L("aktuelle Anzeige des Spiels", "current reading of the game"))
        items[#items + 1] = card.frame
        card = cards:Next()
        card:HideSelect()
        card:Set(L("Speicher", "Memory"), S.mem and (Kit.Num(S.mem / 1024, 2) .. " MB") or "–",
            S.mem and L("Lua-Speicher von ZENIAL UI", "Lua memory of ZENIAL UI") or L("nicht verfügbar", "not available"))
        items[#items + 1] = card.frame
        card = cards:Next()
        card:HideSelect()
        card:Set(L("Speicheränderung", "Memory change"),
            S.growth and (Kit.Num(S.growth, 0, true) .. " KB/min") or "–",
            S.growth and L("seit dem Öffnen dieser Seite", "since this page was opened")
                or L("wird nach wenigen Sekunden berechnet", "calculated after a few seconds"))
        items[#items + 1] = card.frame
        flow:Cols(items, 78, 170)
    end

    local function profilerSection(flow)
        local profiling = Perf.IsProfiling()
        local row = settings:Next()
        row:Set({ title = L("Profiler", "Profiler"),
            sub = L("Der Profiler kostet selbst Leistung. Schalte ihn nach der Messung aus.",
                "The profiler itself costs performance. Switch it off after measuring."),
            switch = { on = profiling, onChange = function(value)
                Perf.SetProfiling(value)
                stats()
                page:Refresh()
            end } })
        flow:Row(row.frame, Kit.ROW_H)
        flow:Gap(8)
        profilerBar:Set({ { label = L("Zurücksetzen", "Reset"), enabled = profiling, run = function()
            Perf.ResetStats()
            stats()
            page:Refresh()
        end } })
        flow:Row(profilerBar.frame, Kit.BUTTON_H)
        flow:Gap(8)
        if profiling then
            local cells = {}
            for i = 1, math.min(#S.rows, MAX_OWNERS) do
                local r = S.rows[i]
                cells[i] = { r.owner, Kit.Num(r.cps, 1), Kit.Num(r.msps, 3), Kit.Num(r.peak, 3) }
            end
            local height = ownerTable:Set({ L("Bereich", "Area"), L("Aufrufe/s", "Calls/s"), "ms/s",
                L("Spitze ms", "Peak ms") }, cells)
            ownerTable.frame:Show()
            flow:Row(ownerTable.frame, height)
            flow:Gap(8)
            if #S.rows == 0 then
                note(L("Noch keine Messwerte.",
                    "No readings yet."), "muted")
            end
        else
            ownerTable.frame:Hide()
            note(L("Der Profiler ist aus. Schalte ihn ein, um die Rechenzeit je Bereich zu sehen.",
                "The profiler is off. Switch it on to see the CPU time per area."), "muted")
        end
        if S.client then
            note(string.format(L("Profiler des Spiels: %s ms pro Bild für ZENIAL UI, gemittelt über die letzten Bilder.",
                "Game profiler: %s ms per frame for ZENIAL UI, averaged over recent frames."), Kit.Num(S.client, 3)), "text")
        else
            note(L("Der Profiler des Spiels ist nicht verfügbar.", "The game's profiler is not available."), "muted")
        end
    end

    local function targetSection(flow, compare)
        local situation = ns.Situation.current
        local cpuText = S.cpu and (Kit.Num(S.cpu, 2) .. " ms/" .. L("Bild", "frame")) or "–"
        local frame = L("Bild", "frame")
        local rows = {}
        local soloOk
        if situation == "solo" then
            soloOk = inside(S.cpu, LIMITS.cpuSolo)
        end
        rows[1] = { L("CPU, solo", "CPU, solo"),
            L("höchstens 0,30 ms/Bild im Mittel", "at most 0.30 ms/frame on average"), cpuText,
            mark(soloOk) }
        local raidOk
        -- the page refreshes inside the combat-start handler, where InCombatLockdown() is not true yet: the flag is
        if S.cpu and situation == "raid" and C.fighting() then
            raidOk = S.cpu <= LIMITS.cpuRaid and S.peak <= LIMITS.peak
        end
        rows[2] = { L("CPU, Raid im Kampf", "CPU, raid in combat"),
            L("höchstens 0,80 ms/Bild, Spitze 3 ms", "at most 0.80 ms/frame, peak 3 ms"),
            S.cpu and (Kit.Num(S.cpu, 2) .. " ms/" .. frame .. ", " .. Kit.Num(S.peak, 1) .. " ms") or "–", mark(raidOk) }
        rows[3] = { L("Speicher, Fenster offen", "Memory, window open"), L("höchstens 8 MB", "at most 8 MB"),
            S.mem and (Kit.Num(S.mem / 1024, 2) .. " MB") or "–", mark(inside(S.mem, LIMITS.memory)) }
        rows[4] = { L("Speicherwachstum", "Memory growth"), L("höchstens 100 KB/min", "at most 100 KB/min"),
            S.growth and (Kit.Num(S.growth, 0, true) .. " KB/min") or "–",
            mark(inside(S.growth, LIMITS.growth)) }
        rows[5] = { L("FPS-Verlust durch Module", "FPS loss caused by modules"),
            L("höchstens 2 % gegenüber ohne Module", "at most 2 % compared with no modules"),
            compare and compare.loss and (Kit.Num(compare.loss, 1) .. " %") or "–",
            mark(compare and compare.loss and inside(compare.loss, LIMITS.fpsLoss)) }
        local height = targetTable:Set({ L("Größe", "Measure"), L("Ziel", "Target"), L("Messwert", "Reading"),
            L("Stand", "Status") }, rows)
        flow:Row(targetTable.frame, height)
        flow:Gap(6)
        note(L("Ein Messwert erscheint erst nach der passenden Messung.",
            "A reading appears only after the matching measurement."),
            "muted")
    end

    local function recordSection(flow, compare)
        note(L("„Ohne Module messen“ wechselt zu einem versteckten Profil ohne Module und lädt die Oberfläche neu. Deine Einstellungen bleiben unberührt. Die Messung startet danach von selbst.",
            "\"Measure without modules\" switches to a hidden profile without modules and reloads the interface. Your settings stay untouched. The measurement starts by itself afterwards."),
            "muted")
        if S.recording and not Perf.recording then
            S.recording, S.recordDone = false, true
        end
        recordBar:Set({ { label = string.format(L("Messung starten (%d s)", "Start measurement (%d s)"), RECORD_SECONDS),
            primary = true, enabled = not Perf.recording and not Perf.Stress.running, run = startRecording } })
        flow:Row(recordBar.frame, Kit.BUTTON_H)
        flow:Gap(6)
        local rec = Perf.WithoutRecord()
        local inCombat = C.inCombat()
        local busy = Perf.recording or Perf.Stress.running
        withoutBar:Set({
            { label = L("Ohne Module messen", "Measure without modules"), enabled = not rec and not inCombat and not busy,
                run = function()
                    Perf.StartWithout()
                    page:Refresh()
                end },
            { label = L("Zurück zu meinem Profil", "Back to my profile"), enabled = rec ~= nil and not inCombat,
                run = function()
                    Perf.RestoreWithout()
                    page:Refresh()
                end },
        })
        flow:Row(withoutBar.frame, Kit.BUTTON_H)
        flow:Gap(6)
        if inCombat then
            note(L("Im Kampf nicht möglich.", "Not possible in combat."), "warning")
        end
        if rec then
            if rec.done then
                note(L("Die Messung ohne Module ist abgeschlossen. „Zurück zu meinem Profil“ schaltet deine Module wieder ein.",
                    "The measurement without modules is finished. \"Back to my profile\" switches your modules back on."), "success")
            elseif rec.pending and Perf.recording then
                note(L("Die Messung ohne Module läuft. Bleib an derselben Stelle.",
                    "The measurement without modules is running. Stay in the same place."), "warning")
            elseif rec.pending then
                note(L("Die Messung ohne Module startet nach dem Neuladen in wenigen Sekunden.",
                    "The measurement without modules starts a few seconds after the reload."), "warning")
            else
                note(L("Du verwendest gerade das Messprofil ohne Module. „Zurück zu meinem Profil“ stellt dein Profil wieder her.",
                    "You are using the measuring profile without modules. \"Back to my profile\" restores your profile."), "warning")
            end
        end
        if Perf.RecordingComplete() == false then
            note(L("Der Profiler war während der Messung aus. Sie wird als unvollständig gespeichert und nicht verglichen.",
                "The profiler was off during the measurement. It is stored as incomplete and not compared."), "warning")
        end
        if Perf.recording then
            local elapsed = S.recordStart and math.min(RECORD_SECONDS, math.floor(GetTime() - S.recordStart)) or nil
            note(elapsed and string.format(L("Messung läuft: %d von %d Sekunden. Bleib an derselben Stelle.",
                "Measuring: %d of %d seconds. Stay in the same place."), elapsed, RECORD_SECONDS)
                or L("Eine Messung läuft.", "A measurement is running."), "warning")
        elseif S.recordDone then
            note(L("Die Messung ist abgeschlossen und steht in der Tabelle.", "The measurement is finished and listed in the table."),
                "success")
        end
        local runs = DB.global and DB.global.perfRuns or {}
        local cells = {}
        for i = #runs, 1, -1 do
            local r = runs[i]
            local mem = r.memStart and r.memEnd and Kit.Num(r.memEnd - r.memStart, 0, true) .. " KB" or "–"
            local name = labelName(r.mode or r.label)
            if r.complete == false then
                name = name .. L(" (unvollständig)", " (incomplete)")
            end
            cells[#cells + 1] = { name, timeText(r.time), Kit.Num(r.fpsAvg or 0, 1), Kit.Num(r.fpsMin or 0, 1),
                Kit.Num(r.cpuMsPerSec or 0, 2), r.clientMs and Kit.Num(r.clientMs, 2) or "–", mem }
        end
        if #cells > 0 then
            local height = runTable:Set({ L("Messung", "Run"), L("Zeit", "Time"), "FPS Ø", "FPS min", "CPU ms/s", "Client ms",
                L("Speicher", "Memory") }, cells)
            runTable.frame:Show()
            flow:Row(runTable.frame, height)
            flow:Gap(8)
        else
            runTable.frame:Hide()
            note(L("Noch keine Messung gespeichert.", "No measurement stored yet."), "muted")
        end
        if compare and compare.problem then
            note(compare.problem, "warning")
        elseif compare then
            note(string.format(L("FPS im Mittel: mit Modulen %s, ohne Module %s, Unterschied %s (%s %%).",
                "Average FPS: with modules %s, without modules %s, difference %s (%s %%)."),
                Kit.Num(compare.with.fpsAvg, 1), Kit.Num(compare.without.fpsAvg, 1), Kit.Num(compare.fps, 1, true),
                Kit.Num(compare.loss, 1)), "text")
            note(string.format(L("CPU-Zeit: mit Modulen %s ms/s, ohne Module %s ms/s, Unterschied %s ms/s.",
                "CPU time: with modules %s ms/s, without modules %s ms/s, difference %s ms/s."),
                Kit.Num(compare.with.cpuMsPerSec or 0, 2), Kit.Num(compare.without.cpuMsPerSec or 0, 2),
                Kit.Num(compare.cpu, 2, true)), "text")
        elseif #cells > 0 then
            note(L("Für den Vergleich fehlt noch ein Lauf: je einer mit und ohne ZenialUI-Module.",
                "The comparison still needs a run: one with and one without ZenialUI modules."), "muted")
        end
    end

    -- Verdict of a stored stress run as one table cell.
    local function stressMark(r)
        if r.aborted then
            return { L("abgebrochen", "aborted"), "warning" }
        end
        local v = r.verdict or {}
        if v.cpuAvg == false or v.cpuPeak == false or v.growth == false then
            return { L("darüber", "above target"), "danger" }
        end
        if v.cpuAvg == nil and v.cpuPeak == nil and v.growth == nil then
            return { "–", "muted" }
        end
        return { L("im Ziel", "within target"), "success" }
    end

    local function startStress()
        local ok, text = Perf.Stress.Run({ seconds = STRESS_SECONDS, rate = S.rate })
        S.stressError = (not ok) and text or nil
        page:Refresh()
    end

    local function stressSection(flow)
        local Stress = Perf.Stress
        local can, code, why = Stress.CanRun()
        note(L("Der Belastungstest simuliert einen Raid mit 40 Spielern und misst die Rechenzeit je Bild.",
            "The stress test simulates a 40-player raid and measures the time per frame."), "muted")
        stressRow:Set({ title = L("Belastungsrate", "Stress rate"),
            sub = L("„Schwer“ erzeugt die doppelte Last von „Kampf“.",
                "\"Heavy\" produces twice the load of \"Combat\"."),
            select = { values = { { "combat", Stress.RateLabel("combat") }, { "heavy", Stress.RateLabel("heavy") } },
                current = S.rate, onPick = function(value)
                    S.rate = value
                    page:Refresh()
                end } })
        flow:Row(stressRow.frame, Kit.ROW_H)
        flow:Gap(8)
        local busy = Perf.recording
        stressBar:Set({ { label = string.format(L("Belastungstest starten (%d s)", "Start stress test (%d s)"), STRESS_SECONDS),
            primary = true, enabled = can and not busy, run = startStress } })
        flow:Row(stressBar.frame, Kit.BUTTON_H)
        flow:Gap(6)
        local elapsed, total = Stress.Progress()
        if elapsed then
            note(string.format(L("Belastungstest läuft: %d von %d Sekunden. Bleib außerhalb des Kampfes.",
                "Stress test running: %d of %d seconds. Stay out of combat."), math.min(total, math.floor(elapsed)), total),
                "warning")
        elseif code == "combat" or code == "editor" then
            note(why, "warning")
        elseif busy then
            note(L("Eine Vergleichsmessung läuft. Der Belastungstest wartet darauf.",
                "A comparison measurement is running. The stress test waits for it."), "warning")
        elseif S.stressError then
            note(S.stressError, "warning")
        end
        local results = Stress.Results()
        local last = results[#results]
        if last and not elapsed then
            local lines = Stress.Lines(last)
            for i = 1, #lines do
                note(lines[i], i == 1 and "text" or "muted")
            end
        end
        local cells = {}
        for i = #results, 1, -1 do
            local r = results[i]
            cells[#cells + 1] = { timeText(r.time), Stress.RateLabel(r.rate), Kit.Num(r.cpuAvg or 0, 3),
                Kit.Num(r.cpuPeak or 0, 2), r.growth and (Kit.Num(r.growth, 0, true) .. " KB/min") or "–", stressMark(r) }
        end
        if #cells > 0 then
            local height = stressTable:Set({ L("Zeit", "Time"), L("Rate", "Rate"), L("ms Ø", "ms avg"), L("Spitze ms", "Peak ms"),
                L("Speicher", "Memory"), L("Stand", "Status") }, cells)
            stressTable.frame:Show()
            flow:Row(stressTable.frame, height)
            flow:Gap(8)
        else
            stressTable.frame:Hide()
            note(L("Noch kein Belastungstest gespeichert.", "No stress test stored yet."), "muted")
        end
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        cards:Reset()
        settings:Reset()
        stats()
        local compare = comparison()

        header(L("Leistungsstufe", "Performance level"))
        local row = settings:Next()
        local perf = DB.Base("general.perfProfile")
        row:Set({ title = L("Leistungsstufe", "Performance level"),
            select = { values = Config.PerfLevels, current = perf, onPick = function(value)
                DB.Set("general.perfProfile", value)
            end } })
        flow:Row(row.frame, Kit.ROW_H)
        row = settings:Next()
        row:Set({ title = L("Animationsstufe", "Animation level"),
            select = { values = settingValues("general.animLevel"), current = DB.Base("general.animLevel"),
                onPick = function(value)
                    DB.Set("general.animLevel", value)
                end } })
        flow:Row(row.frame, Kit.ROW_H)
        flow:Gap(12)

        header(L("Live-Werte", "Live readout"))
        liveCards(flow)
        flow:Gap(12)

        header(L("Profiler", "Profiler"))
        profilerSection(flow)
        flow:Gap(12)

        header(L("Ziele", "Targets"))
        targetSection(flow, compare)
        flow:Gap(12)

        header(L("Vergleichsmessung", "Comparison measurement"))
        recordSection(flow, compare)
        flow:Gap(12)

        header(L("Belastungstest", "Stress test"))
        stressSection(flow)
    end

    local function tick()
        read()
        page:Refresh()
    end

    local function onSetting(path)
        if path == "general.perfProfile" or path == "general.animLevel" then
            page:Refresh()
        end
    end

    page.onShow = function(p)
        S.baseMem, S.baseTime = Perf.Memory(), GetTime()
        read()
        E.Every(TICK_KEY, 1, tick)
        p:Listen({ "ZUI_SETTING_CHANGED" }, onSetting)
        p:Listen({ "ZUI_SITUATION_CHANGED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ZUI_STRESS_DONE" }, function()
            p:Refresh()
        end)
    end
    page.onHide = function()
        S.baseMem = nil
    end
    page.ui = { settings = settings, headers = headers, cards = cards, notes = notes, profilerBar = profilerBar, ownerTable = ownerTable,
        targetTable = targetTable, recordBar = recordBar, withoutBar = withoutBar, runTable = runTable,
        stressRow = stressRow, stressBar = stressBar, stressTable = stressTable, state = S }
    return page
end

Config.RegisterCustomPage("performance", build, { static = true })
