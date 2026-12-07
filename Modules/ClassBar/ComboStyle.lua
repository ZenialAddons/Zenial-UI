local ADDON, ns = ...

local D, Pixel, L = ns.D, ns.Pixel, ns.L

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
-- The class bar keeps its own look: no edge of a visual design family is drawn on the holder or the segments.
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

local function solid(texture, c)
    texture:SetTexture(FLAT)
    texture:SetVertexColor(c[1], c[2], c[3], c[4])
end

function ComboStyle.New(parent)
    local frame = CreateFrame("Frame", nil, parent)
    local view = setmetatable({ frame = frame, style = ComboStyle.DEFAULT, count = 5, w = 0, h = 0, gap = 0,
        r = GOLD[1], g = GOLD[2], b = GOLD[3], points = {}, dividers = {} }, View)
    -- the dark channel of the segment bar: edge, then the empty colour inside it
    view.edge = frame:CreateTexture(nil, "BACKGROUND")
    solid(view.edge, EDGE)
    view.edge:SetAllPoints(frame)
    view.slot = frame:CreateTexture(nil, "ARTWORK")
    solid(view.slot, EMPTY)
    view.bar = D.bar(frame, {})
    view.bar.bg:Hide() -- the channel below is the background of the segments
    view.over = CreateFrame("Frame", nil, frame)
    view.over:SetAllPoints(frame)
    view.over:SetFrameLevel(view.bar:GetFrameLevel() + 2)
    return view
end

-- Segments -------------------------------------------------------------------------------------------------------------------------

local function inset(view)
    return min(Pixel.px(1), max(view.h, 2) / 4)
end

local function placeChannel(view)
    local ins = inset(view)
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
    local gloss = CreateFrame("StatusBar", nil, point)
    gloss:SetFrameLevel(bar:GetFrameLevel() + 1)
    gloss:SetMinMaxValues(index - 1, index)
    gloss:SetValue(0)
    point.gloss = gloss
    view.points[index] = point
    return point
end

local function paintPoint(view, point)
    point.bar:SetStatusBarColor(view.r, view.g, view.b)
    point.bg:SetVertexColor(EMPTY[1], EMPTY[2], EMPTY[3], EMPTY[4])
    point.edge:SetVertexColor(EDGE[1], EDGE[2], EDGE[3], EDGE[4])
    point.gloss:SetStatusBarColor(1, 1, 1)
end

local function shapeOf(style)
    return SHAPE[style]
end

local function placePoints(view)
    local style, count, w, h, gap = view.style, view.count, view.w, view.h, view.gap
    local cell = max((w - gap * (count - 1)) / count, 1)
    local strokes = style == "bars"
    local pw = strokes and cell or min(cell, h)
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
            point.bar:SetStatusBarTexture(fillTexture)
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
        text = D.text(view.frame, "strong", 10, "thick")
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

-- View -----------------------------------------------------------------------------------------------------------------------------

local function hideOthers(view)
    local style = view.style
    local segments = style == "segments"
    view.bar:SetShown(segments)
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
    end
    placeDividers(view)
    if style == "digit" then
        placeDigit(view)
    elseif style ~= "segments" then
        placePoints(view)
    end
end

local function paint(view)
    local style = view.style
    if style == "segments" then
        D.barColor(view.bar, view.r, view.g, view.b)
    elseif style == "digit" then
        if view.text then
            view.text:SetTextColor(view.r, view.g, view.b)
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
    if style == "segments" then
        view.bar:SetValue(value)
    elseif style == "digit" then
        if view.text then
            view.text:SetFormattedText("%d", value)
        end
    else
        local gloss = style == "orbs"
        for i = 1, min(view.count, #view.points) do
            local point = view.points[i]
            point.bar:SetValue(value)
            if gloss then
                point.gloss:SetValue(value)
            end
        end
    end
end

function View:Style(style, default)
    style = ComboStyle.Normalize(style, default)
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
