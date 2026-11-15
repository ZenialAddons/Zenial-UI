local ADDON, ns = ...

local C, D, DB, L, Config, Schema = ns.C, ns.D, ns.DB, ns.L, ns.Config, ns.Schema
local Kit = Config.Kit

-- Dashboard: what is active, which profile, layout, situation and role apply, the modules at a glance and the
-- most important actions. The page is built on its first display and listens only while it is visible.

Schema.Page({ id = "dashboard", order = 1, icon = "dashboard",
    title = L("Dashboard", "Dashboard"),
    desc = L("Auf einen Blick: was aktiv ist, was gerade gilt und die wichtigsten Aktionen.",
        "At a glance: what is active, what applies right now and the most important actions.") })

local MAX_ATTENTION = 6

-- Same effect as /zui start.
local function startInterface()
    local handler = SlashCmdList and SlashCmdList["ZENIALUI"]
    if handler then
        handler("start")
    end
end

-- Text, colour key and kind of a module state.
local function moduleEnabled(m)
    return DB.Get("modules." .. m.id .. ".enabled") == true
end

local function moduleState(m)
    local enabled = moduleEnabled(m)
    if m.failed and enabled then
        return string.format(L("Fehlgeschlagen: %s", "Failed: %s"), Kit.Short(m.reason, 44)), "danger", "failed"
    end
    if m.needsReload then
        return L("Neustart nötig", "Needs a reload"), "warning", "reload"
    end
    if m.active then
        return L("Aktiv", "Active"), "success", "active"
    end
    if enabled and m.reason then
        return Kit.Short(m.reason, 48), "warning", "conflict"
    end
    if enabled then
        return L("Wartet auf Aktivierung", "Waiting to activate"), "muted", "waiting"
    end
    return L("Aus", "Off"), "muted", "off"
end

local function attentionLines()
    local out = {}
    local list = ns.Modules.List()
    for i = 1, #list do
        local m = list[i]
        if m.failed and moduleEnabled(m) then
            out[#out + 1] = string.format(L("Das Modul „%s“ ist fehlgeschlagen: %s", "The module \"%s\" failed: %s"),
                m.title, Kit.Short(m.reason, 70))
        elseif moduleEnabled(m) and not m.active and m.reason then
            out[#out + 1] = string.format(L("Das Modul „%s“ wurde übersprungen: %s", "The module \"%s\" was skipped: %s"),
                m.title, Kit.Short(m.reason, 70))
        end
    end
    local hints = ns.Modules.Hints()
    for i = 1, #hints do
        out[#out + 1] = hints[i].text
    end
    local keys = {}
    for key in pairs(C.broken) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    for i = 1, #keys do
        out[#out + 1] = string.format(L("Die Prüfung „%s“ wurde nach mehreren Fehlern abgeschaltet.",
            "The check \"%s\" was switched off after repeated errors."), keys[i])
    end
    return out
end

local function roleValues()
    return {
        { "AUTO", L("Automatisch", "Automatic") },
        { "TANK", Kit.RoleName("TANK") },
        { "HEALER", Kit.RoleName("HEALER") },
        { "DAMAGER", Kit.RoleName("DAMAGER") },
    }
end

-- Which step of the detection order (Situation.Explain) decided the role, as one short phrase.
local function roleSource()
    local source = ns.Situation.Explain().source
    if source == "pinned" then
        return L("Fest eingestellt", "Pinned")
    elseif source == "group" then
        return L("Aus der Gruppenrolle", "From the group role")
    elseif source == "spec" then
        return L("Aus der Spezialisierung", "From the specialization")
    elseif source == "talents" then
        return L("Aus den Talentpunkten", "From the talent points")
    elseif source == "heuristic" then
        return L("Aus der aktuellen Gestalt", "From the current form")
    end
    return L("Standardannahme", "Default assumption")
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

