local ADDON, ns = ...

local C, D, UF, Pixel, Perf = ns.C, ns.D, ns.UF, ns.Pixel, ns.Perf

local UnitClass, UnitIsPlayer = UnitClass, UnitIsPlayer
local floor, max = math.floor, math.max
local px = Pixel.px
local secret = C.secret

-- The shared body of every unit frame: the panel with the accent edge, the geometry the elements anchor to,
-- the layer for texts and icons, and the placement of the health and power bars.
local PAD = 3

local function clamp(v, lo, hi)
    if type(v) ~= "number" then
        return lo
    end
    return v < lo and lo or (v > hi and hi or v)
end

function UF.CreateChrome(frame)
    frame.zuiChromes = {}
end

-- One panel per edge side: the edge cannot move, so a mirrored frame uses the other panel. `cfg.shadow = false` leaves
-- the drop shadow out (the group frames: many frames close together); every other frame keeps it.
local function chromeFor(frame, side)
    local chrome = frame.zuiChromes[side]
    if not chrome then
        chrome = CreateFrame("Frame", nil, frame)
        chrome:SetAllPoints(frame)
        chrome:SetFrameLevel(frame:GetFrameLevel())
        D.panel(chrome, { edge = side, shadow = frame.zuiCfg.shadow })
        frame.zuiChromes[side] = chrome
    end
    return chrome
end

-- Above the bars: the frame that carries texts, icons and overlays.
function UF.TextLayer(frame)
    local layer = frame.zuiText
    if not layer then
        layer = CreateFrame("Frame", nil, frame)
        layer:SetAllPoints(frame)
        layer:SetFrameLevel(frame:GetFrameLevel() + 20)
        frame.zuiText = layer
    end
    return layer
end

-- "none" | "class" | "face" | "model" for this frame. The performance profile turns a model into the class icon.
function UF.PortraitStyle(frame)
    local style = frame.zuiCfg.portrait
    if style == "theme" or style == nil then
        style = ns.Theme.portrait
    end
    if style ~= "class" and style ~= "face" and style ~= "model" then
        return "none"
    end
    if style == "model" and Perf.profile == "performance" then
        return "class"
    end
    return style
end

-- "square" | "round": the theme-wide portrait shape. Round masks the class icon and the 2D portrait only; the 3D model
-- stays square (Portrait.lua draws the round look only while the model is not shown). Without a portrait: square.
function UF.PortraitShape(frame)
    if ns.Theme.portraitShape == "round" and UF.PortraitStyle(frame) ~= "none" then
        return "round"
    end
    return "square"
end

-- The pill look of the whole frame (theme.corner = rounded, the setting "Corners"): bars, fill and outline in pill shape
-- (Pill.lua). Metrics of the look, or nil: other corners, the performance level (always square), group frames (their
-- look stays) and clients that cannot mask a bar.
function UF.PillFrame(frame)
    local corner = ns.Theme.corner
    if type(corner) ~= "number" or corner <= 4 or Perf.k.corners ~= true or frame.zuiOwner == "groupframes" then
        return nil
    end
    return UF.Pill.Metrics(frame)
end

-- The medallion (theme.portraitShape = round): the portrait as a disc on the outer end of the frame that always reaches
-- a little over the frame edge. Metrics of the look, or nil: square shape, no portrait, the 3D model (stays square at
-- its place) and group frames.
function UF.Medallion(frame)
    local style = UF.PortraitStyle(frame)
    if ns.Theme.portraitShape ~= "round" or style == "none" or style == "model" or frame.zuiOwner == "groupframes" then
        return nil
    end
    -- a family plate: a disc of the height of the frame, flush with the frame, the bars run under its inner side
    if UF.Family and UF.PillFrame(frame) == nil then
        local view = UF.Family.View(frame)
        if view and view.family ~= "modern" then
            return { diameter = frame.zuiH, overlap = UF.Family.OVERLAP }
        end
    end
    -- beside the pill the medallion is a little larger than the frame and sits deeper over the pill end, so the two
    -- read as one piece; beside rectangular bars it stays as it was
    local pill = UF.PillFrame(frame) ~= nil
    local diameter = pill and frame.zuiH + 2 or frame.zuiH - 2
    return { diameter = diameter, overlap = max(4, floor(diameter * (pill and 0.3 or 0.2) + 0.5)) }
end

