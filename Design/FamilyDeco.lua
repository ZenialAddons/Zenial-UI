local ADDON, ns = ...

local D = ns.D
local px = ns.Pixel.px

-- Ornament and end pieces of the visual design families (Design/VisualDesigns.lua). The contour is NOT drawn here: it is the
-- material edge of the panel (Panel:SetFamilyEdge in Design/Widgets.lua, fed with `spec.material` of a border role). A module
-- asks VisualDesigns.Style for the description of a role and hands it to one of these helpers; nothing here reads a setting
-- or writes one, and nothing here fills a surface.
--   local deco = D.FamilyDeco(owner, opts)   one per owner (cached in owner.zuiDeco): a child frame of the owner without a
--                                      click area, so decoration can neither enlarge the click area nor swallow clicks.
--                                      opts.level: frame level above the owner (default 9: above the bars, below the
--                                      medallion and the texts; a window of the Blizzard UI wants 0 or below so the
--                                      decoration never lies over its content). A new level is applied on the next call.
--   deco:Begin()                       call first on every layout: shows the frame, hides every texture of the last drawing
--   deco:Frame(spec, opts)             the ornament sprites of a border description (rivets, stars, notch marks, scale marks) and
--                                      the offset shadow. Ornaments are drawn in the corners only, at least 8 px big, and drop
--                                      out when the frame is too small for them or opts.free (free outer margin in px, as
--                                      known by the caller) is smaller than the sprite. The shadow (comic) is drawn only when
--                                      opts.room (free room right and below in px, known by the caller) holds it. opts: mirror
--                                      (the portrait is on the right), medal (the portrait covers the near end: no near
--                                      ornaments), pill (round frame: draws nothing), width (owner width, for the scale marks),
--                                      free, room. A native edge (modern) draws nothing. `free` counts as a number of pixels only; any
--                                      other value (true) is a margin of 0 and leaves no ornament. opts.onEdge: draws nothing but
--                                      spec.star (suess), a 7 px star on the far top corner of the edge, at most 3 px outside the frame
--                                      (needs free >= its overhang when free is given); no rivets, stars, notches or scale marks.
--   deco:Seam(spec, at, top, bottom, mirror)  the join between a portrait and the bars (a joinLeft / joinRight description)
--   deco:Shine(spec, left, right, top) gloss line on a health bar (border.shine)
--   deco:TopShine(spec, left, right, top, mirror)  the short gloss of the compact tactical frame (spec.topShine): a line over a
--                                      fraction of the width from the near end (the right end when mirrored)
--   deco:Segments(bar, fractions, spec, width) marks at fractions of the bar width (pure positions from the width)
--   deco:Header(spec, opts)            head accent: a line of at most 2 px (header description); opts: height, inset
--   deco:Cap(side, spec)               end piece of a bar strip, side "left" | "right": the client texture (griffin) with a plain
--                                      edge piece instead when it does not load, or a pennant sprite (spec.pennant) with the
--                                      crest of the client on it. true when the client texture loaded, false with the
--                                      fallback (the pennant stays without its crest); a single-ended design draws nothing on
--                                      the other side; the right end of a mirrored design is flipped
--   deco:Hide()                        hides frame and textures (the owner draws as before)
--   D.FamilyIconFrame(icon)            the family edge on the panel of an aura or cooldown icon (or takes it back: no view);
--                                      an icon without a panel gets none
--   D.FamilyTint                       gone: a family changes no surface colour. Stays as an empty function for callers not yet cleaned.
-- Textures live in a pool by name, created once; deco.lines is the pool (name -> texture).
local Deco = {}
Deco.__index = Deco
local LEVEL = 9 -- above the bars (up to +5) and the square portrait (+2), below the medallion (+10) and the texts (+20)
local MIN_SIZE = 8 -- no ornament below 8 px

