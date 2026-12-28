local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF

local pcall, pairs, setmetatable = pcall, pairs, setmetatable
local floor, max = math.floor, math.max

-- The pill look of the unit frames (theme.corner = rounded, "Corners"): the bars sit in a pill. (The medallion of
-- theme.portraitShape = round is a separate look, see UF.Medallion; it may overlap the pill.) One holder frame per unit frame spans the block of the health and power bars. It
-- carries the pill panel (fill and outline with rounded ends) and a mask texture of the same pill shape; the mask goes
-- onto every texture that draws a bar or lies on it (fill, background, trail, overlays), so a fill never leaves the
-- rounded outline, whatever the health. The pill textures are nine-slices whose margin is the corner radius, so the
-- radius is the same at every size (D.PillRadius picks the one that fits the height).
-- Above the bars (level +8, below the medallion at +10 and the texts at +20) a second frame of the holder carries the
-- finish: PillShade (inner shadow along the edge, gloss at the top, shade at the bottom; one texture over any bar style)
-- and PillRim (the dark frame of the pill with the edge colour as fine inner line, drawn by the pill panel). Both are
-- nine-slices like the pill, set only at layout. The edge colour (accent, class, elite) therefore no longer is the whole
-- outline but a line inside a dark frame.
-- Only children of the unit frame are touched (holder, textures): nothing protected, so this runs in combat as well.
-- Without the pill look no holder is made, no mask added. A client that cannot slice a mask texture keeps the square
-- look (UF.PillFrame answers nil for that frame).

local WRAP = "CLAMPTOBLACKADDITIVE"
local FINISH_LEVEL = 8

local Pill = {}
UF.Pill = Pill

local function setMask(mask, radius)
    mask:SetTexture(D.tex.Pill[radius], WRAP, WRAP)
    mask:SetTextureSliceMargins(radius, radius, radius, radius)
end

-- The holder of a unit frame, made on first use; nil where the client refuses the mask (frame.zuiPill = false then).
local function holderOf(frame)
    local holder = frame.zuiPill
    if holder ~= nil then
        return holder or nil
    end
    holder = CreateFrame("Frame", nil, frame)
    holder:SetFrameLevel(frame:GetFrameLevel()) -- above the chrome (made first), below the bars
    holder:EnableMouse(false)
    holder:Hide()
    local ok, err = pcall(function()
        local mask = holder:CreateMaskTexture()
        setMask(mask, D.PILL_RADII[1])
        mask:SetAllPoints(holder)
        holder.zuiMask = mask
    end)
    if not ok then
        frame.zuiPill = false
        C.LogFailure("uf.pill.mask", err)
        return nil
    end
    D.panel(holder, { surface = "panel", shadow = false })
    local finish = CreateFrame("Frame", nil, holder)
    finish:SetAllPoints(holder)
    finish:SetFrameLevel(frame:GetFrameLevel() + FINISH_LEVEL)
    finish:EnableMouse(false)
    holder.zuiFinish = finish
    holder.zuiShade = D.Slice(finish, "OVERLAY", 0)
    holder.zuiPanel.rim = D.Slice(finish, "OVERLAY", 1)
    frame.zuiPill = holder
    return holder
end

-- Metrics of the pill look for this frame, or nil (no usable mask, or the frame is too low for a pill). inset: the room
-- above and below the bars; pad: the room texts keep from the pill ends.
function Pill.Metrics(frame)
    if not holderOf(frame) then
        return nil
    end
    local h = frame.zuiH
    local inset = max(3, floor(h * 0.08 + 0.5))
    if not D.PillRadius(h - 2 * inset) then
        return nil
    end
    return { inset = inset, pad = 6 }
end

-- The textures the mask goes onto: both bars and what lies on them.
local function targets(frame)
    local list = {}
    local function add(texture)
        if texture then
            list[#list + 1] = texture
        end
    end
    local function addBar(bar)
        if bar then
            local textures = D.barTextures(bar)
            for i = 1, #textures do
                add(textures[i])
            end
        end
    end
    addBar(frame.zuiHealth)
    addBar(frame.zuiPower)
    add(frame.zuiPred and frame.zuiPred:GetStatusBarTexture())
    add(frame.zuiLowTex)
    add(frame.zuiPowerCost)
    add(frame.zuiRegenBar and frame.zuiRegenBar:GetStatusBarTexture())
    if frame.zuiDotW then
        local dots = ns.Dots.Widget.Textures(frame.zuiDotW)
        for i = 1, #dots do
            add(dots[i])
        end
    end
    return list
end

-- Puts the mask on the textures that are there now (and takes it off all of them when the look is not round). Only
-- textures that are not masked yet are touched, so a repeated call costs nothing.
function Pill.Refresh(frame)
    local holder = frame.zuiPill
    if not holder then
        return
    end
    local mask = holder.zuiMask
    local done = frame.zuiPillDone
    if not done then
        done = setmetatable({}, { __mode = "k" })
        frame.zuiPillDone = done
    end
    if frame.zuiGeo.round then
        local list = targets(frame)
        for i = 1, #list do
            local texture = list[i]
            if not done[texture] then
                done[texture] = true
                local ok, err = pcall(texture.AddMaskTexture, texture, mask)
                if not ok then
                    C.LogFailure("uf.pill.mask", err)
                end
            end
        end
    else
        for texture in pairs(done) do
            done[texture] = nil
            pcall(texture.RemoveMaskTexture, texture, mask)
        end
    end
end

-- Called by UF.LayoutBars before the elements lay out: the holder over the bar block, the radius, the masks.
function Pill.Layout(frame)
    local holder, geo = frame.zuiPill, frame.zuiGeo
    if not geo.round then
        if holder then
            holder:Hide()
            Pill.Refresh(frame)
        end
        return
    end
    holder:ClearAllPoints()
    holder:SetPoint("TOPLEFT", frame, "TOPLEFT", geo.barLeft, -geo.top)
    holder:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -geo.barRight, geo.bottom)
    holder:Show()
    local radius = D.PillRadius(frame.zuiH - geo.top - geo.bottom)
    if radius and radius ~= holder.zuiRadius then
        holder.zuiRadius = radius
        local size = radius <= 12 and 32 or 64
        holder.zuiShade:Configure(D.tex.PillShade[radius], radius, size, 0)
        holder.zuiPanel:SetPill(radius)
        local ok, err = pcall(setMask, holder.zuiMask, radius)
        if not ok then
            C.LogFailure("uf.pill.mask", err)
        end
    end
    -- a restyle of a bar may bring a new fill texture: the mask follows
    if not frame.zuiPillHook then
        frame.zuiPillHook = function()
            Pill.Refresh(frame)
        end
    end
    for _, bar in pairs({ frame.zuiHealth, frame.zuiPower }) do
        bar.zuiOnStyle = frame.zuiPillHook
    end
    Pill.Refresh(frame)
end