-- The chrome panels cover the whole frame, or only the part beside the medallion.
local function anchorChrome(frame, side, inset)
    local key = side .. inset
    for _, chrome in pairs(frame.zuiChromes) do
        if chrome.zuiInset ~= key then
            chrome.zuiInset = key
            chrome:ClearAllPoints()
            if inset > 0 then
                chrome:SetPoint("TOPLEFT", frame, "TOPLEFT", side == "RIGHT" and 0 or inset, 0)
                chrome:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", side == "RIGHT" and -inset or 0, 0)
            else
                chrome:SetAllPoints(frame)
            end
        end
    end
end

-- "off" | "theme" | "class": the theme-wide ring around a round portrait.
function UF.PortraitRing(frame)
    local ring = ns.Theme.portraitRing
    if (ring == "theme" or ring == "class") and UF.PortraitShape(frame) == "round" then
        return ring
    end
    return "off"
end

-- Geometry in root units. Bars start after the edge and the portrait on the leading side.
function UF.Geometry(frame)
    local cfg, theme, geo = frame.zuiCfg, ns.Theme, frame.zuiGeo
    local mirror = cfg.mirror == true
    local side = mirror and "RIGHT" or "LEFT"
    local pill, medal = UF.PillFrame(frame), UF.Medallion(frame)
    local view = UF.Family and UF.Family.View(frame) -- modern / classic on player, target, target of target; else nil
    for name, chrome in pairs(frame.zuiChromes) do
        chrome:SetShown(name == side)
    end
    local active = chromeFor(frame, side)
    active:Show()
    -- the pill look: the chrome body gives way to the pill panel of Pill.lua (which takes the edge colour as outline)
    for _, chrome in pairs(frame.zuiChromes) do
        chrome.zuiPanel:SetBodyShown(not pill)
    end
    frame.zuiPanel = pill and frame.zuiPill.zuiPanel or active.zuiPanel
    frame.zuiEdgeColored = nil
    frame.zuiPanel:SetEdgeColor(nil)
    geo.mirror = mirror
    geo.twoLine = frame.zuiH >= 40
    geo.round, geo.medal, geo.design = pill, medal, view
    geo.plated, geo.header, geo.headCut, geo.inset, geo.portraitTop, geo.padLeft, geo.padRight = nil, nil, nil, nil, nil, nil, nil
    local style = UF.PortraitStyle(frame)
    if pill then
        -- bars in a pill; the medallion reaches over the pill end, a square portrait stands beside the pill
        local block = frame.zuiH - 2 * pill.inset
        local portrait = medal and medal.diameter or (style ~= "none" and block or 0)
        geo.pad = pill.pad + (medal and medal.overlap or 0)
        geo.top, geo.bottom = pill.inset, pill.inset
        geo.portraitW, geo.portraitInset = portrait, 1
        local outer = 1
        if medal then
            outer = 1 + portrait - medal.overlap
        elseif portrait > 0 then
            outer = 1 + portrait + 2
        end
        geo.barLeft, geo.barRight = mirror and 1 or outer, mirror and outer or 1
        geo.barWidth = frame.zuiW - geo.barLeft - geo.barRight
        anchorChrome(frame, side, 0)
        return
    end

    if view and view.family ~= "modern" then
        -- a family plate: content area inside the edge, head row, divider or socket (Family.lua)
        local inset = UF.Family.Geometry(frame, view, style, medal, mirror)
        if inset then
            anchorChrome(frame, side, inset)
            return
        end
    end
    local lead = PAD
    if theme.edge == true then
        lead = lead + px(clamp(theme.edgeWidth, 1, 4))
    end
    if medal then
        -- rectangular bars, the medallion on the outer end reaches over the frame edge; the panel starts beside it
        local portrait = medal.diameter
        local inset = 1 + portrait - medal.overlap
        geo.pad = 4 + max(0, medal.overlap - lead)
        geo.top, geo.bottom = PAD, PAD
        geo.portraitW, geo.portraitInset = portrait, 1
        geo.barLeft, geo.barRight = mirror and PAD or inset + lead, mirror and inset + lead or PAD
        geo.barWidth = frame.zuiW - geo.barLeft - geo.barRight
        anchorChrome(frame, side, inset)
        return
    end
    geo.pad = 4
    anchorChrome(frame, side, 0)
    local portrait = style ~= "none" and (frame.zuiH - 2 * PAD) or 0
    geo.top, geo.bottom = PAD, PAD
    geo.portraitW = portrait
    geo.portraitInset = mirror and PAD or lead
    local gap = portrait > 0 and (view and view.params.joinGap or PAD) or 0
    geo.barLeft = (mirror and PAD or lead) + (mirror and 0 or portrait + gap)
    geo.barRight = (mirror and lead or PAD) + (mirror and portrait + gap or 0)
    geo.barWidth = frame.zuiW - geo.barLeft - geo.barRight
