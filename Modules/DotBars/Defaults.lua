local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the DoT bars (modules.dotbars). Sizes are root units (the root is 1080 high); width is the width of the list and
-- height the height of one line (the name of an enemy or one bar). Every key a setting can have is listed here: the database drops
-- unknown keys.
local DT = {}
ns.DotBarsCfg = DT

DT.defaults = {
    targetOnly = false,     -- only the enemy that is the target
    enemies = 4,            -- how many enemies at most
    lines = 12,             -- how many lines at most, names included
    width = 220, height = 16, spacing = 2,
    skull = true,           -- the mark "the running DoTs are enough"
    visibility = "always",  -- ns.Visibility: always, combat, mouseover
}

DT.MAX_ENEMIES, DT.MIN_LINES, DT.MAX_LINES = 8, 2, 30

DB.RegisterDefaults("modules.dotbars", DT.defaults)
