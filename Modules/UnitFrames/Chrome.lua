local ADDON, ns = ...

local C, D, UF, Pixel, Perf = ns.C, ns.D, ns.UF, ns.Pixel, ns.Perf

local UnitClass, UnitIsPlayer = UnitClass, UnitIsPlayer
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
    for name, chrome in pairs(frame.zuiChromes) do
        chrome:SetShown(name == side)
    end
    local active = chromeFor(frame, side)
    active:Show()
    frame.zuiPanel = active.zuiPanel
    frame.zuiEdgeColored = nil
    frame.zuiPanel:SetEdgeColor(nil)

    local lead = PAD
    if theme.edge == true then
        lead = lead + px(clamp(theme.edgeWidth, 1, 4))
    end
    local portrait = UF.PortraitStyle(frame) ~= "none" and (frame.zuiH - 2 * PAD) or 0
    geo.mirror = mirror
    geo.twoLine = frame.zuiH >= 40
    geo.top, geo.bottom = PAD, PAD
    geo.portraitW = portrait
    geo.portraitInset = mirror and PAD or lead
    local gap = portrait > 0 and PAD or 0
    geo.barLeft = (mirror and PAD or lead) + (mirror and 0 or portrait + gap)
    geo.barRight = (mirror and lead or PAD) + (mirror and portrait + gap or 0)
    geo.barWidth = frame.zuiW - geo.barLeft - geo.barRight
end

-- One-line frames: the width of the name and the room the level takes in front of it. The raid marker follows them.
function UF.NameRoom(frame)
    local level = frame.zuiLevelOn and 26 or 0
    local badge = UF.Class and UF.Class.Room(frame) or 0
    return math.max((frame.zuiGeo.barWidth - 8) * 0.55 - level - badge, 20), level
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
    local elements = frame.zuiElements
    for i = 1, #elements do
        if elements[i].Layout then
            elements[i].Layout(frame)
        end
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

function UF.UpdateChrome(frame)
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

function UF.UpdateChromePreview(frame, fake)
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
