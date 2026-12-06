local ADDON, ns = ...

local D, Pixel, L = ns.D, ns.Pixel, ns.L

-- The drawing of combo points in five styles, shared by the class bar (ClassBar/Combo.lua, its settings preview) and the plate part
-- "comboPoints" (Nameplates/Widgets/Combo.lua). The count may be a secret value in combat, so no style ever reads it: it goes
-- straight into the client's sinks.
--   segments   one status bar with dividers (the bar the class bar always had)
--   dots       one round point per combo point: a status bar from i-1 to i with a round fill, so the client fills it
--   diamonds   the same with a diamond
--   bars       the same with a short stroke
--   digit      the count as a number (SetFormattedText)
-- The maximum is a plain number (the caller reads it from UnitPowerMax, falling back to five).
--   local view = ComboStyle.New(parent)       view.frame (the holder), view.bar / view.over / view.dividers (the segments)
--   view:Style(style)                         an unknown name falls back to "segments"
--   view:Layout(width, height, gap, max)      sizes the holder and the parts
--   view:Value(count)                         plain or secret, passed on untouched (nil = 0)
--   view:Color(r, g, b)                       plain numbers
--   view:Family(on, preview)                  the class bar and its preview opt in to the edge of the visual design family
--                                             (compact border role, segment bar only: dots, diamonds, strokes and the digit are
--                                             own graphics and stay as they are). The plate part never opts in.
local ComboStyle = {}
ns.ComboStyle = ComboStyle

local floor, max, min = math.floor, math.max, math.min

local MAX_POINTS = 12
ComboStyle.MAX = MAX_POINTS
ComboStyle.DEFAULT = "segments"
ComboStyle.ORDER = { "segments", "dots", "diamonds", "bars", "digit" }

local KNOWN = {}
for i = 1, #ComboStyle.ORDER do
    KNOWN[ComboStyle.ORDER[i]] = true
end

-- The fill and the background of a point: the shape of the style (white, tinted at runtime).
local SHAPE = { dots = "Circle", diamonds = "Diamond", bars = "white" }
local EMPTY_ALPHA = 0.28

function ComboStyle.Valid(style)
    return KNOWN[style] == true
end

function ComboStyle.Normalize(style)
    return KNOWN[style] and style or ComboStyle.DEFAULT
end

-- { id, label } pairs for a settings select.
function ComboStyle.Values()
    return {
        { "segments", L("Segmentleiste", "Segment bar") },
        { "dots", L("Punkte", "Dots") },
        { "diamonds", L("Rauten", "Diamonds") },
        { "bars", L("Striche", "Strokes") },
        { "digit", L("Ziffer", "Digit") },
    }
end

-- The size of the holder for a point height (the plate part sizes itself by it): width, height.
function ComboStyle.Fit(style, size, gap, count)
    style = ComboStyle.Normalize(style)
    if style == "digit" then
        return floor(size * 1.2 + 0.5), size
    end
    if style == "segments" then
        return count * floor(size * 2 + 0.5), size
    end
    local cell = style == "bars" and floor(size * 1.5 + 0.5) or size
    return count * cell + (count - 1) * gap, size
end

local View = {}
View.__index = View

function ComboStyle.New(parent)
    local frame = CreateFrame("Frame", nil, parent)
    local view = setmetatable({ frame = frame, style = ComboStyle.DEFAULT, count = 5, w = 0, h = 0, gap = 0,
        r = 1, g = 1, b = 1, points = {}, dividers = {} }, View)
    view.bar = D.bar(frame, {})
    view.bar:SetAllPoints(frame)
    view.over = CreateFrame("Frame", nil, frame)
    view.over:SetAllPoints(frame)
    view.over:SetFrameLevel(view.bar:GetFrameLevel() + 2)
    return view
end

-- Segments -------------------------------------------------------------------------------------------------------------------------

