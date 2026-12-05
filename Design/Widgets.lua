local ADDON, ns = ...

local C, E, D, Pixel, Perf = ns.C, ns.E, ns.D, ns.Pixel, ns.Perf

local pairs, pcall, setmetatable, type = pairs, pcall, setmetatable, type

local k = Perf.k
local px = Pixel.px

-- Widgets register a restyle function here (weak keys: a dropped widget disappears). Everything restyles on
-- ZUI_THEME_CHANGED, and on ZUI_SCALE_CHANGED because hairline widths depend on the physical pixel size.
local registry = setmetatable({}, { __mode = "k" })
D._widgets = registry

function D.register(object, restyle)
    registry[object] = restyle
end

local function restyleAll()
    for object, restyle in pairs(registry) do
        local ok, err = pcall(restyle, object)
        if not ok then
            C.LogFailure("widgets.restyle", err)
        end
    end
end
E.On("ZUI_THEME_CHANGED", restyleAll, "design")
E.On("ZUI_SCALE_CHANGED", restyleAll, "design")

local function snapTexture(texture)
    if texture.SetSnapToPixelGrid then
        texture:SetSnapToPixelGrid(true)
        texture:SetTexelSnappingBias(0)
    end
end

-- Nine-slice ------------------------------------------------------------------------------------------------
-- One texture with SetTextureSliceMargins when the client has it, nine textures otherwise. The margin is in
-- texture pixels and is also the size of the corners on screen.

local hasSlice -- decided by the first real texture

local Slice = {}
Slice.__index = Slice

local function newSlice(frame, layer, sublevel)
    local s = setmetatable({ frame = frame, layer = layer, sublevel = sublevel, parts = {}, margin = 0, outset = 0 },
        Slice)
    local first = frame:CreateTexture(nil, layer, nil, sublevel)
    if hasSlice == nil then
        hasSlice = type(first.SetTextureSliceMargins) == "function"
    end
    s.native = hasSlice
    s.parts[1] = first
    if not s.native then
        s:expand()
    end
    return s
end

function Slice:expand()
    self.native = false
    for i = #self.parts + 1, 9 do
        self.parts[i] = self.frame:CreateTexture(nil, self.layer, nil, self.sublevel)
    end
end

-- parts: 1 centre, 2..5 corners TL TR BL BR, 6..9 edges T B L R
local function layoutFallback(s)
    local p, frame, o, m = s.parts, s.frame, s.outset, s.margin
    local c, tl, tr, bl, br, top, bottom, left, right = p[1], p[2], p[3], p[4], p[5], p[6], p[7], p[8], p[9]
    tl:ClearAllPoints()
    tl:SetPoint("TOPLEFT", frame, "TOPLEFT", -o, o)
    tr:ClearAllPoints()
    tr:SetPoint("TOPRIGHT", frame, "TOPRIGHT", o, o)
    bl:ClearAllPoints()
    bl:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", -o, -o)
    br:ClearAllPoints()
    br:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", o, -o)
    for i = 2, 5 do
        p[i]:SetSize(m, m)
    end
    top:ClearAllPoints()
    top:SetPoint("TOPLEFT", tl, "TOPRIGHT", 0, 0)
    top:SetPoint("TOPRIGHT", tr, "TOPLEFT", 0, 0)
    top:SetHeight(m)
    bottom:ClearAllPoints()
    bottom:SetPoint("BOTTOMLEFT", bl, "BOTTOMRIGHT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", br, "BOTTOMLEFT", 0, 0)
    bottom:SetHeight(m)
    left:ClearAllPoints()
    left:SetPoint("TOPLEFT", tl, "BOTTOMLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", bl, "TOPLEFT", 0, 0)
    left:SetWidth(m)
    right:ClearAllPoints()
    right:SetPoint("TOPRIGHT", tr, "BOTTOMRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", br, "TOPRIGHT", 0, 0)
    right:SetWidth(m)
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT", tl, "BOTTOMRIGHT", 0, 0)
    c:SetPoint("BOTTOMRIGHT", br, "TOPLEFT", 0, 0)
end

local function coordsFallback(s, textureSize)
    local p, a = s.parts, s.margin / textureSize
    local b = 1 - a
    p[1]:SetTexCoord(a, b, a, b)
    p[2]:SetTexCoord(0, a, 0, a)
    p[3]:SetTexCoord(b, 1, 0, a)
    p[4]:SetTexCoord(0, a, b, 1)
    p[5]:SetTexCoord(b, 1, b, 1)
    p[6]:SetTexCoord(a, b, 0, a)
    p[7]:SetTexCoord(a, b, b, 1)
    p[8]:SetTexCoord(0, a, a, b)
    p[9]:SetTexCoord(b, 1, a, b)
