local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the nameplates module (modules.nameplates). Sizes are root units (the root is 1080 high). Every key a
-- setting can have is listed here: the database drops unknown keys and checks the types.
local NP = { OWNER = "nameplates", IDLE_UNIT = "nameplate0" }
ns.NP = NP

NP.defaults = {
    scale = 1,
    width = 120,
    height = 12,
    showName = true,
    showLevel = false,
    healthText = "percent", -- none | percent | current
    classColors = true,
    -- role "auto" follows ns.Situation.role; "TANK" and "DAMAGER" fix it
    threat = { enabled = true, role = "auto" },
    target = { outline = true, arrows = false },
    nonTargetAlpha = 1, -- 1 = no dimming
    raidTarget = true,
    castbar = { enabled = true, height = 10, large = false },
    auras = { enabled = true, max = 4, size = 18 },
    pvpAuras = false,
    friendly = { style = "name" }, -- bar | name | off
}

DB.RegisterDefaults("modules.nameplates", NP.defaults)
