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

-- Family edge ---------------------------------------------------------------------------------------------------
-- The material edge of a visual design family (Design/VisualDesigns.lua, role border): eight textures cut from an atlas in the
-- layout of a Backdrop edgeFile (Media/Families/Edge*.tga, made by _dev/tools/make_zui_family_media.py): eight cells of 32
-- texels (left, right, top, bottom, top-left, top-right, bottom-left, bottom-right), the art in the inner 28 x 28 of a cell, edges
-- repeating along the 32 texels of the height, top and bottom stored rotated. The band (`band` texels) lies at the outer side
-- of the cell, so edgeSize = width * 28 / band puts it exactly on the frame edge. The pieces sit on BORDER level 1: above the
-- plain outline (0), below the accent / classification edge (2).
local FAM_CELL = { left = 0, right = 1, top = 2, bottom = 3, tl = 4, tr = 5, bl = 6, br = 7 }
local FAM_ORDER = { "tl", "tr", "bl", "br", "left", "right", "top", "bottom" }
local ATLAS_W, ATLAS_H = 256, 32

local function secret(value)
    return type(value) ~= "number" or (issecretvalue ~= nil and issecretvalue(value))
end

-- The size of one corner piece in root units, snapped to whole pixels; nil without a material.
local function famEdgeSize(p, m)
    local width = m.width or 1
    local unit = p.ownScale and Pixel.pxOn(p.frame, width) or px(width)
    return unit * 28 / (m.band or 7)
end

local function famCoords(p, w, h)
    local m, parts = p.fam, p.famParts
    if not m or not parts then
        return
    end
    local e = p.famSize
    local repsV = math.max(1, (h - 2 * e) / e)
    local repsH = math.max(1, (w - 2 * e) / e)
    for _, name in ipairs(FAM_ORDER) do
        local t, cell = parts[name], FAM_CELL[name]
        local u0, u1 = (cell * 32 + 2) / ATLAS_W, (cell * 32 + 30) / ATLAS_W
        if cell >= 4 then
            t:SetTexCoord(u0, u1, 2 / ATLAS_H, 30 / ATLAS_H)
        elseif name == "left" or name == "right" then
            t:SetTexCoord(u0, u1, 0, repsV)
        else
            -- rotated by 90 degrees: along the edge runs the texture height, from high to low
            t:SetTexCoord(u0, repsH, u1, repsH, u0, 0, u1, 0)
        end
    end
end

local function famLayout(p, m)
    local frame, parts = p.frame, p.famParts
    if not parts then
        parts = {}
        for _, name in ipairs(FAM_ORDER) do
            local t = frame:CreateTexture(nil, "BORDER", nil, 1)
            if t.SetSnapToPixelGrid then
                t:SetSnapToPixelGrid(false)
                t:SetTexelSnappingBias(0)
            end
            parts[name] = t
        end
        p.famParts = parts
    end
    local e = famEdgeSize(p, m)
    p.famSize = e
    local key = m.texture .. "|" .. e
    if p.famKey ~= key then
        p.famKey, p.famW, p.famH = key, nil, nil
        for _, name in ipairs(FAM_ORDER) do
            local t = parts[name]
            t:SetTexture(m.texture, FAM_CELL[name] < 4 and "REPEAT" or nil, FAM_CELL[name] < 4 and "REPEAT" or nil)
            t:ClearAllPoints()
        end
        parts.tl:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
        parts.tr:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
        parts.bl:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
        parts.br:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
        for _, name in ipairs({ "tl", "tr", "bl", "br" }) do
            parts[name]:SetSize(e, e)
        end
        parts.left:SetPoint("TOPLEFT", parts.tl, "BOTTOMLEFT", 0, 0)
        parts.left:SetPoint("BOTTOMRIGHT", parts.bl, "TOPRIGHT", 0, 0)
        parts.right:SetPoint("TOPLEFT", parts.tr, "BOTTOMLEFT", 0, 0)
        parts.right:SetPoint("BOTTOMRIGHT", parts.br, "TOPRIGHT", 0, 0)
        parts.top:SetPoint("TOPLEFT", parts.tl, "TOPRIGHT", 0, 0)
        parts.top:SetPoint("BOTTOMRIGHT", parts.tr, "BOTTOMLEFT", 0, 0)
        parts.bottom:SetPoint("TOPLEFT", parts.bl, "TOPRIGHT", 0, 0)
        parts.bottom:SetPoint("BOTTOMRIGHT", parts.br, "BOTTOMLEFT", 0, 0)
        local w, h = frame:GetWidth(), frame:GetHeight()
        if secret(w) or secret(h) or w <= 0 or h <= 0 then
            w, h = 4 * e, 4 * e -- size not known yet (the hook corrects it)
        end
        famCoords(p, w, h)
    end
    local tint = m.tint or { 1, 1, 1, 1 }
    for _, name in ipairs(FAM_ORDER) do
        parts[name]:SetVertexColor(tint[1], tint[2], tint[3], tint[4] or 1)
    end
