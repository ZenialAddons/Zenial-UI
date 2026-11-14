local ADDON, ns = ...

local C, UF = ns.C, ns.UF
local L = ns.L

local UnitHealth, UnitHealthMax, UnitHealthMissing, UnitHealthPercent = UnitHealth, UnitHealthMax, UnitHealthMissing, UnitHealthPercent
local UnitPower, UnitPowerMax, UnitPowerMissing, UnitPowerPercent = UnitPower, UnitPowerMax, UnitPowerMissing, UnitPowerPercent
local AbbreviateNumbers = AbbreviateNumbers
local secret = C.secret

-- Secret-safe value text. Health and power may be secret values: they only travel through
-- AbbreviateNumbers, C_StringUtil.RoundToNearestString and SetFormattedText, never through Lua arithmetic,
-- comparison or concatenation. Zero is hidden by alpha, not by a test (the client clamps alpha to 0..1).
local Text = {}
UF.Text = Text

Text.WORD_DEAD = L("Tot", "Dead")
Text.WORD_GHOST = L("Geist", "Ghost")
Text.WORD_OFFLINE = L("Offline", "Offline")

local round = type(C_StringUtil) == "table" and C_StringUtil.RoundToNearestString
local scale100 = type(CurveConstants) == "table" and CurveConstants.ScaleTo100

-- Breakpoints of the abbreviation (largest first); built once, passed on every call.
local OPTIONS = {
    locale = GetLocale(),
    breakpointData = {
        { breakpoint = 1000000000, abbreviation = "B", significandDivisor = 100000000, fractionDivisor = 10,
            abbreviationIsGlobal = false },
        { breakpoint = 1000000, abbreviation = "M", significandDivisor = 100000, fractionDivisor = 10,
            abbreviationIsGlobal = false },
        { breakpoint = 1000, abbreviation = "k", significandDivisor = 100, fractionDivisor = 10,
            abbreviationIsGlobal = false },
        { breakpoint = 0, abbreviation = "", significandDivisor = 1, fractionDivisor = 1, abbreviationIsGlobal = false },
    },
}

-- False when the client lacks one of the helpers: text then stays off instead of erroring.
Text.available = type(AbbreviateNumbers) == "function" and type(round) == "function" and scale100 ~= nil
    and C.has.healthPercent == true

local function abbr(value)
    return AbbreviateNumbers(value, OPTIONS)
end

-- Alpha 0 for a zero, 1 for anything else. A secret goes straight to the sink (native clamping).
local function maskZero(fs, value)
    if secret(value) then
        fs:SetAlpha(value)
    elseif value > 0 then
        fs:SetAlpha(1)
    else
        fs:SetAlpha(0)
    end
end

-- Health -------------------------------------------------------------------------------------------------------

local H = {}
Text.health = H

H.none = function(fs)
    fs:SetText("")
end
H.current = function(fs, unit)
    fs:SetAlpha(1)
    fs:SetText(abbr(UnitHealth(unit)))
end
H.percent = function(fs, unit)
    fs:SetAlpha(1)
    fs:SetFormattedText("%s%%", round(UnitHealthPercent(unit, true, scale100)))
end
H["current-percent"] = function(fs, unit)
    fs:SetAlpha(1)
    fs:SetFormattedText("%s  %s%%", abbr(UnitHealth(unit)), round(UnitHealthPercent(unit, true, scale100)))
end
H["current-max"] = function(fs, unit)
    fs:SetAlpha(1)
    fs:SetFormattedText("%s / %s", abbr(UnitHealth(unit)), abbr(UnitHealthMax(unit)))
end
H.deficit = function(fs, unit)
    local missing = UnitHealthMissing(unit)
    fs:SetFormattedText("-%s", abbr(missing))
    maskZero(fs, missing)
end

-- Power --------------------------------------------------------------------------------------------------------

local P = {}
Text.power = P

P.none = H.none
P.current = function(fs, unit, powerType)
    fs:SetAlpha(1)
    fs:SetText(abbr(UnitPower(unit, powerType)))
end
P.percent = function(fs, unit, powerType)
    fs:SetAlpha(1)
    fs:SetFormattedText("%s%%", round(UnitPowerPercent(unit, powerType, false, scale100)))
end
P["current-percent"] = function(fs, unit, powerType)
    fs:SetAlpha(1)
    fs:SetFormattedText("%s  %s%%", abbr(UnitPower(unit, powerType)),
        round(UnitPowerPercent(unit, powerType, false, scale100)))
end
P["current-max"] = function(fs, unit, powerType)
    fs:SetAlpha(1)
    fs:SetFormattedText("%s / %s", abbr(UnitPower(unit, powerType)), abbr(UnitPowerMax(unit, powerType)))
end
P.deficit = function(fs, unit, powerType)
    local missing = UnitPowerMissing(unit, powerType)
    fs:SetFormattedText("-%s", abbr(missing))
    maskZero(fs, missing)
end

Text.maskZero = maskZero

-- The renderer for a format name; unknown names and a client without the helpers give "none".
function Text.Health(format)
    if not Text.available then
        return H.none
    end
    return H[format] or H.none
end

function Text.Power(format)
    if not Text.available then
        return P.none
    end
    return P[format] or P.none
end

-- Preview (plain numbers only; never used for real units) ---------------------------------------------------------

local function short(n)
    if n >= 1000000 then
        return string.format("%.1fM", n / 1000000)
    elseif n >= 1000 then
        return string.format("%.1fk", n / 1000)
    end
    return string.format("%d", n)
end

-- fraction 0..1 of `max`; same format names as the real renderers.
function Text.Plain(format, fraction, max)
    local current = max * fraction
    if format == "current" then
        return short(current)
    elseif format == "percent" then
        return string.format("%d%%", fraction * 100 + 0.5)
    elseif format == "current-percent" then
        return string.format("%s  %d%%", short(current), fraction * 100 + 0.5)
    elseif format == "current-max" then
        return string.format("%s / %s", short(current), short(max))
    elseif format == "deficit" then
        return fraction >= 1 and "" or string.format("-%s", short(max - current))
    end
    return ""
end