end

local function layoutNative(s)
    local t, o = s.parts[1], s.outset
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", s.frame, "TOPLEFT", -o, o)
    t:SetPoint("BOTTOMRIGHT", s.frame, "BOTTOMRIGHT", o, -o)
end

-- path: texture file; margin: slice margin in texture pixels; textureSize: edge length of the (square) file;
-- outset: how far the slice reaches beyond the frame, in root units.
function Slice:Configure(path, margin, textureSize, outset)
    self.margin, self.outset = margin, outset or 0
    if self.native then
        local t = self.parts[1]
        t:SetTexture(path)
        local ok = pcall(t.SetTextureSliceMargins, t, margin, margin, margin, margin)
        if not ok then
            hasSlice = false
            t:SetTexCoord(0, 1, 0, 1)
            self:expand()
        end
    end
    if self.native then
        layoutNative(self)
        return
    end
    local parts = self.parts
    for i = 1, 9 do
        parts[i]:SetTexture(path)
    end
    coordsFallback(self, textureSize)
    layoutFallback(self)
end

function Slice:SetColor(r, g, b, a)
    local parts = self.parts
    for i = 1, #parts do
        parts[i]:SetVertexColor(r, g, b, a)
    end
end

function Slice:SetShown(shown)
    local parts = self.parts
    for i = 1, #parts do
        parts[i]:SetShown(shown)
    end
end

function Slice:IsShown()
    return self.parts[1]:IsShown()
end

D.Slice = function(frame, layer, sublevel)
    return newSlice(frame, layer, sublevel)
end
D._sliceNative = function()
    return hasSlice
end

-- Panel -------------------------------------------------------------------------------------------------------

local Panel = {}
Panel.__index = Panel

local SIDES = { LEFT = true, RIGHT = true, TOP = true, BOTTOM = true }

local function cornerRadius(value)
    if type(value) ~= "number" or value <= 0 then
        return 0
    end
    return value <= 4 and 3 or 6
end

local function layoutEdge(texture, frame, side, width, inset)
    texture:ClearAllPoints()
    if side == "LEFT" or side == "RIGHT" then
        texture:SetPoint("TOP" .. side, frame, "TOP" .. side, 0, -inset)
        texture:SetPoint("BOTTOM" .. side, frame, "BOTTOM" .. side, 0, inset)
        texture:SetWidth(width)
    else
        texture:SetPoint(side .. "LEFT", frame, side .. "LEFT", inset, 0)
        texture:SetPoint(side .. "RIGHT", frame, side .. "RIGHT", -inset, 0)
        texture:SetHeight(width)
    end
end

local function layoutLines(lines, frame, t)
    local top, bottom, left, right = lines.top, lines.bottom, lines.left, lines.right
    top:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    top:SetHeight(t)
    bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    bottom:SetHeight(t)
    left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -t)
    left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, t)
    left:SetWidth(t)
    right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -t)
    right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, t)
    right:SetWidth(t)
end