function D.FamilyDeco(owner, opts)
    local deco = owner.zuiDeco
    local level = opts and opts.level
    if deco then
        if level ~= nil and deco.level ~= level then
            deco.level = level
            deco.frame:SetFrameLevel(math.max(0, owner:GetFrameLevel() + level))
        end
        return deco
    end
    level = level or LEVEL
    local frame = CreateFrame("Frame", nil, owner)
    frame:SetAllPoints(owner)
    frame:SetFrameLevel(math.max(0, owner:GetFrameLevel() + level))
    frame:EnableMouse(false)
    deco = setmetatable({ owner = owner, frame = frame, lines = {}, level = level }, Deco)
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
D.FamilyDecoLoads = loads -- shared with Design/Identity.lua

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

-- A sprite of a file in a corner of the owner. flipX / flipY mirror it (sprites are drawn for the top left). False when the
-- file did not load (the texture stays hidden).
local function sprite(self, name, path, color, point, x, y, size, flipX, flipY, sublevel)
    local t = tex(self, name, sublevel)
    if not loads(t, path) then
        t:Hide()
        return false
    end
    t:SetTexCoord(flipX and 1 or 0, flipX and 0 or 1, flipY and 1 or 0, flipY and 0 or 1)
    t:SetVertexColor(color[1], color[2], color[3], color[4])
    t:ClearAllPoints()
    t:SetPoint(point, self.owner, point, x, y)
    t:SetSize(size, size)
    t:Show()
    return true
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

-- The offset shadow of the comic frame: one offset L right of and below the owner, behind the ink. Only with room for it.
local function shadow(self, spec, opts)
    local s = spec.shadow
    if not s or type(opts.room) ~= "number" then
        return
    end
    local dx, dy = px(s.dx), px(s.dy)
    if opts.room < math.max(dx, dy) then
        return
    end
    local owner = self.owner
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

-- Whether an ornament of `size` px fits: not smaller than the minimum, the frame at least four sprites wide and three high,
-- and, when the caller named the free margin, that margin at least as big as the sprite.
local function fits(self, size, opts)
    if opts.free ~= nil and opts.free < size then
        return false
    end
    local w, h = self.owner:GetWidth(), self.owner:GetHeight()
    if type(w) == "number" and type(h) == "number" and not (issecretvalue and (issecretvalue(w) or issecretvalue(h))) then
        if w > 0 and h > 0 and (w < 4 * size or h < 3 * size) then
            return false
        end
    end
    return true
end

function Deco:Frame(spec, opts)
    if not spec or spec.native then
        return
    end
    opts = opts or {}
    if opts.pill then
        return
    end
    -- the free outer margin counts as a number only: anything else (true) is no known margin, so no ornament has room
    if opts.free ~= nil and type(opts.free) ~= "number" then
        opts = setmetatable({ free = 0 }, { __index = opts })
    end
    if opts.onEdge then
        -- the star of a unit frame sits on the far top corner, at most `out` px beyond the edge; nothing else is drawn
        local star = spec.star
        if star and star.texture and star.color and spec.ornament ~= false then
            local size = math.max(px(MIN_SIZE - 1), px(star.size or 7))
            local out = px(math.min(star.out or 3, 3))
            if opts.free == nil or opts.free >= out then
                local mirror = opts.mirror == true
                local point = mirror and "TOPLEFT" or "TOPRIGHT"
                sprite(self, "starEdge", star.texture, star.color, point, mirror and -out or out, out, size, mirror, false, 4)
            end
        end
        return
    end
    shadow(self, spec, opts)
    if spec.ornament == false then
        return
    end
    local mirror, medal = opts.mirror == true, opts.medal == true
    local near = mirror and "RIGHT" or "LEFT"
    local far = mirror and "LEFT" or "RIGHT"
    local sides = medal and { far } or { far, near }
    local pad = px((spec.edgeWidth or 1) + 0)
    -- one sprite per corner on the given sides: rivets and stars in the corner of the frame, notch marks at the inner corner
    local function corners(kind, def, inner)
        if not def or not def.texture or not def.color then
            return
        end
        local size = math.max(px(MIN_SIZE), px(def.size or MIN_SIZE))
        if not fits(self, size, opts) then
            return
        end
        local at = pad + px(def.inset or 0)
        for _, side in ipairs(sides) do
            for _, v in ipairs({ "TOP", "BOTTOM" }) do
                local x = side == "LEFT" and at or -at
                local y = v == "TOP" and -at or at
                local flipX, flipY = side == "RIGHT", v == "BOTTOM"
                sprite(self, kind .. v .. side, def.texture, def.color, v .. side, x, y, size, inner and flipX, inner and flipY, 3)
            end
        end
    end
    corners("rivet", spec.rivets)
    -- the star sits at the outer end only
    if spec.stars then
        local saved = sides
        sides = { far }
        corners("star", spec.stars)
        sides = saved
    end
    corners("notch", spec.notch, true)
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

