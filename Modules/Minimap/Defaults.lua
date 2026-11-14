local ADDON, ns = ...

local DB, D, L = ns.DB, ns.D, ns.L

-- Shared base of the minimap module (modules.minimap): defaults and the state the other files share. The module
-- restyles Blizzard's minimap; it never moves, scales or re-parents MinimapCluster or Minimap, so the position and the
-- size stay what the client's Edit Mode says.
local MM = {
    -- the client's own round mask, set by its camelot skin (Blizzard_Minimap/Camelot/Skin.lua, "generic-mask" atlas);
    -- the square map uses the plain white texture
    ROUND_MASK = "ui-hud-minimap-frame-generic-mask",
    SQUARE_MASK = D.tex.white,
    PAD = 3,
    state = { maskOk = false, applying = false, hooked = false },
}
ns.MM = MM

MM.defaults = {
    shape = "square",
    hideDial = false,
    zoneText = "top",
    hideZoom = true,
    hideCalendar = false,
    hideTracking = false,
}

DB.RegisterDefaults("modules.minimap", MM.defaults)

MM.SHAPES = { { "square", L("Quadratisch", "Square") }, { "round", L("Rund", "Round") } }
MM.ZONE_MODES = {
    { "top", L("Oberhalb der Karte", "Above the map") },
    { "bottom", L("Unterhalb der Karte", "Below the map") },
    { "hover", L("Nur bei Mausover", "On mouse-over only") },
    { "off", L("Aus", "Off") },
}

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
