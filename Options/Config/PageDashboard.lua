local ADDON, ns = ...

local C, D, DB, L, Config, Schema, Controls = ns.C, ns.D, ns.DB, ns.L, ns.Config, ns.Schema, ns.Controls
local Kit = Config.Kit

-- Start: the first page. It shows where the interface stands and where each part is set: one row each for the profile, the
-- style, the density, the role and situation and the layout in use with why it applies (Layout.Status, a switch waiting for the
-- end of combat included), every one with a button to the page that sets it (nothing is set here), a small picture of the
-- layout that applies (Layout.Effective) and the actions that come next. Version, profile and performance level live on
-- the diagnostics page. The page is built on its first display and listens only while it is visible. The density picker
-- (Kit.Density) is shared with the HUD page.

Schema.Page({ id = "dashboard", order = 1, group = "start", icon = "dashboard",
    title = L("Start", "Start"),
    desc = L("Dein Interface auf einen Blick.", "Your interface at a glance.") })

local MAX_ATTENTION = 6
local SITUATIONS = { "solo", "party", "raid", "pvp" } -- the switches of the preview
local ADJUST_SITUATIONS = { "solo", "party", "dungeon", "raid", "pvp" }
local ROLES = { "TANK", "HEALER", "DAMAGER" }
local PREVIEW_W, PREVIEW_H = 480, 270

-- Same effect as /zui start.
local function startInterface()
    local handler = SlashCmdList and SlashCmdList["ZENIALUI"]
    if handler then
        handler("start")
    end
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
Kit.RoleSource = roleSource -- the page "Roles and situations" says the same

-- A frame over the whole scroll child that carries the plain texts of a page (notes, marks): the cards are frames of the same
-- level as the child, texts that belong to the child itself would be drawn under them.
function Kit.TextLayer(child)
    local layer = CreateFrame("Frame", nil, child)
    layer:SetAllPoints(child)
    layer:SetFrameLevel(child:GetFrameLevel() + 2)
    return layer
end

-- Density ----------------------------------------------------------------------------------------------------------------------------

-- Writes a density (or a style) with one refresh afterwards: the pages ignore the single changes while this runs.
function Kit.Batch(fn, ...)
    Kit.batching = true
    local ok, result = pcall(fn, ...)
    Kit.batching = false
    if not ok then
        error(result, 0)
    end
    return result
end