local function restylePanel(p)
    local theme, frame = ns.Theme, p.frame
    local pill = p.pill -- a corner radius of D.PILL_RADII: the pill shape of a round unit frame (SetPill)
    local corner = pill or cornerRadius(theme.corner)
    local rounded = pill ~= nil or (corner > 0 and k.corners == true)
    local round = corner == 6 and "6" or "3"
    local margin = corner == 6 and 12 or 8
    local fillTex, borderTex, texSize = D.tex["Round" .. round], D.tex["RoundBorder" .. round], 32
    if pill then
        fillTex, borderTex, margin, texSize = D.tex.Pill[pill], D.tex.PillEdge[pill], pill, pill <= 12 and 32 or 64
    end

    -- body hidden (the round portrait draws its own disc, the round unit frame its pill): fill, border, shadow and
    -- accent edge off
    if p.bodyHidden then
        if p.shadow then
            p.shadow:SetShown(false)
        end
        if p.edgeTex then
            p.edgeTex:Hide()
        end
        p.fill:Hide()
        if p.round then
            p.round:SetShown(false)
        end
        if p.lines then
            for _, line in pairs(p.lines) do
                line:Hide()
            end
        end
        if p.roundBorder then
            p.roundBorder:SetShown(false)
        end
        return
    end

    -- fill
    local r, g, b = D.color(p.surface)
    if p.fr then
        r, g, b = p.fr, p.fg, p.fb
    end
    local a = p.fa or D.surfaceAlpha(p.alpha or theme.bgAlpha)
    if rounded then
        if not p.round then
            p.round = newSlice(frame, "BACKGROUND", -7)
        end
        p.round:Configure(fillTex, margin, texSize, 0)
        p.round:SetColor(r, g, b, a)
        p.round:SetShown(true)
        p.fill:Hide()
    else
        if p.round then
            p.round:SetShown(false)
        end
        p.fill:SetColorTexture(r, g, b, a)
        p.fill:Show()
    end

    -- border
    if p.lines then
        local lr, lg, lb = D.color("line")
        local la = D.surfaceAlpha(theme.borderAlpha)
        if p.br then
            lr, lg, lb = p.br, p.bg, p.bb
        end
        if p.ba then
            la = p.ba
        end
        if pill and theme.edge == true then
            -- no straight accent edge on a pill: the outline carries the edge colour
            lr, lg, lb = D.color("accent")
            if p.er then
                lr, lg, lb = p.er, p.eg, p.eb
            end
            la = 1
        end
        if pill and p.rim then
            -- the pill look draws its frame itself (Pill.lua): a dark band with the edge colour as inner line, above the
            -- bars; the plain outline gives way
            for _, line in pairs(p.lines) do
                line:Hide()
            end
            if p.roundBorder then
                p.roundBorder:SetShown(false)
            end
            p.rim:Configure(D.tex.PillRim[pill], pill, texSize, 0)
            p.rim:SetColor(lr, lg, lb, la)
            p.rim:SetShown(true)
        elseif rounded then
            for _, line in pairs(p.lines) do
                line:Hide()
            end
            if p.rim then
                p.rim:SetShown(false)
            end
            if not p.roundBorder then
                p.roundBorder = newSlice(frame, "BORDER", 0)
            end
            p.roundBorder:Configure(borderTex, margin, texSize, 0)
            p.roundBorder:SetColor(lr, lg, lb, la)
            p.roundBorder:SetShown(true)
        else
            if p.rim then
                p.rim:SetShown(false)
            end
            if p.roundBorder then
                p.roundBorder:SetShown(false)
            end
            layoutLines(p.lines, frame, p.ownScale and Pixel.pxOn(frame, 1) or px(1))
            for _, line in pairs(p.lines) do
                line:SetColorTexture(lr, lg, lb, la)
                line:Show()
            end
        end
    end

    -- shadow
    if p.shadowWanted then
        local shown = theme.shadow == true and k.shadows == true
        if shown and not p.shadow then
            p.shadow = newSlice(frame, "BACKGROUND", -8)
            p.shadow:Configure(D.tex.Shadow, 24, 64, 24)
            p.shadow:SetColor(1, 1, 1, 1)
        end
        if p.shadow then
            p.shadow:SetShown(shown)
        end
    elseif p.shadow then
        p.shadow:SetShown(false)
    end

    -- accent edge
    if p.edgeTex then
        if theme.edge == true and not p.pill then
            local width = theme.edgeWidth
            if type(width) ~= "number" then
                width = 2
            end
            width = width < 1 and 1 or (width > 4 and 4 or width)
            layoutEdge(p.edgeTex, frame, p.edgeSide, px(width), rounded and corner or 0)
            local er, eg, eb = D.color("accent")
            if p.er then
                er, eg, eb = p.er, p.eg, p.eb
            end
            p.edgeTex:SetColorTexture(er, eg, eb, 1)
            p.edgeTex:Show()
        else
            p.edgeTex:Hide()
        end
    end
end

