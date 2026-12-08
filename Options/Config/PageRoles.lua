local ADDON, ns = ...

local C, D, DB, L, Config, Schema, Controls = ns.C, ns.D, ns.DB, ns.L, ns.Config, ns.Schema, ns.Controls
local Kit = Config.Kit

-- Roles and situations: what was detected, and which settings differ for a role or a situation (the adjustments, see
-- Core/Adjust.lua). The adjustments are edited on the settings pages with "Edit for" in the header; here they are listed,
-- removed and opened.

Schema.Page({ id = "roles", order = 40, icon = "roles",
    title = L("Rollen und Situationen", "Roles and situations"),
    desc = L("Was sich automatisch umstellt.", "What changes automatically.") })

local MAX_LINES = 8
local SITUATIONS = { "solo", "party", "dungeon", "raid", "pvp" }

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

local function build(content)
    local page = Kit.Page("roles", content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local cards = Kit.Pool(function() return Kit.Card(child) end)
    local titles = Kit.Pool(function() return newTitle(child) end)
    local lines = Kit.Pool(function() return newLine(child) end)
    local links = Kit.Pool(function()
        return Controls.Link(child, function(link)
            if link.run then
                link.run()
            end
        end)
    end)
    local roleRow = Kit.Setting(child)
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

    local function link(text, run)
        local l = links:Next()
        l:Set(text)
        l.run = run
        page.flow:Row(l.frame, 26)
        l.frame:ClearAllPoints()
        l.frame:SetPoint("TOPLEFT", child, "TOPLEFT", page.flow.edge, -l.frame.zuiY)
        return l
    end

    -- One block per role or situation: its name (marked while it is in force), its adjustments, the link that edits them.
    local function block(kind, key, active)
        local flow = page.flow
        local name = Controls.LaneName(kind, key)
        local title = titles:Next()
        Kit.SetColor(title.frame, active and "accent" or "text")
        title.frame:SetText(active and (name .. "  ·  " .. L("aktiv", "active")) or name)
        flow:Row(title.frame, 24)
        if kind == "situations" and key == "dungeon" then
            note(L("Baut auf Gruppe auf.", "Builds on Party."), "muted")
        end
        local paths = DB.Adjust.List(kind, key)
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
        link(L("Anpassungen bearbeiten", "Edit adjustments"), function()
            local pageId = paths[1] and Schema.Find(paths[1])
            if not (pageId and Schema.IsVisible(pageId)) then
                pageId = startPage()
            end
            Config.EditLane(kind, key, pageId)
        end)
        flow:Gap(8)
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        cards:Reset()
        titles:Reset()
        lines:Reset()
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
        autoRow:Set({ title = L("Automatisch umstellen", "Switch automatically"),
            switch = { on = DB.Base("auto.enabled") == true, onChange = function(value)
                DB.Set("auto.enabled", value)
            end } })
        flow:Row(autoRow.frame, Kit.ROW_H)
        note(L("Umgestellt wird nach dem Kampf. Du bekommst eine kurze Meldung.",
            "Changes apply after combat. You get a short message."), "muted")
        flow:Gap(10)

        local lanes = Config.LaneRoles()
        if #lanes > 0 then
            header(L("Rollen", "Roles"))
            for i = 1, #lanes do
                block("roles", lanes[i], lanes[i] == role)
            end
            flow:Gap(6)
        end

        header(L("Situationen", "Situations"))
        for i = 1, #SITUATIONS do
            block("situations", SITUATIONS[i], DB.Adjust.InForce("situations", SITUATIONS[i]))
        end
        note(L("Reihenfolge: Standard, dann Situation, dann Rolle. Die Rolle gewinnt.",
            "Order: default, then situation, then role. The role wins."), "muted")
        link(L("Layouts je Rolle und Situation", "Layouts per role and situation"), function()
            Config.Select("layouts")
        end)
    end

    page.onShow = function(p)
        local function refresh()
            p:Refresh()
        end
        p:Listen({ "ZUI_ADJUST_CHANGED", "ZUI_ROLE_CHANGED", "ZUI_SITUATION_CHANGED", "ZUI_PROFILE_CHANGED" }, refresh)
        p:Listen({ "ZUI_SETTING_CHANGED" }, function(path)
            if type(path) ~= "string" or string.sub(path, 1, 5) == "auto." then
                p:Refresh()
            end
        end)
    end
    page.ui = { headers = headers, notes = notes, cards = cards, titles = titles, lines = lines, links = links,
        roleRow = roleRow, autoRow = autoRow }
    return page
end

Config.RegisterCustomPage("roles", build, { static = true })
