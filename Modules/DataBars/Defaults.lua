local ADDON, ns = ...

local DB, L = ns.DB, ns.L

-- Shared base of the data bars module (modules.databars): defaults, the bar registry and the small helpers the bar
-- code and the settings page have in common. Sizes are root units (the root is 1080 high). Every key a setting can
-- have is listed here: the database drops unknown keys and checks the types.
local DBars = { KEYS = { "xp", "rep", "pet" } }
ns.DBars = DBars

DBars.defaults = {
    -- slim bar across the bottom of the HUD canvas, below the action bars (their lowest row starts at y = 28)
    xp = { enabled = true, width = 960, height = 8, text = "value-percent", textOnHover = true, showAtMax = false,
        visibility = "always" },
    -- directly above the experience bar
    rep = { enabled = true, width = 960, height = 8, text = "value-percent", textOnHover = true,
        colorByStanding = true, visibility = "always" },
    -- hunters only; off by default
    pet = { enabled = false, width = 320, height = 6, text = "value-percent", textOnHover = true, visibility = "always" },
}

DB.RegisterDefaults("modules.databars", DBars.defaults)

DBars.TEXT_MODES = {
    { "none", L("Kein Text", "No text") },
    { "percent", L("Prozent", "Percent") },
    { "value", L("Wert", "Value") },
    { "value-percent", L("Wert und Prozent", "Value and percent") },
}

DBars.TITLE = {
    xp = L("Erfahrung", "Experience"), rep = L("Ruf", "Reputation"), pet = L("Begleiter-Erfahrung", "Pet experience"),
}

-- Settings of one bar (nil while the profile is not loaded).
function DBars.Cfg(key)
    local profile = DB.profile
    local modules = profile and profile.modules
    local cfg = modules and modules.databars
    return cfg and cfg[key]
end
