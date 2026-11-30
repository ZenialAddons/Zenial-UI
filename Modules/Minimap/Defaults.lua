local ADDON, ns = ...

local DB, D, L = ns.DB, ns.D, ns.L

-- Shared base of the minimap module (modules.minimap): defaults and the state the other files share. The module
-- restyles Blizzard's minimap in place and never re-parents MinimapCluster or Minimap. The cluster's position (and its
-- scale) is a layout item of ZenialUI while moveInLayout is on (Module.lua, Layout/Systems.lua); the size the client's
-- Edit Mode gives the map stays Blizzard's.
local MM = {
    -- the client's own round mask, set by its camelot skin (Blizzard_Minimap/Camelot/Skin.lua, "generic-mask" atlas);
    -- the square map uses the plain white texture
    ROUND_MASK = "ui-hud-minimap-frame-generic-mask",
    SQUARE_MASK = D.tex.white,
    PAD = 3,
    state = { maskOk = false, applying = false, hooked = false, started = false },
}
ns.MM = MM

MM.defaults = {
    shape = "square",
    hideDial = false,
    zoneText = "top",
    hideZoom = true,
    hideCalendar = false,
    hideTracking = false,
    moveInLayout = true,
    buttonsOnHover = false,
    collectButtons = false,
}

DB.RegisterDefaults("modules.minimap", MM.defaults)

-- Buttons of other addons that stay at the map although the collector is on: frame name -> true (set in the collector's
-- list with Shift + right-click, so it has no control on the settings page).
DB.RegisterOpen("modules.minimap.collectKeep", function(map)
    local out = {}
    if type(map) ~= "table" then
        return out
    end
    for name, flag in pairs(map) do
        if type(name) == "string" and name ~= "" and flag == true then
            out[name] = true
        end
    end
    return out
end)

MM.SHAPES = { { "square", L("Quadratisch", "Square") }, { "round", L("Rund", "Round") } }
MM.ZONE_MODES = {
    { "top", L("Oberhalb der Karte", "Above the map") },
    { "bottom", L("Unterhalb der Karte", "Below the map") },
    { "inside", L("In der Karte", "Inside the map") },
    { "hover", L("Nur bei Mausover", "On mouse-over only") },
    { "off", L("Aus", "Off") },
}

-- The size of the map is no setting of the module: it is the scale of the layout item "minimap" (Pages.lua).
MM.SIZES = {
    { "compact", L("Kompakt", "Compact") },
    { "standard", L("Standard", "Standard") },
    { "custom", L("Individuell", "Custom") },
}
MM.SIZE_SCALE = { compact = 0.8, standard = 1.0 }

-- The settings of the module (nil while the profile is not loaded).
function MM.Cfg()
    local profile = DB.profile
    local modules = profile and profile.modules
    return modules and modules.minimap
end

function MM.Mask()
    local cfg = MM.Cfg()
    return cfg and cfg.shape == "round" and MM.ROUND_MASK or MM.SQUARE_MASK
end
