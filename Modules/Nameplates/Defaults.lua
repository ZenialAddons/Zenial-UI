local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the nameplates module (modules.nameplates). Sizes are root units (the root is 1080 high). Every key a
-- setting can have is listed here: the database drops unknown keys and checks the types.
local NP = { OWNER = "nameplates", IDLE_UNIT = "nameplate0" }
ns.NP = NP

NP.defaults = {
    scale = 1,
    -- the size of the frame of a name-only plate (no page shows it; the bar plates take the size of their design)
    width = 120,
    height = 12,
    classColors = true,
    -- telling hostile players from friendly ones:
    -- classColorScope: whose bar takes the class colour while classColors is on: all | hostile (friendly players keep the reaction colour)
    -- playerNames: the name of a player in the colour of its reaction: off | hostile (red for the ones to attack) | both (and green)
    -- playerBorder: a red outline round the bar of a hostile player
    classColorScope = "all",
    playerNames = "hostile",
    playerBorder = false,
    -- role "auto" follows ns.Situation.role; "TANK" and "DAMAGER" fix it
    threat = { enabled = true, role = "auto" },
    -- scale: the plate of the target is drawn larger (1 = off)
    target = { scale = 1 },
    nonTargetAlpha = 1, -- 1 = no dimming
    -- the game's own setting for stacking enemy plates: game (leave it) | stack | overlap
    stacking = "game",
    -- style: bar | name | off; instance: the game's own plates in dungeons and raids (Instance.lua): game (leave them) | name | bar
    friendly = { style = "name", instance = "game" },
}

DB.RegisterDefaults("modules.nameplates", NP.defaults)
