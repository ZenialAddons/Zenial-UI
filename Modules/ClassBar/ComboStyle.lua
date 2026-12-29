local ADDON, ns = ...

local C, D, Pixel, Anim, L = ns.C, ns.D, ns.Pixel, ns.Anim, ns.L

-- The drawing of combo points in six styles, shared by the class bar (ClassBar/Combo.lua, its settings preview), the target frame
-- (UnitFrames/Elements/Combo.lua) and the plate part "comboPoints" (Nameplates/Widgets/Combo.lua). The count may be a secret value
-- in combat, so no style ever reads it: it goes straight into the client's sinks.
--   orbs       one ball per combo point: a status bar from i-1 to i with a shaded ball, a second one with the gloss over it
--   segments   one status bar with dividers inside a dark channel (the bar the class bar always had)
--   dots       one round flat point per combo point (a status bar from i-1 to i, so the client fills it)
--   diamonds   the same with a diamond
--   bars       the same with a short stroke
--   digit      the count as a big bold number (SetFormattedText)
-- Every point sits on a dark silhouette (the edge) with the empty colour inside, so it reads on a light and on a dark ground.
-- The maximum is a plain number (the caller reads it from UnitPowerMax, falling back to five).
--   local view = ComboStyle.New(parent)       view.frame (the holder), view.bar / view.over / view.dividers (the segments)
--   view:Style(style)                         an unknown name falls back to "segments"
--   view:Layout(width, height, gap, max)      sizes the holder and the parts (the round and diamond points sit together in the middle)
--   view:Value(count)                         plain or secret, passed on untouched (nil = 0)
--   view:Color(r, g, b)                       plain numbers; ComboStyle.Gold() / ComboStyle.Full() are the standard colours
--   view:FullColor(r, g, b)                   the colour at full points: a second bar from max-1 to max over every fill, so the client
--                                             decides and it works for a secret count too (the digit needs a readable one)
--   view:Pulse(on)                            at full points a light over the fill pulses (the digit pulses itself)
--   view:FilledOnly(on)                       no empty places: only the points that are there (a row on another enemy)
--   view:Slant(on)                            the segment bar in the shape of the visual design (the class bar only): on = true the
--                                             parallelograms at the angle of the ZENIAL mark (ZENIAL Signature); otherwise the shape the
--                                             design names in params.classBar ("notch": the far end of each segment notched, Horde;
--                                             "point": pointed, Alliance; "panel": slanted at the comic cut; "pill": round, UwU), else the plain segments. One point per segment, full points
--                                             with an engraved inner contour
-- Apart from the shaped segments the class bar keeps its own look: no edge of a visual design family is drawn on the holder or the segments.
local ComboStyle = {}
ns.ComboStyle = ComboStyle

local floor, max, min = math.floor, math.max, math.min

local MAX_POINTS = 12
ComboStyle.MAX = MAX_POINTS
ComboStyle.DEFAULT = "segments"
ComboStyle.ORDER = { "orbs", "segments", "dots", "diamonds", "bars", "digit" }

local KNOWN = {}
for i = 1, #ComboStyle.ORDER do
    KNOWN[ComboStyle.ORDER[i]] = true
end

-- The colours: gold for the points, a warmer light gold for a full bar, a dark warm empty place and a dark edge around everything.
local GOLD = { 1, 0.7608, 0.1020 } -- #FFC21A
local FULL = { 1, 0.8784, 0.4 } -- #FFE066
local EMPTY = { 0.1020, 0.0784, 0.0314, 0.7 } -- #1A1408 at 70 %
local EDGE = { 0.2392, 0.1843, 0.0706, 0.95 } -- #3D2F12, a dark brown that still shows on a near black ground
ComboStyle.EMPTY, ComboStyle.EDGE = EMPTY, EDGE

function ComboStyle.Gold()
    return GOLD[1], GOLD[2], GOLD[3]
end

function ComboStyle.Full()
    return FULL[1], FULL[2], FULL[3]
end

