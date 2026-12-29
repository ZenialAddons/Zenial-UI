local ADDON, ns = ...

local C, D, UF, Pixel, Perf = ns.C, ns.D, ns.UF, ns.Pixel, ns.Perf
local Identity = ns.Identity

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
    -- a design family without a portrait (minimal) shows none; the setting stays as it is and acts again under another design
    local art = frame.zuiIdArt
    if art and not art.portrait then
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
    -- a family with an identity has its own shape (Design/Identity.lua): the corner setting stays as it is and acts under the others
    if UF.Family and UF.Family.Identity(frame) then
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
    -- the portrait of a family with an identity has the shape of its recipe
    if UF.Family and UF.Family.Identity(frame) then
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
    if ring ~= "theme" and ring ~= "class" then
        return "off"
    end
    -- the portrait line of a family with an identity needs no round shape
    local geo = frame.zuiGeo
    if (geo and geo.identity) or UF.PortraitShape(frame) == "round" then
        return ring
    end
    return "off"
end

-- The seam: the combo points of the target frame as a row of their own under the health bar (Elements/Combo.lua asks for it while
-- its strip shows), so nothing lies on the health bar. The health bar gives the room; the box of the strip goes into frame.zuiSeam
-- (nil: no seam, the strip lies on the bottom of the health bar as before).
-- - A frame style with a resource: the strip stands between the two bars and uses the gap they have, the health bar gives the
--   rest. It is as wide as both bars are there (their boxes overlap: the ends of a style are cut).
-- - Else (a design, or no resource): the strip takes the lowest rows of the room the health bar had. It keeps inside the form of
--   that bar: the depth of a cut (a style) or the insets of the mask of the recipe (health.seam: near and far end, ref px);
--   without masks (the performance profile) the bars are straight.
local SEAM_REF, SEAM_MIN, SEAM_MARGIN = 4, 3, 1 -- the height of the strip in ref px and at least, the room above and below it
local SEAM_MIN_W = 24

local function placeSeam(frame, box, art)
    frame.zuiSeam = nil
    if not (art and UF.ComboSeam and UF.ComboSeam(frame)) then
        return
    end
    local health, power, hs = box.health, box.power, art.health
    local sx, sy = box.sx or 1, box.sy or 1
    local strip = max(SEAM_MIN, floor(SEAM_REF * sy + 0.5))
    local between = art.zuiStyle ~= nil and power.shown == true
    local give = strip + SEAM_MARGIN
    if between then
        give = max(0, give + SEAM_MARGIN - (box.gap or 0))
    end
    local least = UF.Family and UF.Family.MIN_HEALTH or 4
    local whole = health.h
    if whole - give < least then
        return
    end
    local left, right = health.l, health.l + health.w
    if between then
        left, right = max(left, power.l), math.min(right, power.l + power.w)
    elseif not (Perf and Perf.profile == "performance") then
        local near, far = 0, 0
        if hs.cut then
            local slope = hs.cut * sx / sy
            far = whole * slope
            near = hs.cutBoth and strip * slope or 0
        elseif hs.seam then
            near, far = hs.seam[1] * sx, hs.seam[2] * sx
        end
        near, far = math.ceil(near), math.ceil(far)
        if box.mirror then
            near, far = far, near
        end
        left, right = left + near, right - far
    end
    if right - left < SEAM_MIN_W then
        return
    end
    health.h = whole - give
    local seam = frame.zuiSeamBox or {}
    frame.zuiSeamBox = seam
    seam.l, seam.w, seam.h = left, right - left, strip
    seam.t = between and health.t + health.h + SEAM_MARGIN or health.t + whole - strip
    frame.zuiSeam = seam
    -- the value of the health bar stands in the bar: its box ends with it
    local value = box.value
    local bottom = health.t + health.h
    if value and value.shown and value.t >= health.t and value.t < bottom and value.t + value.h > bottom then
        value.h = bottom - value.t
    end
end

