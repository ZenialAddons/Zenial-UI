local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall

-- Area "character", the list pages of the character window: Skills, Reputation, Currencies and Statistics (SkillsFrame,
-- ReputationFrame, TokenFrame of Blizzard_TokenUI and StatisticsFrame of Blizzard_Statistics, which can load after the window). One
-- helper styles all four, because the client builds them from the same parts: a ScrollBox of pooled rows (a header button, an entry
-- button with a Content frame, sometimes a progress bar, an entry with a fold button as a sub rubric), a scroll bar and, but for the
-- statistics, a detail pane (CharacterFrameSidePaneTemplate). The building blocks are the window engine's (Window.Section,
-- Window.Row, Window.Bar, Window.Check, Window.Empty, Window.Scroll narrow, Window.Font): a header is a rubric (own fold glyph, line,
-- mouse over), an entry a row (own selection: raised tint and an accent edge), a progress bar a flat track with a gloss, a check
-- box of the detail pane the design box, the scroll bars the narrow bar. The detail pane of a skill shows the skill's symbol beside
-- its name where the game's data table has one (SkillIcons.lua). The client keeps everything with a meaning: the fill colour
-- and the text of a bar, the at-war tint of a faction, the colour of a title, the collapse state and what a click does. A pooled row
-- is painted again at every initialisation (the engine makes its parts once per frame); the client's frames are never moved, resized,
-- hidden or scripted; own parts are made out of combat by the engine (in combat only alpha, colour and font calls happen, the rest
-- follows the end of combat); the right column is never opened or closed. Switching the area off gives everything back.
local AREA = "character"
local Window = SK.Window
local M = Window.METRICS

local PAGES = {
    { key = "skills", global = "SkillsFrame", detail = "SkillDetailFrame" },
    { key = "reputation", global = "ReputationFrame", detail = "ReputationDetailFrame" },
    { key = "tokens", global = "TokenFrame", detail = "DetailFrame" },
    { key = "statistics", global = "StatisticsFrame" }, -- no detail pane
}
local ATLAS = {
    header = "common-button-list-collapseExpand",
    track = "common-stat-bar-BG",
    endLine = "UI-Character-Info-ScrollLine-Long",
}
local LINE_INSET = 6
local ICON_GAP = 6                   -- between the symbol of a skill and its name (units of the detail pane)
local ICON_CROP = { 0.08, 0.92, 0.08, 0.92 }
local weak = { __mode = "k" }

local state = {
    frame = nil,                      -- the CharacterFrame the pages belong to
    rows = setmetatable({}, weak),    -- list or detail row -> { line, entry, fold }
    handles = setmetatable({}, weak), -- list row -> the engine's Section or Row handle
    panes = setmetatable({}, weak),   -- detail pane -> { line, page, icon }
    lists = setmetatable({}, weak),   -- ScrollBox -> true (callback registered)
    painted = {},                     -- page key -> true (the page existed at the last paint)
    hooked = setmetatable({}, weak),  -- row or pane -> true (hook set)
    folds = setmetatable({}, weak),   -- row or fold button -> true (its fold symbol is followed)
    labels = setmetatable({}, weak),  -- detail label -> colour record
    owner = {},
}

-- Helpers --------------------------------------------------------------------------------------------------------------------

local function field(object, key)
    if type(object) == "table" then
        return object[key]
    end
    return nil
end

local function near(a, b)
    return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 0.02
end

local function atlasOf(region)
    if type(region) ~= "table" or type(region.GetObjectType) ~= "function" or region:GetObjectType() ~= "Texture"
        or type(region.GetAtlas) ~= "function" then
        return nil
    end
    local ok, atlas = pcall(region.GetAtlas, region)
    atlas = ok and C.plain(atlas) or nil
    return type(atlas) == "string" and atlas or nil
end

