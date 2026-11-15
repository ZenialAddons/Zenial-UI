local ADDON, ns = ...

local C, D, Perf, NP = ns.C, ns.D, ns.Perf, ns.NP

local UnitHealth, UnitHealthMax, UnitName, UnitClass = UnitHealth, UnitHealthMax, UnitName, UnitClass
local UnitIsPlayer, UnitIsTapDenied, UnitPlayerControlled = UnitIsPlayer, UnitIsTapDenied, UnitPlayerControlled
local UnitReaction, UnitAffectingCombat, UnitThreatSituation = UnitReaction, UnitAffectingCombat, UnitThreatSituation
local UnitLevel, UnitClassification, UnitExists, UnitIsUnit = UnitLevel, UnitClassification, UnitExists, UnitIsUnit
local GetRaidTargetIndex = GetRaidTargetIndex
local setBar, secret = D.setBar, C.secret

-- What a plate shows for its unit. Everything unit-derived may be a secret value (API_CAPABILITIES A2): health, name
-- and the raid marker only travel to widget sinks; the colour decisions use plain data (tap state, reaction,
-- class of players) and skip a secret threat status.

local MARK = { elite = "+", rare = "R", rareelite = "R+", worldboss = "B" }
local RAID_ROWS, RAID_COLUMNS = 4, 4

-- The scale of SetAlphaFromBoolean is not documented (defaults 255 / 0): both numbers live in ns.C (Core/Compat.lua).
-- Assumption: 0 to 1 like SetAlpha.
local ALPHA_ON, ALPHA_OFF = C.ALPHA_ON, C.ALPHA_OFF

-- Colours ------------------------------------------------------------------------------------------------------------------

local function reactionColor(unit)
    local reaction = UnitReaction("player", unit)
    if not reaction or secret(reaction) then
        return D.color("muted")
    end
    if reaction < 4 then
        return D.color("danger")
    elseif reaction == 4 then
        return D.color("warning")
    end
    return D.color("success")
end

local function tankRole()
    local role = NP.M.db.threat.role
    if role == "TANK" then
        return true
    elseif role == "DAMAGER" then
        return false
    end
    return ns.Situation.role == "TANK"
end

-- Threat status of the player on the unit: 3 securely tanking, 2 insecurely tanking, 1 not tanking but higher
-- threat than the tank, 0 lower threat, nil not on the threat table. The first colour is "has aggro", the second
-- "losing or gaining", the third "no aggro"; a tank wants the aggro, everyone else does not.
local function threatColor(unit)
    if not UnitAffectingCombat(unit) then
        return nil
    end
    local status = UnitThreatSituation("player", unit)
    if secret(status) or status == nil then
        return nil
    end
    local tank = tankRole()
    if status >= 3 then
        return D.color(tank and "success" or "danger")
    elseif status >= 1 then
        return D.color("warning")
    end
    return D.color(tank and "danger" or "success")
end

local function paint(P, r, g, b)
    if P.cr ~= r or P.cg ~= g or P.cb ~= b then
        P.cr, P.cg, P.cb = r, g, b
        D.barColor(P.bar, r, g, b)
    end
end

-- Order: tapped by others, threat (hostile units in combat), class of players, reaction.
function NP.UpdateColor(P)
    if not P.barOn then
        return
    end
    local unit = P.unit
    if UnitIsTapDenied(unit) and not UnitPlayerControlled(unit) then
        paint(P, D.color("muted"))
        return
    end
    if P.threatOn then
        local r, g, b = threatColor(unit)
        if r then
            paint(P, r, g, b)
            return
        end
    end
    if P.classColors and UnitIsPlayer(unit) then
        local _, class = UnitClass(unit)
        if not secret(class) and class then
            paint(P, D.barClassColor(class))
            return
        end
    end
    paint(P, D.tint(reactionColor(unit)))
end

-- Health, name, level -------------------------------------------------------------------------------------------------------

function NP.UpdateHealth(P)
    if not P.barOn then
        return
    end
    local unit = P.unit
    setBar(P.bar, UnitHealth(unit), UnitHealthMax(unit))
    if P.showHealthText then
        P.healthRender(P.healthText, unit)
    end
end

-- Keys of the colour caches, built once: the update paths never concatenate.
local NAME_KEY, LEVEL_KEY = "nameR", "levelR"
local NAME_G, NAME_B, LEVEL_G, LEVEL_B = "nameRg", "nameRb", "levelRg", "levelRb"

local function cacheColor(P, fs, key, kg, kb, r, g, b)
    if P[key] ~= r or P[kg] ~= g or P[kb] ~= b then
        P[key], P[kg], P[kb] = r, g, b
        fs:SetTextColor(r, g, b)
    end
end

