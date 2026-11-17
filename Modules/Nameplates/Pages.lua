local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- Settings page of the nameplates module. Every default below modules.nameplates has exactly one control. The page is
-- organised by block (health bar, name, health text, cast bar, debuffs and buffs, crowd control, target, markers, threat,
-- friendly units); each block shows its switch and its place, the rest is behind "more options".
Schema.Page({ id = "nameplates", order = 80, icon = "nameplate", module = "nameplates",
    title = L("Namensplaketten", "Nameplates"),
    desc = L("Lebensbalken, Name, Zielhervorhebung, Bedrohungsfarben, Castbar und Auren.",
        "Health bar, name, target highlight, threat colours, cast bar and auras.") })

local P = "modules.nameplates."

local PERFORMANCE_OFF = L("In der Leistungsstufe „Performance“ immer aus.", "Always off at the performance level \"Performance\".")
local VISUAL_ONLY = L("Nur in der Leistungsstufe „Visual“.", "Only at the performance level \"Visual\".")

local function off(path)
    return function() return ns.Controls.Value(P .. path) ~= true end
end

local function offValue(path, value)
    return function() return ns.Controls.Value(P .. path) == value end
end

local BAR_ABOVE_BELOW = function()
    return { { "above", L("Über dem Balken", "Above the bar") }, { "below", L("Unter dem Balken", "Below the bar") } }
end

-- The design picker. A design replaces the shaping settings in one go (NP.ApplyDesign). While the settings match a design the
-- select applies the choice at once. An own build is not replaced silently: the select only chooses (`chosen`) and the button
-- below it, which asks once more, applies it.
local chosen