-- The texture regions of a frame that show an atlas (the client gives these none of its keys).
local function atlasRegions(frame, atlas)
    local out = {}
    if type(frame) == "table" and type(frame.GetRegions) == "function" then
        for _, region in ipairs({ frame:GetRegions() }) do
            if atlasOf(region) == atlas then
                out[#out + 1] = region
            end
        end
    end
    return out
end

-- The textures of the child frames of a host that have no key and show nothing but this atlas (the end lines of the list).
local function atlasFrames(host, atlas)
    local found = {}
    if type(host) ~= "table" or type(host.GetChildren) ~= "function" then
        return found
    end
    local keyed = {}
    for _, value in pairs(host) do
        if type(value) == "table" then
            keyed[value] = true
        end
    end
    for _, child in ipairs({ host:GetChildren() }) do
        local regions = type(child) == "table" and not keyed[child] and type(child.GetRegions) == "function" and { child:GetRegions() } or {}
        local all = #regions > 0
        for _, region in ipairs(regions) do
            all = all and atlasOf(region) == atlas
        end
        if all then
            for _, region in ipairs(regions) do
                found[#found + 1] = region
            end
        end
    end
    return found
end

local function childrenOf(frame)
    if type(frame) == "table" and type(frame.GetChildren) == "function" then
        return { frame:GetChildren() }
    end
    return {}
end

-- The progress bars a frame carries under a key (the client's ColoredProgressBar: a fill, a fill area).
local function barsIn(host)
    local found = {}
    if type(host) == "table" then
        for _, value in pairs(host) do
            if type(value) == "table" and type(value.FillArea) == "table" and type(value.Fill) == "table" then
                found[#found + 1] = value
            end
        end
    end
    return found
end

local function ask(object, name)
    local fn = field(object, name)
    if type(fn) ~= "function" then
        return false
    end
    local ok, value = pcall(fn, object)
    return ok and C.plain(value) == true
end

local function rowRec(row)
    local rec = state.rows[row]
    if not rec then
        rec = {}
        state.rows[row] = rec
    end
    return rec
end

-- Own parts need combat to be over: one repaint of all pages follows its end.
local Lists = {}
SK.CharacterLists = Lists

local function again()
    E.AfterCombat("zui_skins_character_lists", function()
        local frame = state.frame
        if frame and SK.Active(AREA) then
            SK.Run(AREA, Lists.Paint, frame)
        end
    end)
end

local function fine(texture, row, px)
    texture:ClearAllPoints()
    texture:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", LINE_INSET, 0)
    texture:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -LINE_INSET, 0)
    texture:SetHeight(px)
end

-- A fine line on the lower edge of a row; made once, out of combat.
local function rowLine(row, rec)
    if not rec.line then
        if C.inCombat() then
            again()
            return nil
        end
        if type(row.CreateTexture) ~= "function" then
            return nil
        end
        rec.line = Kit.Line(row, "ARTWORK", 1, function(texture, px)
            fine(texture, row, px)
        end)
    end
    return rec.line
end

-- Progress bars ------------------------------------------------------------------------------------------------------------

-- The bar keeps its fill (colour, width, mask) and its text; the engine takes the framed track art, lays a flat track behind the
-- fill and a gloss over it and sets the number font.
local function styleBar(bar)
    local frame = state.frame
    if not frame then
        return
    end
    Window.Bar(bar, { owner = frame, text = bar.Text, fill = bar.Fill, area = bar.FillArea, art = atlasRegions(bar, ATLAS.track) })
end

-- Rows ---------------------------------------------------------------------------------------------------------------------

-- "fold": an entry with the client's fold button, its sub rubric (a group of statistics, a faction group with a standing).
local function kindOf(row)
    local content = field(row, "Content")
    if type(content) == "table" and type(content.BackgroundHighlight) == "table" then
        return type(row.ToggleCollapseButton) == "table" and "fold" or "entry"
    elseif type(row.StateIcon) == "table" and type(row.Name) == "table" then
        return "header"
    elseif type(row.ToggleCollapseButton) == "table" and type(row.Text) == "table" then
        return "sub"
    end
    return nil
end

-- The client tints the highlight white; a faction at war gets its own tint, which stays the client's.
local function plainTint(highlight)
    local regions = highlight.TextureRegions
    local first = type(regions) == "table" and regions[1] or nil
    if type(first) ~= "table" or type(first.GetVertexColor) ~= "function" then
        return true
    end
    local r, g, b = first:GetVertexColor()
    r, g, b = C.plain(r), C.plain(g), C.plain(b)
    return r == nil or (near(r, 1) and near(g, 1) and near(b, 1))
end

-- The fold state of a rubric: what the client's own symbol shows (its atlas), else the element data; nil when neither says.
local function collapsedOf(row, icon)
    local region = icon
    if type(icon) == "table" and type(icon.GetNormalTexture) == "function" then
        local ok, normal = pcall(icon.GetNormalTexture, icon)
        region = ok and normal or nil
    end
    local atlas = atlasOf(region)
    if atlas then
        atlas = atlas:lower()
        if atlas:find("plus", 1, true) or atlas:find("closed", 1, true) then
            return true
        elseif atlas:find("minus", 1, true) or atlas:find("open", 1, true) then
            return false
        end
    end
    local data = field(row, "elementData")
    if type(data) == "table" then
        if type(data.isCollapsed) == "boolean" then
            return data.isCollapsed
        elseif type(data.collapsed) == "boolean" then
            return data.collapsed
        elseif type(data.isExpanded) == "boolean" then
            return not data.isExpanded
        end
    end
    return nil
end

-- The selection and the mouse over of an entry, read from the client's own answers (IsSelected, IsMouseOver); the client's white
-- highlight gives way to them, its at-war tint stays.
local function paintSelection(row)
    local handle = state.handles[row]
    local highlight = field(field(row, "Content"), "BackgroundHighlight")
    if not handle or type(highlight) ~= "table" then
        return
    end
    local selected, hover = false, false
    if plainTint(highlight) then
        selected = ask(row, "IsSelected")
        hover = not selected and ask(row, "IsMouseOver")
        highlight:SetAlpha(0)
    end
    local fold = rowRec(row).fold
    if fold then -- a sub rubric keeps its fold symbol and its line with the selection
        handle.Paint({ selected = selected, hover = hover, collapsed = collapsedOf(row, fold), sub = true })
    else
        handle.Paint({ selected = selected, hover = hover })
    end
end

local function onHighlight(row)
    if SK.Active(AREA) then
        C.guard(SK.Key(AREA) .. ".lists.select", paintSelection, row)
    end
end

local function hookRow(row)
    if type(row.RefreshBackgroundHighlightOpacity) == "function" and SK.Once(state.hooked, row) then
        C.guard(SK.Key(AREA) .. ".lists.hook", function()
            _G.hooksecurefunc(row, "RefreshBackgroundHighlightOpacity", function()
                onHighlight(row)
            end)
            return true
        end)
    end
end

local styleRow

-- A rubric the client folds without filling the row again (the statistics): it sets its fold symbol itself (RefreshStateIcon of
-- the row, RefreshIcon of the fold button), and the row is painted again after it.
local function followFold(row, object, method)
    if type(object) == "table" and type(object[method]) == "function" and SK.Once(state.folds, object) then
        C.guard(SK.Key(AREA) .. ".lists.hook", function()
            _G.hooksecurefunc(object, method, function()
                if SK.Active(AREA) then
                    C.guard(SK.Key(AREA) .. ".lists.fold", styleRow, row)
                end
            end)
            return true
        end)
    end
end

styleRow = function(row)
    local frame = state.frame
    if type(row) ~= "table" or not frame then
        return
    end
    local kind = kindOf(row)
    if not kind then
        return
    end
    local rec = rowRec(row)
    rec.fold = nil
    if kind == "fold" then
        local content, button = row.Content, row.ToggleCollapseButton
        rec.entry, rec.fold = true, button
        for _, bar in ipairs(barsIn(content)) do
            styleBar(bar)
        end
        state.handles[row] = Window.Section(row, { owner = frame, text = content.Name, icon = button, highlight = false }) or nil
        followFold(row, button, "RefreshIcon")
        hookRow(row)
        paintSelection(row)
    elseif kind == "header" or kind == "sub" then
        local header = kind == "header"
        local text = header and row.Name or row.Text
        local icon = header and row.StateIcon or row.ToggleCollapseButton
        if header then
            for _, region in ipairs(atlasRegions(row, ATLAS.header)) do
                Window.Fade(region, false, frame)
            end
        end
        local handle = Window.Section(row, { owner = frame, text = text, icon = icon })
        state.handles[row] = handle or nil
        if handle then
            handle.Paint({ collapsed = collapsedOf(row, icon), sub = not header })
        end
        followFold(row, row, "RefreshStateIcon")
    else
        rec.entry = true
        for _, bar in ipairs(barsIn(row.Content)) do
            styleBar(bar)
        end
        local content = row.Content
        state.handles[row] = Window.Row(row, { owner = frame, name = content.Name, value = content.Count or content.Value,
            highlight = false }) or nil
        hookRow(row)
        paintSelection(row)
    end
end

local function onRowInitialized(_, row)
    if SK.Active(AREA) then
        C.guard(SK.Key(AREA) .. ".lists.rows", styleRow, row)
    end
end

-- Detail pane ----------------------------------------------------------------------------------------------------------------

-- The text of the description (a scrolling font frame): the client names it differently by version, so the usual places are tried.
local function descriptionText(description)
    local box = field(description, "ScrollBox")
    for _, candidate in ipairs({ field(description, "FontString"), field(box, "FontString"),
        field(field(box, "ScrollTarget"), "FontString") }) do
        if type(candidate) == "table" and type(candidate.SetFont) == "function" then
            return candidate
        end
    end
    return nil
end

local function styleLabel(label)
    local mute = SK.CharacterLabel
    if type(label) ~= "table" or not mute then
        return
    end
    local rec = state.labels[label]
    if not rec then
        rec = {}
        state.labels[label] = rec
    end
    mute.Mute(rec, label)
end

-- The rows the pane built for the selection (pooled, filled again at every refresh).
local function styleDetailRows(pane)
    local frame = state.frame
    for _, row in ipairs(childrenOf(pane.Content)) do
        if type(row) == "table" and type(row.Label) == "table" then
            local rec = rowRec(row)
            local category = type(row.Background) == "table" and row.Value == nil
            if category then
                Window.Fade(row.Background, false, frame)
                Window.Font(row.Label, "section", frame)
                local line = rowLine(row, rec)
                if line then
                    line:Show()
                end
            else
                Window.Font(row.Label, "row", frame)
                Window.Font(row.Value, "value", frame)
                styleLabel(row.Label)
                if rec.line then
                    rec.line:Hide()
                end
            end
        end
    end
end

local function syncDivider(pane, rec)
    local divider = pane.Divider
    if rec.line and type(divider) == "table" and type(divider.IsShown) == "function" then
        rec.line:SetShown(divider:IsShown() == true)
    end
end

-- The symbol of the chosen skill: the icon file from the game's data table (SkillIcons.lua) for the skill the client has chosen
-- (its own selection, C_SkillInfo). nil without a choice, for a rubric and for a skill the table gives no icon of its own (weapon
-- skills, languages).
local function skillIconFile()
    local api, icons = _G.C_SkillInfo, ns.SkillIcons
    if type(api) ~= "table" or type(icons) ~= "table" or type(api.GetSelectedSkill) ~= "function"
        or type(api.GetSkillLineInfo) ~= "function" then
        return nil
    end
    local ok, index = pcall(api.GetSelectedSkill)
    index = ok and C.plain(index) or nil
    if type(index) ~= "number" or index <= 0 then
        return nil
    end
    local okInfo, info = pcall(api.GetSkillLineInfo, index)
    if not okInfo or type(info) ~= "table" or C.plain(info.isHeader) ~= false then
        return nil
    end
    local id = C.plain(info.skillID)
    return type(id) == "number" and icons[id] or nil
end

-- The tile: an own frame on the pane (made once, out of combat), a field with an edge and the cropped symbol.
local function skillTile(pane, rec)
    if rec.icon then
        return rec.icon
    end
    if C.inCombat() then
        again()
        return nil
    end
    local frame = CreateFrame("Frame", nil, pane)
    frame:EnableMouse(false)
    Kit.Follow(frame, pane)
    frame:SetSize(M.detailIcon, M.detailIcon)
    D.panel(frame, { surface = "bg", shadow = false })
    local texture = frame:CreateTexture(nil, "ARTWORK")
    texture:SetTexCoord(ICON_CROP[1], ICON_CROP[2], ICON_CROP[3], ICON_CROP[4])
    local function inset()
        local px = Kit.Px(frame, 1)
        texture:ClearAllPoints()
        texture:SetPoint("TOPLEFT", frame, "TOPLEFT", px, -px)
        texture:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -px, px)
    end
    D.register(frame, inset)
    inset()
    rec.icon = { frame = frame, texture = texture }
    return rec.icon
end

-- The tile sits left of the name: its right edge ICON_GAP before the text, which stays centred; it never leaves the pane.
local function seatSkillTile(pane, tile)
    local title = pane.Title
    local width = type(title.GetStringWidth) == "function" and C.plain(title:GetStringWidth()) or nil
    local scale = tile.frame:GetScale()
    if type(width) ~= "number" or type(scale) ~= "number" or scale <= 0 then
        return false
    end
    local box = type(title.GetWidth) == "function" and C.plain(title:GetWidth()) or nil
    if type(box) == "number" and box > 0 then
        width = math.min(width, box) -- a name longer than its field wraps
    end
    local reach = width / 2 + ICON_GAP
    local room = type(pane.GetWidth) == "function" and C.plain(pane:GetWidth()) or nil
    if type(room) == "number" and room > 0 then
        reach = math.min(reach, math.max(room / 2 - M.detailIcon * scale, 0))
    end
    tile.frame:ClearAllPoints()
    tile.frame:SetPoint("RIGHT", title, "CENTER", -reach / scale, 0)
    return true
end

local function paintSkillIcon(pane, rec)
    if rec.page ~= "skills" or type(pane.Title) ~= "table" then
        return
    end
    local file = skillIconFile()
    local tile = file and skillTile(pane, rec) or rec.icon
    if not tile then
        return
    end
    if not file then
        tile.frame:Hide()
    elseif C.inCombat() then
        tile.frame:Hide() -- its place follows the name: set again after combat
        again()
    else
        tile.texture:SetTexture(file)
        tile.frame:SetShown(seatSkillTile(pane, tile))
    end
end

local function refreshPane(pane)
    local rec = state.panes[pane]
    if rec then
        styleDetailRows(pane)
        syncDivider(pane, rec)
        paintSkillIcon(pane, rec)
    end
end

local function onRefresh(pane)
    if SK.Active(AREA) then
        C.guard(SK.Key(AREA) .. ".lists.refresh", refreshPane, pane)
    end
end

-- The check boxes of the detail pane (at war, inactive, show as experience bar and the like): every CheckButton in the pane and its
-- child frames, plus the global names the reputation pane is known to use.
local CHECK_GLOBALS = { reputation = { "ReputationDetailAtWarCheckBox", "ReputationDetailInactiveCheckBox",
    "ReputationDetailMainScreenCheckBox" } }

local function checkBoxes(pane, pageKey)
    local found, seen = {}, {}
    local function add(object)
        if type(object) == "table" and not seen[object] and type(object.GetChecked) == "function" then
            seen[object] = true
            found[#found + 1] = object
        end
    end
    local function walk(frame, depth)
        for _, child in ipairs(childrenOf(frame)) do
            if type(child) == "table" and type(child.GetObjectType) == "function" and child:GetObjectType() == "CheckButton" then
                add(child)
            elseif depth > 1 then
                walk(child, depth - 1)
            end
        end
    end
    walk(pane, 2)
    for _, name in ipairs(CHECK_GLOBALS[pageKey] or {}) do
        add(_G[name])
    end
    return found
end

local function stylePane(pane, pageKey)
    local frame = state.frame
    if type(pane) ~= "table" or not frame then
        return
    end
    local rec = state.panes[pane]
    if not rec then
        rec = {}
        state.panes[pane] = rec
    end
    rec.page = pageKey
    Window.Font(pane.Title, "detailTitle", frame)
    Window.Font(pane.Subtitle, "detailSub", frame)
    styleLabel(pane.Subtitle)
    if type(pane.EmptyText) == "table" then
        Window.Empty(pane, { text = pane.EmptyText })
    end
    local description = descriptionText(pane.Description)
    Window.Font(description, "detailText", frame)
    styleLabel(description)
    local divider = pane.Divider
    if type(divider) == "table" then
        Window.Fade(divider, false, frame)
        if not rec.line then
            if C.inCombat() then
                again()
            elseif type(pane.CreateTexture) == "function" then
                rec.line = Kit.Line(pane, "BORDER", 1, function(texture, px)
                    texture:ClearAllPoints()
                    texture:SetPoint("LEFT", divider, "LEFT", 0, 0)
                    texture:SetPoint("RIGHT", divider, "RIGHT", 0, 0)
                    texture:SetHeight(px)
                end)
            end
        end
    end
    for _, bar in ipairs(barsIn(pane)) do
        styleBar(bar)
    end
    if type(pane.DescriptionScrollBar) == "table" then
        Window.Scroll(pane.DescriptionScrollBar, { narrow = true })
    end
    for _, box in ipairs(checkBoxes(pane, pageKey)) do
        Window.Check(box, { owner = frame })
    end
    if type(pane.Refresh) == "function" and SK.Once(state.hooked, pane) then
        C.guard(SK.Key(AREA) .. ".lists.hook", function()
            _G.hooksecurefunc(pane, "Refresh", function()
                onRefresh(pane)
            end)
            return true
        end)
    end
    refreshPane(pane)
end

-- A page ---------------------------------------------------------------------------------------------------------------------

local function styleList(page)
    local list = page.frame.ScrollBox
    if type(page.frame.ScrollBar) == "table" then
        Window.Scroll(page.frame.ScrollBar, { narrow = true })
    end
    for _, region in ipairs(atlasFrames(list, ATLAS.endLine)) do
        Window.Fade(region, false, state.frame)
    end
end

local function styleRows(page)
    local list = page.frame.ScrollBox
    if type(list) ~= "table" then
        return
    end
    if type(list.RegisterCallback) == "function" and not state.lists[list] then
        state.lists[list] = true
        local events = _G.ScrollBoxListMixin and _G.ScrollBoxListMixin.Event
        list:RegisterCallback(events and events.OnInitializedFrame or "OnInitializedFrame", onRowInitialized, state.owner)
    end
    if type(list.ForEachFrame) == "function" then
        list:ForEachFrame(styleRow)
    end
end

-- A page made after the window (Blizzard_TokenUI) is styled when its addon has loaded; nothing is forced.
local function onAddonLoaded()
    if not state.frame or not SK.Active(AREA) then
        return
    end
    for _, page in ipairs(PAGES) do
        if not state.painted[page.key] and type(_G[page.global]) == "table" then
            E.NextFrame("zui_skins_character_lists_late", function()
                if state.frame and SK.Active(AREA) then
                    SK.Run(AREA, Lists.Paint, state.frame)
                end
            end)
            return
        end
    end
end

function Lists.Paint(frame)
    state.frame = frame
    E.On("ADDON_LOADED", onAddonLoaded, "skins")
    local key = SK.Key(AREA)
    for _, page in ipairs(PAGES) do
        local pageFrame = _G[page.global]
        if type(pageFrame) == "table" and type(pageFrame.ScrollBox) == "table" then
            state.painted[page.key] = true
            local rec = { frame = pageFrame }
            C.guard(key .. "." .. page.key .. ".list", styleList, rec)
            C.guard(key .. "." .. page.key .. ".rows", styleRows, rec)
            if page.detail then
                C.guard(key .. "." .. page.key .. ".detail", stylePane, pageFrame[page.detail], page.key)
            end
        end
    end
end

function Lists.Restore()
    E.Off("ADDON_LOADED", onAddonLoaded)
    for row, rec in pairs(state.rows) do
        if rec.line then
            rec.line:Hide()
        end
        local content = field(row, "Content")
        local highlight = field(content, "BackgroundHighlight")
        if rec.entry and type(highlight) == "table" and type(row.RefreshBackgroundHighlightOpacity) == "function" then
            pcall(row.RefreshBackgroundHighlightOpacity, row) -- the client sets its own highlight again
        end
    end
    for _, rec in pairs(state.panes) do
        if rec.line then
            rec.line:Hide()
        end
        if rec.icon then
            rec.icon.frame:Hide()
        end
    end
    local mute = SK.CharacterLabel
    for label, rec in pairs(state.labels) do
        if mute then
            mute.Unmute(rec, label)
        end
    end
end
