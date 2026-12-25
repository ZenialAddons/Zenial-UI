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

local LEVEL = { overlay = 10, selected = 40, handle = 60, guide = 80, toolbar = 100, info = 130 }
View.LEVEL = LEVEL

local stage, dim, gridFrame, guideFrame, catcher
local info, hovered -- the one info sign and the item under the mouse
local placing, coverDirty -- while refreshNow places every tile, the overlap is worked out once at its end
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

-- Labels on a tile: the title, below it the size, below that "Automatic". Each stands only where it fits whole in the
-- current font; a tile too small for its title shows its outline and a small mark, the info sign tells the rest.
-- The labels stand on a dark plate that is as large as the shown text (PLATE_X/PLATE_Y around it, never beyond the tile):
-- the tile shows the real frame under it ("Gruppenframes" over a member name, "Ziel 240 x 52" over the health values), and
-- only the corner the text needs is covered, so the frame being aligned stays visible.
local INSET_X, INSET_Y, LINE_GAP, MARK, MARK_INSET = 5, 4, 1, 6, 3
local PLATE_X, PLATE_Y, PLATE_ALPHA = 3, 2, 0.86

local function textWidth(fs)
    return fs:GetStringWidth() or 0
end

-- The height of one line: the font size (root units), else what the client measures.
local function lineHeight(fs)
    local _, size = fs:GetFont()
    if type(size) == "number" and size > 0 then
        return size
    end
    return fs:GetStringHeight() or 0
end

-- What shows of the labels: what fits (zuiFit) unless another tile's plate lies over this one (zuiCovered, see updateCover).
-- A covered tile keeps only its mark. Touches a widget only when the state changed.
local function applyLabels(o)
    local f = o.zuiFit
    local text = not o.zuiCovered
    local title, size, auto, plate, mark = o.zuiTitle, o.zuiSize, o.zuiAuto, o.zuiPlate, o.zuiMark
    local showTitle, showSize, showAuto = f.showTitle and text, f.showSize and text, f.showAuto and text
    if f.shownTitle ~= showTitle then
        f.shownTitle = showTitle
        title:SetShown(showTitle)
        plate:SetShown(showTitle)
    end
    if f.shownSize ~= showSize then
        f.shownSize = showSize
        size:SetShown(showSize)
    end
    if f.shownAuto ~= showAuto then
        f.shownAuto = showAuto
        auto:SetShown(showAuto)
    end
    local showMark = not showTitle
    if f.shownMark ~= showMark then
        f.shownMark = showMark
        mark:SetShown(showMark)
    end
end

-- Measures only when a text, the tile size or a font changed (build, resize, theme or font change), not per frame.
-- Returns true when it measured (the plate may have changed).
local function fitLabels(o)
    local rect = o.zuiRect
    if not rect then
        return false
    end
    local title, size, auto = o.zuiTitle, o.zuiSize, o.zuiAuto
    local ew, eh = rect.r - rect.l, rect.t - rect.b
    local tFile, tSize = title:GetFont()
    local sFile, sSize = size:GetFont()
    local aFile, aSize = auto:GetFont()
    local f = o.zuiFit
    if f.w == ew and f.h == eh and f.title == title:GetText() and f.size == size:GetText() and f.auto == o.zuiAutoOn
        and f.tFile == tFile and f.tSize == tSize and f.sFile == sFile and f.sSize == sSize and f.aFile == aFile
        and f.aSize == aSize then
        return false
    end
    f.w, f.h, f.title, f.size, f.auto = ew, eh, title:GetText(), size:GetText(), o.zuiAutoOn
    f.tFile, f.tSize, f.sFile, f.sSize, f.aFile, f.aSize = tFile, tSize, sFile, sSize, aFile, aSize
    local room = ew - 2 * INSET_X
    local bottom = INSET_Y + lineHeight(title)
    local tw = textWidth(title)
    local sw, aw = 0, 0
    local showTitle = tw <= room and bottom <= eh
    local showSize, showAuto = false, false
    if showTitle then
        bottom = bottom + LINE_GAP + lineHeight(size)
        sw = textWidth(size)
        showSize = sw <= room and bottom <= eh
        if showSize and o.zuiAutoOn then
            bottom = bottom + LINE_GAP + lineHeight(auto)
            aw = textWidth(auto)
            showAuto = aw <= room and bottom <= eh
        end
    end
    f.showTitle, f.showSize, f.showAuto = showTitle, showSize, showAuto
    local plate = o.zuiPlate
    local geo = o.zuiPlateGeo
    if not geo then
        geo = {}
        o.zuiPlateGeo = geo
    end
    if showTitle then
        -- the widths measured above: the plate measures nothing of its own
        local w = tw
        local h = lineHeight(title)
        if showSize then
            w = math.max(w, sw)
            h = h + LINE_GAP + lineHeight(size)
        end
        if showAuto then
            w = math.max(w, aw)
            h = h + LINE_GAP + lineHeight(auto)
        end
        local left = INSET_X - PLATE_X
        local top = math.max(0, INSET_Y - PLATE_Y)
        local pw = math.min(w + 2 * PLATE_X, ew - 2 * left)
        local ph = math.min(h + INSET_Y - top + PLATE_Y, eh - top)
        plate:ClearAllPoints()
        plate:SetPoint("TOPLEFT", o, "TOPLEFT", left, -top)
        plate:SetSize(pw, ph)
        geo.left, geo.top, geo.w, geo.h = left, top, pw, ph
    else
        geo.w = nil
    end
    -- the mark is placed always: a tile whose text steps back for another one shows it too
    local mark = o.zuiMark
    local m = math.max(2, math.min(MARK, ew - 2 * MARK_INSET, eh - 2 * MARK_INSET))
    local inset = math.max(0, math.min(MARK_INSET, (ew - m) / 2, (eh - m) / 2))
    mark:SetSize(m, m)
    mark:ClearAllPoints()
    mark:SetPoint("TOPLEFT", o, "TOPLEFT", inset, -inset)
    f.shownTitle, f.shownSize, f.shownAuto, f.shownMark = nil, nil, nil, nil -- the widgets are set again below
    applyLabels(o)
    return true