-- The three density buttons, the mark "Custom" and the sentence of the density in use: shared by the Start and the HUD page.
-- Pick one in the state "Custom" and the button asks first, because the choice replaces the player's own selection.
-- `layer` is the frame that carries the texts of the page: the cards of a page are frames of the same level as the scroll child, so
-- a text that belongs to the child itself would be drawn under them.
function Kit.Density(child, page, layer)
    local d = { buttons = {} }
    for i = 1, 3 do
        d.buttons[i] = Kit.Button(child)
    end
    d.state = Kit.Text(layer or child, "strong", "label", "accent")
    d.state:SetJustifyV("MIDDLE")
    d.note = Kit.Note(layer or child)
    function d:Layout(flow)
        local Presets = ns.Presets
        local list = Presets and Presets.DENSITIES
        local shown = list ~= nil and DB.profile ~= nil
        for i = 1, 3 do
            self.buttons[i].frame:SetShown(shown)
        end
        self.state:SetShown(false)
        self.note.frame:SetShown(shown)
        if not shown then
            return false
        end
        local current = Presets.DensityOf()
        local cells = {}
        for i = 1, #list do
            local def = list[i]
            local button = self.buttons[i]
            button:Configure({ label = def.title, primary = def.key == current,
                confirm = current == nil and L("Eigene Auswahl ersetzen?", "Replace your own selection?") or nil,
                run = function()
                    Kit.Batch(Presets.ApplyDensity, def.key)
                    page:Refresh()
                end })
            cells[#cells + 1] = button.frame
        end
        local text
        if current then
            for i = 1, #list do
                if list[i].key == current then
                    text = list[i].desc
                end
            end
        else
            self.state:SetText(L("Individuell", "Custom"))
            self.state:SetShown(true)
            cells[#cells + 1] = self.state
            text = L("Einzelne Bausteine weichen von den drei Dichten ab.", "Some elements differ from the three densities.")
        end
        flow:Cols(cells, Kit.BUTTON_H, current == nil and 170 or 100)
        flow:Gap(6)
        flow:Row(self.note.frame, self.note:Set(text, "muted", flow.inner) + 4)
        return true
    end
    return d
end

-- Hints ------------------------------------------------------------------------------------------------------------------------------

local function addonLoaded(name)
    local fn = C_AddOns and C_AddOns.IsAddOnLoaded
    if type(fn) ~= "function" then
        return false
    end
    local ok, a, b = pcall(fn, name)
    return ok and (b == true or (b == nil and a == true))
end

-- ZENIAL UI itself restyles the minimap, the micro menu or the bags.
local function stylesMinimapMenuBags()
    if DB.Base("modules.minimap.enabled") == true then
        return true
    end
    if DB.Base("modules.skins.enabled") ~= true then
        return false
    end
    local keys = { "micromenu", "micromenuPanel", "micromenuButtons", "bags", "bagbarButtons" }
    for i = 1, #keys do
        if DB.Base("modules.skins." .. keys[i]) == true then
            return true
        end
    end
    return false
end

-- { text, color, page } per line; `page` is where the link goes.
local function hintLines()
    local out = {}
    local list = ns.Modules.List()
    for i = 1, #list do
        local m = list[i]
        local enabled = DB.Get("modules." .. m.id .. ".enabled") == true
        if m.failed and enabled then
            out[#out + 1] = { string.format(L("Das Modul „%s“ ist fehlgeschlagen: %s", "The module \"%s\" failed: %s"),
                m.title, Kit.Short(m.reason, 70)), "warning", Kit.ModulePage(m.id) }
        elseif enabled and not m.active and m.reason then
            out[#out + 1] = { string.format(L("Das Modul „%s“ wurde übersprungen: %s", "The module \"%s\" was skipped: %s"),
                m.title, Kit.Short(m.reason, 70)), "warning", Kit.ModulePage(m.id) }
        end
    end
    local hints = ns.Modules.Hints()
    for i = 1, #hints do
        out[#out + 1] = { hints[i].text, "warning" }
    end
    local keys = {}
    for key in pairs(C.broken) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    for i = 1, #keys do
        out[#out + 1] = { string.format(L("Die Prüfung „%s“ wurde nach mehreren Fehlern abgeschaltet.",
            "The check \"%s\" was switched off after repeated errors."), keys[i]), "warning", "diagnostics" }
    end
    if #out > MAX_ATTENTION then
        local more = #out - MAX_ATTENTION
        for i = #out, MAX_ATTENTION + 1, -1 do
            out[i] = nil
        end
        out[#out + 1] = { string.format(L("… und %d weitere. Details unter Diagnose.", "… and %d more. Details under Diagnostics."),
            more), "muted", "diagnostics" }
    end
    if addonLoaded("ZenialUtility") and stylesMinimapMenuBags() and Schema.IsVisible("skins") then
        out[#out + 1] = { L("ZENIAL Utility gestaltet ebenfalls Minimap, Mikromenü oder Taschen.",
            "ZENIAL Utility also styles the minimap, micro menu or bags."), "warning", "skins" }
    end
    return out
end

-- One hint: the text and, when there is somewhere to go, a text link at its right.
local function newHint(parent)
    local r = { frame = CreateFrame("Frame", nil, parent) }
    r.text = Kit.Text(r.frame, "body", "small", "warning")
    r.text:SetJustifyV("TOP")
    r.link = Controls.Link(r.frame, function()
        if r.page then
            Config.Select(r.page)
        end
    end)
    r.link.frame:SetPoint("TOPRIGHT", r.frame, "TOPRIGHT", 0, 0)
    r.text:SetPoint("TOPLEFT", r.frame, "TOPLEFT", 0, 0)
    function r:Set(line, width)
        local linked = line[3] ~= nil
        self.page = line[3]
        Kit.SetColor(self.text, line[2])
        self.text:SetText(line[1])
        self.text:ClearAllPoints()
        self.text:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, 0)
        if linked then
            self.link:Set(L("Ansehen", "View"))
            self.link.frame:Show()
            self.text:SetPoint("TOPRIGHT", self.link.frame, "TOPLEFT", -10, 0)
        else
            self.link.frame:Hide()
            self.text:SetPoint("TOPRIGHT", self.frame, "TOPRIGHT", 0, 0)
        end
        return Kit.TextHeight(line[1], width - (linked and 80 or 0), 15) + 4
    end
    return r
