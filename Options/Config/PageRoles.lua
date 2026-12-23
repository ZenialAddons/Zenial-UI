local ADDON, ns = ...

local C, D, DB, L, Config, Schema, Controls = ns.C, ns.D, ns.DB, ns.L, ns.Config, ns.Schema, ns.Controls
local Kit = Config.Kit

-- Roles and situations: what was detected, the layout of each role and situation and which settings differ for a role or a
-- situation (the adjustments, see Core/Adjust.lua).
-- Layouts (#47): every role and situation uses the default of the profile until the player chooses a layout of its own; this
-- page is the one place where these exceptions are edited (the page "Layouts" sums them up and links here). Each row names
-- what really applies and why (Layout.Effective with the mapping, Layout.Describe), an entry naming a missing layout shows as
-- such and can be emptied. "Own layout" assigns an existing layout or copies the current default under a plain name, sets the
-- entry, switches the evaluation on and opens the editor on the copy. "Use default" empties the entry; no layout is deleted.
-- The single situations (for every role, and per role) are under "Advanced".
-- The adjustments are edited on the settings pages with "Edit for" in the header; here they are listed, removed and opened.

Schema.Page({ id = "roles", order = 40, icon = "roles",
    title = L("Rollen und Situationen", "Roles and situations"),
    desc = L("Was sich automatisch umstellt.", "What changes automatically.") })

local MAX_LINES = 8
local SITUATIONS = { "solo", "party", "dungeon", "raid", "pvp" }
local ROLE_ORDER = { "TANK", "HEALER", "DAMAGER" }
local MAPPING = { mapping = true }
local USE_DEFAULT, COPY = "\001default", "\001copy" -- the two choices of the list that are no layout names

-- "Page: Label value (Default: value)"; the path when the schema does not know it.
local function lineText(path, value)
    local pageId, def = Schema.Find(path)
    local page = pageId and Schema.GetPage(pageId)
    local title = page and Controls.Resolve(page.title)
    local label = def and Controls.Resolve(def.label)
    local text = (title and label) and (title .. ": " .. label) or path
    if not def then -- a path without a control (an older wizard run wrote it): shown as unused, the X removes it
        return L("nicht mehr verwendet", "no longer used")
    end
    local from = def and Controls.FormatValue(def, DB.Base(path))
    local to = def and Controls.FormatValue(def, value)
    if from and to then
        text = text .. " " .. to .. " " .. string.format(L("(Standard: %s)", "(default: %s)"), from)
    end
    return text
end

-- Where "Edit adjustments" leads without any: the first module page.
local function startPage()
    if Schema.IsVisible("unitframes.player") then
        return "unitframes.player"
    end
    local roots = Schema.Pages()
    for i = 1, #roots do
        if roots[i].module and Schema.IsVisible(roots[i].id) then
            return roots[i].id
        end
    end
end

local function newLine(parent)
    local r = { frame = CreateFrame("Frame", nil, parent) }
    r.text = Kit.Text(r.frame, "body", "small", "text")
    r.text:SetWordWrap(false)
    r.text:SetPoint("LEFT", r.frame, "LEFT", 0, 0)
    r.remove = Config.IconButton(r.frame, "close", 22)
    r.remove:SetPoint("RIGHT", r.frame, "RIGHT", 0, 0)
    r.text:SetPoint("RIGHT", r.remove, "LEFT", -8, 0)
    r.remove:SetScript("OnClick", function()
        if r.kind then
            DB.Adjust.Set(r.kind, r.key, r.path, nil)
        end
    end)
    return r
end

local function newTitle(parent)
    local fs = Kit.Text(parent, "strong", "label", "text")
    fs:SetWordWrap(false)
    return { frame = fs }
end

-- The roles whose layouts are listed: the possible ones, the pinned one and every role with an entry of its own.
local function layoutRoles(char)
    local listed = {}
    local possible = ns.Situation.PossibleRoles()
    for i = 1, #possible do
        listed[possible[i]] = true
    end
    if char.role then
        listed[char.role] = true
    end
    local auto = DB.profile and DB.profile.auto
    local roles = type(auto) == "table" and type(auto.roles) == "table" and auto.roles or {}
    local combos = {}
    for i = 1, #ROLE_ORDER do
        local role = ROLE_ORDER[i]
        local map = type(roles[role]) == "table" and roles[role] or {}
        for key, value in pairs(map) do
            if type(value) == "string" and value ~= "" then
                listed[role] = true
                if key ~= "all" then
                    combos[role] = true
                end
            end
        end
    end
    local out = {}
    for i = 1, #ROLE_ORDER do
        if listed[ROLE_ORDER[i]] then
            out[#out + 1] = ROLE_ORDER[i]
        end
    end
    return out, combos
end

-- A plain name for the copy of the default: "Heiler", "Raid", "Raid (Heiler)"; numbered when taken ("Heiler 2").
local function copyName(role, situation)
    local Names = ns.Names
    local base
    if role and situation == "all" then
        base = Names.Role(role)
    elseif role then
        base = Names.Situation(situation) .. " (" .. Names.Role(role) .. ")"
    else
        base = Names.Situation(situation)
    end
    local name, n = base, 1
    while ns.Layout.Exists(name) and n < 99 do
        n = n + 1
        name = base .. " " .. n
    end
    return name
end

-- The entry of an exception ("" = use the default).
local function entryOf(role, situation)
    local auto = DB.profile and DB.profile.auto
    if type(auto) ~= "table" then
        return ""
    end
    local value
    if role then
        local map = type(auto.roles) == "table" and auto.roles[role]
        value = type(map) == "table" and map[situation] or nil
    else
        value = auto[situation]
    end
    return type(value) == "string" and value or ""
end

local function build(content)
    local page = Kit.Page("roles", content)
    local child = page.scroll.child
    local S = {}
    local top = Kit.TextLayer(child) -- the texts stand in the section cards: on a layer above them
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(top) end)
    local cards = Kit.Pool(function() return Kit.Card(child) end)
    local titles = Kit.Pool(function() return newTitle(top) end)
    local groups = Kit.Pool(function() return newTitle(top) end)
    local lines = Kit.Pool(function() return newLine(child) end)
    local exceptions = Kit.Pool(function() return Kit.ListRow(child) end)
    local links = Kit.Pool(function()
        return Controls.Link(child, function(link)
            if link.run then
                link.run()
            end
        end)
    end)
    local roleRow = Kit.Setting(child)
    local keepRow = Kit.Setting(child)
    local autoBar = Kit.Bar(child)
    local building = false
    local advanced = Kit.Section(child, L("Erweitert: einzelne Situationen", "Advanced: single situations"), function(open)
        S.advanced = open
        if not building then
            page:Refresh()
        end
    end)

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

    local function link(text, run)
        local l = links:Next()
        l:Set(text)
        l.run = run
        page.flow:Row(l.frame, 26)
        l.frame:ClearAllPoints()
        l.frame:SetPoint("TOPLEFT", child, "TOPLEFT", page.flow.edge, -l.frame.zuiY)
        return l
    end

    -- Layouts per role and situation -------------------------------------------------------------------------------------

    local function setEntry(role, situation, name)
        local Layout = ns.Layout
        local old = entryOf(role, situation)
        local ok, err = Layout.SetException(role, situation, name)
        local scope = Kit.LayoutScope(role, situation)
        if not ok then
            S.message = { err, "danger" }
            return false
        end
        -- an exception made on purpose is evaluated: there is no second switch to find. Earlier exceptions that were
        -- switched off do not come back with it unless the player keeps them (S.keepOld): they are set to "use the default",
        -- with an undo.
        local dropped = {}
        if name ~= "" and DB.Get("auto.enabled") ~= true then
            if not S.keepOld then
                local own = {}
                own[role and ("auto.roles." .. role .. "." .. situation) or ("auto." .. situation)] = true
                dropped = Layout.DropExceptions(Layout.DormantExceptions(own))
            end
            DB.Set("auto.enabled", true)
        end
        if #dropped > 0 then
            Kit.OfferExceptionUndo(dropped, string.format(L("Auf Standard gesetzt: %s", "Set to the default: %s"),
                Kit.ExceptionList(dropped)))
        end
        if name == "" then
            local text = string.format(L("%s verwendet wieder deinen Standard.", "%s uses your default again."), scope)
            if old ~= "" and Layout.Exists(old) then
                text = text .. " " .. string.format(L("„%s“ bleibt erhalten.", "\"%s\" is kept."), old)
            end
            S.message = { text, "success" }
        else
            S.message = { string.format(L("%s verwendet jetzt „%s“.", "%s now uses \"%s\"."), scope, name), "success" }
        end
        S.dropped = #dropped > 0 and dropped or nil
        return true
    end

    -- A copy of the current default under a plain name, the entry set to it, the editor on the copy.
    local function copyDefault(role, situation)
        local Layout = ns.Layout
        local name = copyName(role, situation)
        local ok, err = Layout.Copy(Kit.DefaultLayout(), name)
        if not ok then
            S.message = { err, "danger" }
            page:Refresh()
            return
        end
        if not setEntry(role, situation, name) then
            page:Refresh()
            return
        end
        S.message = { string.format(L("„%s“ ist eine Kopie deines Standards und gilt für %s.",
            "\"%s\" is a copy of your default and applies to %s."), name, Kit.LayoutScope(role, situation)), "success" }
        if Kit.EditorState() then
            Kit.EditLayout(name)
        else
            page:Refresh()
        end
    end

    local function choose(row, label, role, situation, entry)
        local Popup = Controls.Popup
        if not Popup then
            return
        end
        row.zuiChoose = row.zuiChoose or {}
        if Popup.owner == row.zuiChoose then
            Popup.Close()
            return
        end
        local values = { { USE_DEFAULT, L("Standard verwenden", "Use default") },
            { COPY, L("Aus meinem Standard kopieren und bearbeiten", "Copy my default and edit it") } }
        local default = Kit.DefaultLayout()
        local names = Kit.LayoutNames()
        for i = 1, #names do
            if names[i] ~= default or names[i] == entry then
                values[#values + 1] = { names[i], names[i] }
            end
        end
        if entry ~= "" and not ns.Layout.Exists(entry) then
            values[#values + 1] = { entry, string.format(L("fehlt: %s", "missing: %s"), entry) }
        end
        local anchor = row.frame
        for _, b in ipairs(row.buttons) do
            if b.frame:IsShown() and b.text:GetText() == label then
                anchor = b.frame
            end
        end
        Popup.Open(row.zuiChoose, anchor, values, entry ~= "" and entry or USE_DEFAULT, function(value)
            if value == COPY then
                copyDefault(role, situation)
                return
            end
            setEntry(role, situation, value == USE_DEFAULT and "" or value)
            page:Refresh()
        end, 260)
    end

    -- One exception: what is chosen ("Use default", "Own layout: X", "missing: X"), what really applies there and why, the
    -- choice, and editing the own layout. `situation` "all" is the whole role; `role` nil every role.
    local function exceptionRow(role, situation, editorOk)
        local Layout = ns.Layout
        local entry = entryOf(role, situation)
        local missing = entry ~= "" and not Layout.Exists(entry)
        local askSituation = situation == "all" and ns.Situation.current or situation
        local askRole = role or ns.Situation.role
        local name, reason = Layout.Effective(askSituation, askRole, MAPPING)
        local described = Layout.Describe(name, reason)
        local sub
        if situation == "all" then
            sub = string.format(L("Wirksam (%s): %s", "In effect (%s): %s"), Kit.SituationName(askSituation), described)
        elseif not role then
            sub = string.format(L("Wirksam (als %s): %s", "In effect (as %s): %s"), Kit.RoleName(askRole), described)
        else
            sub = string.format(L("Wirksam: %s", "In effect: %s"), described)
        end
        local def = { title = Kit.LayoutScope(role, situation), sub = sub }
        local chooseLabel
        if missing then
            def.status, def.statusColor = string.format(L("fehlt: %s", "missing: %s"), entry), "danger"
            chooseLabel = L("Ändern …", "Change …")
        elseif entry ~= "" then
            def.status, def.statusColor = string.format(L("Eigenes Layout: %s", "Own layout: %s"), entry), "accent"
            chooseLabel = L("Ändern …", "Change …")
        else
            def.status, def.statusColor = L("Standard verwenden", "Use default"), "muted"
            chooseLabel = L("Eigenes Layout …", "Own layout …")
        end
        local row = exceptions:Next()
        row.zuiRole, row.zuiSituation, row.zuiPath = role, situation, role and ("auto.roles." .. role .. "." .. situation)
            or ("auto." .. situation)
        local actions = { { text = chooseLabel, run = function()
            choose(row, chooseLabel, role, situation, entry)
        end } }
        if missing then
            actions[#actions + 1] = { text = L("Leeren", "Clear"), run = function()
                setEntry(role, situation, "")
                page:Refresh()
            end }
        elseif entry ~= "" then
            actions[#actions + 1] = { text = L("Bearbeiten", "Edit"), rare = true, enabled = editorOk, run = function()
                Kit.EditLayout(entry)
            end }
        end
        def.actions = actions
        row:Set(def)
        page.flow:Row(row.frame, Kit.ROW_H)
        page.flow:Gap(6)
        return row
    end

    local function group(text)
        local g = groups:Next()
        Kit.SetColor(g.frame, "muted")
        g.frame:SetText(text)
        page.flow:Row(g.frame, 22)
    end

    local function layoutSection(flow, char)
        local Layout = ns.Layout
        header(L("Layout je Rolle und Situation", "Layout per role and situation"))
        note(string.format(L("Überall gilt dein Standard „%s“, bis du hier ein eigenes Layout wählst.",
            "Your default \"%s\" applies everywhere until you choose a layout of its own here."), Kit.DefaultLayout()), "muted")
        local list = Kit.LayoutExceptions()
        if #list > 0 and DB.Get("auto.enabled") ~= true then
            note(L("Deine Ausnahmen sind ausgeschaltet: überall gilt dein Standard.",
                "Your exceptions are switched off: your default applies everywhere."), "warning")
            autoBar:Set({ { label = L("Ausnahmen einschalten", "Switch exceptions on"), primary = true, run = function()
                DB.Set("auto.enabled", true)
            end } })
            autoBar.frame:Show()
            flow:Row(autoBar.frame, Kit.BUTTON_H)
            flow:Gap(8)
        else
            autoBar.frame:Hide()
        end
        -- one choice for the earlier exceptions: a new own layout switches them on again, or sets them to the default
        local dormant = ns.Layout.DormantExceptions()
        if #dormant > 0 then
            keepRow:Set({ title = L("Frühere Ausnahmen behalten", "Keep earlier exceptions"),
                switch = { on = S.keepOld == true, onChange = function(value)
                    S.keepOld = value
                    page:Refresh()
                end } })
            keepRow.frame:Show()
            flow:Row(keepRow.frame, Kit.ROW_H)
            note(string.format(S.keepOld and L("Gilt dann auch wieder: %s", "Then applies again too: %s")
                or L("Mit einem neuen eigenen Layout auf Standard: %s", "Set to the default with a new own layout: %s"),
                Kit.ExceptionList(dormant)), "muted")
            flow:Gap(6)
        else
            keepRow.frame:Hide()
        end
        if S.message then
            note(S.message[1], S.message[2])
        end
        local u = S.dropped and Kit.ExceptionUndo()
        if u then
            note(u.text, "success")
            link(L("Rückgängig", "Undo"), function()
                S.dropped = nil
                local _, gone = Kit.UndoExceptions()
                S.message = { L("Die früheren Ausnahmen gelten wieder.", "The earlier exceptions apply again."), "success" }
                if #gone > 0 then
                    S.message = { string.format(L("Ohne Layout, daher nicht zurück: %s", "Without a layout, so not back: %s"),
                        Kit.ExceptionList(gone)), "warning" }
                end
                page:Refresh()
            end)
        end
        local editorOk = Kit.EditorState()
        local roles, combos = layoutRoles(char)
        for i = 1, #roles do
            exceptionRow(roles[i], "all", editorOk)
        end
        -- the single situations: open by itself while one of them has an entry
        local hasAdvanced = false
        for i = 1, #list do
            if list[i].situation ~= "all" then
                hasAdvanced = true
            end
        end
        if S.advanced == nil then
            S.advanced = hasAdvanced
        end
        building = true
        advanced:SetOpen(S.advanced)
        building = false
        advanced.frame:Show()
        flow:Row(advanced.frame, 36)
        flow:Gap(6)
        if S.advanced then
            group(L("Für alle Rollen", "For every role"))
            for i = 1, #SITUATIONS do
                exceptionRow(nil, SITUATIONS[i], editorOk)
            end
            for i = 1, #roles do
                local role = roles[i]
                if #roles > 1 or combos[role] then
                    group(string.format(L("Nur als %s", "Only as %s"), Kit.RoleName(role)))
                    for k = 1, #SITUATIONS do
                        exceptionRow(role, SITUATIONS[k], editorOk)
                    end
                end
            end
        end
        note(L("Umgestellt wird nach dem Kampf. Du bekommst eine kurze Meldung.",
            "Changes apply after combat. You get a short message."), "muted")
        link(L("Layouts verwalten", "Manage layouts"), function()
            Config.Select("layouts")
        end)
        flow:Gap(10)
    end

    -- Adjustments ---------------------------------------------------------------------------------------------------------

    -- One block per role or situation: its name (marked while it is in force) with the link that edits its adjustments at the
    -- right, then its adjustments.
    local function block(kind, key, active)
        local flow = page.flow
        local name = Controls.LaneName(kind, key)
        local title = titles:Next()
        Kit.SetColor(title.frame, active and "accent" or "text")
        title.frame:SetText(active and (name .. "  ·  " .. L("aktiv", "active")) or name)
        flow:Row(title.frame, 24)
        local paths = DB.Adjust.List(kind, key)
        local l = links:Next()
        l:Set(L("Anpassungen bearbeiten", "Edit adjustments"))
        l.run = function()
            local pageId = paths[1] and Schema.Find(paths[1])
            if not (pageId and Schema.IsVisible(pageId)) then
                pageId = startPage()
            end
            Config.EditLane(kind, key, pageId)
        end
        l.frame:ClearAllPoints()
        l.frame:SetPoint("TOPRIGHT", child, "TOPRIGHT", -flow.edge, -(title.frame.zuiY + 1))
        title.frame:SetPoint("TOPRIGHT", child, "TOPRIGHT", -(flow.edge + l.frame:GetWidth() + 12), -title.frame.zuiY)
        if kind == "situations" and key == "dungeon" then
            note(L("Baut auf Gruppe auf.", "Builds on Party."), "muted")
        end
        if #paths == 0 then
            note(L("Keine Anpassungen", "No adjustments"), "muted")
        end
        for i = 1, math.min(#paths, MAX_LINES) do
            local line = lines:Next()
            line.kind, line.key, line.path = kind, key, paths[i]
            line.text:SetText(lineText(paths[i], DB.Adjust.Get(kind, key, paths[i])))
            flow:Row(line.frame, 24, 12)
        end
        if #paths > MAX_LINES then
            note(string.format(L("und %d weitere", "and %d more"), #paths - MAX_LINES), "muted")
        end
        flow:Gap(8)
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        cards:Reset()
        titles:Reset()
        groups:Reset()
        lines:Reset()
        exceptions:Reset()
        links:Reset()
        local char = DB.Char()
        local _, role = DB.Adjust.Active()

        header(L("Erkannt", "Detected"))
        local info = {}
        local card = cards:Next()
        card:HideSelect()
        card:Set(L("Rolle", "Role"), Kit.RoleName(ns.Situation.role), Kit.RoleSource(), ns.Situation.role)
        info[#info + 1] = card.frame
        card = cards:Next()
        card:HideSelect()
        card:Set(L("Situation", "Situation"), Kit.SituationName(ns.Situation.current),
            C.fighting() and L("Im Kampf", "In combat") or L("Außerhalb des Kampfes", "Out of combat"))
        info[#info + 1] = card.frame
        flow:Cols(info, 78, 160)
        flow:Gap(8)
        local possible = ns.Situation.PossibleRoles()
        local values = { { "AUTO", L("Automatisch", "Automatic") } }
        local listed = {}
        for i = 1, #possible do
            values[#values + 1] = { possible[i], Kit.RoleName(possible[i]) }
            listed[possible[i]] = true
        end
        if char.role and not listed[char.role] then
            values[#values + 1] = { char.role, Kit.RoleName(char.role) }
        end
        roleRow:Set({ title = L("Rolle", "Role"), select = { values = values, current = char.role or "AUTO",
            onPick = function(value)
                ns.Situation.SetRole(value ~= "AUTO" and value or nil)
                p:Refresh()
            end } })
        flow:Row(roleRow.frame, Kit.ROW_H)
        flow:Gap(10)

        layoutSection(flow, char)

        local lanes = Config.LaneRoles()
        if #lanes > 0 then
            header(L("Anpassungen je Rolle", "Adjustments per role"))
            for i = 1, #lanes do
                block("roles", lanes[i], lanes[i] == role)
            end
            flow:Gap(6)
        end

        header(L("Anpassungen je Situation", "Adjustments per situation"))
        for i = 1, #SITUATIONS do
            block("situations", SITUATIONS[i], DB.Adjust.InForce("situations", SITUATIONS[i]))
        end
        note(L("Reihenfolge: Standard, dann Situation, dann Rolle. Die Rolle gewinnt.",
            "Order: default, then situation, then role. The role wins."), "muted")
    end

    page.onShow = function(p)
        local function refresh()
            p:Refresh()
        end
        p:Listen({ "ZUI_ADJUST_CHANGED", "ZUI_ROLE_CHANGED", "ZUI_SITUATION_CHANGED", "ZUI_PROFILE_CHANGED", "ZUI_LAYOUT_CHANGED",
            "ZUI_EDITOR", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }, refresh)
        p:Listen({ "ZUI_SETTING_CHANGED" }, function(path)
            if type(path) ~= "string" or path == "auto" or path == "layouts" or path == "activeLayout"
                or string.sub(path, 1, 5) == "auto." then
                p:Refresh()
            end
        end)
    end
    page.onHide = function()
        S.message, S.advanced, S.keepOld, S.dropped = nil, nil, nil, nil
    end
    page.ui = { headers = headers, notes = notes, cards = cards, titles = titles, groups = groups, lines = lines,
        exceptions = exceptions, links = links, roleRow = roleRow, keepRow = keepRow, autoBar = autoBar, advanced = advanced,
        state = S }
    return page
end

Config.RegisterCustomPage("roles", build, { static = true })
