local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall

-- Area "character", the list pages of the character window: Skills, Reputation and Currencies (SkillsFrame, ReputationFrame,
-- TokenFrame of Blizzard_TokenUI, which can load after the window). One helper styles all three, because the client builds them from
-- the same parts: a ScrollBox of pooled rows (a header button, an entry button with a Content frame, sometimes a progress bar), a
-- scroll bar and a detail pane (CharacterFrameSidePaneTemplate). What changes: the header art and the brown end lines of the list go,
-- a header gets a calm heading font and a fine line, an entry a design font and its own selection (an accent edge and a light tint
-- for the chosen row, a neutral tint for the mouse over), the progress bars a flat track and a design font with an outline on the
-- numbers, the scroll bar the design bar, the detail pane design fonts, a fine line instead of its ornament and the same bars.
-- The client keeps everything with a meaning: the fill colour and the text of a bar, the at-war tint of a faction, the colour of a
-- title, the collapse and expand buttons and what a click does. A row is styled when the ScrollBox has initialised it, so a reused
-- row is styled again and nothing stacks (own parts are made once per row). The client's frames are never moved, resized, hidden or
-- scripted; own parts are made out of combat (in combat only alpha, colour and font calls happen, the rest follows the end of
-- combat); the right column is never opened or closed. Switching the area off gives everything back.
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
local TRACK_HEIGHT = 15
local SELECT_ALPHA, HOVER_ALPHA = 0.14, 0.06
local weak = { __mode = "k" }

