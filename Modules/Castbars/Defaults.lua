local ADDON, ns = ...

local DB, D = ns.DB, ns.D

-- Defaults of the castbars module (modules.castbars). Sizes are root units (the root is 1080 high). Every key a
-- setting can have is listed here: the database drops unknown keys and checks the types.
local CB = { KEYS = { "player", "target", "focus", "pet", "boss" } }
ns.CB = CB

local function color(key)
    local r, g, b = D.color(key)
    return { r, g, b }
end

local function bar(over)
    local t = {
        enabled = true, width = 260, height = 22, icon = "left",
        showName = true, showTime = true, showShield = true,
        colorCast = color("accent"), colorChannel = color("info"), colorShielded = color("muted"),
        flashOnInterrupt = true,
        shieldBar = "hatch", -- not interruptible: grey fill with stripes (Cast.lua; "gray" | "hatch" | "none")
        art = "plain", -- "plain" | "auto" (player bar: by class and talents) | a theme id of ns.CastArt
    }
    for key, value in pairs(over or {}) do
        t[key] = value
    end
    return t
end

CB.defaults = {
    -- target and focus of a hostile unit: a taller bar, the interruptible state by form (Cast.SetEnemy); nameplates follow it while
    -- the module is on (its switch is on the general page of the module, Options/Modules/Castbars/Pages.lua)
    emphasizeEnemy = true,
    -- extras of Extras.lua, all off: rank for player and pet, latency and ticks for the player only
    player = bar({ art = "auto", showRank = false, showLatency = false, showTicks = false }),
    target = bar({ width = 240, height = 16 }),
    focus = bar({ width = 180, height = 16 }),
    pet = bar({ enabled = false, width = 120, height = 10, icon = "none", showTime = false, showRank = false }),
    -- bosses: the bar sits at the bottom edge of every boss frame and takes its width, so there is no width setting
    boss = bar({ height = 12, icon = "none", showTime = false }),
}
CB.defaults.boss.width = nil

DB.RegisterDefaults("modules.castbars", CB.defaults)