end

-- Overlapping tiles: where the plate of a tile cuts the plate of one with priority, its title, size, "Automatic" and plate
-- step back and only its mark stays. Priority: chosen tiles, the tile under the mouse, then the order of Layout.Items().
-- Nothing of the tile itself, its frame or its click area changes. Run when a tile, the selection, the hover or a font changed.
local taken, takenCount = {}, 0
local seen = {}

local function consider(o)
    if not o or seen[o] then
        return
    end
    seen[o] = true
    local f, geo = o.zuiFit, o.zuiPlateGeo
    local covered = false
    if o:IsShown() and f.showTitle and geo and geo.w then
        local r = o.zuiRect
        local l = r.l + geo.left
        local t = r.t - geo.top
        local rr, b = l + geo.w, t - geo.h
        for i = 1, takenCount do
            local p = taken[i]
            if l < p.r and p.l < rr and b < p.t and p.b < t then
                covered = true
                break
            end
        end
        if not covered then
            takenCount = takenCount + 1
            local p = taken[takenCount]
            if not p then
                p = {}
                taken[takenCount] = p
            end
            p.l, p.r, p.t, p.b = l, rr, t, b
        end
    end
    if o.zuiCovered ~= covered then
        o.zuiCovered = covered
        applyLabels(o)
    end
end

local function updateCover()
    local items = Layout.Items()
    takenCount = 0
    for k in pairs(seen) do
        seen[k] = nil
    end
    for i = 1, #items do
        local id = items[i].id
        if View.selectedSet[id] then
            consider(overlays[id])
        end
    end
    if hovered then
        consider(overlays[hovered])
    end
    for i = 1, #items do
        consider(overlays[items[i].id])
    end
end

local function styleOverlay(o)
    local selected = View.selectedSet[o.zuiId] == true
    local panel = o.zuiPanel
    local r, g, b = D.color(selected and "accent" or "lineStrong")
    panel:SetBorderColor(r, g, b, selected and 1 or 0.9)
    panel:SetBackgroundAlpha(o.zuiHidden and 0.14 or (selected and 0.5 or 0.3))
    o:SetAlpha(o.zuiHidden and 0.6 or 1)
    o:SetFrameLevel(stage:GetFrameLevel() + (selected and LEVEL.selected or LEVEL.overlay))
    o.zuiTitle:SetTextColor(D.color(selected and "accent" or "text"))
    local pr, pg, pb = D.color("bg")
    o.zuiPlate:SetColorTexture(pr, pg, pb, PLATE_ALPHA)
    o.zuiMark:SetColorTexture(D.color(selected and "accent" or "muted"))
    o.zuiEye:SetShown(o.zuiHidden == true)
end

-- Info sign --------------------------------------------------------------------------------------------------------------------
-- One sign for the whole editor, outside the tile under the mouse (else the single chosen one): full name, size and what
-- places the element. It takes no mouse and changes no tile.

local INFO_PAD_X, INFO_PAD_Y, INFO_GAP, INFO_LINE = 8, 6, 6, 2
local infoKey = {}

