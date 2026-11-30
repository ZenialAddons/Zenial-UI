local ADDON, ns = ...

local C, D, L = ns.C, ns.D, ns.L
local TT = ns.TT

local type, format = type, string.format

-- Post calls for unit and item tooltips (TooltipDataProcessor.AddTooltipPostCall, Blizzard_SharedXMLGame/Tooltip/
-- TooltipDataHandler.lua): they run after the client built the tooltip and before it is shown. Unit identity can be secret
-- (name, class, guild, guid): every value is tested before it is read, and a secret one leaves the client's line alone.
-- Tooltip text is only read to compare it and is never stored.

local function readable(value)
    return value ~= nil and not C.secret(value)
end

local function tokenOf(tooltip, data)
    local guid = data and data.guid
    if readable(guid) and type(_G.UnitTokenFromGUID) == "function" then
        local unit = C.guard("tooltip.token", _G.UnitTokenFromGUID, guid)
        if type(unit) == "string" and readable(unit) then
            return unit
        end
    end
    -- the world mouse-over tooltip is the one owned by UIParent
    if tooltip == _G.GameTooltip and tooltip:GetOwner() == _G.UIParent and UnitExists("mouseover") then
        return "mouseover"
    end
end

-- Class colour for players whose class is readable, reaction colour for everything else; nil leaves the client's colour.
local function nameColor(unit, isPlayer)
    if isPlayer == nil then
        return nil
    end
    if isPlayer then
        local _, class = UnitClass(unit)
        if type(class) == "string" and readable(class) then
            return D.classColor(class)
        end
        return nil
    end
    if UnitIsTapDenied(unit) == true then
        return D.color("muted")
    end
    local reaction = UnitReaction(unit, "player")
    if type(reaction) ~= "number" or C.secret(reaction) then
        return nil
    end
    if reaction <= 2 then
        return D.color("danger")
    elseif reaction == 3 then
        return D.color("warning")
    elseif reaction == 4 then
        return D.color("threatHigh")
    end
    return D.color("success")
end

local function dimGuild(tooltip, unit)
    local guild = GetGuildInfo(unit)
    local line = tooltip.TextLeft2
    if type(guild) ~= "string" or not readable(guild) or guild == "" or type(line) ~= "table" then
        return
    end
    local text = line:GetText()
    if type(text) == "string" and readable(text) and text:find(guild, 1, true) then
        line:SetTextColor(D.color("muted"))
    end
end

-- ZenialUtility adds its own "Ziel" line to the world tooltip while its tooltip module, its unit lines and its target
-- switch are all on (ZenialUtilityDB is its live profile and exists only while the addon is loaded).
local function utilityShowsTarget(tooltip)
    local db = _G.ZenialUtilityDB
    if tooltip ~= _G.GameTooltip or type(db) ~= "table" then
        return false
    end
    return db.modTooltip == true and db.ttUnit == true and db.ttTarget == true
end

local function targetLine(tooltip, unit)
    if utilityShowsTarget(tooltip) then
        return
    end
    local target = unit .. "target"
    if UnitExists(target) ~= true then
        return
    end
    local name = C.FullName(target)
    if type(name) == "string" and readable(name) then
        tooltip:AddLine(format(L("Ziel: %s", "Target: %s"), name), D.color("text"))
    end
end

local function run(tooltip, data)
    local cfg = TT.Active()
    if not cfg then
        return
    end
    local unit = tokenOf(tooltip, data)
    if unit then
        local isPlayer = UnitIsPlayer(unit)
        if C.secret(isPlayer) then
            isPlayer = nil
        end
        local r, g, b = nameColor(unit, isPlayer)
        if r and type(tooltip.TextLeft1) == "table" then
            tooltip.TextLeft1:SetTextColor(r, g, b)
        end
        if r then
            TT.SetBarColor(r, g, b)
        end
        if isPlayer == true then
            dimGuild(tooltip, unit)
        end
        if cfg.showTarget == true then
            targetLine(tooltip, unit)
        end
    end
    -- the client shows the bar for units and objects; its own post call ran first
    if cfg.healthBar == "hidden" and type(tooltip.StatusBar) == "table" then
        tooltip.StatusBar:Hide()
    end
end

function TT.OnUnit(tooltip, data)
    C.guard("tooltip.unit", run, tooltip, data)
end

-- Item quality ---------------------------------------------------------------------------------------------------------

local function item(tooltip, data)
    local cfg = TT.Active()
    if not cfg or cfg.qualityBorder ~= true then
        return
    end
    local id = data and data.id
    if type(id) ~= "number" or C.secret(id) then
        return
    end
    local quality = _G.C_Item.GetItemQualityByID(id)
    if type(quality) ~= "number" or C.secret(quality) then
        return
    end
    local r, g, b = _G.C_Item.GetItemQualityColor(quality)
    if type(r) == "number" and type(g) == "number" and type(b) == "number" then
        TT.Tint(tooltip, r, g, b)
    end
end

function TT.OnItem(tooltip, data)
    if type(_G.C_Item) == "table" and type(_G.C_Item.GetItemQualityByID) == "function" then
        C.guard("tooltip.quality", item, tooltip, data)
    end
end
