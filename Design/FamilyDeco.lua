local ADDON, ns = ...

local D = ns.D
local px = ns.Pixel.px

-- Drawing helpers of the visual design families (Design/VisualDesigns.lua). A module asks VisualDesigns.Style for the
-- description of a role and hands it to one of these helpers; nothing here reads a setting or writes one.
--   local deco = D.FamilyDeco(owner)   one per owner (cached in owner.zuiDeco): a child frame of the owner without a click
--                                      area, so decoration can neither enlarge the click area nor swallow clicks
--   deco:Begin()                       call first on every layout: shows the frame, hides every texture of the last drawing
--   deco:Frame(spec, opts)             edge (top, bottom, far, near), fine hem, notched corners, rivets, stars and the
--                                      offset shadow of a border description. opts: mirror (the portrait is on the right),
--                                      lead (the top and bottom edge start after it: the apex of a medallion), medal (the
--                                      portrait covers the near end: no near edge), pill (rounded frame keeps its own rim: draws nothing),
--                                      width (owner width: needed for the scale marks)
--   deco:Seam(spec, at, top, bottom, mirror)  the join between a portrait and the bars (a joinLeft / joinRight description)
--   deco:Shine(spec, left, right, top) gloss line on a health bar (border.shine)
--   deco:Segments(bar, fractions, spec, width) marks at fractions of the bar width (pure positions from the width)
--   deco:Header(spec, opts)            head band (header description); opts: height, inset
--   deco:Cap(side, spec)               end piece of a bar strip, side "left" | "right"; true when the client texture loaded,
--                                      false with the plain edge piece instead (or nothing at all for a single-ended design
--                                      on the other side); the right end of a mirrored design is flipped
--   deco:Hide()                        hides frame and textures (the owner draws as before)
--   D.FamilyIconFrame(icon)            the icon frame of the family on an aura or cooldown icon (or takes it back: no view)
--   D.FamilyTint(frame, body, slot)    body tint of a family on the panel of a frame (fill colour, thinner surface); `slot` names
--                                      the fields that remember it on the frame (slot, slot .. "Key"); no body: taken back
-- Textures live in a pool by name, created once; deco.lines is the pool (name -> texture).
local Deco = {}
Deco.__index = Deco
local LEVEL = 9 -- above the bars (up to +5) and the square portrait (+2), below the medallion (+10) and the texts (+20)

function D.FamilyDeco(owner)
    local deco = owner.zuiDeco
    if deco then
        return deco
    end
    local frame = CreateFrame("Frame", nil, owner)
    frame:SetAllPoints(owner)
    frame:SetFrameLevel(owner:GetFrameLevel() + LEVEL)
    frame:EnableMouse(false)
    deco = setmetatable({ owner = owner, frame = frame, lines = {} }, Deco)
    owner.zuiDeco = deco
    return deco
end

local function tex(self, name, sublevel)
    local t = self.lines[name]
    if not t then
        t = self.frame:CreateTexture(nil, "OVERLAY", nil, sublevel or 2)
        t:SetTexture(D.tex.white)
        t:Hide()
        self.lines[name] = t
    end
    return t
end

-- True when the client could load the texture (a failing SetTexture answers false or leaves no texture behind).
local function loads(t, path)
    if type(path) ~= "string" then
        return false
    end
    if t:SetTexture(path) == false then
        return false
    end
    return t:GetTexture() ~= nil
end

local function solid(t, color)
    t:SetTexture(D.tex.white)
    t:SetTexCoord(0, 1, 0, 1)
    t:SetVertexColor(color[1], color[2], color[3], color[4])
end

-- A strip between two corners of the owner; width or height give the thin side.
local function strip(self, name, color, p1, x1, y1, p2, x2, y2, width, height, sublevel)
    local t = tex(self, name, sublevel)
    solid(t, color)
    t:ClearAllPoints()
    t:SetPoint(p1, self.owner, p1, x1, y1)
    t:SetPoint(p2, self.owner, p2, x2, y2)
    if width then
        t:SetWidth(width)
    end
    if height then
        t:SetHeight(height)
    end
    t:Show()
    return t
