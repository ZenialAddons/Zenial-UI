local ADDON, ns = ...

local L, Schema, DB = ns.L, ns.Schema, ns.DB
local KS = ns.KS

-- Settings page of the kill streak module. Every default under modules.killstreak has exactly one control; the module switch
-- stands in the page header. Details are under "more".
Schema.Page({ id = "killstreak", order = 250, icon = "dead", module = "killstreak",
    title = L("Kill-Serie", "Kill streak"),
    desc = L("Text und Ton, wenn du kurz nacheinander mehrere Gegner besiegst.",
        "Text and sound when you defeat several enemies in quick succession.") })

local P = "modules.killstreak."

local ANIMS = {
    { "pop", L("Aufpoppen", "Pop") },
    { "slam", L("Einschlag", "Slam") },
    { "rise", L("Aufsteigen", "Rise") },
    { "shake", L("Zittern", "Shake") },
    { "pulse", L("Pulsieren", "Pulse") },
    { "fade", L("Einblenden", "Fade") },
}
local TARGETS = {
    { "all", L("Alle Gegner", "All enemies") },
    { "players", L("Nur Spieler", "Players only") },
}
local MODES = {
    { "single", L("Einer", "One") },
    { "random", L("Zufällig", "Random") },
}
local CHANNELS = {
    { "Master", "Master" },
    { "SFX", L("Effekte", "Effects") },
    { "Dialog", "Dialog" },
}

local function noFonts()
    return ns.DT.Script() == "cjk"
end

