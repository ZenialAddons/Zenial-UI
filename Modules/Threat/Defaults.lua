local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the threat module (modules.threat). Sizes are root units (the root is 1080 high); width and height are
-- those of one row. Every key a setting can have is listed here: the database drops unknown keys.
local TH = {}
ns.TH = TH

TH.defaults = {
    rows = 5,
    width = 200, height = 14, spacing = 2,
    showValue = true,
    visibility = "combat",  -- ns.Visibility: always, combat, nocombat, mouseover
    warn = false,   -- a notification when the own share of the threat gets high
    warnAt = 80,    -- percent of the threat of the unit that holds it
}

TH.MAX_ROWS = 10

DB.RegisterDefaults("modules.threat", TH.defaults)