end

local function same4(a, b)
    if a == nil or b == nil then
        return a == b
    end
    return a[1] == b[1] and a[2] == b[2] and a[3] == b[3] and (a[4] or 1) == (b[4] or 1)
end

local function famShow(p, shown)
    local parts = p.famParts
    if parts then
        for _, t in pairs(parts) do
            t:SetShown(shown)
        end
    end
end

-- A frame too small for two corner pieces on each axis gives the edge back to the plain outline.
local function famFit(p)
    local m, frame = p.fam, p.frame
    if not m or not p.famSize then
        return
    end
    local w, h = frame:GetWidth(), frame:GetHeight()
    if secret(w) or secret(h) or w <= 0 or h <= 0 then
        return -- size not resolved yet: the hook comes again
    end
    local small = w < 2 * p.famSize or h < 2 * p.famSize
    if small ~= (p.famSmall == true) then
        p.famSmall = small or nil
        registry[p](p)
        return
    end
    if p.famParts and w > 0 and h > 0 and (p.famW ~= w or p.famH ~= h) then
        p.famW, p.famH = w, h
        famCoords(p, w, h)
    end
end

-- Family plate --------------------------------------------------------------------------------------------------
-- The frame plate of a visual design family (Design/VisualDesigns.lua, Style(view, "border").plate / .line / .body, textures of
-- Media/Families made by _dev/tools/make_zui_family_media.py). A 9-slice of eight pieces (centre transparent) with 1 texel = 1 screen
-- pixel: the corners and edges are `margin` texels, drawn `margin` pixels big (own pieces instead of the shared Slice, whose margin is
-- tied to the texture and would scale the art with the UI). The plate sits on BORDER level 1, the inner line on BORDER level 2 (above
-- it, below nothing of the panel: the accent edge is created later on the same level) and tints with SetFamilyLineColor; the body
-- (colour of the family, alpha of the user's transparency, a light gradient at the top) fills the plate on BACKGROUND level -6 in place
-- of the panel fill. Comic ends in a 3-slice: the far end is one sprite (slanted, stretched vertically).
-- the slanted far end (comic) is three parts: its top and bottom `margin` texels unstretched, only the middle stretches with the height
-- (one stretched sprite turned the pale rim of its top rows into a long grey block on a tall window)
local PLATE_NAMES = { "tl", "tr", "bl", "br", "top", "bottom", "left", "right", "cap", "capTop", "capBottom" }
local PLATE_SWAP = { tl = "tr", tr = "tl", bl = "br", br = "bl", left = "right", right = "left", top = "top", bottom = "bottom" }

local function plateCoords(name, a)
    local b = 1 - a
    if name == "tl" then
        return 0, a, 0, a
    elseif name == "tr" then
        return b, 1, 0, a
    elseif name == "bl" then
        return 0, a, b, 1
    elseif name == "br" then
        return b, 1, b, 1
    elseif name == "top" then
        return a, b, 0, a
    elseif name == "bottom" then
        return a, b, b, 1
    elseif name == "left" then
        return 0, a, a, b
    end
    return b, 1, a, b
end

local function plateUnit(p)
    return p.ownScale and Pixel.pxOn(p.frame, 1) or px(1)
end

local function plateLayer(p, key, sublevel)
    local layers = p.plateLayers
    if not layers then
        layers = {}
        p.plateLayers = layers
    end
    local L = layers[key]
    if not L then
        L = { parts = {}, hidden = {}, sublevel = sublevel }
        for _, name in ipairs(PLATE_NAMES) do
            local t = p.frame:CreateTexture(nil, "BORDER", nil, sublevel)
            t:SetDrawLayer("BORDER", sublevel)
            if t.SetSnapToPixelGrid then
                t:SetSnapToPixelGrid(false)
                t:SetTexelSnappingBias(0)
            end
            t:Hide()
            L.parts[name] = t
        end
        layers[key] = L
    end
    return L
end

local function plateLayerShow(L, shown)
    if not L then
        return
    end
    L.shown = shown
    for name, t in pairs(L.parts) do
        t:SetShown(shown and not L.hidden[name])
    end
end

-- Lays one layer (plate or line) out for the definition `def` { texture, round, size, margin, endTexture, endWidth }.
local function plateLayout(p, L, def, unit, mirror, round, color)
    local parts, frame = L.parts, p.frame
    local texture = (round and def.round) or def.texture
    local m = def.margin * unit
    local cap = def.endTexture ~= nil
    local key = texture .. "|" .. m .. "|" .. tostring(mirror) .. "|" .. tostring(cap) .. "|" .. tostring(def.endTexture) .. "|"
        .. tostring(def.size) .. "|" .. tostring(def.margin)
    if L.key ~= key then
        L.key = key
        local a = def.margin / def.size
        for _, name in ipairs(PLATE_NAMES) do
            local t = parts[name]
            t:ClearAllPoints()
            if name == "cap" or name == "capTop" or name == "capBottom" then
                t:SetTexture(def.endTexture or texture)
                local v0, v1 = 0, 1
                if cap then
                    v0 = name == "capBottom" and 1 - a or (name == "cap" and a or 0)
                    v1 = name == "capTop" and a or (name == "cap" and 1 - a or 1)
                end
                t:SetTexCoord(mirror and 1 or 0, mirror and 0 or 1, v0, v1)
            else
                t:SetTexture(texture)
                local u0, u1, v0, v1 = plateCoords(mirror and PLATE_SWAP[name] or name, a)
                if mirror then
                    u0, u1 = u1, u0
                end
                t:SetTexCoord(u0, u1, v0, v1)
            end
        end
        for _, name in ipairs({ "tl", "tr", "bl", "br" }) do
            parts[name]:SetSize(m, m)
        end
        parts.tl:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
        parts.tr:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
        parts.bl:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
        parts.br:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
        parts.left:SetPoint("TOPLEFT", parts.tl, "BOTTOMLEFT", 0, 0)
        parts.left:SetPoint("BOTTOMRIGHT", parts.bl, "TOPRIGHT", 0, 0)
        parts.right:SetPoint("TOPLEFT", parts.tr, "BOTTOMLEFT", 0, 0)
        parts.right:SetPoint("BOTTOMRIGHT", parts.br, "TOPRIGHT", 0, 0)
        -- top and bottom run between the corners, or between a corner and the end sprite
        local leftTop, leftTopPoint, leftBottom, leftBottomPoint = parts.tl, "TOPRIGHT", parts.bl, "BOTTOMRIGHT"
        local rightTop, rightTopPoint, rightBottom, rightBottomPoint = parts.tr, "BOTTOMLEFT", parts.br, "TOPLEFT"
        local rtY, rbY = 0, 0
        local hidden = L.hidden
        for _, name in ipairs(PLATE_NAMES) do
            hidden[name] = nil
        end
        if cap then
            local c, ct, cb = parts.cap, parts.capTop, parts.capBottom
            local cw = (def.endWidth or 16) * unit
            c:SetWidth(cw)
            ct:SetSize(cw, m)
            cb:SetSize(cw, m)
            local side = mirror and "LEFT" or "RIGHT"
            ct:SetPoint("TOP" .. side, frame, "TOP" .. side, 0, 0)
            cb:SetPoint("BOTTOM" .. side, frame, "BOTTOM" .. side, 0, 0)
            c:SetPoint("TOP" .. side, ct, "BOTTOM" .. side, 0, 0)
            c:SetPoint("BOTTOM" .. side, cb, "TOP" .. side, 0, 0)
            if mirror then
                leftTop, leftTopPoint, leftBottom, leftBottomPoint = ct, "TOPRIGHT", cb, "BOTTOMRIGHT"
                hidden.tl, hidden.bl, hidden.left = true, true, true
            else
                rightTop, rightTopPoint, rightBottom, rightBottomPoint = ct, "TOPLEFT", cb, "BOTTOMLEFT"
                rtY, rbY = -m, m
                hidden.tr, hidden.br, hidden.right = true, true, true
            end
        else
            hidden.cap, hidden.capTop, hidden.capBottom = true, true, true
        end
        parts.top:SetPoint("TOPLEFT", leftTop, leftTopPoint, 0, 0)
        parts.top:SetPoint("BOTTOMRIGHT", rightTop, rightTopPoint, 0, rtY)
        parts.bottom:SetPoint("BOTTOMLEFT", leftBottom, leftBottomPoint, 0, 0)
        parts.bottom:SetPoint("TOPRIGHT", rightBottom, rightBottomPoint, 0, rbY)
    end
    for _, t in pairs(parts) do
        t:SetVertexColor(color[1], color[2], color[3], color[4] or 1)
    end
end

local function plateFill(t, color, a)
    t:SetColorTexture(color[1], color[2], color[3], a)
end

-- The body of the plate: a plus-shaped fill (the corners cut by `cut` pixels so a rounded or chamfered corner of the plate shows no
-- fill outside its rim) with a light gradient over the top.
local function plateBody(p, body, a, unit)
    local frame = p.frame
    local B = p.plateBody
    if not B then
        B = {}
        for _, name in ipairs({ "mid", "top", "bottom", "grad" }) do
            local t = frame:CreateTexture(nil, "BACKGROUND", nil, name == "grad" and -5 or -6)
            t:SetDrawLayer("BACKGROUND", name == "grad" and -5 or -6)
            if t.SetSnapToPixelGrid then
                t:SetSnapToPixelGrid(false)
                t:SetTexelSnappingBias(0)
            end
            B[name] = t
        end
        p.plateBody = B
    end
    local color = body.color
    local cut = (body.cut or 0) * unit
    for _, name in ipairs({ "mid", "top", "bottom" }) do
        plateFill(B[name], color, a)
    end
    B.mid:ClearAllPoints()
    B.mid:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -cut)
    B.mid:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, cut)
    B.mid:Show()
    B.top:ClearAllPoints()
    B.bottom:ClearAllPoints()
    if cut > 0 then
        B.top:SetPoint("TOPLEFT", frame, "TOPLEFT", cut, 0)
        B.top:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -cut, -cut)
        B.bottom:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", cut, cut)
        B.bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -cut, 0)
        B.top:Show()
        B.bottom:Show()
    else
        B.top:Hide()
        B.bottom:Hide()
    end
    local g = B.grad
    local lift = (body.gradient or 0) * a
    if lift > 0 and g.SetGradient and CreateColor then
        g:SetColorTexture(1, 1, 1, 1)
        g:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, lift))
        g:ClearAllPoints()
        g:SetPoint("TOPLEFT", frame, "TOPLEFT", cut, -cut)
        g:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -cut, -cut)
        local fh = frame:GetHeight()
        g:SetHeight(secret(fh) and 1 or math.max(1, fh * 0.5 - cut))
        g:Show()
    else
        g:Hide()
    end