-- The short gloss of the compact tactical frame: spec.topShine over its fraction of the width, from the near end.
function Deco:TopShine(spec, left, right, top, mirror)
    local s = spec and spec.topShine
    if not s then
        return
    end
    local w = self.owner:GetWidth()
    if type(w) ~= "number" or (issecretvalue and issecretvalue(w)) or w <= 0 then
        return
    end
    local len = (w - left - right) * (s.fraction or 1)
    if mirror then
        strip(self, "topShine", s.color, "TOPRIGHT", -right, -top, "TOPRIGHT", -right, -top, len, px(s.height or 1), 3)
    else
        strip(self, "topShine", s.color, "TOPLEFT", left, -top, "TOPLEFT", left, -top, len, px(s.height or 1), 3)
    end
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

-- A head accent is a line (2 px at most), never a band: the existing hairline of the head takes the colour, nothing is filled.
function Deco:Header(spec, opts)
    if not spec or not spec.fill then
        return
    end
    opts = opts or {}
    local inset = opts.inset or 0
    local h = px(math.min(opts.height or spec.height or 2, 2))
    strip(self, "header", spec.fill, "TOPLEFT", inset, -inset, "TOPRIGHT", -inset, -inset, nil, h, 1)
end

local function capSprite(self, name, path, w, h, point, rel, x, y, flip)
    local t = tex(self, name, 3)
    t:ClearAllPoints()
    if not loads(t, path) then
        t:Hide()
        return nil
    end
    t:SetTexCoord(flip and 1 or 0, flip and 0 or 1, 0, 1)
    t:SetVertexColor(1, 1, 1, 1)
    t:SetSize(w, h)
    t:SetPoint(point, self.owner, rel, x, y)
    t:Show()
    return t
end

-- The hanging banner of the faction designs (Media/Families/Pennant*.tga, made by _dev/tools/make_zui_family_media.py): a 64 x 64
-- file with the 40 x 54 banner at its top left, 1 texel = 1 px at the standard key size (36). The round plaque for the crest sits at
-- `medal` (centre x, y and radius in texels, rim `rim` texels wide). The crest (a file of the client, see the chain in
-- Design/VisualDesigns.lua) is drawn square with its centre of mass on the middle of the plaque and its farthest pixel at `fill`
-- of the plaque radius, so it fills the plaque to about 80 %. The spec only names the files, the geometry lives here next to the sprite.
D.PENNANT = {
    file = 64, size = { 40, 54 }, gap = 3,
    medal = { 20, 24, 17 }, rim = 2.5, fill = 0.8,
}

-- Side of the square crest file in texels of the banner, and its offset from the middle of the cloth (x right, y up): centre of
-- mass on the middle of the plaque. The cloth is mirrored on the right, the plaque lies on its middle line, so the offset stays.
function D.CrestPlace(candidate)
    local P = D.PENNANT
    local side = P.fill * P.medal[3] / candidate.reach
    return side, (0.5 - candidate.mass[1]) * side, P.size[2] / 2 - P.medal[2] + (candidate.mass[2] - 0.5) * side
end