-- A module tile: title (opens the module page), state text and a switch.
local function newTile(parent, page)
    local t = {}
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    t.frame = f
    t.open = CreateFrame("Button", nil, f)
    t.open:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    t.open:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -72, 0)
    t.title = Kit.Text(t.open, "strong", "label", "text")
    t.title:SetPoint("TOPLEFT", t.open, "TOPLEFT", 14, -12)
    t.title:SetPoint("TOPRIGHT", t.open, "TOPRIGHT", -8, -12)
    t.title:SetWordWrap(false)
    t.state = Kit.Text(t.open, "body", "small", "muted")
    t.state:SetPoint("TOPLEFT", t.open, "TOPLEFT", 14, -34)
    t.state:SetPoint("TOPRIGHT", t.open, "TOPRIGHT", -8, -34)
    t.state:SetWordWrap(false)
    t.switch = Kit.Switch(f)
    t.switch.frame:SetPoint("RIGHT", f, "RIGHT", -14, 0)
    t.open:SetScript("OnEnter", function()
        if t.target then
            Kit.SetColor(t.title, "accent")
        end
    end)
    t.open:SetScript("OnLeave", function()
        Kit.SetColor(t.title, "text")
    end)
    t.open:SetScript("OnClick", function()
        if t.target then
            Config.Select(t.target)
        end
    end)
    function t:Set(m)
        self.title:SetText(m.title)
        Kit.SetColor(self.title, "text")
        local text, key = moduleState(m)
        Kit.SetColor(self.state, key)
        self.state:SetText(text)
        self.target = Kit.ModulePage(m.id)
        self.open:SetEnabled(self.target ~= nil)
        self.switch:Configure({ on = moduleEnabled(m), onChange = function(value)
            ns.Modules.SetEnabled(m.id, value)
            page:Refresh()
        end })
    end
    return t
end

local function newBanner(parent, page)
    local b = {}
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    f.zuiPanel:SetBorderColor(D.color("accent"))
    b.frame = f
    b.title = Kit.Text(f, "strong", "title", "text")
    b.title:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -16)
    b.title:SetPoint("TOPRIGHT", f, "TOPRIGHT", -18, -16)
    b.title:SetWordWrap(false)
    b.text = Kit.Note(f, "body")
    b.text.frame:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -42)
    b.text.frame:SetPoint("TOPRIGHT", f, "TOPRIGHT", -18, -42)
    b.start = Kit.Button(f)
    b.start.frame:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 18, 16)
    b.wizard = Kit.Button(f)
    b.wizard:Configure({ label = L("Einrichtungsassistent starten", "Start the setup assistant"), run = function()
        ns.Setup.Begin()
    end })
    b.wizard.frame:SetPoint("LEFT", b.start.frame, "RIGHT", 10, 0)
    function b:Set(width)
        self.title:SetText(L("Die Blizzard-Oberfläche ist noch aktiv", "The Blizzard interface is still active"))
        self.text:Set(L("ZENIAL UI verändert nichts, solange du es nicht einschaltest. Mit „Interface aktivieren“ übernimmt es die Oberfläche; ein Neustart des Spiels ist dafür nicht nötig.",
            "ZENIAL UI changes nothing until you switch it on. \"Activate interface\" lets it take over the interface; no game restart is needed."),
            "muted", width - 36)
        self.start:Configure({ label = L("Interface aktivieren", "Activate interface"), primary = true,
            run = function()
                startInterface()
                page:Refresh()
            end })
        local hasWizard = ns.Setup and type(ns.Setup.Begin) == "function"
        self.wizard.frame:SetShown(hasWizard)
    end
    return b
end