local function designValues()
    local list = {}
    for i = 1, #ns.NP.DESIGNS do
        local d = ns.NP.DESIGNS[i]
        list[i] = { d.key, d.title, d.desc }
    end
    list[#list + 1] = { "custom", L("Eigenes", "Custom") }
    return list
end

-- The button and the select follow `chosen`, which is no setting: the window is told like after a setting.
local function chosenChanged()
    local Config = ns.Config
    if Config and Config.OnSetting then
        Config.OnSetting(P .. "design")
    end
end

local function designGet()
    local key = ns.NP.DesignOf()
    if key then
        chosen = nil
        return key
    end
    return chosen or "custom"
end

local function designSet(key)
    if key == "custom" then
        if chosen then
            chosen = nil
            chosenChanged()
        end
        return
    end
    if ns.NP.DesignOf() then
        ns.NP.ApplyDesign(key)
    else
        chosen = key
        chosenChanged()
    end
end

Schema.Add("nameplates", {
    { type = "text", text = L("Welche Namensplaketten sichtbar sind, regelt das Spiel.",
        "The game controls which nameplates are visible.") },

    { type = "header", label = L("Design", "Design") },
    { type = "select", label = L("Design", "Design"), watch = P, values = designValues, get = designGet, set = designSet,
        desc = L("Setzt Größe, Plätze und Texte der Plakette. Welche Auren erscheinen, bleibt.",
            "Sets size, places and texts of the plate. Which auras show stays.") },
    { type = "action", button = L("Design anwenden", "Apply design"), watch = P,
        confirm = L("Eigenen Aufbau ersetzen?", "Replace your own build?"),
        label = L("Eigener Aufbau", "Own build"),
        desc = L("Deine Einstellungen passen zu keinem Design.", "Your settings match no design."),
        hidden = function() return ns.NP.DesignOf() ~= nil end,
        disabled = function() return chosen == nil end,
        run = function()
            local key = chosen
            chosen = nil
            if key then
                ns.NP.ApplyDesign(key)
            end
        end },

    { type = "header", label = L("Lebensbalken", "Health bar") },
    { type = "slider", path = P .. "width", min = 40, max = 400, step = 1, unit = "px",
        label = L("Breite", "Width") },
    { type = "slider", path = P .. "height", min = 4, max = 40, step = 1, unit = "px",
        label = L("Höhe", "Height") },
    { type = "slider", more = true, path = P .. "scale", min = 0.5, max = 2, step = 0.05, format = "%.2f",
        label = L("Skalierung", "Scale") },
    { type = "toggle", more = true, path = P .. "classColors",
        label = L("Klassenfarben bei Spielern", "Class colours for players") },
    { type = "select", more = true, path = P .. "stacking",
        hidden = function() return not ns.NP.StackingAvailable() end,
        label = L("Plaketten stapeln statt überlappen", "Stack plates instead of overlapping"),
        desc = L("Ändert eine Einstellung des Spiels.", "Changes a setting of the game."),
        values = { { "game", L("Wie im Spiel eingestellt", "As set in the game") },
            { "stack", L("Stapeln", "Stack") }, { "overlap", L("Überlappen", "Overlap") } } },

    { type = "header", label = L("Name", "Name") },
    { type = "toggle", path = P .. "showName",
        label = L("Name anzeigen", "Show name") },
    { type = "select", path = P .. "name.position", disabled = off("showName"),
        label = L("Platz", "Position"),
        values = { { "above", L("Über dem Balken", "Above the bar") }, { "inside", L("Im Balken", "Inside the bar") },
            { "below", L("Unter dem Balken", "Below the bar") } } },
    { type = "select", more = true, path = P .. "name.size", disabled = off("showName"),
        label = L("Größe", "Size"),
        values = { { "small", L("Klein", "Small") }, { "normal", L("Normal", "Normal") }, { "large", L("Groß", "Large") } } },
    { type = "select", more = true, path = P .. "name.color", disabled = off("showName"),
        label = L("Farbe", "Colour"),
        values = { { "default", L("Standard", "Default") }, { "white", L("Weiß", "White") },
            { "class", L("Klassenfarbe bei Spielern", "Class colour for players") },
            { "reaction", L("Nach Gesinnung", "By reaction") } } },
    { type = "toggle", more = true, path = P .. "name.shorten", disabled = off("showName"),
        label = L("Lange Namen kürzen", "Shorten long names"),
        desc = L("Gekürzt wird auf die Breite des Balkens.", "Names are cut to the width of the bar.") },
    { type = "toggle", more = true, path = P .. "showLevel",
        label = L("Stufe anzeigen", "Show level"),
        desc = PERFORMANCE_OFF },
    { type = "select", more = true, path = P .. "levelPosition", disabled = off("showLevel"),
        label = L("Platz der Stufe", "Level position"),
        values = { { "left", L("Links vom Namen", "Left of the name") }, { "right", L("Rechts vom Namen", "Right of the name") } } },

    { type = "header", label = L("Lebenstext", "Health text") },
    { type = "select", path = P .. "healthText",
        label = L("Anzeige", "Display"),
        desc = PERFORMANCE_OFF,
        values = { { "none", L("Kein Text", "No text") }, { "percent", L("Prozent", "Percent") },
            { "current", L("Aktuelles Leben", "Current health") },
            { "both", L("Aktuell und Prozent", "Current and percent") },
            { "deficit", L("Fehlendes Leben", "Missing health") } } },
    { type = "select", path = P .. "healthTextPosition", disabled = offValue("healthText", "none"),
        label = L("Platz", "Position"),
        desc = L("Steht der Name im Balken, steht der Text rechts.", "With the name inside the bar the text stands right."),
        values = { { "left", L("Links", "Left") }, { "center", L("Mitte", "Centre") }, { "right", L("Rechts", "Right") } } },

    { type = "header", label = L("Castbar", "Cast bar") },
    { type = "toggle", path = P .. "castbar.enabled",
        label = L("Castbar anzeigen", "Show cast bar"),
        desc = PERFORMANCE_OFF },
    { type = "select", path = P .. "castbar.position", disabled = off("castbar.enabled"),
        label = L("Platz", "Position"), values = BAR_ABOVE_BELOW() },
    { type = "slider", more = true, path = P .. "castbar.height", min = 4, max = 30, step = 1, unit = "px",
        label = L("Höhe", "Height"),
        desc = L("Das Symbol ist so groß wie die Höhe.", "The icon is as large as the height.") },
    { type = "select", more = true, path = P .. "castbar.icon", disabled = off("castbar.enabled"),
        label = L("Symbol", "Icon"),
        values = { { "left", L("Links", "Left") }, { "right", L("Rechts", "Right") }, { "off", L("Aus", "Off") } } },
    { type = "toggle", more = true, path = P .. "castbar.showName", disabled = off("castbar.enabled"),
        label = L("Zaubername", "Spell name") },
    { type = "toggle", more = true, path = P .. "castbar.showTime", disabled = off("castbar.enabled"),
        label = L("Restzeit", "Time left"),
        desc = VISUAL_ONLY },
    { type = "toggle", more = true, path = P .. "castbar.targetName",
        label = L("Ziel des Zaubers", "Cast target") },
    -- "Emphasise enemy casts" of the cast bars covers the plates as well: while it is on, this switch shows on and locked
    { type = "toggle", more = true, path = P .. "castbar.large",
        label = L("Gegnerische Castbars hervorheben", "Emphasise enemy cast bars"),
        desc = L("Stärkerer Rahmen und größerer Name. Immer an, solange „Gegnerische Zauber hervorheben“ bei den Castbars an ist.",
            "Stronger border and larger name. Always on while \"Emphasise enemy casts\" of the cast bars is on."),
        watch = { P .. "castbar.large", "modules.castbars.emphasizeEnemy" },
        get = function()
            return ns.Controls.Value("modules.castbars.emphasizeEnemy") == true or ns.Controls.Value(P .. "castbar.large") == true
        end,
        disabled = function() return ns.Controls.Value("modules.castbars.emphasizeEnemy") == true end },

    { type = "header", label = L("Schwächungen und Stärkungen", "Debuffs and buffs") },
    { type = "select", path = P .. "auras.debuffs",
        label = L("Schwächungen", "Debuffs"),
        desc = PERFORMANCE_OFF,
        values = { { "own", L("Eigene", "Own") }, { "all", L("Alle", "All") }, { "off", L("Aus", "Off") } } },
    { type = "select", path = P .. "auras.position",
        label = L("Platz", "Position"), values = BAR_ABOVE_BELOW() },
    { type = "toggle", more = true, path = P .. "auras.showTime",
        label = L("Restzeit", "Time left"),
        desc = VISUAL_ONLY },
    { type = "toggle", more = true, path = P .. "auras.removable",
        label = L("Entfernbare Stärkungen", "Removable buffs"),
        desc = L("Stärkungen auf Gegnern, die du oder deine Gruppe auflösen oder stehlen kannst.",
            "Buffs on enemies that you or your group can dispel or steal.") },
    { type = "toggle", more = true, path = P .. "auras.important",
        label = L("Wichtige Stärkungen", "Important buffs") },
    { type = "toggle", more = true, path = P .. "auras.friendlyDispel",
        label = L("Entfernbare Schwächungen bei Verbündeten", "Removable debuffs on allies"),
        desc = L("Nur bei Verbündeten mit Lebensbalken.", "Only on allies with a health bar.") },
    { type = "slider", more = true, path = P .. "auras.max", min = 1, max = 6, step = 1,
        label = L("Höchstzahl pro Reihe", "Maximum per row"),
        desc = L("Nur in der Leistungsstufe „Visual“ sind mehr als 4 möglich.",
            "More than 4 are only possible at the performance level \"Visual\".") },
    { type = "slider", more = true, path = P .. "auras.size", min = 10, max = 40, step = 1, unit = "px",
        label = L("Symbolgröße Schwächungen", "Debuff icon size") },
    { type = "slider", more = true, path = P .. "auras.buffSize", min = 10, max = 40, step = 1, unit = "px",
        label = L("Symbolgröße Stärkungen", "Buff icon size") },

    { type = "header", label = L("Kontrolleffekt", "Crowd control") },
    { type = "toggle", path = P .. "pvpAuras",
        label = L("Kontrolleffekte", "Crowd control"),
        desc = L("Ein großes Symbol am Lebensbalken.", "One large icon at the health bar.") },
    { type = "select", path = P .. "auras.crowdPosition", disabled = off("pvpAuras"),
        label = L("Platz", "Position"),
        values = { { "left", L("Links vom Balken", "Left of the bar") }, { "right", L("Rechts vom Balken", "Right of the bar") },
            { "above", L("Über dem Balken", "Above the bar") } } },
    { type = "slider", more = true, path = P .. "auras.crowdSize", min = 14, max = 64, step = 1, unit = "px",
        label = L("Symbolgröße", "Icon size") },

    { type = "header", label = L("Ziel", "Target") },
    { type = "toggle", path = P .. "target.outline",
        label = L("Umrandung des Ziels", "Target outline") },
    { type = "slider", path = P .. "target.scale", min = 1, max = 1.5, step = 0.05, format = "%.2f",
        label = L("Ziel vergrößern", "Enlarge target"),
        desc = L("Bei 1 bleibt alles unverändert.", "At 1 nothing changes.") },
    { type = "toggle", more = true, path = P .. "target.arrows",
        label = L("Pfeile am Ziel", "Target arrows") },
    { type = "slider", more = true, path = P .. "nonTargetAlpha", min = 0.1, max = 1, step = 0.05, format = "%.2f",
        label = L("Andere Plaketten abdunkeln", "Dim other plates"),
        desc = L("Deckkraft der Plaketten, die nicht dein Ziel sind. Bei 1 bleibt alles unverändert.",
            "Opacity of the plates that are not your target. At 1 nothing changes.") },
    { type = "toggle", more = true, path = P .. "hoverHighlight",
        label = L("Hervorhebung unter der Maus", "Highlight under the mouse") },

    { type = "header", label = L("Markierungen", "Markers") },
    { type = "toggle", path = P .. "raidTarget",
        label = L("Zielmarkierung anzeigen", "Show raid marker") },
    { type = "select", path = P .. "raidTargetPosition", disabled = off("raidTarget"),
        label = L("Platz", "Position"),
        values = { { "above", L("Über dem Balken", "Above the bar") }, { "left", L("Links vom Balken", "Left of the bar") },
            { "right", L("Rechts vom Balken", "Right of the bar") } } },
    { type = "slider", more = true, path = P .. "raidTargetSize", min = 0, max = 32, step = 1, unit = "px",
        disabled = off("raidTarget"),
        label = L("Größe", "Size"),
        desc = L("Bei 0 folgt die Größe der Höhe des Balkens.", "At 0 the size follows the height of the bar.") },
    { type = "toggle", more = true, path = P .. "questMark",
        label = L("Questgegner markieren", "Mark quest mobs") },
    { type = "toggle", more = true, path = P .. "highlightElite",
        label = L("Elite und seltene Gegner hervorheben", "Highlight elite and rare mobs"),
        desc = L("Zeigt einen farbigen Rand und ein Symbol vor dem Namen.",
            "Shows a coloured border and a badge before the name.") },

    { type = "header", label = L("Bedrohung", "Threat") },
    { type = "toggle", path = P .. "threat.enabled",
        label = L("Bedrohungsfarben", "Threat colours") },
    { type = "select", more = true, path = P .. "threat.role",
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
    { type = "text", more = true, text = L("Braucht die Spieloption für Namensplaketten freundlicher Einheiten.",
        "Needs the game option for friendly nameplates.") },
    { type = "action", more = true, button = L("Einschalten", "Turn on"),
        hidden = function() return not ns.NP.FriendlyOptionAvailable() end,
        label = L("Spieloption für freundliche Spieler", "Game option for friendly players"),
        desc = L("Ändert eine Einstellung des Spiels.", "Changes a setting of the game."),
        disabled = function() return ns.NP.FriendlyOptionOn() or ns.C.inCombat() end,
        run = function() ns.NP.EnableFriendlyOption() end },
})
