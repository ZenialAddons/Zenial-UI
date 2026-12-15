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

-- The pet bar and the stance bar (Special.lua, PetBar.lua, StanceBar.lua): bars of their own with their own settings
-- under modules.actionbars.<key>. Blizzard names and binding prefixes: Blizzard_ActionBar/Mainline/PetActionBar.xml
-- and StanceBar.xml (commandNamePrefix BONUSACTION and SHAPESHIFT, ten buttons), Bindings_Camelot.xml
-- (BONUSACTIONBUTTONn, SHAPESHIFTBUTTONn). The default places are root units like AB.PLACE: the pet bar above the
-- main bars and left of the centre, the stance bar left of the main bar.
AB.SPECIAL = {
    petbar = { key = "petbar", max = 10, binding = "BONUSACTIONBUTTON", blizzard = "PetActionBar",
        header = "ZenialUIPetBar", button = "ZenialUIPetButton",
        place = { point = "BOTTOM", anchor = "hud", x = -320, y = 152 } },
    stancebar = { key = "stancebar", max = 10, binding = "SHAPESHIFTBUTTON", blizzard = "StanceBar",
        header = "ZenialUIStanceBar", button = "ZenialUIStanceButton",
        place = { point = "BOTTOM", anchor = "hud", x = -300, y = 28 } },
}
AB.SPECIAL_KEYS = { "petbar", "stancebar" }

function AB.SpecialTitle(key)
    if key == "petbar" then
        return L("Begleiterleiste", "Pet bar")
    end
    return L("Haltungsleiste", "Stance bar")
end

-- The micro menu, the bag bar and the totem bar (MicroMenu.lua, BagBar.lua, TotemBar.lua): Blizzard's own frames,
-- gathered or moved by the layout system. The default places are root units like AB.PLACE: the bag bar in the
-- bottom right corner of the screen, the micro menu directly above it, the totem bar above the pet bar.
AB.EXTRA_KEYS = { "micromenu", "bagbar", "totembar" }
AB.EXTRA_PLACE = {
    micromenu = { point = "BOTTOMRIGHT", anchor = "screen", x = 0, y = 65 }, -- directly above the bag bar (61 high)
    bagbar = { point = "BOTTOMRIGHT", anchor = "screen", x = 0, y = 0 },
    totembar = { point = "BOTTOM", anchor = "hud", x = -300, y = 192 },
}

function AB.ExtraTitle(key)
    if key == "micromenu" then
        return L("Mikromenü", "Micro menu")
    elseif key == "bagbar" then
        return L("Taschenleiste", "Bag bar")
    end
    return L("Totemleiste", "Totem bar")
end

-- Blizzard's leave-vehicle button (VehicleLeave.lua): a layout item of its own, not an "extra". Its default place
-- mirrors the pet bar's: above the main bars, right of the centre.
AB.VEHICLE_PLACE = { point = "BOTTOM", anchor = "hud", x = 300, y = 152 }

function AB.VehicleTitle()
    return L("Fahrzeug verlassen", "Leave vehicle")
end

local function special(perRow)
    return {
        enabled = true, buttonSize = 32, spacing = 4, perRow = perRow,
        visibility = "always", alpha = 1, fadeOutOfCombat = 0, showHotkeys = true,
    }
end

-- rowsUp: a bar with several rows fills from the bottom row upward (button 1 at the bottom left), as Blizzard's
-- main bar, bottom bars and bars 6 to 8 do; the two right-hand bars fill from the top.
local function bar(enabled, perRow, rowsUp)
    return {
        enabled = enabled, buttons = 12, perRow = perRow, rowsUp = rowsUp == true, buttonSize = 36, spacing = 4,
        visibility = "always", alpha = 1, fadeOutOfCombat = 0,
        showHotkeys = true, showMacroNames = false, showEmpty = true, showCount = true,
    }
end

DB.RegisterDefaults("modules.actionbars", {
    showGcd = true, rangeTint = true, lockInCombatNote = true,
    finisherGlow = false, -- finishers at full combo points and abilities like Riposte or Execute glow (Ready.lua)
    bar1 = bar(true, 12, true), bar2 = bar(true, 12, true), bar3 = bar(true, 12, true),
    bar4 = bar(true, 1, false), bar5 = bar(true, 1, false),
    bar6 = bar(false, 1, true), bar7 = bar(false, 1, true), bar8 = bar(false, 1, true),
    petbar = special(10), stancebar = special(10),
    micromenu = { enabled = true, orientation = "horizontal", spacing = -5, visibility = "always" },
    bagbar = { enabled = true, orientation = "horizontal", spacing = 2, freeSlots = true, ammo = true, money = true,
        visibility = "always", buttons = "all" },
    totembar = { enabled = true },
    vehicleleave = { enabled = true },
    menuBlock = false, -- micro menu and bag bar as one block (MenuBlock.lua)
})

AB.VISIBILITY = { "always", "combat", "nocombat", "mouseover", "hidden" }
AB.SPECIAL_VISIBILITY = { "always", "combat", "nocombat", "mouseover", "hidden" }
AB.EXTRA_VISIBILITY = { "always", "combat", "nocombat", "mouseover" }

-- The settings of one bar; always the current profile's table.
function AB.Cfg(n)
    local modules = DB.profile and DB.profile.modules
    local db = modules and modules.actionbars
    if type(n) == "string" then
        return db and db[n] -- "petbar", "stancebar"
    end
    return db and db["bar" .. n]
end

function AB.Shared()
    local modules = DB.profile and DB.profile.modules
    return modules and modules.actionbars
end