local function overlapsOther(o)
    local a = o.zuiRect
    for id, other in pairs(overlays) do
        local b = other.zuiRect
        if id ~= o.zuiId and b and other:IsShown() and a.l < b.r and b.l < a.r and a.b < b.t and b.b < a.t then
            return true
        end
    end
    return false
end

local function ownerText(o)
    if o.zuiAutoOn then
        if o.zuiAutoBy == "menublock" then
            return L("Automatisch · über der Taschenleiste", "Automatic · above the bag bar")
        end
        return L("Automatisch · Smart Layout", "Automatic · Smart Layout")
    end
    local follow = Layout.Attached(o.zuiId)
    local ref = follow and Layout.Item(follow.id)
    if ref then
        return format(L("Angeheftet an %s", "Attached to %s"), ref.spec.title or follow.id)
    end
    return ""
end

-- Where the sign goes: above the tile, else below, else beside it; always inside the screen.
local function infoPlace(rect, bw, bh)
    local env = Geo.env()
    local W, H = env.W, env.H
    local x = math.max(0, math.min(rect.l, W - bw))
    if rect.t + INFO_GAP + bh <= H then
        return x, rect.t + INFO_GAP
    end
    if rect.b - INFO_GAP - bh >= 0 then
        return x, rect.b - INFO_GAP - bh
    end
    local y = math.max(0, math.min(rect.t - bh, H - bh))
    if rect.r + INFO_GAP + bw <= W then
        return rect.r + INFO_GAP, y
    end
    if rect.l - INFO_GAP - bw >= 0 then
        return rect.l - INFO_GAP - bw, y
    end
    return x, math.max(0, H - bh)
end

-- Puts a line of the sign below the ones before it (`y` from the top); an empty line is left out.
local function infoLine(fs, w, y)
    local text = fs:GetText()
    if not text or text == "" then
        fs:Hide()
        return w, y
    end
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", info, "TOPLEFT", INFO_PAD_X, -(y + INFO_LINE))
    fs:Show()
    return math.max(w, textWidth(fs)), y + INFO_LINE + lineHeight(fs)
end

local function infoTarget()
    local id = hovered or View.selected
    local o = id and overlays[id]
    if o and o:IsShown() and o.zuiRect and Layout.Item(id) then
        return o
    end
end

local function updateInfo()
    if not info then
        return
    end
    local o = infoTarget()
    if not o then
        info.zuiFor = nil
        info:Hide()
        return
    end
    local name, size, owner, hint = info.zuiName, info.zuiSizeText, info.zuiOwner, info.zuiHint
    name:SetText(o.zuiTitle:GetText() or o.zuiId)
    size:SetText(o.zuiSize:GetText() or "")
    owner:SetText(ownerText(o))
    hint:SetText(overlapsOther(o) and L("Erneut klicken wählt das Element darunter", "Click again to pick the element below")
        or "")
    local nFile, nSize = name:GetFont()
    local k = infoKey
    if k.name ~= name:GetText() or k.size ~= size:GetText() or k.owner ~= owner:GetText() or k.hint ~= hint:GetText()
        or k.nFile ~= nFile or k.nSize ~= nSize or not k.w then
        k.name, k.size, k.owner, k.hint, k.nFile, k.nSize = name:GetText(), size:GetText(), owner:GetText(), hint:GetText(),
            nFile, nSize
        local w, y = textWidth(name), INFO_PAD_Y + lineHeight(name)
        w, y = infoLine(size, w, y)
        w, y = infoLine(owner, w, y)
        w, y = infoLine(hint, w, y)
        k.w, k.h = Pixel.snap(w + 2 * INFO_PAD_X), Pixel.snap(y + INFO_PAD_Y)
        info:SetSize(k.w, k.h)
    end
    local x, y = infoPlace(o.zuiRect, k.w, k.h)
    info:ClearAllPoints()
    info:SetPoint("BOTTOMLEFT", stage, "BOTTOMLEFT", Pixel.snap(x), Pixel.snap(y))
    info.zuiFor = o.zuiId
    info:Show()
end

-- The item under the mouse (nil when the mouse left it); the sign follows it.
function View.SetHover(id)
    local changed = hovered ~= id
    hovered = id
    if changed then
        updateCover()
    end
    updateInfo()
    if Editor.Toolbar and Editor.Toolbar.Refresh then
        Editor.Toolbar.Refresh() -- the help line follows what is under the mouse
    end
end

function View.Hovered()
    return hovered
end

function View.Info()
    return info
end

