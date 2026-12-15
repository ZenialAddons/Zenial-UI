local ADDON, ns = ...

local D, L, Layout, Pixel = ns.D, ns.L, ns.Layout, ns.Pixel
local Editor = ns.Editor
local Geo = Editor.Geo

local floor, abs = math.floor, math.abs
local format = string.format

-- The visible part of the layout editor: a stage over the whole root with one mover overlay per layout item,
-- resize handles for the selected item, the grid and the snap guides. Built on the first Open, not at load.
local View = { gridOn = false, spacing = 8, selected = nil, selectedSet = {}, bagsOff = false }
-- the large windows the toolbar can put out of the way while the rest is arranged (this session, like grid and snapping)
View.BAGS = { bags = true, bank = true }
Editor.View = View

local LEVEL = { overlay = 10, selected = 40, handle = 60, guide = 80, toolbar = 100 }
View.LEVEL = LEVEL

local stage, dim, gridFrame, guideFrame, catcher
local overlays = {}
local links, linksShown = {}, 0
local gridLines, guideX, guideY = {}, {}, {}
local gridShown, guideShownX, guideShownY = 0, 0, 0
local canvasLines = {}
local handles = {}

function View.Stage()
    return stage
end

function View.Overlay(id)
    return overlays[id]
end

-- Hairlines ------------------------------------------------------------------------------------------------------------

local function restyleLine(t)
    local r, g, b = D.color(t.zuiKey)
    t:SetColorTexture(r, g, b, t.zuiAlpha)
    if t.zuiVertical then
        t:SetWidth(Pixel.px(1))
    else
        t:SetHeight(Pixel.px(1))
    end
end

local function newLine(parent, vertical, key, alpha)
    local t = parent:CreateTexture(nil, "BORDER")
    if t.SetSnapToPixelGrid then
        t:SetSnapToPixelGrid(true)
        t:SetTexelSnappingBias(0)
    end
    t.zuiVertical, t.zuiKey, t.zuiAlpha = vertical, key, alpha
    D.register(t, restyleLine)
    restyleLine(t)
    return t
end

local function placeLine(t, position)
    t:ClearAllPoints()
    if t.zuiVertical then
        t:SetPoint("TOPLEFT", stage, "TOPLEFT", position, 0)
        t:SetPoint("BOTTOMLEFT", stage, "BOTTOMLEFT", position, 0)
    else
        t:SetPoint("BOTTOMLEFT", stage, "BOTTOMLEFT", 0, position)
        t:SetPoint("BOTTOMRIGHT", stage, "BOTTOMRIGHT", 0, position)
    end
    t.zuiPosition = position
    t:Show()
end

-- Grid --------------------------------------------------------------------------------------------------------------------

local function gridLine(index, vertical, key, alpha)
    local t = gridLines[index]
    if not t then
        t = newLine(gridFrame, vertical, key, alpha)
        gridLines[index] = t
    end
    if t.zuiVertical ~= vertical or t.zuiKey ~= key or t.zuiAlpha ~= alpha then
        t.zuiVertical, t.zuiKey, t.zuiAlpha = vertical, key, alpha
        t:SetWidth(0)
        t:SetHeight(0)
        restyleLine(t)
    end
    return t
end

local function drawGrid()
    local used = 0
    if View.gridOn then
        local env = Geo.env()
        local step = View.spacing * Geo.gridStride(env, View.spacing)
        local W, H = env.W, env.H
        for _, vertical in ipairs({ true, false }) do
            local limit = vertical and W or H
            local centre = limit / 2
            local i = 1
            while i * step < limit do
                local position = i * step
                if abs(position - centre) > 0.01 then
                    used = used + 1
                    placeLine(gridLine(used, vertical, "lineStrong", 0.45), Pixel.snap(position))
                end
                i = i + 1
            end
            used = used + 1
            placeLine(gridLine(used, vertical, "muted", 0.55), Pixel.snap(centre))
        end
    end
    for i = used + 1, gridShown do
        gridLines[i]:Hide()
    end
    gridShown = used
end

function View.SetGrid(on, spacing)
    View.gridOn = on == true
    if spacing then
        View.spacing = spacing
    end
    if stage then
        drawGrid()
    end
end

-- The canvas edges are drawn when the HUD canvas is narrower than the screen.
local function drawCanvas()
    local env = Geo.env()
    local left, width = Geo.frame("hud", env)
    local wide = env.W - width > 1
    for i = 1, 2 do
        local t = canvasLines[i]
        if wide then
            placeLine(t, Pixel.snap(i == 1 and left or left + width))
        else
            t:Hide()
        end
    end
end

-- Guides ----------------------------------------------------------------------------------------------------------------------