end

local function square(self, name, color, point, x, y, size, sublevel)
    local t = tex(self, name, sublevel)
    solid(t, color)
    t:ClearAllPoints()
    t:SetPoint(point, self.owner, point, x, y)
    t:SetSize(size, size)
    t:Show()
    return t
end

function Deco:Begin()
    self.frame:Show()
    for _, t in pairs(self.lines) do
        t:Hide()
    end
end

function Deco:Hide()
    self.frame:Hide()
    for _, t in pairs(self.lines) do
        t:Hide()
    end
end

function Deco:Seam(spec, at, top, bottom, mirror)
    if not spec or not spec.color then
        return
    end
    local gap = px(spec.width or 1)
    if mirror then
        strip(self, "seam", spec.color, "TOPRIGHT", -at, -top, "BOTTOMRIGHT", -at, bottom, gap, nil, 3)
    else
        strip(self, "seam", spec.color, "TOPLEFT", at, -top, "BOTTOMLEFT", at, bottom, gap, nil, 3)
    end
end

-- One line of the border along an edge of the owner, `inset` units inside it.
local function ring(self, prefix, color, width, inset, opts)
    local lead = opts.lead or 0
    local mirror, medal = opts.mirror == true, opts.medal == true
    local o = inset
    if mirror then
        strip(self, prefix .. "top", color, "TOPLEFT", o, -o, "TOPRIGHT", -lead - o, -o, nil, width)
        strip(self, prefix .. "bottom", color, "BOTTOMLEFT", o, o, "BOTTOMRIGHT", -lead - o, o, nil, width)
        strip(self, prefix .. "far", color, "TOPLEFT", o, -o, "BOTTOMLEFT", o, o, width, nil)
        if not medal then
            strip(self, prefix .. "near", color, "TOPRIGHT", -o, -o, "BOTTOMRIGHT", -o, o, width, nil)
        end
    else
        strip(self, prefix .. "top", color, "TOPLEFT", lead + o, -o, "TOPRIGHT", -o, -o, nil, width)
        strip(self, prefix .. "bottom", color, "BOTTOMLEFT", lead + o, o, "BOTTOMRIGHT", -o, o, nil, width)
        strip(self, prefix .. "far", color, "TOPRIGHT", -o, -o, "BOTTOMRIGHT", -o, o, width, nil)
        if not medal then
            strip(self, prefix .. "near", color, "TOPLEFT", o, -o, "BOTTOMLEFT", o, o, width, nil)
        end
    end
end

local function shadow(self, spec)
    local s = spec.shadow
    if not s then
        return
    end
    local dx, dy = px(s.dx), px(s.dy)
    local owner = self.owner
    -- below and right of the frame, behind the ink: one offset L (textures do not change the click area)
    local bottom = tex(self, "shadowBottom", 1)
    solid(bottom, s.color)
    bottom:ClearAllPoints()
    bottom:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", dx, 0)
    bottom:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", dx, -dy)
    bottom:Show()
    local far = tex(self, "shadowFar", 1)
    solid(far, s.color)
    far:ClearAllPoints()
    far:SetPoint("TOPLEFT", owner, "TOPRIGHT", 0, -dy)
    far:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", dx, 0)
    far:Show()
end

