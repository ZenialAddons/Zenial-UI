local ADDON, ns = ...

local DB, L = ns.DB, ns.L

-- Shared base of the tooltip module (modules.tooltip): defaults, the list of restyled tooltip frames and the helpers
-- the other files share. Everything the module does to tooltips is a post-hook or a post call: no tooltip function is
-- replaced, and every hook checks that the module runs and that its own setting is on before it does anything.
local TT = {
    -- Every tooltip frame the client creates from SharedTooltipTemplate (Blizzard_GameTooltip/Mainline/GameTooltip.xml and
    -- Blizzard_UIPanels_Game/Mainline/ItemRef.xml). The world map has no tooltip frame of its own in this build.
    FRAMES = { "GameTooltip", "ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2", "ItemRefShoppingTooltip1",
        "ItemRefShoppingTooltip2", "EmbeddedItemTooltip", "GameNoHeaderTooltip", "GameSmallHeaderTooltip", "BuffFrameTooltip" },
    -- fonts: header, body, small (Blizzard_Fonts_Shared/Shared/FontStyles.xml), base sizes in points
    FONTS = { { "GameTooltipHeaderText", "strong", 14 }, { "GameTooltipText", "body", 12 },
        { "GameTooltipTextSmall", "body", 11 } },
    state = { hooked = false, skins = setmetatable({}, { __mode = "k" }) },
}
ns.TT = TT

TT.defaults = {
    fontScale = 1.0,
    healthBar = "styled",
    anchor = "default",
    -- placement at the cursor (anchor = "cursor"): side of the cursor, direction the tooltip extends in, offsets in pixels
    cursorSide = "below",
    cursorDir = "right",
    cursorX = 16,
    cursorY = 16,
    -- seconds a tooltip stays after the pointer left its unit (0: it closes at once)
    closeAfter = 0,
    hideInCombat = false,
    combatModifier = "shift",
    showTarget = true,
    qualityBorder = true,
    -- item tooltips: count of the item on every own character (needs ZENIAL Community)
    showStock = false,
}

DB.RegisterDefaults("modules.tooltip", TT.defaults)

TT.HEALTH_MODES = { { "styled", L("Schmale Leiste", "Slim bar") }, { "hidden", L("Ausgeblendet", "Hidden") } }
TT.ANCHORS = {
    { "default", L("Standard von Blizzard", "Blizzard default") },
    { "cursor", L("Am Mauszeiger", "At the cursor") },
    { "fixed", L("Feste Position", "Fixed position") },
}
TT.CURSOR_SIDES = { { "below", L("Unter der Maus", "Below the cursor") }, { "above", L("Über der Maus", "Above the cursor") } }
TT.CURSOR_DIRS = { { "right", L("Nach rechts", "To the right") }, { "left", L("Nach links", "To the left") } }
TT.MODIFIERS = { { "none", L("Keine", "None") }, { "shift", L("Umschalt", "Shift") }, { "ctrl", L("Strg", "Ctrl") },
    { "alt", L("Alt", "Alt") } }

-- The settings of the module (nil while the profile is not loaded).
function TT.Cfg()
    local profile = DB.profile
    local modules = profile and profile.modules
    return modules and modules.tooltip
end

-- The settings while the module runs, nil otherwise: every hook starts with this.
function TT.Active()
    local M = ns.TooltipMod
    if M and M.active == true then
        return TT.Cfg()
    end
end

function TT.Known(frame)
    for i = 1, #TT.FRAMES do
        if _G[TT.FRAMES[i]] == frame then
            return true
        end
    end
    return false
end