local function showGuides(pool, list, shown, vertical)
    local count = 0
    if list then
        for i = 1, #list do
            count = count + 1
            local t = pool[count]
            if not t then
                t = newLine(guideFrame, vertical, "accent", 0.9)
                pool[count] = t
            end
            placeLine(t, Pixel.snap(list[i]))
        end
    end
    for i = count + 1, shown do
        pool[i]:Hide()
    end
    return count
end

-- Accent hairlines across the screen for the active snap lines (lists of root-unit positions or nil).
function View.ShowGuides(gx, gy)
    if not stage then
        return
    end
    guideShownX = showGuides(guideX, gx, guideShownX, true)
    guideShownY = showGuides(guideY, gy, guideShownY, false)
end

function View.HideGuides()
    View.ShowGuides(nil, nil)
end

-- Overlays ---------------------------------------------------------------------------------------------------------------------

local function styleOverlay(o)
    local selected = View.selectedSet[o.zuiId] == true
    local panel = o.zuiPanel
    local r, g, b = D.color(selected and "accent" or "lineStrong")
    panel:SetBorderColor(r, g, b, selected and 1 or 0.9)
    panel:SetBackgroundAlpha(o.zuiHidden and 0.14 or (selected and 0.5 or 0.3))
    o:SetAlpha(o.zuiHidden and 0.6 or 1)
    o:SetFrameLevel(stage:GetFrameLevel() + (selected and LEVEL.selected or LEVEL.overlay))
    o.zuiTitle:SetTextColor(D.color(selected and "accent" or "text"))
    o.zuiEye:SetShown(o.zuiHidden == true)
end

local function createOverlay(item)
    local id = item.id
    local o = CreateFrame("Frame", "ZenialUIEditorOverlay_" .. id, stage)
    o.zuiId = id
    o:EnableMouse(true)
    o:EnableMouseWheel(true)
    o:SetFrameLevel(stage:GetFrameLevel() + LEVEL.overlay)
    o.zuiPanel = D.panel(o, { surface = "raised", shadow = false })
    o.zuiTitle = D.text(o, "strong", "small")
    o.zuiTitle:SetJustifyH("LEFT")
    o.zuiTitle:SetWordWrap(false)
    o.zuiTitle:SetPoint("TOPLEFT", o, "TOPLEFT", 5, -4)
    o.zuiTitle:SetPoint("TOPRIGHT", o, "TOPRIGHT", -5, -4)
    o.zuiTitle:SetText(item.spec.title or id)
    o.zuiSize = D.text(o, "number", "tiny")
    o.zuiSize:SetJustifyH("LEFT")
    o.zuiSize:SetTextColor(D.color("muted"))
    o.zuiSize:SetPoint("TOPLEFT", o.zuiTitle, "BOTTOMLEFT", 0, -1)
    -- a member of the smart column: the column places it, dragging does nothing
    o.zuiAuto = D.text(o, "body", "tiny")
    o.zuiAuto:SetJustifyH("LEFT")
    o.zuiAuto:SetTextColor(D.color("muted"))
    o.zuiAuto:SetPoint("TOPLEFT", o.zuiSize, "BOTTOMLEFT", 0, -1)
    o.zuiAuto:SetText(L("Automatisch", "Automatic"))
    o.zuiAuto:Hide()
    o.zuiEye = CreateFrame("Button", nil, o)
    o.zuiEye:SetSize(22, 22)
    o.zuiEye:SetPoint("CENTER", o, "CENTER", 0, 0)
    o.zuiEye:SetFrameLevel(o:GetFrameLevel() + 2)
    local icon = o.zuiEye:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints(o.zuiEye)
    D.setIcon(icon, "eyeoff")
    icon:SetVertexColor(D.color("muted"))
    o.zuiEye:SetScript("OnClick", function()
        Editor.OnEye(id)
    end)
    o:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then
            Editor.OnOverlayDown(id)
        elseif button == "RightButton" then
            Editor.OnOverlayRightDown(id)
        end
    end)
    o:SetScript("OnMouseUp", function()
        Editor.OnMouseUp()
    end)
    o:SetScript("OnMouseWheel", function(_, delta)
        Editor.OnWheel(id, delta)
    end)
    D.register(o, styleOverlay)
    overlays[id] = o
    return o
end