function Deco:Frame(spec, opts)
    if not spec or spec.native then
        return
    end
    opts = opts or {}
    if opts.pill or not spec.edge then
        return
    end
    local mirror, medal = opts.mirror == true, opts.medal == true
    local width = px(spec.edgeWidth or 1)
    shadow(self, spec)
    ring(self, "", spec.edge, width, 0, opts)
    if spec.hem and spec.hem.color then
        ring(self, "hem", spec.hem.color, px(spec.hem.width or 1), width, opts)
    end
    if spec.ornament == false then
        if not spec.notch then
            return
        end
    end
    -- notched corners: a cut square, the near ones go where the medallion covers the end
    if spec.notch and spec.cut then
        local n = px(spec.notch)
        local near = mirror and "RIGHT" or "LEFT"
        local far = mirror and "LEFT" or "RIGHT"
        square(self, "cutTop" .. far, spec.cut, "TOP" .. far, 0, 0, n, 4)
        square(self, "cutBottom" .. far, spec.cut, "BOTTOM" .. far, 0, 0, n, 4)
        if not medal then
            square(self, "cutTop" .. near, spec.cut, "TOP" .. near, 0, 0, n, 4)
            square(self, "cutBottom" .. near, spec.cut, "BOTTOM" .. near, 0, 0, n, 4)
        end
    end
    if spec.ornament == false then
        return
    end
    local pad = width + (spec.hem and px(spec.hem.width or 1) or 0)
    if spec.rivets then
        local r = spec.rivets
        local size, at = px(r.size), pad + px(r.inset or 1)
        local near = mirror and "RIGHT" or "LEFT"
        local far = mirror and "LEFT" or "RIGHT"
        local sx = function(side) return side == "LEFT" and at or -at end
        square(self, "rivetTop" .. far, r.color, "TOP" .. far, sx(far), -at, size, 3)
        square(self, "rivetBottom" .. far, r.color, "BOTTOM" .. far, sx(far), at, size, 3)
        if not medal then
            square(self, "rivetTop" .. near, r.color, "TOP" .. near, sx(near), -at, size, 3)
            square(self, "rivetBottom" .. near, r.color, "BOTTOM" .. near, sx(near), at, size, 3)
        end
    end
    if spec.stars then
        local s = spec.stars
        local size, at = px(s.size), pad + px(s.inset or 1)
        local far = mirror and "LEFT" or "RIGHT"
        local x = far == "LEFT" and at or -at
        for _, side in ipairs({ "TOP", "BOTTOM" }) do
            local t = tex(self, "star" .. side, 3)
            if loads(t, D.tex.Diamond) then
                t:SetTexCoord(0, 1, 0, 1)
                t:SetVertexColor(s.color[1], s.color[2], s.color[3], s.color[4])
                t:ClearAllPoints()
                t:SetPoint(side .. far, self.owner, side .. far, x, side == "TOP" and -at or at)
                t:SetSize(size, size)
                t:Show()
            else
                t:Hide() -- no star texture: the plain edge stays
            end
        end
    end
    if spec.ticks and spec.ticks > 1 and opts.width then
        -- short scale marks above the bottom edge, evenly spread over the width (positions only)
        local count = spec.ticks
        local color = spec.segmentColor or spec.edge
        for i = 1, count - 1 do
            local t = tex(self, "tick" .. i, 3)
            solid(t, color)
            t:ClearAllPoints()
            local x = math.floor(opts.width * i / count)
            t:SetPoint("BOTTOMLEFT", self.owner, "BOTTOMLEFT", x, pad)
            t:SetPoint("TOPRIGHT", self.owner, "BOTTOMLEFT", x + px(1), pad + px(2))
            t:Show()
        end
    end
end

function Deco:Shine(spec, left, right, top)
    local s = spec and spec.shine
    if not s then
        return
    end
    strip(self, "shine", s.color, "TOPLEFT", left, -top, "TOPRIGHT", -right, -top, nil, px(s.height or 1), 3)
end

function Deco:Segments(bar, fractions, spec, width)
    if not spec or not spec.ornament or type(fractions) ~= "table" or not bar then
        return
    end
    width = width or bar:GetWidth()
    local color = spec.segmentColor
    if not color or not width or width <= 0 then
        return
    end
    for i = 1, #fractions do
        local t = tex(self, "seg" .. i, 3)
        solid(t, color)
        t:ClearAllPoints()
        local x = math.floor(width * fractions[i])
        t:SetPoint("TOPLEFT", bar, "TOPLEFT", x, 0)
        t:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", x, 0)
        t:SetWidth(px(1))
        t:Show()
    end