end

local function plateBodyHide(p)
    local B = p.plateBody
    if B then
        for _, t in pairs(B) do
            t:Hide()
        end
    end
end

-- The inner line: the tintable line sprite, or four straight strips when the caller asks for another width than the sprite has.
local function plateLine(p, unit)
    local spec, L = p.plate, p.plateLayers and p.plateLayers.line
    local def = spec and spec.line
    local strips = p.lineStrips
    local custom = p.famLine
    local function off()
        plateLayerShow(L, false)
        if strips then
            for _, t in pairs(strips) do
                t:Hide()
            end
        end
    end
    if not def or p.plateSmall or p.bodyHidden or not (def.show ~= false or custom ~= nil) then
        off()
        return
    end
    local color = def.color or { 1, 1, 1, 1 }
    local width = def.width
    if custom then
        -- a classification, class or accent colour: the colour of the caller, the opacity of the edge
        color = { custom[1], custom[2], custom[3], (custom[4] or 1) * D.surfaceAlpha(ns.Theme.borderAlpha) }
        width = custom[5] or def.width
    end
    if custom and custom[5] and def.width and custom[5] ~= def.width and def.start then
        plateLayerShow(L, false)
        if not strips then
            strips = {}
            for _, name in ipairs({ "top", "bottom", "left", "right" }) do
                local t = p.frame:CreateTexture(nil, "BORDER", nil, 2)
                t:SetDrawLayer("BORDER", 2)
                snapTexture(t)
                strips[name] = t
            end
            p.lineStrips = strips
        end
        local s, w = def.start * unit, width * unit
        for _, t in pairs(strips) do
            t:ClearAllPoints()
            t:SetColorTexture(color[1], color[2], color[3], color[4])
            t:Show()
        end
        strips.top:SetPoint("TOPLEFT", p.frame, "TOPLEFT", s, -s)
        strips.top:SetPoint("TOPRIGHT", p.frame, "TOPRIGHT", -s, -s)
        strips.top:SetHeight(w)
        strips.bottom:SetPoint("BOTTOMLEFT", p.frame, "BOTTOMLEFT", s, s)
        strips.bottom:SetPoint("BOTTOMRIGHT", p.frame, "BOTTOMRIGHT", -s, s)
        strips.bottom:SetHeight(w)
        strips.left:SetPoint("TOPLEFT", p.frame, "TOPLEFT", s, -(s + w))
        strips.left:SetPoint("BOTTOMLEFT", p.frame, "BOTTOMLEFT", s, s + w)
        strips.left:SetWidth(w)
        strips.right:SetPoint("TOPRIGHT", p.frame, "TOPRIGHT", -s, -(s + w))
        strips.right:SetPoint("BOTTOMRIGHT", p.frame, "BOTTOMRIGHT", -s, s + w)
        strips.right:SetWidth(w)
        return
    end
    if strips then
        for _, t in pairs(strips) do
            t:Hide()
        end
    end
    if not L then
        L = plateLayer(p, "line", 2)
    end
    plateLayout(p, L, def, unit, p.plateMirror == true, p.plateRound == true, color)
    plateLayerShow(L, true)