-- Puts the overlay of `item` where Layout.Apply puts the holder for the state `st` (point, anchor, x, y, w, h,
-- scale, hidden). The geometry comes from the layout data, never from the holder.
function View.Place(item, st)
    local o = overlays[item.id] or createOverlay(item)
    local title = item.spec.title or item.id
    if o.zuiTitle:GetText() ~= title then
        o.zuiTitle:SetText(title) -- an element of another addon can get a new name
    end
    local l, b, ew, eh, _, _, w, h = Geo.resolve(item, st, Geo.env())
    o:ClearAllPoints()
    o:SetPoint("BOTTOMLEFT", stage, "BOTTOMLEFT", l, b)
    o:SetSize(ew, eh)
    local rect = o.zuiRect
    if not rect then
        rect = {}
        o.zuiRect = rect
    end
    rect.l, rect.b, rect.r, rect.t = l, b, l + ew, b + eh
    o.zuiSize:SetText(format("%d × %d", floor(w + 0.5), floor(h + 0.5)))
    o.zuiHidden = st.hidden == true
    o.zuiAuto:SetShown(st.auto == true)
    o.zuiParked = View.bagsOff and View.BAGS[item.id] == true
    o:SetShown(not o.zuiParked)
    styleOverlay(o)
    return o
end

