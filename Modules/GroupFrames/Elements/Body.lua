local ADDON, ns = ...

local C, D, UF, Pixel = ns.C, ns.D, ns.UF, ns.Pixel
local GF = ns.GroupFrames

local UnitInRange, UnitIsUnit = UnitInRange, UnitIsUnit
local secret = C.secret
local px = Pixel.px

-- The body of a group frame (chrome without a shadow: there are up to 40 of them), the range fade and the outline
-- of the target.

-- The scale of SetAlphaFromBoolean is not documented (defaults 255 / 0): the values are passed explicitly. Assumption:
-- 0 to 1 like SetAlpha. The pair lives in ns.C (Core/Compat.lua), so a probe result changes one line. A configured
-- fade 0..1 is mapped onto this scale.
local ALPHA_ON, ALPHA_OFF = C.ALPHA_ON, C.ALPHA_OFF
GF.ALPHA_ON, GF.ALPHA_OFF = ALPHA_ON, ALPHA_OFF

local function noop() end

-- The chrome is the library's (UF.CreateChrome); the group frames' settings carry `shadow = false` (Style.lua), which
-- gives the hairline panel with the accent edge and no shadow.
UF.Element("groupbody", {
    Update = noop,

    -- the decoration of the visual design family (Style.lua); draws child regions only
    Layout = function(frame)
        GF.Family.Layout(frame)
    end,
})

-- Range ------------------------------------------------------------------------------------------------------------

local RANGE = "group.range"

-- UnitInRange returns two secret booleans under restrictions: inRange and checkedRange. Only the first can drive the
-- alpha (SetAlphaFromBoolean). A readable "not checked" keeps the frame at full alpha; a secret one cannot be
-- read, so the fade then follows inRange alone.
local function applyRange(frame)
    local inRange, checked = UnitInRange(frame.unit)
    local out = frame.zuiRangeOut
    if secret(inRange) then
        if not secret(checked) and checked == false then
            frame:SetAlpha(ALPHA_ON)
        else
            frame:SetAlphaFromBoolean(inRange, ALPHA_ON, out)
        end
    elseif inRange == false and (secret(checked) or checked ~= false) then
        frame:SetAlpha(out)
    else
        frame:SetAlpha(ALPHA_ON)
    end
    return true
end

local function updateRange(frame)
    -- when the guard trips (or is open) the frame stays at full alpha
    if C.guard(RANGE, applyRange, frame) ~= true then
        frame:SetAlpha(ALPHA_ON)
    end
end

-- The fade is on when the opacity out of range is below 1.
local function rangeOn(range)
    local alpha = range.alpha
    return type(alpha) == "number" and alpha < 1
end

local function rangeOut(range)
    local alpha = range.alpha
    if type(alpha) ~= "number" or alpha ~= alpha then
        alpha = 1
    end
    alpha = alpha < 0 and 0 or (alpha > 1 and 1 or alpha)
    return ALPHA_OFF + (ALPHA_ON - ALPHA_OFF) * alpha
end

UF.Element("grouprange", {
    events = { "UNIT_IN_RANGE_UPDATE" },
    Update = updateRange,

    Enabled = function(frame)
        return rangeOn(frame.zuiGS.range)
    end,

    Style = function(frame)
        local range = frame.zuiGS.range
        frame.zuiRangeOut = rangeOut(range)
        if not rangeOn(range) then
            frame:SetAlpha(ALPHA_ON)
        end
    end,

    Preview = function(frame, fake)
        frame:SetAlpha((rangeOn(frame.zuiGS.range) and fake.inRange == false) and frame.zuiRangeOut or ALPHA_ON)
    end,
})

-- Target outline -------------------------------------------------------------------------------------------------------