end

-- Preview ----------------------------------------------------------------------------------------------------------------------------

-- The layout that applies to a situation for the role in force and why: the resolution of the core (Layout.Effective), the
-- same that switches.
local function layoutFor(situation)
    return ns.Layout.Effective(situation, ns.Situation.role)
end

-- True when the dungeon gets another layout than the party (an exception of its own): only then has it a switch of its own.
local function dungeonLayout()
    return layoutFor("dungeon") ~= layoutFor("party")
end

-- The key of the drawing: the template (base) of the layout. The fallback layout has none that names a style, it follows the
-- active style.

local function schematicKey(layoutName, situation)
    situation = ns.Situation.Base(situation) -- there are templates for the four situations only
    local Presets = ns.Presets
    local layout = DB.profile.layouts[layoutName]
    local base = layout and layout.base
    if Presets.Parse(base) then
        return base
    end
    local style = ns.Theme and ns.Theme.preset
    if not Presets.isStyle[style] then
        style = "modern"
    end
    return style .. ":" .. situation .. ":" .. ns.Situation.role
end

local function screenOptions()
    local Presets = ns.Presets
    local state = ns.Pixel and ns.Pixel.state or {}
    local general = DB.profile.general or {}
    local step, aspect = general.sizeStep, general.hudAspect
    if type(step) ~= "number" or not Presets.SIZE_FACTOR[step] then
        step = 2
    end
    if aspect ~= "21:9" and aspect ~= "full" then
        aspect = "16:9"
    end
    return { width = state.physicalW or 1920, height = state.physicalH or 1080, hudAspect = aspect, sizeStep = step,
        labels = false }
end

-- The banner before the interface is switched on ---------------------------------------------------------------------------------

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
        self.text:Set(L("ZENIAL UI verändert nichts, bis du es einschaltest.",
            "ZENIAL UI changes nothing until you switch it on."),
            "muted", width - 36)
        self.start:Configure({ label = L("Oberfläche aktivieren", "Activate interface"), primary = true,
            run = function()
                startInterface()
                page:Refresh()
            end })
        local hasWizard = ns.Setup and type(ns.Setup.Begin) == "function"
        self.wizard.frame:SetShown(hasWizard)
    end
    return b
end

-- The page --------------------------------------------------------------------------------------------------------------------------

local function adjustmentsText(kind, key, count)
    local what = count == 1 and L("1 Anpassung", "1 adjustment") or string.format(L("%d Anpassungen", "%d adjustments"), count)
    return string.format("%s: %s", Controls.LanePhrase(kind, key), what)
end