function Deco:Cap(side, spec, scale, drop)
    local name = "cap" .. side
    if not spec or (spec.ends or 0) <= 0 or (spec.ends == 1 and spec.side and side ~= spec.side) then
        for _, n in ipairs({ name, "crest" .. side }) do
            if self.lines[n] then
                self.lines[n]:Hide()
            end
        end
        return false
    end
    local inner, outer = side == "left" and "RIGHT" or "LEFT", side == "left" and "LEFT" or "RIGHT"
    local pennant = spec.pennant
    if pennant and pennant.texture then
        -- pennant: the banner hangs beside the strip (outer end of the strip, `drop` px below its top edge, clear of it by a few
        -- px) with the crest of the client on its plaque; without the crest texture the plain banner stays
        local P = D.PENNANT
        scale = scale or 1
        local w, h = math.max(px(MIN_SIZE), px(P.size[1] * scale)), math.max(px(MIN_SIZE), px(P.size[2] * scale))
        local cloth = tex(self, name, 3)
        cloth:ClearAllPoints()
        if loads(cloth, pennant.texture) then
            local u, v = P.size[1] / P.file, P.size[2] / P.file
            cloth:SetTexCoord(side == "right" and u or 0, side == "right" and 0 or u, 0, v)
            cloth:SetVertexColor(1, 1, 1, 1)
            cloth:SetSize(w, h)
            local gap = px(P.gap * scale)
            if side == "left" then
                cloth:SetPoint("TOPRIGHT", self.owner, "TOPLEFT", -gap, -(drop or 0))
            else
                cloth:SetPoint("TOPLEFT", self.owner, "TOPRIGHT", gap, -(drop or 0))
            end
            cloth:Show()
            local crest = spec.crest
            local c = self.lines["crest" .. side] or tex(self, "crest" .. side, 4)
            -- the first file of the chain that loads; none: the plain banner stays
            local candidate = crest
            local chain, n = crest and crest.fallbacks or {}, 0
            while candidate and not loads(c, candidate.texture) do
                n = n + 1
                candidate = chain[n]
            end
            if candidate then
                local edge, dx, dy = D.CrestPlace(candidate)
                c:SetTexCoord(0, 1, 0, 1)
                c:SetVertexColor(1, 1, 1, 1)
                c:SetSize(math.max(px(MIN_SIZE), px(edge * scale)), math.max(px(MIN_SIZE), px(edge * scale)))
                c:ClearAllPoints()
                c:SetPoint("CENTER", cloth, "CENTER", dx * scale, dy * scale)
                c:Show()
                return true
            end
            c:Hide()
            return false
        end
        cloth:Hide()
    else
        local size = spec.size or { 32, 32 }
        local flip = side == "right" and spec.flipRight == true
        local t = capSprite(self, name, spec.texture, px(size[1]), px(size[2]), inner, outer, 0, 0, flip)
        if t then
            t.zuiFallback = nil
            return true
        end
    end
    -- the client texture did not load: a plain piece of the edge material
    local t = tex(self, name, 3)
    local color = spec.edge or { 0.6, 0.6, 0.6, 1 }
    solid(t, color)
    t:ClearAllPoints()
    t:SetWidth(px(spec.fallbackWidth or 3))
    t:SetPoint("TOP", self.owner, "TOP", 0, 0)
    t:SetPoint("BOTTOM", self.owner, "BOTTOM", 0, 0)
    t:SetPoint(inner, self.owner, outer, 0, 0)
    t:Show()
    t.zuiFallback = true
    return false
end

-- The family edge on the panel of an icon (aura, cooldown): no view (legacy, raid) takes it back. An icon without a panel gets none.
function D.FamilyIconFrame(icon)
    local VD = ns.VisualDesigns
    local view = VD and VD.ViewFor()
    local panel = icon.zuiPanel
    local deco = icon.zuiDeco
    if deco then
        deco:Hide()
    end
    if not panel or not panel.SetFamilyEdge then
        return
    end
    if not view then
        panel:SetFamilyEdge(nil)
        return
    end
    local spec = VD.Style(view, "iconFrame", "normal")
    panel:SetFamilyEdge(spec and spec.material or nil)
end

-- A family changes no surface colour or transparency any more. Empty on purpose: callers that are not cleaned yet keep working.
function D.FamilyTint() end