end

-- One-line frames: the width of the name and the room the level takes in front of it. The raid marker follows them.
function UF.NameRoom(frame)
    local level = frame.zuiLevelOn and 26 or 0
    local badge = UF.Class and UF.Class.Room(frame) or 0
    return math.max((frame.zuiGeo.barWidth - 2 * (frame.zuiGeo.pad or 4)) * 0.55 - level - badge, 20), level
end

-- Places the bars (the power bar disappears when the unit has no power) and lets the elements follow.
function UF.LayoutBars(frame)
    local hb, pb, geo, cfg = frame.zuiHealth, frame.zuiPower, frame.zuiGeo, frame.zuiCfg
    if not hb then
        return
    end
    local height = cfg.powerHeight
    local power = cfg.power
    local ph = 0
    if power and power.enabled and type(height) == "number" and height > 0 and frame.zuiPowerAvail ~= false then
        ph = height
        if UF.Family then
            ph = UF.Family.PowerRoom(frame, ph) -- a small plated frame: the power bar gives way to the health bar (setting unchanged)
        end
    end
    geo.powerH = ph
    -- two text lines need a health bar of at least 30; a 40 high frame with a power bar has one line
    local healthH = frame.zuiH - geo.top - geo.bottom - (ph > 0 and ph + px(1) or 0)
    geo.twoLine = frame.zuiH >= 40 and healthH >= 30
    hb:ClearAllPoints()
    hb:SetPoint("TOPLEFT", frame, "TOPLEFT", geo.barLeft, -geo.top)
    hb:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -geo.barRight, geo.bottom + (ph > 0 and ph + px(1) or 0))
    if pb then
        pb:ClearAllPoints()
        if ph > 0 then
            pb:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", geo.barLeft, geo.bottom)
            pb:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -geo.barRight, geo.bottom)
            pb:SetHeight(ph)
        end
        pb:SetShown(ph > 0)
    end
    if UF.Pill then
        UF.Pill.Layout(frame) -- before the elements: the bars of the round look carry the mask they add to
    end
    local elements = frame.zuiElements
    for i = 1, #elements do
        if elements[i].Layout then
            elements[i].Layout(frame)
        end
    end
    if UF.Family then
        UF.Family.Layout(frame) -- the frame family's decoration (children only, no click area of its own)
    end
end

-- Edge in class colour when the theme asks for it and the class is readable; otherwise the accent.
local function setEdge(frame, r, g, b)
    local p = frame.zuiPanel
    if not p then
        return
    end
    if r then
        if frame.zuiEdgeColored ~= r + g * 3 + b * 7 then
            frame.zuiEdgeColored = r + g * 3 + b * 7
            p:SetEdgeColor(r, g, b)
        end
    elseif frame.zuiEdgeColored then
        frame.zuiEdgeColored = nil
        p:SetEdgeColor(nil)
    end
end

-- Elite, rare and boss units: the edge takes the classification colour (before the class colour, which only players have).
local function classEdge(frame)
    local kind = frame.zuiClassKind
    if kind and ns.Theme.edge == true then
        setEdge(frame, UF.Class.Colors(kind))
        return true
    end
    return false
end

local function updateChrome(frame)
    local theme = ns.Theme
    if classEdge(frame) then
        return
    end
    if theme.classColorEdge ~= true or theme.edge ~= true then
        setEdge(frame, nil)
        return
    end
    local unit = frame.unit
    local _, class = UnitClass(unit)
    if not secret(class) and class and UnitIsPlayer(unit) then
        setEdge(frame, D.classColor(class))
    else
        setEdge(frame, nil)
    end
end

-- The edge again, for the real unit or the preview that the frame shows.
function UF.RefreshEdge(frame)
    if frame.zuiPreview then
        UF.UpdateChromePreview(frame, frame.zuiPreview)
    else
        UF.UpdateChrome(frame)
    end
end

local function updateChromePreview(frame, fake)
    local theme = ns.Theme
    if classEdge(frame) then
        return
    end
    if theme.classColorEdge == true and theme.edge == true and fake.class then
        setEdge(frame, D.classColor(fake.class))
    else
        setEdge(frame, nil)
    end
end

-- The edge colour; a family plate takes it on its inner line and divider as well (Family.PaintLine).
function UF.UpdateChrome(frame)
    updateChrome(frame)
    if UF.Family then
        UF.Family.PaintLine(frame)
    end
end

function UF.UpdateChromePreview(frame, fake)
    updateChromePreview(frame, fake)
    if UF.Family then
        UF.Family.PaintLine(frame)
    end
end
