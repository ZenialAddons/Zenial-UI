local ADDON, ns = ...

local L, DB = ns.L, ns.DB

-- Shared state and defaults of the action bar module (modules.actionbars). Sizes are root units (the root is
-- 1080 high). Every key a setting can have is listed here: the database drops unknown keys and checks types.
local AB = { NUM_BARS = 8, PER_BAR = 12 }
ns.AB = AB

-- Per bar: the action page of its fixed slots, the binding command prefix and the Blizzard bar it replaces.
-- Pages and prefixes: Blizzard_ActionBar/Shared/MultiActionBars.xml (attribute actionpage, commandNamePrefix),
-- Mainline/MainActionBar.xml (commandNamePrefix ACTION), Blizzard_FrameXML/Bindings_Camelot.xml (ACTIONBUTTON,
-- MULTIACTIONBARnBUTTON). Slot of button i on page p: (p - 1) * 12 + i.
AB.BARS = {
    { page = 1, binding = "ACTIONBUTTON", blizzard = "MainActionBar" },
    { page = 6, binding = "MULTIACTIONBAR1BUTTON", blizzard = "MultiBarBottomLeft" },
    { page = 5, binding = "MULTIACTIONBAR2BUTTON", blizzard = "MultiBarBottomRight" },
    { page = 3, binding = "MULTIACTIONBAR3BUTTON", blizzard = "MultiBarRight" },
    { page = 4, binding = "MULTIACTIONBAR4BUTTON", blizzard = "MultiBarLeft" },
    { page = 13, binding = "MULTIACTIONBAR5BUTTON", blizzard = "MultiBar5" },
    { page = 14, binding = "MULTIACTIONBAR6BUTTON", blizzard = "MultiBar6" },
    { page = 15, binding = "MULTIACTIONBAR7BUTTON", blizzard = "MultiBar7" },
}

-- Default layout positions (root units from the bottom centre of the HUD, or from the screen edge).
-- Bars 1 to 3 stack from 28 units above the bottom; bars 4 and 5 stand at the right edge, 6 to 8 at the left.
AB.PLACE = {
    { point = "BOTTOM", anchor = "hud", x = 0, y = 28 },
    { point = "BOTTOM", anchor = "hud", x = 0, y = 70 },
    { point = "BOTTOM", anchor = "hud", x = 0, y = 112 },
    { point = "RIGHT", anchor = "screen", x = -12, y = 0 },
    { point = "RIGHT", anchor = "screen", x = -52, y = 0 },
    { point = "LEFT", anchor = "screen", x = 12, y = 0 },
    { point = "LEFT", anchor = "screen", x = 52, y = 0 },
    { point = "LEFT", anchor = "screen", x = 92, y = 0 },
}

function AB.Title(n)
    return string.format(L("Aktionsleiste %d", "Action bar %d"), n)
end

local function bar(enabled, perRow)
    return {
        enabled = enabled, buttons = 12, perRow = perRow, buttonSize = 36, spacing = 4,
        visibility = "always", alpha = 1, fadeOutOfCombat = 0,
        showHotkeys = true, showMacroNames = false, showEmpty = true, showCount = true,
    }
end

DB.RegisterDefaults("modules.actionbars", {
    showGcd = true, rangeTint = true, lockInCombatNote = true,
    bar1 = bar(true, 12), bar2 = bar(true, 12), bar3 = bar(true, 12),
    bar4 = bar(true, 1), bar5 = bar(true, 1),
    bar6 = bar(false, 1), bar7 = bar(false, 1), bar8 = bar(false, 1),
})

AB.VISIBILITY = { "always", "combat", "nocombat", "mouseover", "hidden" }

-- The settings of one bar; always the current profile's table.
function AB.Cfg(n)
    local modules = DB.profile and DB.profile.modules
    local db = modules and modules.actionbars
    return db and db["bar" .. n]
end

function AB.Shared()
    local modules = DB.profile and DB.profile.modules
    return modules and modules.actionbars
end