-- Geometry in root units. Bars start after the edge and the portrait on the leading side.
-- The boxes of a frame with an identity (Design/Identity.lua Place) in frame.zuiIdBox, the geometry numbers the other elements read
-- (top, bottom, barLeft, barRight, barWidth, powerH) taken from the health box. The power height the settings ask for counts only
-- when the bar is on and the unit has a resource; the health bar gives way (Place).
local function placeIdentity(frame)
    local cfg, geo = frame.zuiCfg, frame.zuiGeo
    local box = frame.zuiIdBox
    if not box then
        box = {}
        frame.zuiIdBox = box
    end
    local height, want = cfg.powerHeight, 0
    if UF.PowerOn(cfg) and frame.zuiPowerAvail ~= false then
        want = height
    end
    local topFree = Identity.TopFree(frame)
    frame.zuiTopFree = topFree -- what this layout used: the aura module compares it with the current value (Auras restyleTargetFrame)
    local bare = UF.PortraitStyle(frame) == "none"
    -- no portrait: the variant of the recipe without one (art.bare), name and bars take the room of the portrait
    Identity.Place(geo.identity, frame.zuiW, frame.zuiH, geo.mirror, topFree, want, box, bare)
    placeSeam(frame, box, geo.identity)
    if bare then
        UF.Family.DropPortraitBound(frame, geo.identity, box) -- spec 5.4: no portrait, no portrait ornaments
    elseif frame.zuiIdLevelFb then
        frame.zuiIdLevelFb, frame.zuiLevelRGB = nil, nil -- the portrait is back: the level is on its coin again
    end
    local health = box.health
    geo.top = health.t
    geo.bottom = frame.zuiH - (health.t + health.h)
    geo.barLeft = health.l
    geo.barRight = frame.zuiW - (health.l + health.w)
    geo.barWidth = health.w
    geo.powerH = box.power.shown and box.power.h or 0
    geo.twoLine = false
    return box
end

function UF.Geometry(frame)
    local cfg, theme, geo = frame.zuiCfg, ns.Theme, frame.zuiGeo
    local mirror = UF.MirrorOf(frame)
    local side = mirror and "RIGHT" or "LEFT"
    -- the recipe of a design family on this frame (nil: the family look of before, the pill, or none), before everything that asks
    -- for the pill, the medallion or the portrait
    local art, letter
    if UF.Family then
        art, letter = UF.Family.Identity(frame)
    end
    frame.zuiIdArt, frame.zuiIdLetter = art, letter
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
    geo.identity, geo.idLetter = nil, nil
    local style = UF.PortraitStyle(frame)
    if art then
        -- a family with an identity: the plate, the bars and the portrait come from its recipe (Design/Identity.lua). The chrome panels
        -- stay (frame.zuiPanel is still the active one) but are not shown.
        geo.identity, geo.idLetter, geo.mirror = art, letter, mirror
        geo.plated, geo.header, geo.round, geo.medal, geo.design = true, 0, nil, nil, view
        geo.pad, geo.padLeft, geo.padRight = 4, 4, 4
        for _, chrome in pairs(frame.zuiChromes) do
            chrome:SetShown(false)
        end
        local box = placeIdentity(frame)
        geo.portraitW = (style ~= "none" and box.portrait.shown) and box.portrait.w or 0
        geo.portraitInset = 0
        anchorChrome(frame, side, 0)
        return
    end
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
    if ns.Themes.EdgeOn(theme) then
        lead = lead + px(clamp(ns.Themes.EdgeWidth(theme), 1, 4))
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
    local ph = 0
    if UF.PowerOn(cfg) and frame.zuiPowerAvail ~= false then
        ph = height
        if UF.Family then
            ph = UF.Family.PowerRoom(frame, ph) -- a small plated frame: the power bar gives way to the health bar (setting unchanged)
        end
    end
    geo.powerH = ph
    if geo.identity then
        -- a family with an identity: both bars sit in the boxes of the recipe (the power bar may be gone or smaller, Place)
        local box = placeIdentity(frame)
        local health, power = box.health, box.power
        hb:ClearAllPoints()
        hb:SetPoint("TOPLEFT", frame, "TOPLEFT", health.l, -health.t)
        hb:SetSize(health.w, health.h)
        if pb then
            pb:ClearAllPoints()
            if power.shown then
                pb:SetPoint("TOPLEFT", frame, "TOPLEFT", power.l, -power.t)
                pb:SetSize(power.w, power.h)
            end
            pb:SetShown(power.shown)
        end
    else
        frame.zuiSeam = nil -- (no identity: the combo points lie on the bottom of the health bar)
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
    if kind and ns.Themes.EdgeOn(ns.Theme) then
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
    if theme.classColorEdge ~= true or not ns.Themes.EdgeOn(theme) then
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
    if theme.classColorEdge == true and ns.Themes.EdgeOn(theme) and fake.class then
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