local function fontValues()
    local values = {}
    for _, font in ipairs(ns.CombatText.Fonts()) do
        values[#values + 1] = { font.id, font.label }
    end
    return values
end

local function cfg()
    return DB.profile and DB.profile.modules and DB.profile.modules.killstreak or KS.defaults
end

local function soundValues()
    return KS.Sounds.Catalog(cfg())
end

local function notRandom()
    return ns.Controls.Value(P .. "soundMode") ~= "random"
end

local function disabledWithout(path)
    return function()
        return ns.Controls.Value(path) ~= true
    end
end

-- The choices of the sound as saved text.
local function writeIds(ids)
    DB.Set(P .. "sounds", table.concat(ids, ","))
end

local function choiceLabels()
    local names = {}
    for _, id in ipairs(KS.Sounds.Ids(cfg())) do
        names[#names + 1] = KS.Sounds.Label(id)
    end
    return table.concat(names, ", ")
end

-- The list the random choice picks from: the entries of the catalog, those in the list marked. Choosing one adds or removes it.
local function poolValues()
    local chosen = {}
    for _, id in ipairs(KS.Sounds.Ids(cfg())) do
        chosen[id] = true
    end
    local values = { { "", L("Hinzufügen oder entfernen", "Add or remove") } }
    local full = #KS.Sounds.Ids(cfg()) >= KS.Sounds.MAX_IDS
    for _, entry in ipairs(KS.Sounds.Catalog(cfg())) do
        -- at the limit only the chosen ones are offered (to remove them)
        if chosen[entry[1]] or not full then
            values[#values + 1] = { entry[1], (chosen[entry[1]] and "[x] " or "") .. entry[2] }
        end
    end
    return values
end

local controls = {
    { type = "toggle", path = P .. "text", label = L("Text anzeigen", "Show text") },
    { type = "toggle", path = P .. "sound", label = L("Ton abspielen", "Play sound") },
    { type = "input", path = P .. "steps", maxLength = 60, label = L("Stufen", "Steps"),
        desc = L("Bis zu fünf Kill-Zahlen, ab denen eine Stufe beginnt, zum Beispiel 2, 3, 4, 5, 8.",
            "Up to five kill counts at which a step begins, for example 2, 3, 4, 5, 8."),
        set = function(value)
            -- only a valid list is saved; the row shows the saved one again otherwise
            local steps = KS.ParseSteps(value)
            if steps then
                DB.Set(P .. "steps", KS.StepsText(steps))
            end
        end },
    { type = "toggle", path = P .. "replaceKill", label = L("Serie ersetzt Kill-Text", "Streak replaces kill text") },
    { type = "action", button = L("Abspielen", "Play"), label = L("Vorschau", "Preview"),
        run = function() KS.Preview() end },

    { type = "header", label = L("Ton", "Sound") },
    { type = "select", path = P .. "sounds", values = soundValues, label = L("Klang", "Sound"),
        get = function() return KS.Sounds.Ids(cfg())[1] end,
        set = function(value)
            -- the new first choice; the others of a random list stay
            local ids = { value }
            for _, id in ipairs(KS.Sounds.Ids(cfg())) do
                if id ~= value then
                    ids[#ids + 1] = id
                end
            end
            writeIds(ids)
        end },
    { type = "action", button = L("Abspielen", "Play"), label = L("Ton testen", "Test sound"),
        run = function() KS.TestSound() end },
    { type = "select", more = true, path = P .. "soundMode", values = MODES, label = L("Auswahl", "Choice") },
    { type = "select", more = true, values = poolValues, hidden = notRandom, label = L("Töne zur Auswahl", "Sounds to pick from"),
        get = function() return "" end,
        isDefault = function() return KS.Sounds.Ids(cfg())[1] == "announcer" and #KS.Sounds.Ids(cfg()) == 1 end,
        set = function(value)
            if value == "" then
                return
            end
            local ids, kept, found = KS.Sounds.Ids(cfg()), {}, false
            for _, id in ipairs(ids) do
                if id == value then
                    found = true
                else
                    kept[#kept + 1] = id
                end
            end
            if found and #kept > 0 then
                writeIds(kept)
            elseif not found and #kept < KS.Sounds.MAX_IDS then
                kept[#kept + 1] = value
                writeIds(kept)
            end
        end },
    { type = "text", more = true, hidden = notRandom, text = choiceLabels },
    { type = "select", more = true, path = P .. "soundChannel", values = CHANNELS, label = L("Kanal", "Channel") },
    { type = "input", more = true, path = P .. "files", maxLength = 1000, label = L("Eigene Dateien", "Own files"),
        desc = L("Dateinamen mit Komma trennen, aus dem Ordner Interface\\ZenialSounds.",
            "Separate file names with commas, from the folder Interface\\ZenialSounds.") },

    { type = "header", label = L("Serie", "Streak") },
    { type = "slider", more = true, path = P .. "window", min = 2, max = 30, step = 1, label = L("Zeitfenster (Sekunden)", "Time window (seconds)") },
    { type = "select", more = true, path = P .. "targets", values = TARGETS, label = L("Ziele", "Targets") },
    { type = "toggle", more = true, path = P .. "escalate", label = L("Texte wachsen mit der Stufe", "Texts grow with the step") },
    { type = "input", more = true, path = P .. "texts", maxLength = 819, label = L("Texte", "Texts"),
        desc = L("Eine Zeile je Stufe, mit / trennen.", "One line per step, separate with /.") },

    { type = "header", label = L("Stil", "Style") },
    { type = "color", path = P .. "color", alpha = false, label = L("Farbe", "Colour") },
    { type = "slider", path = P .. "size", min = 0.5, max = 3, step = 0.05, label = L("Größe", "Size") },
    { type = "select", more = true, path = P .. "font", values = fontValues, hidden = noFonts, label = L("Schrift", "Font") },
    { type = "toggle", more = true, path = P .. "gradient", label = L("Farbverlauf", "Gradient") },
    { type = "color", more = true, path = P .. "color2", alpha = false, disabled = disabledWithout(P .. "gradient"),
        label = L("Zweite Farbe", "Second colour") },
    { type = "select", more = true, path = P .. "anim", values = ANIMS, label = L("Animation", "Animation") },
    { type = "slider", more = true, path = P .. "duration", min = 0.4, max = 3, step = 0.05, label = L("Dauer", "Duration") },
    { type = "slider", more = true, path = P .. "alpha", min = 0.2, max = 1, step = 0.05, label = L("Deckkraft", "Opacity") },
    { type = "toggle", more = true, path = P .. "flash", label = L("Bildschirmblitz", "Screen flash") },

    { type = "header", label = L("Wo", "Where") },
    { type = "toggle", more = true, path = P .. "world", label = L("In der Welt", "In the world") },
    { type = "toggle", more = true, path = P .. "dungeon", label = L("In Dungeons", "In dungeons") },
    { type = "toggle", more = true, path = P .. "raid", label = L("In Schlachtzügen", "In raids") },
    { type = "toggle", more = true, path = P .. "pvp", label = L("Im PvP", "In PvP") },
}

Schema.Add("killstreak", controls)