local state = {
    frame = nil,                      -- the CharacterFrame the pages belong to
    rows = setmetatable({}, weak),    -- list or detail row -> { line, tint, edge, hover, mode }
    bars = setmetatable({}, weak),    -- progress bar -> { host }
    panes = setmetatable({}, weak),   -- detail pane -> { line }
    lists = setmetatable({}, weak),   -- ScrollBox -> true (callback registered)
    painted = {},                     -- page key -> true (the page existed at the last paint)
    hooked = setmetatable({}, weak),  -- row or pane -> true (hook set)
    labels = setmetatable({}, weak),  -- detail label -> colour record
    fonts = setmetatable({}, weak),   -- font string -> true (the area gave it a font)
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

local function setFont(object, role, size, flags)
    if Kit.SetFont(object, role, size, flags) then
        state.fonts[object] = true
    end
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

-- Mouse over of a rubric: an own tint in the highlight layer, which the client shows under the mouse by itself (its own brown
-- highlight is gone with the art). Made once, out of combat.
local function rowHover(row, rec)
    if not rec.hover then
        if C.inCombat() then
            again()
            return nil
        end
        if type(row.CreateTexture) ~= "function" then
            return nil
        end
        rec.hover = row:CreateTexture(nil, "HIGHLIGHT")
        rec.hover:SetAllPoints(row)
        D.register(rec.hover, function()
            local r, g, b = D.color("text")
            rec.hover:SetColorTexture(r, g, b, HOVER_ALPHA)
        end)
        local r, g, b = D.color("text")
        rec.hover:SetColorTexture(r, g, b, HOVER_ALPHA)
    end
    return rec.hover
end

-- Progress bars ------------------------------------------------------------------------------------------------------------

local function fillHeight(bar)
    local fill = bar.Fill
    if type(fill) == "table" and type(fill.GetHeight) == "function" then
        local ok, h = pcall(fill.GetHeight, fill)
        h = ok and C.plain(h) or nil
        if type(h) == "number" and h >= 4 and h <= 40 then
            return h
        end
    end
    return TRACK_HEIGHT
end

local function placeTrack(bar, host)
    local area = type(bar.FillArea) == "table" and bar.FillArea or bar
    local px = Kit.Px(host, 1)
    host:ClearAllPoints()
    host:SetPoint("LEFT", area, "LEFT", -px, 0)
    host:SetPoint("RIGHT", area, "RIGHT", px, 0)
    host:SetHeight(fillHeight(bar) + px * 2)
end

-- The bar keeps its fill (colour, width, mask) and its text; the framed blue track art goes, a flat track lies behind the fill, the
-- numbers take the design number font with an outline so that they read on a short fill as well.
local function styleBar(bar)
    local frame = state.frame
    if not frame then
        return
    end
    local rec = state.bars[bar]
    if not rec then
        rec = {}
        state.bars[bar] = rec
    end
    for _, region in ipairs(atlasRegions(bar, ATLAS.track)) do
        Window.Fade(region, false, frame)
    end
    setFont(bar.Text, "number", nil, Kit.Flags("thin"))
    if not rec.host then
        if C.inCombat() then
            again()
        else
            rec.host = Kit.Host(bar, { surface = "panel", level = -1 })
            placeTrack(bar, rec.host)
        end
    end
    if rec.host then
        rec.host:Show()
    end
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

local function paintMarks(row, rec)
    if not rec.tint then
        return
    end
    local mode = rec.mode
    rec.tint:SetShown(mode ~= nil)
    rec.edge:SetShown(mode == "selected")
    if mode == "selected" then
        local r, g, b = D.color("accent")
        rec.tint:SetColorTexture(r, g, b, SELECT_ALPHA)
        rec.edge:SetColorTexture(r, g, b, 1)
        rec.edge:SetWidth(Kit.Px(row, 2))
    elseif mode == "hover" then
        local r, g, b = D.color("text")
        rec.tint:SetColorTexture(r, g, b, HOVER_ALPHA)
    end
end

local function makeMarks(row, rec)
    if rec.tint then
        return
    end
    if C.inCombat() then
        again()
        return
    end
    if type(row.CreateTexture) ~= "function" then
        return
    end
    rec.tint = row:CreateTexture(nil, "BACKGROUND")
    rec.tint:SetAllPoints(row)
    rec.edge = row:CreateTexture(nil, "BACKGROUND")
    rec.edge:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
    rec.edge:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
    D.register(rec.tint, function()
        paintMarks(row, rec)
    end)
end

-- The selection and the mouse over of an entry, read from the client's own answers (IsSelected, IsMouseOver); the client's white
-- highlight gives way to them, its at-war tint stays.
local function paintSelection(row)
    local rec = state.rows[row]
    local highlight = field(row.Content, "BackgroundHighlight")
    if not rec or type(highlight) ~= "table" then
        return
    end
    local mode
    if plainTint(highlight) then
        if ask(row, "IsSelected") then
            mode = "selected"
        elseif ask(row, "IsMouseOver") then
            mode = "hover"
        end
        highlight:SetAlpha(0)
    end
    rec.mode = mode
    paintMarks(row, rec)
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
    if kind == "header" then
        for _, region in ipairs(atlasRegions(row, ATLAS.header)) do
            Window.Fade(region, false, frame)
        end
        setFont(row.Name, "strong")
        rowLine(row, rec)
        rowHover(row, rec)
    elseif kind == "entry" then
        setFont(row.Content.Name, "body")
        setFont(row.Content.Count, "strong")
        for _, bar in ipairs(barsIn(row.Content)) do
            styleBar(bar)
        end
        hookRow(row)
        makeMarks(row, rec)
        paintSelection(row)
    else
        setFont(row.Text, "body")
    end
    if rec.line then
        rec.line:SetShown(kind == "header")
    end
    if rec.hover then
        rec.hover:SetShown(kind == "header")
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
                setFont(row.Label, "strong")
                local line = rowLine(row, rec)
                if line then
                    line:Show()
                end
            else
                setFont(row.Label, "body")
                setFont(row.Value, "strong")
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

local function stylePane(pane)
    local frame = state.frame
    if type(pane) ~= "table" or not frame then
        return
    end
    local rec = state.panes[pane]
    if not rec then
        rec = {}
        state.panes[pane] = rec
    end
    setFont(pane.Title, "strong")
    setFont(pane.Subtitle, "body")
    setFont(pane.EmptyText, "body")
    setFont(descriptionText(pane.Description), "body")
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
        Window.Scroll(pane.DescriptionScrollBar)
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
        Window.Scroll(page.frame.ScrollBar)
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
            C.guard(key .. "." .. page.key .. ".detail", stylePane, pageFrame[page.detail])
        end
    end
end

function Lists.Restore()
    E.Off("ADDON_LOADED", onAddonLoaded)
    for row, rec in pairs(state.rows) do
        rec.mode = nil
        for _, part in ipairs({ "line", "tint", "edge", "hover" }) do
            if rec[part] then
                rec[part]:Hide()
            end
        end
        local content = field(row, "Content")
        local highlight = field(content, "BackgroundHighlight")
        if type(highlight) == "table" and type(row.RefreshBackgroundHighlightOpacity) == "function" then
            pcall(row.RefreshBackgroundHighlightOpacity, row) -- the client sets its own highlight again
        end
    end
    for _, rec in pairs(state.bars) do
        if rec.host then
            rec.host:Hide()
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
    for object in pairs(state.fonts) do
        Kit.RestoreFont(object)
    end
    state.fonts = setmetatable({}, weak)
end
