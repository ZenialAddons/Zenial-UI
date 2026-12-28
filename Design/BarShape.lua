local ADDON, ns = ...

local C, Pixel = ns.C, ns.Pixel

local max, min, floor, sqrt, abs, log = math.max, math.min, math.floor, math.sqrt, math.abs, math.log
local setmetatable, pairs, pcall, type = setmetatable, pairs, pcall, type

-- The shape of a bar whose right end is not straight: one geometry, from which everything that is drawn on and around the bar takes its
-- form. A shape is described by a design family (params.barShape in Design/VisualDesigns.lua) and names no family here:
--   { profile = "cut", depth = 0.5, max = 0.16, edge = { r, g, b }, accent = { r, g, b } }
--   profile  a name of BarShape.ENDS: the line of the end from the top edge to the bottom edge
--   depth    how far the end is cut in, as a part of the height of the bar; max: at most this part of its width
--   edge     the colour of the contour; accent: the colour of its right end (nil: the same as edge)
-- A new form is one more profile in ENDS and in _dev/tools/make_zui_shape_media.py (which draws the files in Media/Shapes).
--
--   BarShape.Get(spec, w, h) -> geometry or nil (unknown profile, no room). Kept per description and size and shared by every bar of that
--                               size: the numbers are worked out once, never per plate and never on an event.
--   geometry:Outline(offset, thickness) -> the pieces of a contour whose outer edge lies `offset` outside the bar; kept as well
--   geometry:Inset(v0, v1)   -> how much of the right end is missing between two heights (0 = bottom, 1 = top), in units
--   BarShape.Mask(frame)     -> a mask object: mask:Shape(anchor, geometry | nil), mask:Put(texture)
--   BarShape.Contour(frame, layer, sublevel) -> a drawn contour: contour:Place(anchor, geometry, offset, thickness),
--                               contour:SetColor(r, g, b, a [, r, g, b of the right end]), contour:SetShown(on)
--   BarShape.Glow(frame, layer, sublevel)    -> the glow round the contour: glow:Place(anchor, geometry), SetColor, SetShown
-- The bar itself stays a rectangle: click area, stacking bounds and anchors do not change.
local BarShape = {}
ns.BarShape = BarShape

local MEDIA = "Interface\\AddOns\\ZenialUI\\Media\\Shapes\\"
local WRAP = "CLAMPTOBLACKADDITIVE"
local WHITE = "Interface\\Buttons\\WHITE8X8"

-- Points (u, v) from the top (v = 1) to the bottom (v = 0), v strictly falling; u = 0 the outer edge of the bar, 1 = the full depth.
-- `depth` is the depth the glow files are drawn for.
BarShape.ENDS = {
    cut = { file = "Cut", points = { { 0, 1 }, { 1, 0 } }, depth = 0.5 },
}

-- The files (keep in step with make_zui_shape_media.py)
BarShape.MASKS = 7 -- Mask<End><n>: the cut takes the share 1 / 2^(n + 1) of the file
BarShape.STROKE_BASE, BarShape.STROKE_STEP, BarShape.STROKES = 0.04, 1.15, 29
BarShape.GLOW_BASE, BarShape.GLOW_STEP, BarShape.GLOWS = 4, 1.25, 12
local GLOW_MARGIN, GLOW_CAP, GLOW_MID = 12, 6, 4
local MIN_W, MIN_H = 24, 4

-- Geometry ----------------------------------------------------------------------------------------------------------------------------

local Geo = {}
Geo.__index = Geo

