local ADDON, ns = ...

local C, DB, L, Config, Schema = ns.C, ns.DB, ns.L, ns.Config, ns.Schema
local Kit = Config.Kit

-- Diagnostics: the status (version, profile, layout, performance level), client capabilities, switched-off checks, the
-- failure log, the probe and conflicting addons. Nothing here runs by itself; the page reads its data when it is shown,
-- after one of its own actions and while one of the values of the status changes.

Schema.Page({ id = "diagnostics", order = 410, group = "system", icon = "warning",
    title = L("Diagnose", "Diagnostics"),
    desc = L("Fähigkeiten, abgeschaltete Prüfungen und Fehler.",
        "Capabilities, switched-off checks and errors."),
})

local MAX_FAILURES = 20

local CAPABILITIES = {
    { "secrets", "Geheime Werte", "Secret values" },
    { "interpolation", "Weiche Balkenbewegung", "Smooth bar movement" },
    { "curves", "Farb- und Wertkurven", "Colour and value curves" },
    { "healthPercent", "Lebensprozent-Abfrage", "Health percent query" },
    { "durationObjects", "Dauerobjekte", "Duration objects" },
    { "editMode", "Edit-Modus des Spiels", "Game edit mode" },
    { "clickBindings", "Klickbelegungen", "Click bindings" },
    { "profiler", "Addon-Profiler des Clients", "Client addon profiler" },
    { "auraContainer", "Aura-Container", "Aura container" },
    { "timerDuration", "Zeitleisten an Balken", "Timer bars" },
    { "alphaFromBoolean", "Transparenz aus Ja/Nein-Werten", "Alpha from yes/no values" },
    { "encoding", "Textkompression", "Text compression" },
}