local function placeDividers(view)
    local count, width, lines = view.count, view.w, view.dividers
    for i = 1, MAX_POINTS - 1 do
        local line = lines[i]
        if view.style == "segments" and i < count then
            if not line then
                line = D.line(view.over, true)
                lines[i] = line
            end
            local x = Pixel.snap(width * i / count)
            line:ClearAllPoints()
            line:SetPoint("TOPLEFT", view.over, "TOPLEFT", x - Pixel.px(1) / 2, 0)
            line:SetPoint("BOTTOMLEFT", view.over, "BOTTOMLEFT", x - Pixel.px(1) / 2, 0)
            line:Show()
        elseif line then
            line:Hide()
        end
    end
end

-- Points ---------------------------------------------------------------------------------------------------------------------------

local function newPoint(view, index)
    local point = CreateFrame("Frame", nil, view.frame)
    point.bg = point:CreateTexture(nil, "BACKGROUND")
    point.bg:SetAllPoints(point)
    local bar = CreateFrame("StatusBar", nil, point)
    bar:SetAllPoints(point)
    bar:SetMinMaxValues(index - 1, index) -- the client fills it from the count: full from i on, empty up to i - 1
    bar:SetValue(0)
    point.bar = bar
    view.points[index] = point
    return point
end

local function shapeTexture(style)
    local name = SHAPE[style]
    return name and D.tex[name] or D.tex.white
end

local function paintPoint(view, point)
    local r, g, b = view.r, view.g, view.b
    point.bar:SetStatusBarColor(r, g, b)
    local er, eg, eb = D.color("muted")
    point.bg:SetVertexColor(er, eg, eb, EMPTY_ALPHA)
end

local function placePoints(view)
    local style, count, w, h, gap = view.style, view.count, view.w, view.h, view.gap
    local cell = max((w - gap * (count - 1)) / count, 1)
    local pw = style == "bars" and cell or min(cell, h)
    local ph = style == "bars" and h or min(cell, h)
    local texture = shapeTexture(style)
    for i = 1, MAX_POINTS do
        local point = view.points[i]
        if i <= count then
            point = point or newPoint(view, i)
            point.bg:SetTexture(texture)
            point.bar:SetStatusBarTexture(texture)
            paintPoint(view, point)
            local x = Pixel.snap((i - 1) * (cell + gap) + (cell - pw) / 2)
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
        text = D.text(view.frame, "number", 10, "theme")
        text:SetJustifyH("CENTER")
        text:SetWordWrap(false)
        view.text = text
    end
    D.font(text, "number", max(8, floor(view.h * 0.9)), "theme")
    text:ClearAllPoints()
    text:SetAllPoints(view.frame)
    text:SetTextColor(view.r, view.g, view.b)
    text:Show()
end

-- View -----------------------------------------------------------------------------------------------------------------------------

-- The compact border of the family round the segment bar; nothing for another style, for a view that did not opt in, and for
-- legacy, raid and modern (no view or a native border).
local function familyEdge(view)
    local Kit = ns.Kit
    if not Kit or view.family == nil then
        return
    end
    if view.style == "segments" then
        Kit.Family(view.frame, { compact = true, preview = view.family == "preview", width = view.w })
    elseif view.frame.zuiDeco then
        view.frame.zuiDeco:Hide()
    end
end

local familyViews = setmetatable({}, { __mode = "k" })
ns.E.On("ZUI_THEME_CHANGED", function()
    for view in pairs(familyViews) do
        familyEdge(view)
    end
end, "combofamily")

function View:Family(on, preview)
    if on == true then
        self.family = preview == true and "preview" or "live"
        familyViews[self] = true
    else
        self.family = nil
        familyViews[self] = nil
        if self.frame.zuiDeco then
            self.frame.zuiDeco:Hide()
        end
    end
    familyEdge(self)
end

local function hideOthers(view)
    local style = view.style
    local segments = style == "segments"
    view.bar:SetShown(segments)
    view.over:SetShown(segments)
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
        view.bar:SetMinMaxValues(0, view.count)
    end
    placeDividers(view)
    if style == "digit" then
        placeDigit(view)
    elseif style ~= "segments" then
        placePoints(view)
    end
    familyEdge(view)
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
        for i = 1, min(view.count, #view.points) do
            view.points[i].bar:SetValue(value)
        end
    end
end

function View:Style(style)
    style = ComboStyle.Normalize(style)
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
