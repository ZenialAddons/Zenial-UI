local ADDON, ns = ...

local C, L = ns.C, ns.L
local DBars = ns.DBars

local type, format, floor, min = type, string.format, math.floor, math.min

-- What the bars show. A reader fills `out` and returns true (show the bar), false (nothing to show) or raises (the
-- caller wraps it in C.guard). Values the client could hand out as secrets are never compared or computed with:
-- out.secret is set and the bar only passes them on to the widget sinks. Nothing here allocates a table per call.
local Sources = {}
DBars.Sources = Sources

local function plainNumber(v)
    return type(v) == "number" and not C.secret(v)
end

-- Rested-state helpers ----------------------------------------------------------------------------------------------

-- UnitLevel and GetMaxPlayerLevel (PlayerScriptDocumentation, UnitDocumentation) carry no secret flag. The client's own
-- bar asks GameRulesUtil.GetEffectiveMaxLevelForPlayer (SharedXML/GameRulesUtil.lua), which timerunner rules change; the
-- brief names GetMaxPlayerLevel, so that is what is used.
local function atMaxLevel()
    local level, cap = UnitLevel("player"), GetMaxPlayerLevel()
    return plainNumber(level) and plainNumber(cap) and cap > 0 and level >= cap
end
Sources.AtMaxLevel = atMaxLevel

local function xpDisabled()
    return type(IsXPUserDisabled) == "function" and IsXPUserDisabled() == true
end

-- Experience ---------------------------------------------------------------------------------------------------------

function Sources.xp(out, cfg)
    out.name, out.reaction, out.rested, out.secret, out.full = nil, nil, nil, false, false
    if xpDisabled() then
        return false
    end
    local capped = C.guard("databars.maxlevel", atMaxLevel)
    if capped then
        if cfg.showAtMax ~= true then
            return false
        end
        out.value, out.max, out.full = 1, 1, true
        return true
    end
    local cur, maximum = UnitXP("player"), UnitXPMax("player")
    out.value, out.max = cur, maximum
    if C.secret(cur) or C.secret(maximum) then
        out.secret = true
        return true
    end
    if type(cur) ~= "number" or type(maximum) ~= "number" or maximum <= 0 then
        return false
    end
    local rested = GetXPExhaustion()
    if plainNumber(rested) and rested > 0 then
        out.rested = rested
    end
    return true
end

-- Reputation ---------------------------------------------------------------------------------------------------------

-- C_Reputation.GetWatchedFactionData() -> FactionData { factionID, name, reaction, currentReactionThreshold,
-- nextReactionThreshold, currentStanding, ... } (ReputationInfoDocumentation.lua). Older clients had the global
-- GetWatchedFactionInfo() -> name, reaction, min, max, value, factionID; used only when the table API is missing.
-- Friendship, renown and paragon factions are drawn from the same plain standing fields; the client's own bar has
-- special cases for them that are not copied.
local function watched()
    if type(C_Reputation) == "table" and type(C_Reputation.GetWatchedFactionData) == "function" then
        local data = C_Reputation.GetWatchedFactionData()
        if type(data) ~= "table" then
            return nil
        end
        return data.name, data.reaction, data.currentReactionThreshold, data.nextReactionThreshold,
            data.currentStanding, data.factionID
    end
    if type(GetWatchedFactionInfo) == "function" then
        return GetWatchedFactionInfo()
    end
    -- neither API: the reader fails (the guard counts it) instead of reporting "nothing watched"
    error("no watched faction API")
end

function Sources.rep(out)
    out.rested, out.secret, out.full = nil, false, false
    local name, reaction, low, high, standing, id = watched()
    if type(name) ~= "string" or name == "" or id == 0 or C.secret(name) then
        out.name = nil
        return false
    end
    if not (plainNumber(reaction) and plainNumber(low) and plainNumber(high) and plainNumber(standing)) then
        return false
    end
    out.name, out.reaction = name, reaction
    local span = high - low
    if span <= 0 then
        out.value, out.max, out.full = 1, 1, true
    else
        out.value, out.max = standing - low, span
    end
    return true
end

-- Pet experience (hunters) --------------------------------------------------------------------------------------------

-- GetPetExperience() -> current, next. It is not in the generated API documentation, but the client's own camelot pet
-- bar calls it (Blizzard_StatusTrackingBar/Camelot/PetExpBar.lua), so the presence of the function is the test.
function Sources.petAvailable()
    if type(GetPetExperience) ~= "function" or type(UnitClass) ~= "function" then
        return false
    end
    local _, class = UnitClass("player")
    return not C.secret(class) and class == "HUNTER"
end

function Sources.pet(out)
    out.name, out.reaction, out.rested, out.secret, out.full = nil, nil, nil, false, false
    if not UnitExists("pet") then
        return false
    end
    local cur, maximum = GetPetExperience()
    out.value, out.max = cur, maximum
    if C.secret(cur) or C.secret(maximum) then
        out.secret = true
        return true
    end
    return type(cur) == "number" and type(maximum) == "number" and maximum > 0
end

-- Sample values for the editor ------------------------------------------------------------------------------------------

function Sources.sample(key, out)
    out.secret, out.full, out.rested, out.name, out.reaction = false, false, nil, nil, nil
    if key == "xp" then
        out.value, out.max, out.rested = 420, 1000, 200
    elseif key == "rep" then
        out.name, out.reaction = L("Beispiel-Fraktion", "Sample faction"), 6
        out.value, out.max = 1800, 3000
    else
        out.value, out.max = 300, 1000
    end
    return true
end

-- Texts ------------------------------------------------------------------------------------------------------------------

local LABELS = {
    L("Hasserfüllt", "Hated"), L("Feindselig", "Hostile"), L("Unfreundlich", "Unfriendly"), L("Neutral", "Neutral"),
    L("Freundlich", "Friendly"), L("Wohlwollend", "Honored"), L("Respektvoll", "Revered"), L("Ehrfürchtig", "Exalted"),
}

function Sources.StandingLabel(reaction)
    return LABELS[reaction]
end

local function number(v)
    if type(BreakUpLargeNumbers) == "function" then
        local ok, text = pcall(BreakUpLargeNumbers, v)
        if ok and type(text) == "string" then
            return text
        end
    end
    return format("%d", floor(v + 0.5))
end
Sources.Number = number

function Sources.Percent(d)
    if d.max <= 0 then
        return 0
    end
    return min(d.value / d.max * 100, 100)
end

-- Plain text of a bar for a text mode ("" for none). Secret values never get here.
function Sources.Text(d, mode)
    if mode == "none" then
        return ""
    end
    local head = d.name and (d.name .. "  ") or ""
    if d.full then
        -- nothing left to fill (maximum level, exalted): the name is all there is to say
        return d.name or ""
    end
    local pct = Sources.Percent(d)
    if mode == "percent" then
        return format("%s%.1f%%", head, pct)
    elseif mode == "value" then
        return format("%s%s / %s", head, number(d.value), number(d.max))
    end
    return format("%s%s / %s (%.1f%%)", head, number(d.value), number(d.max), pct)
end