-- Rectangles { l, b, r, t } of the visible items except `except` (an id, or a set { [id] = true }), for snapping.
function View.Rects(except)
    local out = {}
    local items = Layout.Items()
    for i = 1, #items do
        local o = overlays[items[i].id]
        local skip = o and (type(except) == "table" and except[o.zuiId] or o.zuiId == except)
        if o and not skip and not o.zuiHidden and not o.zuiParked and o.zuiRect then
            out[#out + 1] = o.zuiRect
        end
    end
    return out
end

-- Handles --------------------------------------------------------------------------------------------------------------------

local function createHandles()
    local specs = {
        { kind = "right", w = 6, h = 28, point = "RIGHT" },
        { kind = "bottom", w = 28, h = 6, point = "BOTTOM" },
        { kind = "corner", w = 12, h = 12, point = "BOTTOMRIGHT" },
    }
    for i = 1, #specs do
        local spec = specs[i]
        local f = CreateFrame("Frame", nil, stage)
        f:SetSize(spec.w, spec.h)
        f:EnableMouse(true)
        f:SetFrameLevel(stage:GetFrameLevel() + LEVEL.handle)
        f.zuiFill = f:CreateTexture(nil, "OVERLAY")
        f.zuiFill:SetAllPoints(f)
        f.zuiFill:SetColorTexture(D.color("accent"))
        D.register(f, function(self)
            self.zuiFill:SetColorTexture(D.color("accent"))
        end)
        f.zuiKind, f.zuiPoint = spec.kind, spec.point
        f:SetScript("OnMouseDown", function(_, button)
            if button == "LeftButton" then
                Editor.OnHandleDown(spec.kind)
            end
        end)
        f:SetScript("OnMouseUp", function()
            Editor.OnMouseUp()
        end)
        f:Hide()
        handles[#handles + 1] = f
    end
end

local function placeHandles()
    local o = View.selected and overlays[View.selected]
    local item = View.selected and Layout.Item(View.selected)
    local show = o ~= nil and item.spec.resizable == true
    for i = 1, #handles do
        local f = handles[i]
        f:ClearAllPoints()
        if show then
            f:SetPoint("CENTER", o, f.zuiPoint, 0, 0)
        end
        f:SetShown(show)
    end
end

-- `ids` is the list of the chosen items; handles show for a single one.
function View.SetSelection(ids)
    local set = {}
    for i = 1, #ids do
        set[ids[i]] = true
    end
    local previous = View.selectedSet
    View.selectedSet = set
    View.selected = #ids == 1 and ids[1] or nil
    for id in pairs(previous) do
        if overlays[id] then
            styleOverlay(overlays[id])
        end
    end
    for id in pairs(set) do
        if overlays[id] then
            styleOverlay(overlays[id])
        end
    end
    placeHandles()
    View.DrawLinks()
    View.SetCatcher(#ids > 0)
end

function View.SetSelected(id)
    View.SetSelection(id and { id } or {})
end

-- The layer under the overlays that takes a click on empty space while something is chosen.
function View.SetCatcher(on)
    if catcher then
        catcher:SetShown(on == true)
    end
end

function View.Catcher()
    return catcher
end


-- Links ------------------------------------------------------------------------------------------------------------------

local function restyleLink(t)
    local r, g, b = D.color("accent")
    t:SetColorTexture(r, g, b, 0.55)
end

local function link(index)
    local l = links[index]
    if not l then
        l = {}
        for _, key in ipairs({ "h", "v" }) do
            local t = guideFrame:CreateTexture(nil, "BORDER")
            D.register(t, restyleLink)
            restyleLink(t)
            l[key] = t
        end
        links[index] = l
    end
    return l
end

local function pointOf(rect, point)
    local fx, fy = Layout.FX[point], Layout.FY[point]
    return rect.l + fx * (rect.r - rect.l), rect.b + fy * (rect.t - rect.b)
end

local function segment(t, l, b, w, h)
    t:ClearAllPoints()
    t:SetPoint("BOTTOMLEFT", stage, "BOTTOMLEFT", l, b)
    t:SetSize(math.max(w, Pixel.px(1)), math.max(h, Pixel.px(1)))
    t:Show()
end

-- A thin line from the attach point of an attached item to the point it is attached to, while either is chosen.
function View.DrawLinks()
    if not stage then
        return
    end
    local used = 0
    local items = Layout.Items()
    for i = 1, #items do
        local id = items[i].id
        local follow = Layout.Attached(id)
        local own = follow and overlays[id]
        local ref = follow and overlays[follow.id]
        if own and ref and own.zuiRect and ref.zuiRect and (View.selectedSet[id] or View.selectedSet[follow.id]) then
            local x1, y1 = pointOf(own.zuiRect, follow.fp)
            local x2, y2 = pointOf(ref.zuiRect, follow.lp)
            used = used + 1
            local l = link(used)
            segment(l.h, math.min(x1, x2), y1, math.abs(x2 - x1), 0)
            segment(l.v, x2, math.min(y1, y2), 0, math.abs(y2 - y1))
        end
    end
    for i = used + 1, linksShown do
        links[i].h:Hide()
        links[i].v:Hide()
    end
    linksShown = used
end

-- Stage ------------------------------------------------------------------------------------------------------------------------

function View.Build()
    if stage then
        return stage
    end
    stage = CreateFrame("Frame", "ZenialUIEditor", ns.Root)
    stage:SetAllPoints(ns.Root)
    stage:SetFrameStrata("FULLSCREEN_DIALOG")
    stage:SetFrameLevel(1)
    stage:Hide()
    dim = stage:CreateTexture(nil, "BACKGROUND")
    dim:SetAllPoints(stage)
    dim:SetColorTexture(D.color("black"))
    dim:SetAlpha(0.28)
    gridFrame = CreateFrame("Frame", nil, stage)
    gridFrame:SetAllPoints(stage)
    gridFrame:SetFrameLevel(2)
    guideFrame = CreateFrame("Frame", nil, stage)
    guideFrame:SetAllPoints(stage)
    guideFrame:SetFrameLevel(LEVEL.guide)
    for i = 1, 2 do
        canvasLines[i] = newLine(gridFrame, true, "accent", 0.3)
    end
    -- takes a click on empty space (the stage itself lets the game through) while something is chosen
    catcher = CreateFrame("Button", nil, stage)
    catcher:SetAllPoints(stage)
    catcher:SetFrameLevel(stage:GetFrameLevel() + 3)
    catcher:EnableMouse(true)
    catcher:Hide()
    catcher:SetScript("OnMouseDown", function()
        Editor.OnEmptyClick()
    end)
    createHandles()
    stage:SetScript("OnKeyDown", function(self, key)
        Editor.OnKey(self, key)
    end)
    return stage
end

-- The place a member of the smart column really has: the column's state (place and scale) instead of the stored one.
local placed = {}
local function shownState(id, env)
    local st = Layout.State(id, env)
    -- buffs and debuffs that stepped aside have a state but are no members: the tile stands where the element stands
    local auto = Layout.AutoState(id, env)
    if not auto then
        return st
    end
    placed.point, placed.anchor, placed.x, placed.y = auto.point, auto.anchor, auto.x, auto.y
    placed.w, placed.h, placed.scale, placed.hidden = auto.w, auto.h, auto.scale, st.hidden
    placed.auto = st.auto
    return placed
end

-- Creates missing overlays and places every overlay (except the one being dragged) from the layout data; a member of the
-- smart column where the column puts it, so the tile covers the element and snapping uses its real place.
local function refreshNow()
    local items = Layout.Items()
    for id, o in pairs(overlays) do
        if not Layout.Item(id) then
            o:Hide()
        end
    end
    local dragged = Editor.IsDragged
    local env = Geo.env()
    for i = 1, #items do
        local item = items[i]
        if not (dragged and dragged(item.id)) then
            View.Place(item, shownState(item.id, env))
        end
    end
    drawGrid()
    drawCanvas()
    placeHandles()
    View.DrawLinks()
end

function View.Refresh()
    if not stage then
        return
    end
    local stack = ns.Stack
    if stack and stack.Batch then
        return stack.Batch(refreshNow)
    end
    return refreshNow()
end

-- Counts and positions for the tests and the status line: grid lines shown, the guide positions.
function View.Stats()
    local gx, gy = {}, {}
    for i = 1, guideShownX do
        gx[i] = guideX[i].zuiPosition
    end
    for i = 1, guideShownY do
        gy[i] = guideY[i].zuiPosition
    end
    return { gridLines = gridShown, guidesX = gx, guidesY = gy, links = linksShown, overlays = (function()
        local n = 0
        for _ in pairs(overlays) do
            n = n + 1
        end
        return n
    end)() }
end
