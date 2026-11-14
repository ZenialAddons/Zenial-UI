local ADDON, ns = ...

local C, D, UF, Pixel = ns.C, ns.D, ns.UF, ns.Pixel
local GF = ns.GroupFrames

local UnitInRange, UnitIsUnit = UnitInRange, UnitIsUnit
local secret = C.secret
local px = Pixel.px

-- The body of a group frame (chrome without a shadow: there are up to 40 of them), the range fade and the outline
-- of the target.

-- The scale of SetAlphaFromBoolean is not documented (defaults 255 / 0): the values are passed explicitly. Assumption:
-- 0 to 1 like SetAlpha. The castbar module keeps the same pair in Modules/Castbars/Cast.lua; both numbers live here
-- so a probe result changes one line. A configured fade 0..1 is mapped onto this scale.
local ALPHA_ON, ALPHA_OFF = 1, 0
GF.ALPHA_ON, GF.ALPHA_OFF = ALPHA_ON, ALPHA_OFF

local function noop() end

UF.Element("groupbody", {
    Update = noop,

    -- The library creates its chrome on first use (with a shadow). Creating it here first, before the library asks,
    -- gives the group frames a hairline panel with the accent edge and no shadow.
    Create = function(frame)
        local chrome = CreateFrame("Frame", nil, frame)
        chrome:SetAllPoints(frame)
        chrome:SetFrameLevel(frame:GetFrameLevel())
        D.panel(chrome, { edge = "LEFT", shadow = false })
        frame.zuiChromes.LEFT = chrome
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
        return frame.zuiGS.range.enabled == true
    end,

    Style = function(frame)
        local range = frame.zuiGS.range
        frame.zuiRangeOut = rangeOut(range)
        if range.enabled ~= true then
            frame:SetAlpha(ALPHA_ON)
        end
    end,

    Preview = function(frame, fake)
        frame:SetAlpha((frame.zuiGS.range.enabled == true and fake.inRange == false) and frame.zuiRangeOut or ALPHA_ON)
    end,
})

-- Target outline -------------------------------------------------------------------------------------------------------

local SIDES = { "top", "bottom", "left", "right" }

local function styleOutline(box)
    local t = px(2)
    local lines, frame = box.lines, box.owner
    local r, g, b = D.color("accent")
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

-- UnitIsUnit can be secret on restricted maps (SecretWhenUnitComparisonRestricted): then the outline is a frame
-- that stays shown and whose alpha follows the boolean natively; otherwise a plain show or hide.
local function updateTarget(frame)
    local box = frame.zuiTarget
    local same = UnitIsUnit(frame.unit, "target")
    if secret(same) then
        box:SetAlphaFromBoolean(same, ALPHA_ON, ALPHA_OFF)
        box:Show()
    else
        box:SetAlpha(ALPHA_ON)
        box:SetShown(same == true)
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
        end
    end,

    -- the preview marks one frame (frame.zuiPrevTarget, set by the preview) as the target
    Preview = function(frame)
        frame.zuiTarget:SetAlpha(ALPHA_ON)
        frame.zuiTarget:SetShown(frame.zuiGS.targetHighlight == true and frame.zuiPrevTarget == true)
    end,
})