end

function Deco:Header(spec, opts)
    if not spec or not spec.fill then
        return
    end
    opts = opts or {}
    local inset = opts.inset or 0
    local h = px(opts.height or spec.height or 2)
    strip(self, "header", spec.fill, "TOPLEFT", inset, -inset, "TOPRIGHT", -inset, -inset, nil, h, 1)
end

function Deco:Cap(side, spec)
    local name = "cap" .. side
    if not spec or (spec.ends or 0) <= 0 or (spec.ends == 1 and spec.side and side ~= spec.side) then
        if self.lines[name] then
            self.lines[name]:Hide()
        end
        return false
    end
    local t = tex(self, name, 3)
    t:ClearAllPoints()
    if loads(t, spec.texture) then
        local size = spec.size or { 32, 32 }
        local flip = side == "right" and spec.flipRight == true
        t:SetTexCoord(flip and 1 or 0, flip and 0 or 1, 0, 1)
        t:SetVertexColor(1, 1, 1, 1)
        t:SetSize(px(size[1]), px(size[2]))
        t:SetPoint(side == "left" and "RIGHT" or "LEFT", self.owner, side == "left" and "LEFT" or "RIGHT", 0, 0)
        t:Show()
        t.zuiFallback = nil
        return true
    end
    -- the client texture did not load: a plain piece of the edge material
    local color = spec.edge or { 0.6, 0.6, 0.6, 1 }
    solid(t, color)
    t:SetWidth(px(spec.fallbackWidth or 3))
    t:SetPoint("TOP", self.owner, "TOP", 0, 0)
    t:SetPoint("BOTTOM", self.owner, "BOTTOM", 0, 0)
    t:SetPoint(side == "left" and "RIGHT" or "LEFT", self.owner, side == "left" and "LEFT" or "RIGHT", 0, 0)
    t:Show()
    t.zuiFallback = true
    return false
end

-- The icon frame of the visual design family: a thin frame in the material of the family over the icon edge, a child frame
-- without a click area. No view (legacy, raid): nothing is drawn and a drawn frame goes.
function D.FamilyIconFrame(icon)
    local VD = ns.VisualDesigns
    local view = VD and VD.ViewFor({})
    if not view then
        local deco = icon.zuiDeco
        if deco then
            deco:Hide()
        end
        return
    end
    local deco = D.FamilyDeco(icon)
    deco:Begin()
    deco:Frame(VD.Style(view, "iconFrame", "normal"), {})
end

-- Body tint of a family on the panel of a frame (alliance, horde: fill colour; minimal: thinner surface); restored when it goes.
function D.FamilyTint(frame, body, slot)
    local keySlot = slot .. "Key"
    local panel = frame.zuiPanel
    local old = frame[slot]
    if old and old ~= panel then
        old:SetColor(nil)
        old:SetBackgroundAlpha(nil)
        frame[slot], frame[keySlot] = nil, nil
    end
    if not panel then
        return
    end
    local fill, scale = body and body.fill, body and body.fillScale
    if not fill and not scale then
        if frame[slot] == panel then
            panel:SetColor(nil)
            panel:SetBackgroundAlpha(nil)
            frame[slot], frame[keySlot] = nil, nil
        end
        return
    end
    local key = (fill and (fill[1] + fill[2] * 3 + fill[3] * 7) or 0) .. ":" .. (scale and body.bgAlpha * scale or 0)
    if frame[slot] == panel and frame[keySlot] == key then
        return
    end
    frame[slot], frame[keySlot] = panel, key
    if fill then
        panel:SetColor(fill[1], fill[2], fill[3])
    else
        panel:SetColor(nil)
    end
    if scale then
        panel:SetBackgroundAlpha(body.bgAlpha * scale)
    else
        panel:SetBackgroundAlpha(nil)
    end
end
