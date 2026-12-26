local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall

-- Area "character", the list pages of the character window: Skills, Reputation and Currencies (SkillsFrame, ReputationFrame,
-- TokenFrame of Blizzard_TokenUI, which can load after the window). One helper styles all three, because the client builds them from
-- the same parts: a ScrollBox of pooled rows (a header button, an entry button with a Content frame, sometimes a progress bar), a
-- scroll bar and a detail pane (CharacterFrameSidePaneTemplate). The building blocks are the window engine's (Window.Section,
-- Window.Row, Window.Bar, Window.Check, Window.Empty, Window.Scroll narrow, Window.Font): a header is a rubric (own fold glyph, line,
-- mouse over), an entry a row (own selection: raised tint and an accent edge), a progress bar a flat track with a gloss, a check
-- box of the detail pane the design box, the scroll bars the narrow bar. The client keeps everything with a meaning: the fill colour
-- and the text of a bar, the at-war tint of a faction, the colour of a title, the collapse state and what a click does. A pooled row
-- is painted again at every initialisation (the engine makes its parts once per frame); the client's frames are never moved, resized,
-- hidden or scripted; own parts are made out of combat by the engine (in combat only alpha, colour and font calls happen, the rest
-- follows the end of combat); the right column is never opened or closed. Switching the area off gives everything back.
local AREA = "character"
local Window = SK.Window

local PAGES = {
    { key = "skills", global = "SkillsFrame", detail = "SkillDetailFrame" },
    { key = "reputation", global = "ReputationFrame", detail = "ReputationDetailFrame" },
    { key = "tokens", global = "TokenFrame", detail = "DetailFrame" },
}
local ATLAS = {
    header = "common-button-list-collapseExpand",
    track = "common-stat-bar-BG",
    endLine = "UI-Character-Info-ScrollLine-Long",
}
local LINE_INSET = 6
local weak = { __mode = "k" }

local state = {
    frame = nil,                      -- the CharacterFrame the pages belong to
    rows = setmetatable({}, weak),    -- list or detail row -> { line, entry }
    handles = setmetatable({}, weak), -- list row -> the engine's Section or Row handle
    panes = setmetatable({}, weak),   -- detail pane -> { line }
    lists = setmetatable({}, weak),   -- ScrollBox -> true (callback registered)
    painted = {},                     -- page key -> true (the page existed at the last paint)
    hooked = setmetatable({}, weak),  -- row or pane -> true (hook set)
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

local function kindOf(row)
    local content = field(row, "Content")
    if type(content) == "table" and type(content.BackgroundHighlight) == "table" then
        return "entry"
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
    handle.Paint({ selected = selected, hover = hover })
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

local function styleRow(row)
    local frame = state.frame
    if type(row) ~= "table" or not frame then
        return
    end
    local kind = kindOf(row)
    if not kind then
        return
    end
    local rec = rowRec(row)
    if kind == "header" or kind == "sub" then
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
    else
        rec.entry = true
        for _, bar in ipairs(barsIn(row.Content)) do
            styleBar(bar)
        end
        local content = row.Content
        state.handles[row] = Window.Row(row, { owner = frame, name = content.Name, value = content.Count, highlight = false }) or nil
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

local function refreshPane(pane)
    local rec = state.panes[pane]
    if rec then
        styleDetailRows(pane)
        syncDivider(pane, rec)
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
            C.guard(key .. "." .. page.key .. ".detail", stylePane, pageFrame[page.detail], page.key)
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
    end
    local mute = SK.CharacterLabel
    for label, rec in pairs(state.labels) do
        if mute then
            mute.Unmute(rec, label)
        end
    end
end
