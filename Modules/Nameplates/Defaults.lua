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
    -- name: position above | inside | below (the bar; below = under the cast bar when that is below as well), size
    -- small | normal | large, colour default | white | class | reaction, shorten = cut long names to the width of the bar
    name = { position = "above", size = "normal", color = "default", shorten = true },
    showLevel = false,
    levelPosition = "left", -- left | right of the name
    healthText = "percent", -- none | percent | current | both | deficit
    healthTextPosition = "center", -- left | center | right in the bar
    classColors = true,
    -- role "auto" follows ns.Situation.role; "TANK" and "DAMAGER" fix it
    threat = { enabled = true, role = "auto" },
    -- scale: the plate of the target is drawn larger (1 = off)
    target = { outline = true, arrows = false, scale = 1 },
    nonTargetAlpha = 1, -- 1 = no dimming
    hoverHighlight = false, -- a light outline around the plate under the mouse pointer
    raidTarget = true,
    raidTargetPosition = "above", -- above | left | right
    raidTargetSize = 0, -- 0 = automatic (follows the height of the bar), else 12 to 32
    -- targetName: the target of the spell a unit casts, as a line at the cast bar; position below | above the bar, icon
    -- left | right | off; showTime only counts at the performance level "Visual" (as before)
    castbar = { enabled = true, height = 10, large = false, targetName = true, position = "below", icon = "left",
        showName = true, showTime = true },
    -- debuffs: own | all | off (enemies); max is the number per row; removable = buffs the player's side can dispel
    -- or steal, important = other buffs worth acting on; friendlyDispel = debuffs on allies the group can dispel;
    -- position above | below the bar; showTime only counts at the performance level "Visual" (as before);
    -- crowdPosition left | right | above the bar
    auras = { debuffs = "own", max = 4, size = 18, buffSize = 14, removable = true, important = true,
        crowdSize = 32, friendlyDispel = true, position = "above", showTime = true, crowdPosition = "left" },
    -- crowd control on enemies as one large icon (the key stays from the old "players only" option)
    pvpAuras = true,
    questMark = true,
    -- elite, rare and boss mobs: a coloured border around the bar and a badge before the name (instead of the "+")
    highlightElite = true,
    -- the game's own setting for stacking enemy plates: game (leave it) | stack | overlap
    stacking = "game",
    friendly = { style = "name" }, -- bar | name | off
}

DB.RegisterDefaults("modules.nameplates", NP.defaults)