-- Ids of the shown tiles that contain the point (root units), in the order of Layout.Items.
function View.HitsAt(x, y)
    local out = {}
    local items = Layout.Items()
    for i = 1, #items do
        local o = overlays[items[i].id]
        local r = o and o.zuiRect
        if r and o:IsShown() and x >= r.l and x <= r.r and y >= r.b and y <= r.t then
            out[#out + 1] = o.zuiId
        end
    end
    return out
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
    -- one point only: the string keeps its whole width, and fitLabels shows it only where it fits
    o.zuiTitle:SetPoint("TOPLEFT", o, "TOPLEFT", INSET_X, -INSET_Y)
    o.zuiTitle:SetText(item.spec.title or id)
    o.zuiFit = {}
    -- the plate under the labels (fitLabels sizes it); its colour follows the palette in styleOverlay
    o.zuiPlate = o:CreateTexture(nil, "ARTWORK")
    o.zuiPlate:Hide()
    -- the mark of a tile too small for its title
    o.zuiMark = o:CreateTexture(nil, "OVERLAY")
    o.zuiMark:Hide()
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
    o.zuiEye:SetScript("OnEnter", function()
        View.SetHover(id)
    end)
    o:SetScript("OnEnter", function()
        View.SetHover(id)
    end)
    o:SetScript("OnLeave", function()
        if hovered == id then
            View.SetHover(nil)
        end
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
    D.register(o, function(self)
        styleOverlay(self)
        if fitLabels(self) then -- the fonts are restyled before the widgets: a new font or font size is measured here
            updateCover()
        end
        if info and info.zuiFor == self.zuiId then
            updateInfo()
        end
    end)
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
    local moved = rect.l ~= l or rect.b ~= b or rect.r ~= l + ew or rect.t ~= b + eh
    rect.l, rect.b, rect.r, rect.t = l, b, l + ew, b + eh
    o.zuiSize:SetText(format("%d × %d", floor(w + 0.5), floor(h + 0.5)))
    o.zuiHidden = st.hidden == true
    o.zuiAutoOn, o.zuiAutoBy = st.auto == true, st.auto and st.autoBy or nil
    local parked = View.bagsOff and View.BAGS[item.id] == true
    moved = moved or o.zuiParked ~= parked
    o.zuiParked = parked
    o:SetShown(not o.zuiParked)
    moved = fitLabels(o) or moved
    styleOverlay(o)
    if moved then
        if placing then
            coverDirty = true
        else
            updateCover()
        end
    end
    if info and (info.zuiFor == item.id or hovered == item.id or View.selected == item.id) then
        updateInfo()
    end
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
    updateCover()
    updateInfo()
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
    -- the info sign: one frame, above the tiles and the toolbar, without mouse
    info = CreateFrame("Frame", "ZenialUIEditorInfo", stage)
    info:SetFrameLevel(stage:GetFrameLevel() + LEVEL.info)
    info:EnableMouse(false)
    D.panel(info, { surface = "raised", shadow = false })
    info.zuiName = D.text(info, "strong", "small")
    info.zuiName:SetWordWrap(false)
    info.zuiName:SetPoint("TOPLEFT", info, "TOPLEFT", INFO_PAD_X, -INFO_PAD_Y)
    info.zuiSizeText = D.text(info, "number", "tiny")
    info.zuiOwner = D.text(info, "body", "tiny")
    info.zuiHint = D.text(info, "body", "tiny")
    for _, fs in ipairs({ info.zuiSizeText, info.zuiOwner, info.zuiHint }) do
        fs:SetWordWrap(false)
        fs:SetTextColor(D.color("muted"))
    end
    info:Hide()
    D.register(info, function(self)
        for _, fs in ipairs({ self.zuiSizeText, self.zuiOwner, self.zuiHint }) do
            fs:SetTextColor(D.color("muted"))
        end
        infoKey.w = nil -- a new font measures anew
        if self:IsShown() then
            updateInfo()
        end
    end)
    stage:SetScript("OnKeyDown", function(self, key)
        Editor.OnKey(self, key)
    end)
    -- closed: nothing is under the mouse any more
    stage:SetScript("OnHide", function()
        hovered = nil
        info.zuiFor = nil
        info:Hide()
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
    placed.auto, placed.autoBy = st.auto, st.autoBy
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
    placing, coverDirty = true, false
    for i = 1, #items do
        local item = items[i]
        if not (dragged and dragged(item.id)) then
            View.Place(item, shownState(item.id, env))
        end
    end
    placing = false
    if coverDirty then
        updateCover()
    end
    drawGrid()
    drawCanvas()
    placeHandles()
    View.DrawLinks()
    updateInfo()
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
