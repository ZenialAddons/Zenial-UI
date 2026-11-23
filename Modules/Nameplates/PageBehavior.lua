local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- The settings page "Verhalten" below the nameplates page: what applies to every design, whatever the design shows. The
-- settings keep their profile paths and defaults.
Schema.Page({ id = "nameplates.behavior", parent = "nameplates", order = 30, icon = "nameplate", module = "nameplates",
    title = L("Verhalten", "Behaviour"),
    desc = L("Gilt für jedes Design.", "Applies to every design.") })

local P = "modules.nameplates."

Schema.Add("nameplates.behavior", {
    { type = "header", label = L("Größe und Stapeln", "Size and stacking") },
    { type = "slider", path = P .. "scale", min = 0.5, max = 2, step = 0.05, format = "%.2f",
        label = L("Skalierung", "Scale") },
    { type = "select", path = P .. "stacking",
        hidden = function() return not ns.NP.StackingAvailable() end,
        label = L("Plaketten stapeln statt überlappen", "Stack plates instead of overlapping"),
        desc = L("Ändert eine Einstellung des Spiels.", "Changes a setting of the game."),
        values = { { "game", L("Wie im Spiel eingestellt", "As set in the game") },
            { "stack", L("Stapeln", "Stack") }, { "overlap", L("Überlappen", "Overlap") } } },

    { type = "header", label = L("Ziel", "Target") },
    { type = "slider", path = P .. "target.scale", min = 1, max = 1.5, step = 0.05, format = "%.2f",
        label = L("Ziel vergrößern", "Enlarge target"),
        desc = L("Bei 1 bleibt alles unverändert.", "At 1 nothing changes.") },
    { type = "slider", path = P .. "nonTargetAlpha", min = 0.1, max = 1, step = 0.05, format = "%.2f",
        label = L("Andere Plaketten abdunkeln", "Dim other plates"),
        desc = L("Deckkraft der Plaketten, die nicht dein Ziel sind. Bei 1 bleibt alles unverändert.",
            "Opacity of the plates that are not your target. At 1 nothing changes.") },

    { type = "header", label = L("Farben", "Colours") },
    { type = "toggle", path = P .. "classColors",
        label = L("Klassenfarben bei Spielern", "Class colours for players") },
    { type = "toggle", path = P .. "threat.enabled",
        label = L("Bedrohungsfarben", "Threat colours") },
    { type = "select", path = P .. "threat.role",
        label = L("Rolle für die Farben", "Role for the colours"),
        desc = L("Automatisch nutzt die Rolle deines Charakters.", "Automatic uses your character's role."),
        values = { { "auto", L("Automatisch", "Automatic") }, { "TANK", L("Tank", "Tank") },
            { "DAMAGER", L("Schaden oder Heilung", "Damage or healing") } } },

    { type = "header", label = L("Freundliche Einheiten", "Friendly units") },
    { type = "select", path = P .. "friendly.style",
        label = L("Darstellung", "Style"),
        desc = L("Bei „Aus“ bleibt die Darstellung des Spiels.", "With \"Off\" the game's own look stays."),
        values = { { "name", L("Nur Name", "Name only") }, { "bar", L("Lebensbalken", "Health bar") },
            { "off", L("Aus", "Off") } } },
    { type = "text", text = L("Braucht die Spieloption für Namensplaketten freundlicher Einheiten.",
        "Needs the game option for friendly nameplates.") },
    { type = "action", button = L("Einschalten", "Turn on"),
        hidden = function() return not ns.NP.FriendlyOptionAvailable() end,
        label = L("Spieloption für freundliche Spieler", "Game option for friendly players"),
        desc = L("Ändert eine Einstellung des Spiels.", "Changes a setting of the game."),
        disabled = function() return ns.NP.FriendlyOptionOn() or ns.C.inCombat() end,
        run = function() ns.NP.EnableFriendlyOption() end },
})
