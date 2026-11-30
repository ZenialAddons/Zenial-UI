local ADDON, ns = ...

local DB, D = ns.DB, ns.D

-- Defaults of the swing timer module (modules.swingtimer). Sizes are root units (the root is 1080 high); width and height
-- are those of one row. Every key a setting can have is listed here: the database drops unknown keys.
local color = function(key)
    local r, g, b = D.color(key)
    return { r, g, b }
end

local ST = {}
ns.ST = ST

ST.HANDS = { "main", "off", "ranged" }

ST.defaults = {
    showMain = true, showOff = true, showRanged = true,
    width = 200, height = 10, spacing = 3,
    showTime = true,
    oneRow = false,           -- off hand as a thin second fill over the main hand row
    grow = "down",            -- "down": main hand on top, the element keeps its top edge; "up": main hand at the bottom, the element keeps its bottom edge
    visibility = "always",    -- ns.Visibility: always, combat, nocombat, mouseover
    colorMain = color("accent"), colorOff = color("info"), colorRanged = color("warning"),
}

DB.RegisterDefaults("modules.swingtimer", ST.defaults)
