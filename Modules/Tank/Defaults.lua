local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the tank module (modules.tank). Sizes are root units (the root is 1080 high); width is the width of the overview and
-- height the height of one line (the header and every holder line). Every key a setting can have is listed here: the database drops
-- unknown keys.
local TK = {}
ns.TK = TK

TK.defaults = {
    width = 160, height = 16,
    names = 3,              -- lines for the holders of the other enemies, 0 to 5
    visibility = "combat",  -- ns.Visibility: always, combat, nocombat, mouseover
    warn = true,            -- a notification when an enemy leaves the tank
}

TK.MAX_NAMES = 5

DB.RegisterDefaults("modules.tank", TK.defaults)