-- The target is told by its form, not only by its colour (design review 2, finding 9): four corner angles at the edge of the frame,
-- in every design and profile, while a threat draws a continuous outline inside them (Marks.lua), so both read at once. One texture
-- per corner (as many as the four edges before): the corner of the shipped ring RoundBorder3 (1 texel wide), two pixels per texel,
-- unfiltered; arms of CORNER_W x CORNER_H pixels. The corners lie outside the plate of a family, which keeps its outline for a threat.
local CORNERS = { "tl", "tr", "bl", "br" }
local CORNER_POINT = { tl = "TOPLEFT", tr = "TOPRIGHT", bl = "BOTTOMLEFT", br = "BOTTOMRIGHT" }
local CORNER_TEXELS_W, CORNER_TEXELS_H, RING_TEXELS = 5, 4, 32

local function styleOutline(box)
    local corners, frame = box.corners, box.owner
    local r, g, b = D.color("accent")
    -- a family plate gives up the strip of the target it drew before (Style.lua): one form for the target everywhere
    local painter = box.zuiIdPaintOutline
    if painter then
        painter:Hide()
    end
    box:SetFrameLevel(frame:GetFrameLevel() + 34)
    local w, h = px(2 * CORNER_TEXELS_W), px(2 * CORNER_TEXELS_H)
    local u, v = CORNER_TEXELS_W / RING_TEXELS, CORNER_TEXELS_H / RING_TEXELS
    for i = 1, 4 do
        local key = CORNERS[i]
        local t = corners[key]
        t:ClearAllPoints()
        t:SetPoint(CORNER_POINT[key], frame, CORNER_POINT[key], 0, 0)
        t:SetSize(w, h)
        -- the top left corner of the ring, mirrored for the other three
        local right, bottom = key == "tr" or key == "br", key == "bl" or key == "br"
        t:SetTexCoord(right and u or 0, right and 0 or u, bottom and v or 0, bottom and 0 or v)
        t:SetVertexColor(r, g, b, 1)
        t:Show()
    end
end

GF.StyleTargetOutline = styleOutline

-- UnitIsUnit can be secret on restricted maps (SecretWhenUnitComparisonRestricted): then the outline is a frame
-- that stays shown and whose alpha follows the boolean natively; otherwise a plain show or hide.
local function updateTarget(frame)
    local box = frame.zuiTarget
    if frame.unit == nil then
        box:Hide()
        GF.Family.State(frame, "target", false)
        return
    end
    local same = UnitIsUnit(frame.unit, "target")
    if secret(same) then
        box:SetAlphaFromBoolean(same, ALPHA_ON, ALPHA_OFF)
        box:Show()
        GF.Family.State(frame, "target", false) -- a secret comparison cannot be read: the family edge stays quiet
    else
        box:SetAlpha(ALPHA_ON)
        box:SetShown(same == true)
        GF.Family.State(frame, "target", same == true)
    end
end

UF.Element("grouptarget", {
    globalEvents = { "PLAYER_TARGET_CHANGED" },
    Update = updateTarget,

    Enabled = function(frame)
        return frame.zuiGS.targetHighlight == true
    end,

    Create = function(frame)
        local box = CreateFrame("Frame", nil, frame)
        box:SetAllPoints(frame)
        box:SetFrameLevel(frame:GetFrameLevel() + 34)
        local corners = {}
        for i = 1, 4 do
            local t = box:CreateTexture(nil, "OVERLAY")
            t:SetTexture(D.tex.RoundBorder3, "CLAMP", "CLAMP", "NEAREST")
            corners[CORNERS[i]] = t
        end
        box.corners, box.owner = corners, frame
        box:Hide()
        frame.zuiTarget = box
        styleOutline(box)
        D.register(box, styleOutline)
    end,

    Style = function(frame)
        if frame.zuiGS.targetHighlight ~= true then
            frame.zuiTarget:Hide()
            GF.Family.State(frame, "target", false)
        end
    end,

    -- the preview marks one frame (frame.zuiPrevTarget, set by the preview) as the target
    Preview = function(frame)
        frame.zuiTarget:SetAlpha(ALPHA_ON)
        local marked = frame.zuiGS.targetHighlight == true and frame.zuiPrevTarget == true
        frame.zuiTarget:SetShown(marked)
        GF.Family.State(frame, "target", marked)
    end,
})