-- opts: surface ("bg" | "panel" | "raised"), alpha, border (false omits), shadow (false omits),
-- edge ("LEFT" | "RIGHT" | "TOP" | "BOTTOM"), ownScale (the frame is not below the root: the border is one pixel
-- in the frame's own units).
function D.panel(frame, opts)
    if frame.zuiPanel then
        return frame.zuiPanel
    end
    opts = opts or {}
    local p = setmetatable({ frame = frame, surface = opts.surface or "panel", alpha = opts.alpha,
        shadowWanted = opts.shadow ~= false, ownScale = opts.ownScale == true }, Panel)
    p.fill = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
    p.fill:SetAllPoints(frame)
    if opts.border ~= false then
        p.lines = {}
        for _, name in ipairs({ "top", "bottom", "left", "right" }) do
            local line = frame:CreateTexture(nil, "BORDER", nil, 0)
            snapTexture(line)
            p.lines[name] = line
        end
    end
    if SIDES[opts.edge] then
        p.edgeSide = opts.edge
        p.edgeTex = frame:CreateTexture(nil, "BORDER", nil, 2)
        snapTexture(p.edgeTex)
    end
    frame.zuiPanel = p
    registry[p] = restylePanel
    restylePanel(p)
    return p
end

-- Passing nil for r clears the override.
function Panel:SetColor(r, g, b, a)
    self.fr, self.fg, self.fb = r, g, b
    if a ~= nil then
        self.fa = a
    end
    restylePanel(self)
end

function Panel:SetBorderColor(r, g, b, a)
    self.br, self.bg, self.bb, self.ba = r, g, b, a
    restylePanel(self)
end

function Panel:SetEdgeColor(r, g, b)
    self.er, self.eg, self.eb = r, g, b
    restylePanel(self)
end

function Panel:SetBackgroundAlpha(a)
    self.fa = a
    restylePanel(self)
end

-- A corner radius of D.PILL_RADII (nil: the theme's corners again): fill and outline take the pill textures. The panel
-- frame is expected to be about twice the radius high.
function Panel:SetPill(radius)
    if self.pill ~= radius then
        self.pill = radius
        restylePanel(self)
    end
end

-- Fill and border off or on again; shadow and accent edge go with them.
function Panel:SetBodyShown(shown)
    local hidden = shown == false
    if self.bodyHidden ~= hidden then
        self.bodyHidden = hidden
        restylePanel(self)
    end
end

-- The caller's wish; the theme and the performance profile still decide whether a shadow can show.
function Panel:SetShadowShown(shown)
    self.shadowWanted = shown ~= false
    restylePanel(self)
end

-- Line, glow, text -----------------------------------------------------------------------------------------------

local function restyleLine(t)
    local r, g, b = D.color("line")
    t:SetColorTexture(r, g, b, D.surfaceAlpha(ns.Theme.borderAlpha))
    if t.zuiVertical then
        t:SetWidth(px(1))
    else
        t:SetHeight(px(1))
    end
end

-- A one-pixel line; the caller anchors it (width or height of the other axis is its business).
function D.line(parent, vertical)
    local t = parent:CreateTexture(nil, "BORDER")
    snapTexture(t)
    t.zuiVertical = vertical == true
    registry[t] = restyleLine
    restyleLine(t)
    return t
end

local Glow = {}
Glow.__index = Glow

local NO_GLOW = setmetatable({}, { __index = function()
    return function() end
end })

local function restyleGlow(g)
    local r, gg, b, a = g.r, g.g, g.b, g.a
    if not r then
        r, gg, b, a = D.color("accent")
    end
    g.slice:SetColor(r, gg, b, a)
    g.slice:SetShown(g.wanted and k.glow == true)
end

-- Refused (a no-op object) while the performance profile has no glow.
function D.glow(frame)
    if not k.glow then
        return NO_GLOW
    end
    local g = setmetatable({ wanted = false }, Glow)
    g.slice = newSlice(frame, "OVERLAY", 3)
    g.slice:Configure(D.tex.Glow, 24, 64, 24)
    registry[g] = restyleGlow
    restyleGlow(g)
    return g
end

function Glow:SetColor(r, g, b, a)
    self.r, self.g, self.b, self.a = r, g, b, a or 1
    restyleGlow(self)
end

function Glow:Show()
    self.wanted = true
    restyleGlow(self)
end

function Glow:Hide()
    self.wanted = false
    restyleGlow(self)
end

function Glow:IsShown()
    return self.wanted and k.glow == true
end

function D.text(parent, role, size, outline)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    D.font(fs, role, size, outline)
    fs:SetTextColor(D.color("text"))
    return fs
end

-- The item level number on an item button, as the bags show it: a plain frame over the button (five levels up, no mouse) with a
-- small outlined strong text in its top left corner. Shared by the bags, the character window and the inspection. Returns the
-- frame and the text; the caller sets the text. Made once per button, out of combat for a protected button.
function D.itemLevel(button)
    local overlay = CreateFrame("Frame", nil, button)
    overlay:EnableMouse(false)
    overlay:SetAllPoints(button)
    overlay:SetFrameLevel(button:GetFrameLevel() + 5)
    local text = D.text(overlay, "strong", "small", true)
    text:SetPoint("TOPLEFT", overlay, "TOPLEFT", 3, -3)
    return overlay, text
end

