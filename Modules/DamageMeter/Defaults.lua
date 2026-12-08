local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the damage meter module (modules.damagemeter). Sizes are root units (the root is 1080 high). Meter type and fight
-- of each window (type1..3, session1..3) are chosen in the window head. Every key a setting can have is listed here: the
-- database drops unknown keys.
local DM = {}
ns.DM = DM

DM.defaults = {
    windows = 1,
    width = 240, rows = 8, rowHeight = 18,
    background = 85,        -- percent
    timer = true,
    classColors = true,
    barColor = { 0.55, 0.62, 0.75 },
    icons = true,
    numbers = "both",
    textSize = 11,
    resetOnInstance = "ask",
    visibility = "always",  -- ns.Visibility: always, combat, nocombat, mouseover
    type1 = "DamageDone", type2 = "HealingDone", type3 = "DamageTaken",
    session1 = "current", session2 = "current", session3 = "current",
    detailX = 0, detailY = 0, -- position of the detail window
}

DB.RegisterDefaults("modules.damagemeter", DM.defaults)
