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
    -- targetName: the target of the spell a unit casts, as a line at the cast bar
    castbar = { enabled = true, height = 10, large = false, targetName = true },
    -- debuffs: own | all | off (enemies); max is the number per row; removable = buffs the player's side can dispel
    -- or steal, important = other buffs worth acting on; friendlyDispel = debuffs on allies the group can dispel
    auras = { debuffs = "own", max = 4, size = 18, buffSize = 14, removable = true, important = true,
        crowdSize = 32, friendlyDispel = true },
    -- crowd control on enemies as one large icon left of the bar (the key stays from the old "players only" option)
    pvpAuras = true,
    questMark = true,
    -- elite, rare and boss mobs: a coloured border around the bar and a badge before the name (instead of the "+")
    highlightElite = true,
    -- the game's own setting for stacking enemy plates: game (leave it) | stack | overlap
    stacking = "game",
    friendly = { style = "name" }, -- bar | name | off
}

DB.RegisterDefaults("modules.nameplates", NP.defaults)
