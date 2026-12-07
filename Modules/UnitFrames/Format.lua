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
-- the maximum alone: the small text of the "current / max" readout (Text.Split)
H.max = function(fs, unit)
    fs:SetAlpha(1)
    fs:SetText(abbr(UnitHealthMax(unit)))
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

-- Power after the running cast (player frame). The current power stays secret: the client evaluates a curve on its
-- percentage (UnitPowerPercent), which maps it to what remains after the cost (`cost.remain`, absolute), the same in
-- percent (`cost.percent`) or what is missing then (`cost.missing`); the curves come from Elements/Power.lua. The cost is
-- plain spell data, its text (`cost.text`, `cost.percentText`) is made once per cast. The cost follows in the muted colour.
local A = {}

local suffixColor, suffixHex
local FMT = {}
local function fmt(base)
    local r, g, b = ns.D.color("muted")
    if r ~= suffixColor then
        suffixColor = r
        suffixHex = string.format("|cff%02x%02x%02x", r * 255 + 0.5, g * 255 + 0.5, b * 255 + 0.5)
        for k in pairs(FMT) do
            FMT[k] = nil
        end
    end
    local f = FMT[base]
    if not f then
        f = base .. "  " .. suffixHex .. "-%s|r"
        FMT[base] = f
    end
    return f
end

A.current = function(fs, unit, powerType, cost)
    fs:SetAlpha(1)
    fs:SetFormattedText(fmt("%s"), abbr(UnitPowerPercent(unit, powerType, false, cost.remain)), cost.text)
end
A.percent = function(fs, unit, powerType, cost)
    fs:SetAlpha(1)
    fs:SetFormattedText(fmt("%s%%"), round(UnitPowerPercent(unit, powerType, false, cost.percent)), cost.percentText)
end
A["current-percent"] = function(fs, unit, powerType, cost)
    fs:SetAlpha(1)
    fs:SetFormattedText(fmt("%s  %s%%"), abbr(UnitPowerPercent(unit, powerType, false, cost.remain)),
        round(UnitPowerPercent(unit, powerType, false, cost.percent)), cost.text)
end
A["current-max"] = function(fs, unit, powerType, cost)
    fs:SetAlpha(1)
    fs:SetFormattedText(fmt("%s / %s"), abbr(UnitPowerPercent(unit, powerType, false, cost.remain)),
        abbr(UnitPowerMax(unit, powerType)), cost.text)
end
A.deficit = function(fs, unit, powerType, cost)
    fs:SetAlpha(1)
    fs:SetFormattedText(fmt("-%s"), abbr(UnitPowerPercent(unit, powerType, false, cost.missing)), cost.text)
end

-- The renderer of the power after a cast for a format name, nil when there is none (format "none", no curves).
function Text.PowerAfter(format)
    if not Text.available or not C.has.curves then
        return nil
    end
    return A[format]
end

-- The cost as text, absolute and in percent of `max` (plain numbers).
function Text.Cost(cost, max)
    return abbr(cost), string.format("%d%%", cost / max * 100 + 0.5)
end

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

-- The two renderers of a health format for a frame with a readout (a big and a small text, Design/Identity): big, small. The values
-- are secret in combat and cannot be cut apart as text, so each part has a renderer of its own. A part the format does not have is
-- the empty renderer.
local SPLIT = {
    current = { H.current },
    percent = { H.percent },
    ["current-percent"] = { H.current, H.percent },
    ["current-max"] = { H.current, H.max },
    deficit = { H.deficit },
}

function Text.Split(format)
    local parts = Text.available and SPLIT[format]
    if not parts then
        return H.none, H.none
    end
    return parts[1], parts[2] or H.none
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
Text.Short = short
Text.Options = OPTIONS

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

-- The two texts of Text.Split as plain strings (preview only): big, small ("" for a part the format does not have).
function Text.PlainSplit(format, fraction, max)
    local current = max * fraction
    if format == "current" then
        return short(current), ""
    elseif format == "percent" then
        return string.format("%d%%", fraction * 100 + 0.5), ""
    elseif format == "current-percent" then
        return short(current), string.format("%d%%", fraction * 100 + 0.5)
    elseif format == "current-max" then
        return short(current), short(max)
    elseif format == "deficit" then
        return fraction >= 1 and "" or string.format("-%s", short(max - current)), ""
    end
    return "", ""
end