local function build(content)
    local page = Kit.Page("dashboard", content)
    local child = page.scroll.child
    local S = { page = page }
    local top = Kit.TextLayer(child)
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(top) end)
    local states = Kit.Pool(function() return Kit.ListRow(child) end)
    local actions = Kit.Pool(function() return Kit.Button(child) end)
    local chips = Kit.Pool(function() return Kit.Button(child) end)
    local hints = Kit.Pool(function() return newHint(child) end)
    local links = Kit.Pool(function()
        return Controls.Link(child, function(link)
            if link.run then
                link.run()
            end
        end)
    end)
    local banner, preview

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

    local function tileTitle(title)
        return (string.gsub(title, "^ZENIAL ", ""))
    end

    -- One row of the state: what is set now and the button to the page that sets it.
    local function stateRow(flow, def, pageId, label)
        local row = states:Next()
        def.buttons = { { label = label, run = function()
            Config.Select(pageId)
        end } }
        row:Set(def)
        flow:Row(row.frame, Kit.ROW_H)
        flow:Gap(6)
    end

    -- The chosen visual design (Design/VisualDesigns.lua) stands for the style; "legacy" keeps the old style preset.
    local function designTitle()
        local VD = ns.VisualDesigns
        local id, title = nil, nil
        if VD then
            id, title = VD.Effective() -- the same design the Appearance page names (v1.raid or unknown = previous look)
        end
        if id and id ~= "legacy" then
            return tileTitle(title)
        end
        return nil
    end

    local function styleTag()
        local chosen = designTitle()
        if chosen then
            return chosen
        end
        local current = DB.Base("theme.preset")
        local list = ns.Themes and ns.Themes.List and ns.Themes.List() or {}
        for i = 1, #list do
            if list[i].id == current then
                return tileTitle(list[i].title)
            end
        end
        return tostring(current or "")
    end

    local function densityRow()
        local Presets = ns.Presets
        local list = Presets and Presets.DENSITIES
        if not (list and DB.profile) then
            return nil
        end
        local current = Presets.DensityOf()
        for i = 1, #list do
            if list[i].key == current then
                return list[i].title, list[i].desc
            end
        end
        return L("Individuell", "Custom"),
            L("Einzelne Bausteine weichen von den drei Dichten ab.", "Some elements differ from the three densities.")
    end

    local function stateCard(flow)
        header(L("Stand", "State"))
        stateRow(flow, { title = L("Profil", "Profile"), tag = DB.profileName, sub = "" }, "profiles",
            L("Profil ändern", "Change profile"))
        local modified = designTitle() == nil and ns.Themes and ns.Themes.IsModified and ns.Themes.IsModified()
        stateRow(flow, { title = L("Design", "Design"), tag = styleTag(), sub = modified
            and L("Einzelne Werte weichen vom gewählten Design ab.", "Some values differ from the chosen design.") or "" },
            "appearance", L("Design ändern", "Change design"))
        local densityTag, densityText = densityRow()
        if densityTag then
            stateRow(flow, { title = L("Dichte", "Density"), tag = densityTag, sub = densityText }, "hud",
                L("Dichte ändern", "Change density"))
        end
        stateRow(flow, { title = L("Rolle und Situation", "Role and situation"),
            tag = Kit.RoleName(ns.Situation.role) .. " · " .. Kit.SituationName(ns.Situation.current),
            sub = roleSource() }, "roles", L("Rolle ändern", "Change role"))
        -- the layout in use (it changes only once the switch happened) and why; a switch that waits for the end of combat
        local st = ns.Layout.Status()
        local active = st.active or DB.profile.activeLayout
        local reason = Kit.LayoutReason and Kit.LayoutReason(st.reason) or ""
        local sub = reason
        if st.pending and st.pending ~= active then
            sub = string.format(L("Nach dem Kampf: %s (%s)", "After combat: %s (%s)"), st.pending, reason)
        elseif st.name ~= active and Kit.LayoutUse then
            sub = Kit.LayoutUse(active)
        end
        stateRow(flow, { title = L("Layout", "Layout"), tag = tostring(active or ""), sub = sub }, "layouts",
            L("Layout ändern", "Change layout"))
        flow:Gap(4)
        for i = 1, #ROLES do
            local n = DB.Adjust.Count("roles", ROLES[i])
            if n > 0 then
                note(adjustmentsText("roles", ROLES[i], n), "muted")
            end
        end
        for i = 1, #ADJUST_SITUATIONS do
            local n = DB.Adjust.Count("situations", ADJUST_SITUATIONS[i])
            if n > 0 then
                note(adjustmentsText("situations", ADJUST_SITUATIONS[i], n), "muted")
            end
        end
        link(L("Anpassungen ansehen", "View adjustments"), function()
            Config.Select("roles")
        end)
    end

    local function previewCard(flow)
        local Presets = ns.Presets
        if not (Presets and Presets.Parse and ns.SetupPreview and DB.profile) then
            return
        end
        header(L("Vorschau", "Preview"))
        if not preview then
            local w = math.min(PREVIEW_W, flow.inner)
            preview = ns.SetupPreview.New(child, w, math.floor(w * PREVIEW_H / PREVIEW_W))
        end
        local situation = S.situation or ns.Situation.current
        local withDungeon = dungeonLayout()
        if situation == "dungeon" and not withDungeon then
            situation = "party" -- no switch of its own: the party's layout is the one shown
        end
        local name, reason = layoutFor(situation)
        -- the switches first: they stay with the header, the picture follows under them
        local frames = {}
        local keys = SITUATIONS
        if withDungeon then
            keys = { "solo", "party", "dungeon", "raid", "pvp" }
        end
        for i = 1, #keys do
            local key = keys[i]
            local chip = chips:Next()
            chip:Configure({ label = Kit.SituationName(key), primary = key == situation, run = function()
                S.situation = key
                page:Refresh()
            end })
            frames[i] = chip.frame
        end
        flow:Cols(frames, Kit.BUTTON_H, 80)
        flow:Gap(8)
        preview:Set(schematicKey(name, situation), screenOptions())
        preview.frame:Show()
        flow:Row(preview.frame, preview.frame:GetHeight())
        flow:Gap(8)
        local why = Kit.LayoutReason and Kit.LayoutReason(reason)
        note(string.format(L("Layout: %s", "Layout: %s"), why and (name .. " · " .. why) or name), "text")
        note(L("Zeigt die Vorlage des Layouts.", "Shows the template of the layout."), "muted")
    end

    local function actionCard(flow)
        header(L("Schnellaktionen", "Quick actions"))
        local ok, why = Kit.EditorState()
        local buttons = {}
        local button = actions:Next()
        button:Configure({ label = L("Layout bearbeiten", "Edit layout"), primary = true, enabled = ok, run = Kit.OpenEditor })
        buttons[#buttons + 1] = button.frame
        if ns.Setup and type(ns.Setup.Begin) == "function" then
            button = actions:Next()
            button:Configure({ label = L("Einrichtung erneut starten", "Run setup again"), run = function()
                ns.Setup.Begin()
            end })
            buttons[#buttons + 1] = button.frame
        end
        button = actions:Next()
        button:Configure({ label = L("Aussehen", "Appearance"), run = function()
            Config.Select("appearance")
        end })
        buttons[#buttons + 1] = button.frame
        flow:Cols(buttons, Kit.BUTTON_H, 180)
        if DB.profileName == DB.hiddenProfile then
            flow:Gap(6)
            note(L("Messprofil – Änderungen werden nicht gespeichert.", "Measuring profile – changes are not saved."), "warning")
        end
        if not ok then
            flow:Gap(6)
            note(why, "muted")
        end
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        states:Reset()
        actions:Reset()
        chips:Reset()
        hints:Reset()
        links:Reset()
        local char = DB.Char()
        if preview then
            preview.frame:Hide()
        end

        if not char.setupDone then
            banner = banner or newBanner(child, p)
            banner:Set(flow.inner)
            banner.frame:Show()
            flow:Row(banner.frame, 124)
            flow:Gap(8)
        elseif banner then
            banner.frame:Hide()
        end

        stateCard(flow)
        flow:Gap(12)
        previewCard(flow)
        flow:Gap(12)
        actionCard(flow)

        local lines = hintLines()
        if #lines > 0 then
            flow:Gap(12)
            header(L("Hinweise", "Hints"))
            for i = 1, #lines do
                local hint = hints:Next()
                flow:Row(hint.frame, hint:Set(lines[i], flow.inner))
            end
        end
        flow:Gap(6)
    end

    local function onSetting(path)
        if Kit.batching then
            return
        end
        if type(path) ~= "string" or path == "activeLayout" or path == "layouts" or string.sub(path, 1, 6) == "theme."
            or string.sub(path, 1, 5) == "auto." or string.sub(path, 1, 8) == "modules." or string.sub(path, 1, 8) == "general." then
            page:Refresh()
            if string.sub(path, 1, 8) == "modules." then
                -- the module turns active or inactive after this event: count again a frame later
                ns.E.NextFrame("zui_dashboard_modules", function()
                    if page.shown then
                        page:Refresh()
                    end
                end)
            end
        end
    end

    page.onShow = function(p)
        S.situation = nil
        local function refresh()
            if not Kit.batching then
                p:Refresh()
            end
        end
        p:Listen({ "ZUI_SITUATION_CHANGED", "ZUI_ROLE_CHANGED", "ZUI_LAYOUT_CHANGED", "ZUI_THEME_CHANGED", "ZUI_ADJUST_CHANGED",
            "ZUI_PROFILE_CHANGED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ZUI_EDITOR" }, refresh)
        p:Listen({ "ZUI_SETTING_CHANGED" }, onSetting)
    end
    page.ui = { headers = headers, notes = notes, states = states, actions = actions, chips = chips, hints = hints,
        links = links, state = S,
        banner = function()
            return banner
        end,
        preview = function()
            return preview
        end }
    return page
end

Config.RegisterCustomPage("dashboard", build, { static = true })