local function build(content)
    local page = Kit.Page("dashboard", content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local cards = Kit.Pool(function() return Kit.Card(child) end)
    local tiles = Kit.Pool(function() return newTile(child, page) end)
    local actions = Kit.Pool(function() return Kit.Button(child) end)
    local banner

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

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        cards:Reset()
        tiles:Reset()
        actions:Reset()
        local char = DB.Char()
        local layoutApi = ns.Layout
        local manualLayout = DB.Get("activeLayout")
        local activeLayout = layoutApi and layoutApi.active or manualLayout
        local auto = DB.Get("auto.enabled") == true
        local situation, role = ns.Situation.current, ns.Situation.role

        if not char.setupDone then
            banner = banner or newBanner(child, p)
            banner:Set(flow.inner)
            banner.frame:Show()
            flow:Row(banner.frame, 124)
            flow:Gap(8)
        elseif banner then
            banner.frame:Hide()
        end

        local lines = attentionLines()
        if #lines > 0 then
            header(L("Achtung", "Attention"))
            for i = 1, math.min(#lines, MAX_ATTENTION) do
                note(lines[i], "warning")
            end
            if #lines > MAX_ATTENTION then
                note(string.format(L("… und %d weitere. Details unter Diagnose.", "… and %d more. Details under Diagnostics."),
                    #lines - MAX_ATTENTION), "muted")
            end
            flow:Gap(6)
        end

        header(L("Status", "Status"))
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
        card:HideSelect()
        card:Set(L("Situation", "Situation"), Kit.SituationName(situation),
            C.fighting() and L("Im Kampf", "In combat") or L("Außerhalb des Kampfes", "Out of combat"))
        info[#info + 1] = card.frame
        flow:Cols(info, 78, 160)
        flow:Gap(12)

        local controls = {}
        card = cards:Next()
        local roleSelect = card:Select(150)
        card:Set(L("Rolle", "Role"), Kit.RoleName(role), roleSource(), role)
        roleSelect:Configure({ values = roleValues(), current = char.role or "AUTO", onPick = function(value)
            ns.Situation.SetRole(value ~= "AUTO" and value or nil)
            p:Refresh()
        end })
        controls[#controls + 1] = card
        card = cards:Next()
        local perfSelect = card:Select(150)
        local perfValues = settingValues("general.perfProfile")
        local perf = DB.Get("general.perfProfile")
        card:Set(L("Leistungsprofil", "Performance profile"), valueLabel(perfValues, perf),
            L("Effekte und Details", "Effects and details"))
        perfSelect:Configure({ values = perfValues, current = perf, onPick = function(value)
            DB.Set("general.perfProfile", value)
        end })
        controls[#controls + 1] = card
        local frames = {}
        for i = 1, #controls do
            frames[i] = controls[i].frame
        end
        local cw = flow:Cols(frames, 110, 210)
        for i = 1, #controls do
            controls[i].select:SetWidth(math.max(80, cw - 28))
        end
        flow:Gap(12)

        header(L("Module", "Modules"))
        local modules = ns.Modules.List()
        if #modules == 0 then
            note(L("Es sind noch keine Module registriert. Sobald Module hinzukommen, erscheinen sie hier und lassen sich einzeln ein- und ausschalten.",
                "No modules are registered yet. Once modules are added they appear here and can each be switched on or off."), "muted")
        else
            local frames2 = {}
            for i = 1, #modules do
                local tile = tiles:Next()
                tile:Set(modules[i])
                frames2[i] = tile.frame
            end
            flow:Cols(frames2, 64, 230, 10)
        end
        flow:Gap(12)

        header(L("Schnellaktionen", "Quick actions"))
        local ok, why = Kit.EditorState()
        local buttons = {}
        local button = actions:Next()
        button:Configure({ label = L("Layout bearbeiten", "Edit layout"), enabled = ok, run = Kit.OpenEditor })
        buttons[#buttons + 1] = button.frame
        button = actions:Next()
        button:Configure({ label = L("Profil exportieren", "Export profile"), run = function()
            Config.Select("profiles")
        end })
        buttons[#buttons + 1] = button.frame
        button = actions:Next()
        button:Configure({ label = L("Diagnose", "Diagnostics"), run = function()
            Config.Select("diagnostics")
        end })
        buttons[#buttons + 1] = button.frame
        flow:Cols(buttons, Kit.BUTTON_H, 180)
        if not ok then
            flow:Gap(6)
            note(why, "muted")
        end
    end

    local function onSetting(path)
        if type(path) == "string" and (path == "general.perfProfile" or path == "activeLayout" or path == "layouts"
            or string.sub(path, 1, 5) == "auto." or string.sub(path, 1, 8) == "modules.") then
            page:Refresh()
        end
    end

    page.onShow = function(p)
        local function refresh()
            p:Refresh()
        end
        p:Listen({ "ZUI_SITUATION_CHANGED", "ZUI_ROLE_CHANGED", "ZUI_LAYOUT_CHANGED", "PLAYER_REGEN_DISABLED",
            "PLAYER_REGEN_ENABLED", "ZUI_EDITOR" }, refresh)
        p:Listen({ "ZUI_SETTING_CHANGED" }, onSetting)
    end
    page.ui = { tiles = tiles, cards = cards, actions = actions, notes = notes, headers = headers,
        banner = function()
            return banner
        end }
    return page
end

Config.RegisterCustomPage("dashboard", build)