-- u at the height v of a profile.
local function depthAt(points, v)
    for i = 1, #points - 1 do
        local a, b = points[i], points[i + 1]
        if v <= a[2] and v >= b[2] then
            return a[1] + (b[1] - a[1]) * (a[2] - v) / (a[2] - b[2])
        end
    end
    return points[v > 1 and 1 or #points][1]
end

function Geo:Inset(v0, v1)
    v0, v1 = max(0, min(1, v0)), max(0, min(1, v1))
    local points = self.points
    local u = max(depthAt(points, v0), depthAt(points, v1))
    for i = 1, #points do
        local p = points[i]
        if p[2] > v0 and p[2] < v1 then
            u = max(u, p[1])
        end
    end
    return u * self.cut
end

-- The right end moved outwards by `o`: corner points from the top to the bottom (x, y from the lower left corner of the bar). Every
-- edge is moved along its own normal, neighbours meet where the moved lines cross.
local function moved(geo, o)
    local w, h, cut, points = geo.w, geo.h, geo.cut, geo.points
    local n = #points
    -- edge i goes from point i to point i + 1: x = at + slope * (y - its lower y), moved by o * length / height
    local edges = {}
    for i = 1, n - 1 do
        local a, b = points[i], points[i + 1]
        local y1, y0 = a[2] * h, b[2] * h
        local x1, x0 = w - a[1] * cut, w - b[1] * cut
        local slope = (x1 - x0) / (y1 - y0)
        edges[i] = { slope = slope, stretch = sqrt(1 + slope * slope), x0 = x0 + o * sqrt(1 + slope * slope), y0 = y0 }
    end
    local function on(edge, y)
        return edge.x0 + edge.slope * (y - edge.y0)
    end
    local out = { { on(edges[1], h + o), h + o } }
    for i = 2, n - 1 do
        local a, b = edges[i - 1], edges[i]
        local y = points[i][2] * h
        if abs(a.slope - b.slope) > 1e-6 then
            y = ((b.x0 - b.slope * b.y0) - (a.x0 - a.slope * a.y0)) / (a.slope - b.slope)
        end
        out[i] = { on(b, y), y }
    end
    out[n] = { on(edges[n - 1], -o), -o }
    return out, edges, on
end

local function strokeFile(ratio, height)
    local n = floor(log(max(ratio, 1e-3) / BarShape.STROKE_BASE) / log(BarShape.STROKE_STEP) + 0.5)
    n = max(0, min(BarShape.STROKES - 1, n))
    local pixels = height * (Pixel.state.K or 1)
    local size = pixels <= 12 and "S" or (pixels <= 26 and "M" or "L")
    return MEDIA .. ("Stroke%s%02d.tga"):format(size, n), BarShape.STROKE_BASE * BarShape.STROKE_STEP ^ n
end

-- The pieces of a contour. rects: { x, y, w, h } of the plain ones (top, bottom, left and the upright parts of the right end), strokes:
-- { x, y, w, h, file, flip } of the slanted ones; `first` = the number of the first rect that belongs to the right end.
local function outline(geo, o, t)
    local h = geo.h
    local corner, edges, on = moved(geo, o)
    local n = #corner
    local out = { first = 4, rects = { { -o, h + o - t, 0, t }, { -o, -o, 0, t }, { -o, -o + t, t, h + 2 * o - 2 * t } },
        strokes = {} }
    local thick = {} -- how wide each part of the right end is drawn on a level line
    for i = 1, n - 1 do
        local edge = edges[i]
        local x1, y1, x0, y0 = corner[i][1], corner[i][2], corner[i + 1][1], corner[i + 1][2]
        local run = abs(x1 - x0)
        if run < 1e-3 then
            out.rects[#out.rects + 1] = { x1 - t, y0, t, y1 - y0 }
            thick[i] = t
        else
            local file, ratio = strokeFile(t * edge.stretch / run, y1 - y0)
            local width = run * (1 + ratio)
            -- the outer edge of the file lies exactly on the contour; the thickness is that of the nearest file
            out.strokes[#out.strokes + 1] = { max(x0, x1) - width, y0, width, y1 - y0, file, edge.slope < 0 }
            thick[i] = run * ratio
        end
    end
    -- the top and the bottom line end where the right end begins
    local function lineEnd(i, y0, y1)
        return max(on(edges[i], y0), on(edges[i], y1)) - thick[i]
    end
    out.rects[1][3] = lineEnd(1, h + o - t, h + o) + o
    out.rects[2][3] = lineEnd(n - 1, -o, -o + t) + o
    return out
end

function Geo:Outline(o, t)
    local byT = self.outlines[o]
    if not byT then
        byT = {}
        self.outlines[o] = byT
    end
    local out = byT[t]
    if not out then
        out = outline(self, o, t)
        byT[t] = out
    end
    return out
end

local function glowOf(geo, profile)
    local h, cut = geo.h, geo.cut
    local n = floor(log(h / BarShape.GLOW_BASE) / log(BarShape.GLOW_STEP) + 0.5)
    n = max(0, min(BarShape.GLOWS - 1, n))
    local height = BarShape.GLOW_BASE * BarShape.GLOW_STEP ^ n
    local drawn = height * profile.depth
    local f, fx = h / height, cut / drawn -- the file at the size of the bar; its right cap at the depth of the cut
    local body = 2 * GLOW_CAP + GLOW_MID + drawn + 2 * GLOW_MARGIN
    return { file = MEDIA .. ("Glow%s%02d.tga"):format(profile.file, n), out = GLOW_MARGIN * f, outRight = GLOW_MARGIN * fx,
        left = (GLOW_MARGIN + GLOW_CAP) * f, right = (GLOW_CAP + drawn + GLOW_MARGIN) * fx,
        u1 = (GLOW_MARGIN + GLOW_CAP) / body, u2 = (GLOW_MARGIN + GLOW_CAP + GLOW_MID) / body }
end

local cache, count = setmetatable({}, { __mode = "k" }), 0
local MAX_KEPT = 200 -- a size slider makes many sizes: the numbers are dropped then, bars keep the geometry they hold

local function build(spec, w, h)
    local profile = type(spec) == "table" and BarShape.ENDS[spec.profile] or nil
    if not profile or w < MIN_W or h < MIN_H then
        return nil
    end
    local cut = min(h * (spec.depth or profile.depth), w * (spec.max or 0.16))
    if cut <= 0 then
        return nil
    end
    -- the mask file whose cut is `cut` wide when the file is at least as wide as the bar
    local n, width
    for i = 1, BarShape.MASKS do
        width = cut * 2 ^ (i + 1)
        if width >= w then
            n = i
            break
        end
    end
    if not n then
        return nil
    end
    local geo = setmetatable({ spec = spec, w = w, h = h, cut = cut, points = profile.points, outlines = {},
        mask = { file = MEDIA .. ("Mask%s%d.tga"):format(profile.file, n), width = width } }, Geo)
    geo.glow = glowOf(geo, profile)
    return geo
end

function BarShape.Get(spec, w, h)
    if type(spec) ~= "table" or type(w) ~= "number" or type(h) ~= "number" then
        return nil
    end
    local sizes = cache[spec]
    if not sizes then
        sizes = {}
        cache[spec] = sizes
    end
    local column = sizes[w]
    if not column then
        column = {}
        sizes[w] = column
    end
    local geo = column[h]
    if geo == nil then
        if count >= MAX_KEPT then
            for key in pairs(cache) do
                cache[key] = nil
            end
            count = 0
            column = {}
            cache[spec] = { [w] = column }
        end
        geo = build(spec, w, h) or false
        column[h], count = geo, count + 1
    end
    return geo or nil
end

-- The files of the slanted strokes follow the size on the screen: another scale works them out again.
function BarShape.Reset()
    for key in pairs(cache) do
        cache[key] = nil
    end
    count = 0
end
ns.E.On("ZUI_SCALE_CHANGED", BarShape.Reset, "barshape")

-- Drawing -----------------------------------------------------------------------------------------------------------------------------

local function free(texture)
    if texture.SetSnapToPixelGrid then
        texture:SetSnapToPixelGrid(false)
        texture:SetTexelSnappingBias(0)
    end
end

local function put(texture, anchor, x, y, w, h)
    texture:ClearAllPoints()
    texture:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", x, y)
    texture:SetSize(w, h)
end

local Mask = {}
Mask.__index = Mask

local function makeMask(frame)
    return frame:CreateMaskTexture()
end

-- One mask object per frame. A client that refuses mask textures: nil (the caller keeps the rectangle).
function BarShape.Mask(frame)
    local ok, mask = pcall(makeMask, frame)
    if not ok or not mask then
        C.LogFailure("barshape.mask", mask)
        return nil
    end
    return setmetatable({ mask = mask, on = setmetatable({}, { __mode = "k" }) }, Mask)
end

-- Gives the mask the shape of the geometry on `anchor` (the bar); nil takes it off every texture that has it.
function Mask:Shape(anchor, geo)
    if self.geo == geo then
        return
    end
    self.geo = geo
    if not geo then
        for texture in pairs(self.on) do
            self.on[texture] = nil
            pcall(texture.RemoveMaskTexture, texture, self.mask)
        end
        return
    end
    local mask, m = self.mask, geo.mask
    mask:SetTexture(m.file, WRAP, WRAP)
    mask:ClearAllPoints()
    mask:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", 0, 0)
    mask:SetSize(m.width, geo.h)
end

-- Cuts a texture; one that is cut already costs a look.
function Mask:Put(texture)
    if texture and self.geo and not self.on[texture] then
        self.on[texture] = true
        local ok, err = pcall(texture.AddMaskTexture, texture, self.mask)
        if not ok then
            C.LogFailure("barshape.mask", err)
        end
    end
end

local Contour = {}
Contour.__index = Contour

function BarShape.Contour(frame, layer, sublevel)
    return setmetatable({ frame = frame, layer = layer or "OVERLAY", sub = sublevel or 0, rects = {}, strokes = {}, nRects = 0,
        nStrokes = 0, shown = false }, Contour)
end

local function piece(self, list, i, slanted)
    local texture = list[i]
    if not texture then
        texture = self.frame:CreateTexture(nil, self.layer, nil, self.sub)
        if slanted then
            free(texture)
        else
            texture:SetTexture(WHITE)
        end
        texture:Hide()
        list[i] = texture
    end
    return texture
end

function Contour:Place(anchor, geo, o, t)
    local out = geo:Outline(o, t)
    if self.out == out and self.anchor == anchor then
        return
    end
    self.out, self.anchor = out, anchor
    for i = 1, #out.rects do
        local r = out.rects[i]
        put(piece(self, self.rects, i), anchor, r[1], r[2], r[3], r[4])
    end
    for i = 1, #out.strokes do
        local s = out.strokes[i]
        local texture = piece(self, self.strokes, i, true)
        texture:SetTexture(s[5])
        texture:SetTexCoord(s[6] and 1 or 0, s[6] and 0 or 1, 0, 1)
        put(texture, anchor, s[1], s[2], s[3], s[4])
    end
    self.nRects, self.nStrokes = #out.rects, #out.strokes
    self:SetShown(self.shown)
end

-- The second colour is that of the right end.
function Contour:SetColor(r, g, b, a, er, eg, eb)
    if not er then
        er, eg, eb = r, g, b
    end
    for i = 1, self.nRects do
        if i < self.out.first then
            self.rects[i]:SetVertexColor(r, g, b, a)
        else
            self.rects[i]:SetVertexColor(er, eg, eb, a)
        end
    end
    for i = 1, self.nStrokes do
        self.strokes[i]:SetVertexColor(er, eg, eb, a)
    end
end

function Contour:SetShown(on)
    self.shown = on == true
    for i = 1, #self.rects do
        self.rects[i]:SetShown(self.shown and i <= self.nRects)
    end
    for i = 1, #self.strokes do
        self.strokes[i]:SetShown(self.shown and i <= self.nStrokes)
    end
end

local Glow = {}
Glow.__index = Glow

function BarShape.Glow(frame, layer, sublevel)
    local self = setmetatable({}, Glow)
    for i = 1, 3 do
        self[i] = frame:CreateTexture(nil, layer or "OVERLAY", nil, sublevel or 0)
        free(self[i])
    end
    return self
end

function Glow:Place(anchor, geo)
    if self.geo == geo and self.anchor == anchor then
        return
    end
    self.geo, self.anchor = geo, anchor
    local g = geo.glow
    local x0, x3 = -g.out, geo.w + g.outRight
    local x1, x2 = x0 + g.left, x3 - g.right
    local y, h = -g.out, geo.h + 2 * g.out
    for i = 1, 3 do
        self[i]:SetTexture(g.file)
    end
    self[1]:SetTexCoord(0, g.u1, 0, 1)
    self[2]:SetTexCoord(g.u1, g.u2, 0, 1)
    self[3]:SetTexCoord(g.u2, 1, 0, 1)
    put(self[1], anchor, x0, y, g.left, h)
    put(self[2], anchor, x1, y, x2 - x1, h)
    put(self[3], anchor, x2, y, g.right, h)
end

function Glow:SetColor(r, g, b, a)
    for i = 1, 3 do
        self[i]:SetVertexColor(r, g, b, a)
    end
end

function Glow:SetShown(on)
    for i = 1, 3 do
        self[i]:SetShown(on)
    end
end
