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

local SIDES = { "top", "bottom", "left", "right" }

local function styleOutline(box)
    local t = px(2)
    local lines, frame = box.lines, box.owner
    local r, g, b = D.color("accent")
    -- a family with an identity: the strip PlateOutline inside the plate edge instead of the four edges (Style.lua)
    local strip = GF.Family.PlateOutline(frame, box, r, g, b, 34)
    for i = 1, 4 do
        lines[SIDES[i]]:SetShown(not strip)
    end
    if strip then
        return
    end
    for i = 1, 4 do
        lines[SIDES[i]]:ClearAllPoints()
        lines[SIDES[i]]:SetColorTexture(r, g, b, 1)
    end
    lines.top:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    lines.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    lines.top:SetHeight(t)
    lines.bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    lines.bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    lines.bottom:SetHeight(t)
    lines.left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -t)
    lines.left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, t)
    lines.left:SetWidth(t)
    lines.right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -t)
    lines.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, t)
    lines.right:SetWidth(t)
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
        local lines = {}
        for i = 1, 4 do
            lines[SIDES[i]] = box:CreateTexture(nil, "OVERLAY")
        end
        box.lines, box.owner = lines, frame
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