end

local function plateShowAll(p, shown)
    local layers = p.plateLayers
    if layers then
        plateLayerShow(layers.plate, shown)
        if not shown then
            plateLayerShow(layers.line, false)
        end
    end
    if not shown then
        plateBodyHide(p)
        if p.lineStrips then
            for _, t in pairs(p.lineStrips) do
                t:Hide()
            end
        end
    end
end

-- A frame too small for two corner pieces on each axis gives the plate back to the plain outline.
local function plateFit(p)
    local spec, frame = p.plate, p.frame
    if not spec then
        return
    end
    local w, h = frame:GetWidth(), frame:GetHeight()
    if secret(w) or secret(h) or w <= 0 or h <= 0 then
        return -- size not resolved yet: the hook comes again
    end
    local m = spec.plate.margin * plateUnit(p)
    local small = w < 2 * m or h < 2 * m
    if small ~= (p.plateSmall == true) then
        p.plateSmall = small or nil
        registry[p](p)
    end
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
        famShow(p, false)
        plateShowAll(p, false)
        return
    end

    -- fill
    local r, g, b = D.color(p.surface)
    if p.fr then
        r, g, b = p.fr, p.fg, p.fb
    end
    local a = p.fa or D.surfaceAlpha(p.alpha or theme.bgAlpha)
    -- a family plate with a body of its own takes the place of the fill (the transparency stays the user's)
    local plate = p.plate
    local plateOn = plate ~= nil and p.lines ~= nil and not p.plateSmall
    local unit = plateOn and plateUnit(p) or 1
    local body = plateOn and plate.body or nil
    if body then
        if p.round then
            p.round:SetShown(false)
        end
        p.fill:Hide()
        plateBody(p, body, a, unit)
    elseif plateOn or p.plateBody then
        plateBodyHide(p)
    end
    if body then
        -- fill taken over
    elseif rounded and not plateOn then
        -- (a plate is the contour: its corners are baked in, a round fill of another radius would show beside it)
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

    -- border: the family material replaces the straight outline of a frame with square corners and no border colour of the
    -- caller; rounded panels and pills keep their own round edge (in the colour of the material), and a pill with its rim
    -- keeps the rim. A border colour of the caller wins over the material.
    local fam = p.fam
    local famRound = fam and rounded and not (pill and p.rim) and not plateOn
    local famStraight = fam and not rounded and p.br == nil and not p.famSmall and not plateOn
    if not famStraight then
        famShow(p, false)
    end
    if p.lines then
        local lr, lg, lb = D.color("line")
        local la = D.surfaceAlpha(theme.borderAlpha)
        if p.br then
            lr, lg, lb = p.br, p.bg, p.bb
        end
        if p.ba then
            la = p.ba
        end
        if famRound and p.br == nil then
            local c = fam.round or fam.tint
            if c then
                lr, lg, lb, la = c[1], c[2], c[3], c[4] or 1
            end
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
        elseif plateOn then
            -- the plate is the edge: plain outline, round edge and pill rim give way
            for _, line in pairs(p.lines) do
                line:Hide()
            end
            if p.rim then
                p.rim:SetShown(false)
            end
            if p.roundBorder then
                p.roundBorder:SetShown(false)
            end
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
            if famStraight then
                for _, line in pairs(p.lines) do
                    line:Hide()
                end
                famLayout(p, fam)
                famShow(p, true)
                famFit(p)
            else
                layoutLines(p.lines, frame, p.ownScale and Pixel.pxOn(frame, 1) or px(1))
                for _, line in pairs(p.lines) do
                    line:SetColorTexture(lr, lg, lb, la)
                    line:Show()
                end
            end
        end
    end

    -- family plate: pieces, inner line
    if plateOn then
        local L = plateLayer(p, "plate", 1)
        -- the art keeps its own colours; the user's edge opacity (high contrast: opaque) is the alpha of every slice
        local pc = p.plateColor
        if not pc then
            pc = { 1, 1, 1, 1 }
            p.plateColor = pc
        end
        pc[4] = D.surfaceAlpha(theme.borderAlpha)
        plateLayout(p, L, plate.plate, unit, p.plateMirror == true, p.plateRound == true, pc)
        plateLayerShow(L, true)
        plateLine(p, unit)
    else
        plateShowAll(p, false)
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

-- The material edge of a visual design family (Design/VisualDesigns.lua, Style(view, "border").material), or nil for the
-- plain edge again (nothing of the material stays behind). material: texture (atlas), band (texels of the band, 7), width
-- (root units on screen), tint { r, g, b, a } (vertex colour, white for atlases with their own colours), round { r, g, b, a }
-- (colour of the round edge that rounded panels and pills keep). The accent / classification edge stays above it, a
-- border colour set with SetBorderColor and a frame that is too small win over it. Writes no setting.
function Panel:SetFamilyEdge(material)
    if type(material) ~= "table" or type(material.texture) ~= "string" then
        material = nil
    end
    local old = self.fam
    if material == nil and old == nil then
        return
    end
    if material and old and old.texture == material.texture and old.band == material.band and old.width == material.width
        and same4(old.tint, material.tint) and same4(old.round, material.round) then
        return
    end
    self.fam = material
    if material == nil then
        self.famSmall, self.famKey = nil, nil
    elseif not self.famHooked and self.frame.HookScript then
        self.famHooked = true
        self.frame:HookScript("OnSizeChanged", function()
            famFit(self)
        end)
    end
    restylePanel(self)
end

-- The frame plate of a visual design family (Style(view, "border" | "borderCompact") with `plate`, `line`, `body`) or nil for the
-- plain edge again; nothing of the plate stays behind. `spec.plate` and `spec.line` already name the normal or the compact art.
-- opts.mirror: the frame is the mirrored one (portrait on the right): the plate is flipped, the comic end sits on the left.
-- opts.round: the round-portrait variant of the plate (far corners cut) where the family has one. The plate replaces the plain
-- outline, the round edge and a family edge (SetFamilyEdge); a border colour of the caller gives way to it (the inner line takes
-- colours: SetFamilyLineColor). A frame too small for two corners and a panel without border keep the plain edge. Writes no setting.
function Panel:SetFamilyPlate(spec, opts)
    if type(spec) ~= "table" or type(spec.plate) ~= "table" or type(spec.plate.texture) ~= "string"
        or type(spec.plate.margin) ~= "number" or type(spec.plate.size) ~= "number" or spec.plate.size <= 0 then
        spec = nil
    end
    if spec == nil and self.plate == nil then
        return -- before anything is made: this runs on every slot change of a bar and must not allocate
    end
    opts = opts or {}
    local mirror, round = opts.mirror == true, opts.round == true
    self.plate, self.plateMirror, self.plateRound = spec, mirror, round
    if spec == nil then
        self.plateSmall, self.famLine = nil, nil
        if self.plateLayers then
            for _, L in pairs(self.plateLayers) do
                L.key = nil
            end
        end
    elseif not self.plateHooked and self.frame.HookScript then
        self.plateHooked = true
        self.frame:HookScript("OnSizeChanged", function()
            plateFit(self)
        end)
    end
    restylePanel(self)
    if spec then
        plateFit(self)
    end
end

-- Colours the inner line of the family plate (the classification, class or accent colour); r = nil is the colour of the family
-- again. The optional width (pixels) draws the line as straight strips of that width instead of the sprite of the family.
function Panel:SetFamilyLineColor(r, g, b, a, width)
    if r == nil then
        self.famLine = nil
    else
        self.famLine = { r, g, b, a or 1, type(width) == "number" and width or nil }
    end
    if self.plate and not self.plateSmall and not self.bodyHidden then
        plateLine(self, plateUnit(self))
    end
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