local MEDIA = "Interface\\AddOns\\ZenialUI\\Media\\Combo\\"
-- The shape of each point style: fill (white or grey, tinted at runtime) and silhouette (the dark edge behind it).
local SHAPE = {
    orbs = { fill = MEDIA .. "Orb.tga", edge = MEDIA .. "Dot.tga" },
    dots = { fill = MEDIA .. "Dot.tga", edge = MEDIA .. "Dot.tga" },
    diamonds = { fill = MEDIA .. "Diamond.tga", edge = MEDIA .. "Diamond.tga" },
}
local GLOSS = MEDIA .. "OrbGloss.tga"
local FLAT = "Interface\\Buttons\\WHITE8X8"
-- The slanted segments (Media/Families/SlantSignature<NN>[Full].tga, _dev/tools/make_zui_family_media.py): NN is the share of the cut in
-- the width of a segment in hundredths; the nearest file keeps the angle of the mark (the cut runs half the height).
local SLANT_MEDIA = "Interface\\AddOns\\ZenialUI\\Media\\Families\\SlantSignature"
local SLANT_SHARES = { 6, 9, 13, 18, 25, 35, 50 }
local SLANT = 0.5 -- horizontal run of the cut per pixel of height

-- The shaped segments of a design (style name -> media, run of the shape per pixel of height, whether neighbours overlap by it):
-- slant overlaps (the gaps are slanted too); notch and point (Media/Families/Seg<Horde|Alliance><NN>[Full].tga, issue #49) end each
-- segment in the shape of the far end of the unit frames, inside its own width. The same shares for every shape.
local FAMILY_SEG = {
    slant = { media = SLANT_MEDIA, run = SLANT, overlap = true },
    notch = { media = "Interface\\AddOns\\ZenialUI\\Media\\Families\\SegHorde", run = 0.5 },
    point = { media = "Interface\\AddOns\\ZenialUI\\Media\\Families\\SegAlliance", run = 0.5 },
    -- comic (issue #55): the slanted segments of Signature at the slope of the comic panel (0.2 of the height)
    panel = { media = SLANT_MEDIA, run = 0.2, overlap = true },
    -- UwU (issue #55): round pills, both ends a half round of half the height (Media/Families/SegSuess<NN>[Full].tga)
    pill = { media = "Interface\\AddOns\\ZenialUI\\Media\\Families\\SegSuess", run = 0.5 },
}

local function segFile(media, share)
    local best, diff = SLANT_SHARES[1], math.huge
    for i = 1, #SLANT_SHARES do
        local d = math.abs(SLANT_SHARES[i] - share * 100)
        if d < diff then
            best, diff = SLANT_SHARES[i], d
        end
    end
    local name = media .. (best < 10 and ("0" .. best) or tostring(best))
    return name .. ".tga", name .. "Full.tga"
end

function ComboStyle.Valid(style)
    return KNOWN[style] == true
end

-- A stored name that is not known becomes `default` (the standard of the place that asks; "segments" when none is given).
function ComboStyle.Normalize(style, default)
    if KNOWN[style] then
        return style
    end
    return KNOWN[default] and default or ComboStyle.DEFAULT
end

-- { id, label } pairs for a settings select.
function ComboStyle.Values()
    return {
        { "orbs", L("Kugeln", "Orbs") },
        { "segments", L("Segmentleiste", "Segment bar") },
        { "dots", L("Punkte", "Dots") },
        { "diamonds", L("Rauten", "Diamonds") },
        { "bars", L("Striche", "Strokes") },
        { "digit", L("Ziffer", "Digit") },
    }
end

-- The height of the number for a free height h: the glyph is a bit lower than its font size.
local function digitSize(h)
    return max(8, floor(h * 1.35 + 0.5))
end

-- The size of the holder for a point height (a part that sizes itself by it): width, height.
function ComboStyle.Fit(style, size, gap, count)
    style = ComboStyle.Normalize(style)
    if style == "digit" then
        return floor(size * 0.9 + 0.5), size
    end
    if style == "segments" then
        return count * floor(size * 2 + 0.5), size
    end
    local cell = style == "bars" and floor(size * 1.5 + 0.5) or size
    return count * cell + (count - 1) * gap, size
end

local View = {}
View.__index = View

local FLASH_ALPHA = 0.6 -- the light of the pulse over the fill

-- The count when it is a readable number, else nil.
local function plainValue(view)
    local value = view.value
    if value == nil then
        return 0
    end
    if not C.secret(value) and type(value) == "number" then
        return value
    end
end

local function solid(texture, c)
    texture:SetTexture(FLAT)
    texture:SetVertexColor(c[1], c[2], c[3], c[4])
end

function ComboStyle.New(parent)
    local frame = CreateFrame("Frame", nil, parent)
    local view = setmetatable({ frame = frame, style = ComboStyle.DEFAULT, count = 5, w = 0, h = 0, gap = 0,
        r = GOLD[1], g = GOLD[2], b = GOLD[3], fr = FULL[1], fg = FULL[2], fb = FULL[3], points = {}, dividers = {} }, View)
    -- the dark channel of the segment bar: edge, then the empty colour inside it
    view.edge = frame:CreateTexture(nil, "BACKGROUND")
    solid(view.edge, EDGE)
    view.edge:SetAllPoints(frame)
    view.slot = frame:CreateTexture(nil, "ARTWORK")
    solid(view.slot, EMPTY)
    view.bar = D.bar(frame, {})
    view.bar.bg:Hide() -- the channel below is the background of the segments
    view.full = D.bar(frame, {}) -- the segments in the colour of full points
    view.full.bg:Hide()
    view.full:SetAllPoints(view.bar)
    view.full:SetFrameLevel(view.bar:GetFrameLevel() + 1)
    view.over = CreateFrame("Frame", nil, frame)
    view.over:SetAllPoints(frame)
    view.over:SetFrameLevel(view.bar:GetFrameLevel() + 3) -- (the light of the pulse is + 2)
    return view
end

-- Segments -------------------------------------------------------------------------------------------------------------------------

local function inset(view)
    return min(Pixel.px(1), max(view.h, 2) / 4)
end

local function placeChannel(view)
    local ins = inset(view)
    view.edge:ClearAllPoints()
    view.edge:SetAllPoints(view.frame)
    view.slot:ClearAllPoints()
    view.slot:SetPoint("TOPLEFT", view.frame, "TOPLEFT", ins, -ins)
    view.slot:SetPoint("BOTTOMRIGHT", view.frame, "BOTTOMRIGHT", -ins, ins)
    view.bar:ClearAllPoints()
    view.bar:SetPoint("TOPLEFT", view.frame, "TOPLEFT", ins, -ins)
    view.bar:SetPoint("BOTTOMRIGHT", view.frame, "BOTTOMRIGHT", -ins, ins)
end

local function placeDividers(view)
    local count, width, lines = view.count, view.w, view.dividers
    for i = 1, MAX_POINTS - 1 do
        local line = lines[i]
        if view.style == "segments" and i < count then
            if not line then
                line = view.over:CreateTexture(nil, "BORDER")
                solid(line, EDGE)
                lines[i] = line
            end
            local x = Pixel.snap(width * i / count)
            local half = Pixel.px(1) / 2
            line:ClearAllPoints()
            line:SetPoint("TOPLEFT", view.over, "TOPLEFT", x - half, 0)
            line:SetPoint("BOTTOMRIGHT", view.over, "BOTTOMLEFT", x + half, 0)
            line:Show()
        elseif line then
            line:Hide()
        end
    end
end

-- Points ---------------------------------------------------------------------------------------------------------------------------

local function newPoint(view, index)
    local point = CreateFrame("Frame", nil, view.frame)
    point.edge = point:CreateTexture(nil, "BACKGROUND")
    point.bg = point:CreateTexture(nil, "ARTWORK")
    local bar = CreateFrame("StatusBar", nil, point)
    bar:SetMinMaxValues(index - 1, index) -- the client fills it from the count: full from i on, empty up to i - 1
    bar:SetValue(0)
    point.bar = bar
    point.full = CreateFrame("StatusBar", nil, point) -- the same shape in the colour of full points (range in placePoints)
    point.full:SetAllPoints(bar)
    point.full:SetFrameLevel(bar:GetFrameLevel() + 1)
    local gloss = CreateFrame("StatusBar", nil, point)
    gloss:SetFrameLevel(bar:GetFrameLevel() + 2)
    gloss:SetMinMaxValues(index - 1, index)
    gloss:SetValue(0)
    point.gloss = gloss
    view.points[index] = point
    return point
end

local function paintPoint(view, point)
    point.bar:SetStatusBarColor(view.r, view.g, view.b)
    point.full:SetStatusBarColor(view.fr, view.fg, view.fb)
    point.bg:SetVertexColor(EMPTY[1], EMPTY[2], EMPTY[3], EMPTY[4])
    point.edge:SetVertexColor(EDGE[1], EDGE[2], EDGE[3], EDGE[4])
    point.gloss:SetStatusBarColor(1, 1, 1)
end

local function shapeOf(style)
    return SHAPE[style]
end

local function placePoints(view)
    local style, count, w, h, gap = view.style, view.count, view.w, view.h, view.gap
    local fam = FAMILY_SEG[style]
    -- slanted segments: the parallelograms overlap their neighbours by the run of the cut, so the gaps between them are slanted too;
    -- notched and pointed ones keep their shape inside their own width
    local over = fam and fam.overlap and h * fam.run or 0
    local cell = max((w - over - gap * (count - 1)) / count, 1)
    local strokes = style == "bars" or fam ~= nil
    local pw = strokes and (cell + over) or min(cell, h)
    local ph = strokes and h or min(cell, h)
    -- round and diamond points sit together in the middle of the holder, the strokes fill its width
    local x0 = 0
    if not strokes then
        x0 = max((w - (count * pw + (count - 1) * gap)) / 2, 0)
    end
    local step = strokes and (cell + gap) or (pw + gap)
    local shape = shapeOf(style)
    local fillTexture = shape and shape.fill or FLAT
    local edgeTexture = shape and shape.edge or FLAT
    local fullTexture = fillTexture
    if fam then
        fillTexture, fullTexture = segFile(fam.media, (fam.overlap and over or h * fam.run) / max(pw, 1))
        edgeTexture = fillTexture
    end
    view.fillTexture = fillTexture -- (the light of the pulse takes the same shape)
    -- the dark edge: a pixel wide, two from about 14 pixels on (never more than a quarter of the point)
    local ins = min(Pixel.px(strokes and 1 or max(1, floor(pw / 9 + 0.5))), pw / 4)
    local gloss = style == "orbs"
    for i = 1, MAX_POINTS do
        local point = view.points[i]
        if i <= count then
            point = point or newPoint(view, i)
            point.edge:SetTexture(edgeTexture)
            point.edge:SetAllPoints(point)
            point.bg:SetTexture(fillTexture)
            point.bg:ClearAllPoints()
            point.bg:SetPoint("TOPLEFT", point, "TOPLEFT", ins, -ins)
            point.bg:SetPoint("BOTTOMRIGHT", point, "BOTTOMRIGHT", -ins, ins)
            point.edge:Show()
            point.bg:Show()
            point.bar:SetStatusBarTexture(fillTexture)
            point.full:SetStatusBarTexture(fullTexture)
            point.full:SetMinMaxValues(count - 1, count)
            if fam then
                -- the fill textures of the shaped segments exist from the start (the client makes them on demand)
                point.bar:GetStatusBarTexture()
                point.full:GetStatusBarTexture()
            end
            point.bar:ClearAllPoints()
            point.bar:SetPoint("TOPLEFT", point, "TOPLEFT", ins, -ins)
            point.bar:SetPoint("BOTTOMRIGHT", point, "BOTTOMRIGHT", -ins, ins)
            point.gloss:SetStatusBarTexture(GLOSS)
            point.gloss:ClearAllPoints()
            point.gloss:SetPoint("TOPLEFT", point, "TOPLEFT", ins, -ins)
            point.gloss:SetPoint("BOTTOMRIGHT", point, "BOTTOMRIGHT", -ins, ins)
            point.gloss:SetShown(gloss)
            paintPoint(view, point)
            local x = Pixel.snap(x0 + (i - 1) * step)
            local y = Pixel.snap((h - ph) / 2)
            point:ClearAllPoints()
            point:SetPoint("TOPLEFT", view.frame, "TOPLEFT", x, -y)
            point:SetSize(Pixel.snap(pw), Pixel.snap(ph))
            point:Show()
        elseif point then
            point:Hide()
        end
    end
end

-- Digit ----------------------------------------------------------------------------------------------------------------------------

local function placeDigit(view)
    local text = view.text
    if not text then
        view.digit = CreateFrame("Frame", nil, view.frame) -- a frame of its own, so the pulse does not touch the holder
        view.digit:SetAllPoints(view.frame)
        text = D.text(view.digit, "strong", 10, "thick")
        text:SetJustifyH("CENTER")
        text:SetWordWrap(false)
        view.text = text
    end
    D.font(text, "strong", digitSize(view.h), "thick")
    text:ClearAllPoints()
    text:SetAllPoints(view.frame)
    text:SetTextColor(view.r, view.g, view.b)
    text:Show()
end

-- Full points ----------------------------------------------------------------------------------------------------------------------

local function flashBar(view, level)
    local bar = CreateFrame("StatusBar", nil, view.flash)
    bar:SetStatusBarTexture(FLAT)
    bar:SetStatusBarColor(1, 1, 1, FLASH_ALPHA)
    bar:SetFrameLevel(level)
    return bar
end

-- The light of the pulse: one white bar from max-1 to max per fill, all in one frame whose alpha pulses. Made on first use.
local function placeFlash(view)
    if not view.pulse then
        return
    end
    local style, count = view.style, view.count
    if not view.flash then
        view.flash = CreateFrame("Frame", nil, view.frame)
        view.flash:SetAllPoints(view.frame)
        view.flash:Hide()
        view.flash.points = {}
    end
    local flash = view.flash
    local segments = style == "segments"
    if segments and not flash.bar then
        flash.bar = flashBar(view, view.bar:GetFrameLevel() + 2)
        flash.bar:SetAllPoints(view.bar)
    end
    if flash.bar then
        flash.bar:SetMinMaxValues(count - 1, count)
        flash.bar:SetShown(segments)
    end
    local shape = SHAPE[style]
    for i = 1, MAX_POINTS do
        local bar, point = flash.points[i], view.points[i]
        local on = not segments and style ~= "digit" and i <= count and point ~= nil
        if on and not bar then
            bar = flashBar(view, point.bar:GetFrameLevel() + 3)
            bar:SetAllPoints(point.bar)
            flash.points[i] = bar
        end
        if bar then
            if on then
                bar:SetStatusBarTexture(FAMILY_SEG[style] and view.fillTexture or (shape and shape.fill or FLAT))
                bar:SetStatusBarColor(1, 1, 1, FLASH_ALPHA)
                bar:SetMinMaxValues(count - 1, count)
            end
            bar:SetShown(on)
        end
    end
end

-- The pulse runs only while the points are full; a secret count cannot say so: then it runs and the client keeps the bars empty.
local function runPulse(view, value)
    local digit = view.style == "digit"
    local on = view.pulse == true
    if on then
        if value then
            on = value >= view.count
        else
            on = not digit
        end
    end
    local region = digit and view.digit or view.flash
    local running = view.pulsing
    if running and (not on or running ~= region) then
        Anim.pulse(running, false)
        if running == view.flash then
            running:Hide()
        else
            running:SetAlpha(1)
        end
        view.pulsing = nil
    end
    if on and region and view.pulsing ~= region then
        if not digit then
            region:Show()
        end
        Anim.pulse(region, true)
        view.pulsing = region
    end
end

-- Without empty places. A readable count shows exactly its points with their edge; a secret one leaves the fills, which the client
-- keeps empty above the count. The number has no way to hide a secret zero, so it stays away.
local function fillOnly(view, value)
    local style, count = view.style, view.count
    local known = value ~= nil
    if style == "digit" then
        if view.text then
            view.text:SetShown(known)
        end
    elseif style == "segments" then
        view.edge:SetShown(known)
        view.slot:SetShown(known)
        view.over:SetShown(known)
        if known then
            local ins, n = inset(view), min(value, count)
            local x = Pixel.snap(view.w * n / count)
            view.edge:ClearAllPoints()
            view.edge:SetPoint("TOPLEFT", view.frame, "TOPLEFT", 0, 0)
            view.edge:SetPoint("BOTTOMRIGHT", view.frame, "BOTTOMLEFT", x, 0)
            view.slot:ClearAllPoints()
            view.slot:SetPoint("TOPLEFT", view.frame, "TOPLEFT", ins, -ins)
            view.slot:SetPoint("BOTTOMRIGHT", view.frame, "BOTTOMLEFT", max(x - ins, ins), ins)
            for i = 1, #view.dividers do
                view.dividers[i]:SetShown(i < n)
            end
        end
    else
        for i = 1, min(count, #view.points) do
            local point = view.points[i]
            point:SetShown(not known or i <= value)
            point.edge:SetShown(known)
            point.bg:SetShown(known)
        end
    end
end

-- View -----------------------------------------------------------------------------------------------------------------------------

local function hideOthers(view)
    local style = view.style
    local segments = style == "segments"
    view.bar:SetShown(segments)
    view.full:SetShown(segments)
    view.over:SetShown(segments)
    view.edge:SetShown(segments)
    view.slot:SetShown(segments)
    if segments or style == "digit" then
        for i = 1, #view.points do
            view.points[i]:Hide()
        end
    end
    if view.text and style ~= "digit" then
        view.text:Hide()
    end
end

local function arrange(view)
    hideOthers(view)
    view.frame:SetSize(view.w, view.h)
    local style = view.style
    if style == "segments" then
        placeChannel(view)
        view.bar:SetMinMaxValues(0, view.count)
        view.full:SetMinMaxValues(view.count - 1, view.count)
    end
    placeDividers(view)
    if style == "digit" then
        placeDigit(view)
    elseif style ~= "segments" then
        placePoints(view)
    end
    placeFlash(view)
end

local function paint(view)
    local style = view.style
    if style == "segments" then
        D.barColor(view.bar, view.r, view.g, view.b)
        D.barColor(view.full, view.fr, view.fg, view.fb)
    elseif style == "digit" then
        if view.text then
            local value = plainValue(view)
            if value and value >= view.count then
                view.text:SetTextColor(view.fr, view.fg, view.fb)
            else
                view.text:SetTextColor(view.r, view.g, view.b)
            end
        end
    else
        for i = 1, min(view.count, #view.points) do
            paintPoint(view, view.points[i])
        end
    end
end

local function apply(view)
    local value = view.value
    if value == nil then
        value = 0
    end
    local style = view.style
    local flash = view.pulse and view.flash
    if style == "segments" then
        view.bar:SetValue(value)
        view.full:SetValue(value)
        if flash and flash.bar then
            flash.bar:SetValue(value)
        end
    elseif style == "digit" then
        if view.text then
            view.text:SetFormattedText("%d", value)
            paint(view)
        end
    else
        local gloss = style == "orbs"
        for i = 1, min(view.count, #view.points) do
            local point = view.points[i]
            point.bar:SetValue(value)
            point.full:SetValue(value)
            if gloss then
                point.gloss:SetValue(value)
            end
            if flash and flash.points[i] then
                flash.points[i]:SetValue(value)
            end
        end
    end
    local plain = plainValue(view)
    if view.filledOnly then
        fillOnly(view, plain)
    end
    runPulse(view, plain)
end

function View:Style(style, default)
    style = ComboStyle.Normalize(style, default)
    self.wanted = style
    if self.famSeg and style == "segments" then
        style = self.famSeg -- (internal: not a choice of the settings)
    end
    if style == self.style then
        return
    end
    self.style = style
    if self.w > 0 then
        arrange(self)
        paint(self)
        apply(self)
    end
end

function View:Layout(width, height, gap, count)
    self.w, self.h, self.gap, self.count = width, height, gap or 0, count
    arrange(self)
    paint(self)
    apply(self)
end

function View:Value(value)
    self.value = value
    apply(self)
end

function View:Color(r, g, b)
    self.r, self.g, self.b = r, g, b
    paint(self)
end

function View:FullColor(r, g, b)
    self.fr, self.fg, self.fb = r, g, b
    paint(self)
end

local function rearrange(view)
    if view.w > 0 then
        arrange(view)
        paint(view)
        apply(view)
    end
end

function View:Pulse(on)
    on = on == true
    if on ~= (self.pulse == true) then
        self.pulse = on
        rearrange(self)
        if not on then
            runPulse(self, 0)
        end
    end
end

-- The shape of the segments under the design: true = slant (the caller decided, ZENIAL Signature); otherwise the shape the design names
-- (params.classBar "notch" / "point"), read here so the class bar needs no knowledge of it; nil = the plain segments.
local function familySeg(on)
    if on == true then
        return "slant"
    end
    local VD = ns.VisualDesigns
    local view = VD and VD.ViewFor()
    local shape = view and ns.Identity.ClassBar(view.params) -- (a chosen frame style names its own form)
    if shape ~= "slant" and FAMILY_SEG[shape] then
        return shape
    end
    return nil
end

function View:Slant(on)
    local shape = familySeg(on)
    if shape ~= self.famSeg then
        self.famSeg = shape
        self:Style(self.wanted or self.style)
    end
end

function View:FilledOnly(on)
    on = on == true
    if on ~= (self.filledOnly == true) then
        self.filledOnly = on
        rearrange(self)
    end
end