function NP.UpdateName(P)
    if not P.showName then
        return
    end
    local unit, fs = P.unit, P.nameText
    fs:SetText((UnitName(unit)) or "")
    if not P.barOn and P.classColors and UnitIsPlayer(unit) then
        local _, class = UnitClass(unit)
        if not secret(class) and class then
            cacheColor(P, fs, NAME_KEY, NAME_G, NAME_B, D.classColor(class))
            return
        end
    end
    cacheColor(P, fs, NAME_KEY, NAME_G, NAME_B, D.color("text"))
end

local function difficulty(level)
    if level < 1 then
        return D.color("danger")
    end
    local color = GetCreatureDifficultyColor and GetCreatureDifficultyColor(level)
    if type(color) == "table" and type(color.r) == "number" then
        return color.r, color.g, color.b
    end
    return D.color("text")
end

function NP.UpdateLevel(P)
    if not P.showLevel then
        return
    end
    local unit, fs = P.unit, P.levelText
    local level = UnitLevel(unit)
    if secret(level) or type(level) ~= "number" then
        fs:SetText("")
        return
    end
    if level < 1 then
        fs:SetText("??")
    else
        fs:SetFormattedText("%d%s", level, MARK[UnitClassification(unit)] or "")
    end
    -- the difficulty colour only depends on the level: looked up when the level changes
    if P.colorLevel ~= level then
        P.colorLevel = level
        cacheColor(P, fs, LEVEL_KEY, LEVEL_G, LEVEL_B, difficulty(level))
    end
end

-- Raid marker --------------------------------------------------------------------------------------------------------------

-- The index is a number or nil, possibly secret: a truth test is allowed, the sprite cell takes the secret.
function NP.UpdateRaid(P)
    if not P.raidOn then
        return
    end
    local index = GetRaidTargetIndex(P.unit)
    local tex = P.raidIcon
    if index then
        tex:SetSpriteSheetCell(index, RAID_ROWS, RAID_COLUMNS)
        tex:Show()
    else
        tex:Hide()
    end
end

-- Target highlight and dimming -------------------------------------------------------------------------------------------------

local function fromBoolean(frame, flag, whenTrue, whenFalse)
    frame:SetAlphaFromBoolean(flag, whenTrue, whenFalse)
    return true
end

-- True, false, or a secret boolean; nil when the comparison is not available (unit tokens that cannot be compared).
local function isTarget(unit)
    return C.guard("plates.target", UnitIsUnit, unit, "target")
end

-- Plain flag: ordinary branching. Secret flag: only the boolean-driven setters see it. Without them the highlight
-- stays off and the plate is not dimmed.
function NP.UpdateTarget(P)
    local hl, dim = P.hlOn and P.hl, P.dim
    local dimOn = dim < 0.999
    if not hl and not dimOn then
        return
    end
    if not UnitExists("target") then
        if hl then
            hl:SetAlpha(ALPHA_OFF)
        end
        P:SetAlpha(1)
        return
    end
    local flag = isTarget(P.unit)
    if secret(flag) then
        if C.has.alphaFromBoolean and C.broken["plates.alphaBoolean"] ~= true then
            if hl and C.guard("plates.alphaBoolean", fromBoolean, hl, flag, ALPHA_ON, ALPHA_OFF) ~= true then
                hl:SetAlpha(ALPHA_OFF)
            end
            if dimOn and C.guard("plates.alphaBoolean", fromBoolean, P, flag, 1, dim) ~= true then
                P:SetAlpha(1)
            end
        else
            if hl then
                hl:SetAlpha(ALPHA_OFF)
            end
            P:SetAlpha(1)
        end
        return
    end
    local on = flag == true
    if hl then
        hl:SetAlpha(on and ALPHA_ON or ALPHA_OFF)
    end
    P:SetAlpha((on or not dimOn) and 1 or dim)
end

-- Everything -------------------------------------------------------------------------------------------------------------------

function NP.UpdateAll(P)
    NP.UpdateColor(P)
    NP.UpdateHealth(P)
    NP.UpdateName(P)
    NP.UpdateLevel(P)
    NP.UpdateRaid(P)
    NP.UpdateTarget(P)
end

-- Unit event -> update, one plate at a time.
local HANDLER = {
    UNIT_HEALTH = NP.UpdateHealth,
    UNIT_MAXHEALTH = NP.UpdateHealth,
    UNIT_NAME_UPDATE = NP.UpdateName,
    UNIT_LEVEL = NP.UpdateLevel,
    UNIT_CLASSIFICATION_CHANGED = NP.UpdateLevel,
    UNIT_THREAT_LIST_UPDATE = NP.UpdateColor,
    UNIT_THREAT_SITUATION_UPDATE = NP.UpdateColor,
}
NP.HANDLER = HANDLER