local function capabilityRows()
    local rows, seen = {}, {}
    local function add(key, name)
        seen[key] = true
        local value = C.has[key]
        local state
        if value == true then
            state = { L("Ja", "Yes"), "success" }
        elseif value == false then
            state = { L("Nein", "No"), "warning" }
        else
            state = { L("Unbekannt", "Unknown"), "muted" }
        end
        rows[#rows + 1] = { name, { key, "muted" }, state }
    end
    for i = 1, #CAPABILITIES do
        add(CAPABILITIES[i][1], L(CAPABILITIES[i][2], CAPABILITIES[i][3]))
    end
    local extra = {}
    for key in pairs(C.has) do
        if not seen[key] then
            extra[#extra + 1] = key
        end
    end
    table.sort(extra)
    for i = 1, #extra do
        add(extra[i], extra[i])
    end
    return rows
end

local function settingValues(path)
    local _, def = Schema.Find(path)
    return def and def.values or {}
end

local function valueLabel(values, current)
    for i = 1, #values do
        if values[i][1] == current then
            return values[i][2]
        end
    end
    return tostring(current)
end

local function brokenKeys()
    local keys = {}
    for key in pairs(C.broken) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    return keys
end

local function storedContexts()
    local probe = type(ZenialUIDB) == "table" and ZenialUIDB.probe
    local count = 0
    if type(probe) == "table" and type(probe.contexts) == "table" then
        for _ in pairs(probe.contexts) do
            count = count + 1
        end
    end
    return count
end

local function conflictRows()
    local rows = {}
    local modules = ns.Modules.List()
    for i = 1, #modules do
        local m = modules[i]
        for k = 1, #m.conflicts do
            local _, loaded = C_AddOns.IsAddOnLoaded(m.conflicts[k])
            if loaded then
                rows[#rows + 1] = { m.title, { m.conflicts[k], "warning" } }
            end
        end
    end
    return rows
end

local function build(content)
    local S = {}
    local page = Kit.Page("diagnostics", content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local guards = Kit.Pool(function() return Kit.ListRow(child) end)
    local cards = Kit.Pool(function() return Kit.Card(child) end)
    local capTable = Kit.Table(child, { {}, { width = 190, align = "LEFT" }, { width = 90 } })
    local failTable = Kit.Table(child, { {}, { width = 320, align = "LEFT" } })
    local conflictTable = Kit.Table(child, { {}, { width = 220, align = "LEFT" } })
    local failBar = Kit.Bar(child)
    local probeBar = Kit.Bar(child)
    local autoRow = Kit.Setting(child)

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

    local function runProbe()
        local n, failed = ns.Probe.RunStatic()
        local n2, failed2 = ns.Probe.RunContext()
        S.probeMessage = string.format(L("Probe: %d Prüfungen ausgeführt, %d fehlgeschlagen. Die Ergebnisse werden beim Abmelden oder mit /reload gespeichert.",
            "Probe: %d checks run, %d failed. The results are saved on logout or /reload."), n + n2, failed + failed2)
        page:Refresh()
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        guards:Reset()
        cards:Reset()

        header(L("Stand", "Status"))
        local char = DB.Char()
        local manualLayout = DB.Get("activeLayout")
        local activeLayout = ns.Layout and ns.Layout.active or manualLayout
        local auto = DB.Get("auto.enabled") == true
        local info = {}
        local card = cards:Next()
        card:HideSelect()
        card:Set(L("Version", "Version"), ns.version,
            char.setupDone and L("Oberfläche aktiv", "Interface active") or L("Blizzard-Oberfläche aktiv", "Blizzard interface active"),
            "text")
        info[#info + 1] = card.frame
        card = cards:Next()
        card:HideSelect()
        card:Set(L("Aktives Profil", "Active profile"), DB.profileName, L("für diesen Charakter", "for this character"))
        info[#info + 1] = card.frame
        card = cards:Next()
        card:HideSelect()
        local sub = auto and L("Automatischer Wechsel: an", "Automatic switching: on")
            or L("Automatischer Wechsel: aus", "Automatic switching: off")
        if auto and activeLayout ~= manualLayout then
            sub = L("Durch den automatischen Wechsel gewählt", "Chosen by automatic switching")
        end
        card:Set(L("Aktives Layout", "Active layout"), tostring(activeLayout), sub)
        info[#info + 1] = card.frame
        card = cards:Next()
        local perfSelect = card:Select(150)
        local perfValues = settingValues("general.perfProfile")
        local perf = DB.Base("general.perfProfile")
        card:Set(L("Leistungsstufe", "Performance level"), valueLabel(perfValues, perf), L("Effekte und Details", "Effects and details"))
        perfSelect:Configure({ values = perfValues, current = perf, onPick = function(value)
            DB.Set("general.perfProfile", value)
        end })
        info[#info + 1] = card.frame
        local cw = flow:Cols(info, 110, 150)
        perfSelect:SetWidth(math.max(80, cw - 28))
        flow:Gap(12)

        header(L("Fähigkeiten des Spiels", "Game capabilities"))
        local height = capTable:Set({ L("Fähigkeit", "Capability"), L("Technischer Name", "Technical name"),
            L("Vorhanden", "Available") }, capabilityRows())
        flow:Row(capTable.frame, height)
        flow:Gap(6)
        flow:Gap(12)

        header(L("Abgeschaltete Prüfungen", "Switched-off checks"))
        local keys = brokenKeys()
        if #keys == 0 then
            note(L("Keine Prüfung ist abgeschaltet.", "No check is switched off."), "muted")
        else
            note(L("Nach mehreren Fehlern wird eine Prüfung abgeschaltet. Zurücksetzen erlaubt einen neuen Versuch.",
                "A check is switched off after several failures. Resetting allows a new attempt."), "muted")
            for i = 1, #keys do
                local key = keys[i]
                local row = guards:Next()
                row:Set({ title = key, sub = string.format(L("Nach %d Fehlern abgeschaltet.", "Switched off after %d errors."),
                    C.counts[key] or 0), buttons = { { label = L("Zurücksetzen", "Reset"), run = function()
                        C.ResetGuard(key)
                        p:Refresh()
                    end } } })
                flow:Row(row.frame, Kit.ROW_H)
                flow:Gap(6)
            end
        end
        flow:Gap(12)

        header(L("Fehlerprotokoll", "Failure log"))
        local cells = {}
        for i = #C.failures, 1, -1 do
            if #cells >= MAX_FAILURES then
                break
            end
            cells[#cells + 1] = { C.failures[i].key, { Kit.Short(C.failures[i].err, 52), "muted" } }
        end
        if #cells == 0 then
            failTable.frame:Hide()
            note(L("Es wurden keine Fehler aufgezeichnet.", "No errors were recorded."), "muted")
        else
            height = failTable:Set({ L("Schlüssel", "Key"), L("Meldung", "Message") }, cells)
            failTable.frame:Show()
            flow:Row(failTable.frame, height)
            flow:Gap(6)
            note(string.format(L("Neueste zuerst, höchstens %d Einträge.", "Newest first, at most %d entries."), MAX_FAILURES),
                "muted")
        end
        failBar:Set({ { label = L("Leeren", "Clear"), enabled = #C.failures > 0, run = function()
            for i = #C.failures, 1, -1 do
                C.failures[i] = nil
            end
            p:Refresh()
        end } })
        flow:Row(failBar.frame, Kit.BUTTON_H)
        flow:Gap(12)

        header(L("Probe", "Probe"))
        note(L("Die Probe speichert nur Fähigkeiten des Spiels, keine Namen und keine Chatinhalte.",
            "The probe stores only game capabilities, no names and no chat content."),
            "muted")
        probeBar:Set({
            { label = L("Probe ausführen", "Run probe"), primary = true, run = runProbe },
            { label = L("Ergebnisse löschen", "Clear results"), run = function()
                ns.Probe.Clear()
                S.probeMessage = L("Die gespeicherten Probe-Ergebnisse wurden gelöscht.", "The stored probe results were cleared.")
                p:Refresh()
            end },
        })
        flow:Row(probeBar.frame, Kit.BUTTON_H)
        flow:Gap(8)
        autoRow:Set({ title = L("Automatisch prüfen", "Probe automatically"),
            sub = L("Prüft einmal je Situation und Sitzung.",
                "Checks once per situation and session."),
            switch = { on = type(ZenialUIDB.global) == "table" and ZenialUIDB.global.probeAuto == true,
                onChange = function(value)
                    ns.Probe.SetAuto(value)
                    p:Refresh()
                end } })
        flow:Row(autoRow.frame, Kit.ROW_H)
        flow:Gap(8)
        note(string.format(L("Gespeicherte Kontexte: %d", "Stored contexts: %d"), storedContexts()), "text")
        if S.probeMessage then
            note(S.probeMessage, "muted")
        end
        flow:Gap(12)

        header(L("Konflikte mit anderen Addons", "Conflicts with other addons"))
        local conflicts = conflictRows()
        if #conflicts == 0 then
            conflictTable.frame:Hide()
            note(L("Es ist kein Addon geladen, das mit einem ZENIAL-UI-Modul in Konflikt steht.",
                "No addon is loaded that conflicts with a ZENIAL UI module."), "muted")
        else
            height = conflictTable:Set({ L("Modul", "Module"), L("Geladenes Addon", "Loaded addon") }, conflicts)
            conflictTable.frame:Show()
            flow:Row(conflictTable.frame, height)
            flow:Gap(6)
            note(L("Ein Modul mit Konflikt bleibt aus, bis das andere Addon nicht mehr geladen ist.",
                "A module with a conflict stays off until the other addon is no longer loaded."), "muted")
        end
    end

    page.onShow = function(p)
        S.probeMessage = nil
        local function refresh()
            p:Refresh()
        end
        p:Listen({ "ZUI_LAYOUT_CHANGED", "ZUI_PROFILE_CHANGED" }, refresh)
        p:Listen({ "ZUI_SETTING_CHANGED" }, function(path)
            if type(path) ~= "string" or path == "general.perfProfile" or path == "activeLayout" or path == "layouts"
                or string.sub(path, 1, 5) == "auto." then
                p:Refresh()
            end
        end)
    end
    page.ui = { headers = headers, cards = cards, guards = guards, notes = notes, capTable = capTable, failTable = failTable,
        conflictTable = conflictTable, failBar = failBar, probeBar = probeBar, autoRow = autoRow, state = S }
    return page
end

Config.RegisterCustomPage("diagnostics", build, { static = true })
