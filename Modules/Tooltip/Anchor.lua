local ADDON, ns = ...

local C, L = ns.C, ns.L
local TT = ns.TT

-- Where tooltips appear and when they are suppressed. The client anchors a default tooltip in GameTooltip_SetDefaultAnchor
-- (Blizzard_SharedXML/SharedTooltipTemplates.lua: SetOwner with ANCHOR_NONE, then a point at the default container); the
-- post-hook on it moves the tooltip to the cursor ("ANCHOR_CURSOR", as the client's own minimap tooltip does) or to the
-- fixed layout item. The client's script does the anchoring first; nothing is replaced.

local function atCursor(tooltip, parent)
    tooltip:SetOwner(parent, "ANCHOR_CURSOR")
    return true
end

local function atHolder(tooltip, holder)
    tooltip:ClearAllPoints()
    tooltip:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 0, 0)
    return true
end

-- The fixed position is a layout item of its own, created when it is first needed.
function TT.EnsureHolder()
    if TT.holder then
        return TT.holder
    end
    TT.holder = ns.Layout.Register("tooltip", {
        title = L("Tooltip", "Tooltip"), group = "interface",
        size = { 240, 100 },
        default = { point = "BOTTOMRIGHT", anchor = "screen", x = -16, y = 120 },
        resizable = false,
        protected = false,
    })
    return TT.holder
end

-- Post-hook of GameTooltip_SetDefaultAnchor(tooltip, parent)
function TT.OnDefaultAnchor(tooltip, parent)
    local cfg = TT.Active()
    if not cfg or type(tooltip) ~= "table" then
        return
    end
    if cfg.anchor == "cursor" and parent ~= nil then
        C.guard("tooltip.anchor", atCursor, tooltip, parent)
    elseif cfg.anchor == "fixed" and TT.holder then
        C.guard("tooltip.anchor", atHolder, tooltip, TT.holder)
    end
end

local MODIFIER = { shift = "IsShiftKeyDown", ctrl = "IsControlKeyDown", alt = "IsAltKeyDown" }

local function modifierDown(mode)
    local name = MODIFIER[mode]
    local fn = name and _G[name]
    return type(fn) == "function" and fn() == true
end

local function hideIfNeeded(tooltip)
    if tooltip:GetOwner() ~= _G.UIParent then
        return
    end
    if type(tooltip.IsTooltipType) ~= "function" or not tooltip:IsTooltipType(_G.Enum.TooltipDataType.Unit) then
        return
    end
    tooltip:Hide()
end

-- OnShow of GameTooltip (HookScript): unit tooltips of the world are not shown in combat; tooltips of interface elements
-- (owned by a frame of the interface) still are, and so is everything while the modifier key is held. The client does the
-- same thing for its edit mode in GameTooltip_OnShow.
function TT.OnShow(tooltip)
    local cfg = TT.Active()
    if not cfg or cfg.hideInCombat ~= true or not C.inCombat() or modifierDown(cfg.combatModifier) then
        return
    end
    C.guard("tooltip.combat", hideIfNeeded, tooltip)
end
