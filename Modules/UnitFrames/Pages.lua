local ADDON, ns = ...

local L, Schema, DB, UF = ns.L, ns.Schema, ns.DB, ns.UF

-- Settings pages of the unit frames module: one parent page and one child page per unit. The controls of all
-- units come from one description table; a unit gets a control only for the keys that exist in its defaults.

local ROOT = "modules.unitframes."

local function kit()
    return ns.Config and ns.Config.Kit
end

Schema.Page({ id = "unitframes", order = 30, icon = "units", module = "unitframes",
    title = L("Einheitenframes", "Unit frames"),
    desc = L("Frames für Spieler, Ziel, Fokus, Begleiter und Bosse.",
        "Frames for player, target, focus, pet and bosses.") })

Schema.Add("unitframes", {
    { type = "text", text = L("Jede Einheit hat eine eigene Seite mit Größe, Leben, Ressource, Name, Porträt und Anzeigen. Wo die Frames auf dem Bildschirm stehen, legst du im Layout-Editor fest.",
        "Every unit has its own page with size, health, resource, name, portrait and indicators. Where the frames sit on the screen is set in the layout editor.") },
    { type = "action", button = L("Layout bearbeiten", "Edit layout"),
        label = L("Layout bearbeiten", "Edit layout"),
        desc = L("Schließt die Einstellungen und öffnet den Layout-Editor, in dem du die Frames verschiebst.",
            "Closes the settings and opens the layout editor, where you move the frames."),
        disabled = function()
            local k = kit()
            return not (k and k.EditorState() == true)
        end,
        badge = function()
            local k = kit()
            if not k then
                return nil
            end
            local ok, why = k.EditorState()
            if not ok then
                return why, "warning"
            end
        end,
        run = function()
            local k = kit()
            if k then
                k.OpenEditor()
            end
        end },
})

-- Shared value lists ---------------------------------------------------------------------------------------------

local function valueFormats(missing)
    return {
        { "current", L("Aktueller Wert", "Current value") },
        { "percent", L("Prozent", "Percent") },
        { "current-percent", L("Wert und Prozent", "Value and percent") },
        { "deficit", missing },
        { "current-max", L("Wert / Maximum", "Value / maximum") },
        { "none", L("Kein Text", "No text") },
    }
end

-- Control descriptions -----------------------------------------------------------------------------------------------

local SECTION = {
    general = L("Allgemein", "General"),
    health = L("Leben", "Health"),
    power = L("Ressource", "Resource"),
    name = L("Name und Stufe", "Name and level"),
    portrait = L("Porträt", "Portrait"),
    show = L("Anzeigen", "Indicators"),
}

local function color(unit)
    return DB.Get(ROOT .. unit .. ".health.color")
end

-- key: path below modules.unitframes.<unit>; big/small: slider limits as the layout item of the unit allows them
-- (Module.lua holderSpec); hidden: function(unit) returning true when the control does not apply.
local SPEC = {
    { section = "general", type = "toggle", key = "enabled", protected = true,
        label = L("Frame anzeigen", "Show frame"),
        desc = L("Schaltet dieses Frame ein oder aus; ausgeschaltet bleibt das Blizzard-Frame ebenfalls verborgen.",
            "Switches this frame on or off; while it is off, Blizzard's own frame stays hidden as well.") },
    { section = "general", type = "slider", key = "width", protected = true, step = 1, unit = "px",
        min = { 120, 80 }, max = { 480, 400 },
        label = L("Breite", "Width"),
        desc = L("Die Breite des Frames in Bildschirmeinheiten.", "The width of the frame in screen units.") },
    { section = "general", type = "slider", key = "height", protected = true, step = 1, unit = "px",
        min = { 24, 20 }, max = { 120, 100 },
        label = L("Höhe", "Height"),
        desc = L("Die Höhe des Frames; ab 40 steht der Name in einer eigenen Zeile über dem Leben.",
            "The height of the frame; from 40 on the name sits on its own line above the health."),
        descBoss = L("Die Höhe jedes einzelnen Boss-Frames; ab 40 steht der Name in einer eigenen Zeile.",
            "The height of each single boss frame; from 40 on the name sits on its own line.") },
    { section = "general", type = "toggle", key = "mirror",
        label = L("Gespiegelt", "Mirrored"),
        desc = L("Spiegelt das Frame, sodass Porträt, Name und Zahlen auf der anderen Seite stehen.",
            "Mirrors the frame so that portrait, name and numbers sit on the other side.") },

    { section = "health", type = "select", key = "health.color",
        label = L("Farbe des Lebensbalkens", "Health bar colour"),
        desc = L("Legt fest, wonach der Lebensbalken gefärbt wird.", "Sets what the health bar is coloured by."),
        values = {
            { "class", L("Klassenfarbe", "Class colour") },
            { "reaction", L("Freund oder Feind", "Friend or foe") },
            { "static", L("Feste Farbe", "Fixed colour") },
            { "gradient", L("Verlauf nach Leben", "Gradient by health") },
        } },
    { section = "health", type = "toggle", key = "health.staticAccent",
        label = L("Akzentfarbe verwenden", "Use accent colour"),
        desc = L("Färbt den Lebensbalken in der Akzentfarbe des Designs statt in einer eigenen Farbe.",
            "Colours the health bar in the accent colour of the design instead of a colour of its own."),
        hidden = function(unit) return color(unit) ~= "static" end },
    { section = "health", type = "color", key = "health.staticColor", alpha = false,
        label = L("Eigene Farbe", "Own colour"),
        desc = L("Die feste Farbe des Lebensbalkens.", "The fixed colour of the health bar."),
        hidden = function(unit) return color(unit) ~= "static" end,
        disabled = function(unit) return DB.Get(ROOT .. unit .. ".health.staticAccent") == true end },
    { section = "health", type = "select", key = "health.text",
        label = L("Lebenstext", "Health text"),
        desc = L("Legt fest, welche Zahlen auf dem Lebensbalken stehen.",
            "Sets which numbers are shown on the health bar."),
        values = valueFormats(L("Fehlendes Leben", "Missing health")) },
    { section = "health", type = "toggle", key = "lowHealth.enabled",
        label = L("Warnung bei wenig Leben", "Low health warning"),
        desc = L("Lässt den Rand des Frames aufleuchten, sobald das Leben unter die Schwelle fällt.",
            "Makes the border of the frame glow as soon as health falls below the threshold.") },
    { section = "health", type = "slider", key = "lowHealth.threshold", min = 0.05, max = 0.9, step = 0.05,
        format = "%.2f",
        label = L("Schwelle der Warnung", "Warning threshold"),
        desc = L("Der Anteil des Lebens, unter dem gewarnt wird; 0,35 bedeutet 35 Prozent.",
            "The share of health below which the warning shows; 0.35 means 35 percent."),
        hidden = function(unit) return DB.Get(ROOT .. unit .. ".lowHealth.enabled") ~= true end },

    { section = "power", type = "toggle", key = "power.enabled",
        label = L("Ressourcenbalken", "Resource bar"),
        desc = L("Zeigt unter dem Leben einen Balken für Mana, Wut, Energie oder eine andere Ressource.",
            "Shows a bar under the health for mana, rage, energy or another resource.") },
    { section = "power", type = "slider", key = "powerHeight", min = 0, max = 20, step = 1, unit = "px",
        label = L("Höhe des Ressourcenbalkens", "Resource bar height"),
        desc = L("Wie hoch der Ressourcenbalken ist; Zahlen erscheinen erst ab 9.",
            "How tall the resource bar is; numbers only show from 9 on."),
        hidden = function(unit) return DB.Get(ROOT .. unit .. ".power.enabled") ~= true end },
    { section = "power", type = "select", key = "power.text",
        label = L("Ressourcentext", "Resource text"),
        desc = L("Legt fest, welche Zahlen auf dem Ressourcenbalken stehen.",
            "Sets which numbers are shown on the resource bar."),
        values = valueFormats(L("Fehlende Ressource", "Missing resource")),
        hidden = function(unit) return DB.Get(ROOT .. unit .. ".power.enabled") ~= true end },

    { section = "name", type = "toggle", key = "name.enabled",
        label = L("Name anzeigen", "Show name"),
        desc = L("Zeigt den Namen der Einheit auf dem Frame.", "Shows the name of the unit on the frame.") },
    { section = "name", type = "select", key = "name.color",
        label = L("Farbe des Namens", "Name colour"),
        desc = L("Spielernamen können nach ihrer Klasse gefärbt werden, alle anderen Namen erscheinen in der Textfarbe.",
            "Player names can be coloured by class; all other names appear in the text colour."),
        values = {
            { "class", L("Klassenfarbe", "Class colour") },
            { "white", L("Standard-Textfarbe", "Default text colour") },
        },
        hidden = function(unit) return DB.Get(ROOT .. unit .. ".name.enabled") ~= true end },
    { section = "name", type = "toggle", key = "level",
        label = L("Stufe anzeigen", "Show level"),
        desc = L("Zeigt die Stufe der Einheit; auf Frames unter 40 Höhe ist dafür kein Platz.",
            "Shows the level of the unit; frames below a height of 40 have no room for it.") },

    { section = "portrait", type = "select", key = "portrait",
        label = L("Porträt", "Portrait"),
        desc = L("Legt fest, was neben dem Lebensbalken als Porträt erscheint.",
            "Sets what appears next to the health bar as a portrait."),
        values = {
            { "theme", L("Wie im Design", "As in the design") },
            { "class", L("Klassensymbol", "Class icon") },
            { "model", L("3D-Modell", "3D model") },
            { "none", L("Kein Porträt", "No portrait") },
        } },

    { section = "show", type = "toggle", key = "threat",
        label = L("Bedrohung", "Threat"),
        desc = L("Zeichnet einen farbigen Rand um das Frame, wenn die Einheit Bedrohung hat.",
            "Draws a coloured border around the frame when the unit has threat.") },
    { section = "show", type = "toggle", key = "raidTarget",
        label = L("Schlachtzugssymbol", "Raid marker"),
        desc = L("Zeigt das Symbol, mit dem die Einheit markiert wurde.",
            "Shows the marker the unit has been tagged with.") },
    { section = "show", type = "toggle", key = "role",
        label = L("Rollensymbol", "Role icon"),
        desc = L("Zeigt das Symbol für Tank, Heiler oder Schadensverursacher am Frame.",
            "Shows the tank, healer or damage dealer icon on the frame.") },
    { section = "show", type = "toggle", key = "status.combat",
        label = L("Kampfsymbol", "Combat icon"),
        desc = L("Zeigt ein Symbol, solange du dich im Kampf befindest; nur das Spielerframe zeigt es.",
            "Shows an icon while you are in combat; only the player frame shows it.") },
    { section = "show", type = "toggle", key = "status.resting",
        label = L("Ruhesymbol", "Resting icon"),
        desc = L("Zeigt ein Symbol, solange du dich ausruhst; nur das Spielerframe zeigt es.",
            "Shows an icon while you are resting; only the player frame shows it.") },
    { section = "show", type = "toggle", key = "status.leader",
        label = L("Gruppenleiter", "Group leader"),
        desc = L("Zeigt ein Kronensymbol, wenn die Einheit deine Gruppe oder deinen Schlachtzug führt.",
            "Shows a crown icon when the unit leads your group or raid.") },
    { section = "show", type = "toggle", key = "status.assist",
        label = L("Assistent", "Assistant"),
        desc = L("Zeigt ein Symbol, wenn die Einheit in deinem Schlachtzug Assistent ist.",
            "Shows an icon when the unit is an assistant in your raid.") },
    { section = "show", type = "toggle", key = "status.state",
        label = L("Tot und Offline", "Dead and offline"),
        desc = L("Zeigt ein Symbol, wenn die Einheit tot oder nicht verbunden ist.",
            "Shows an icon when the unit is dead or disconnected.") },
    { section = "show", type = "toggle", key = "status.pvp",
        label = L("PvP-Status", "PvP status"),
        desc = L("Zeigt ein Symbol, wenn die Einheit für PvP markiert ist.",
            "Shows an icon when the unit is flagged for PvP.") },
    { section = "show", type = "toggle", key = "healPrediction",
        label = L("Heilungsvorschau", "Heal prediction"),
        desc = L("Zeichnet auf dem Lebensbalken ein, wie viel Leben eingehende Heilung hinzufügt.",
            "Draws on the health bar how much life incoming healing will add.") },
}

local UNITS = {
    { "player", L("Spieler", "Player"), L("Dein eigenes Frame.", "Your own frame.") },
    { "target", L("Ziel", "Target"), L("Das Frame deines aktuellen Ziels.", "The frame of your current target.") },
    { "targettarget", L("Ziel des Ziels", "Target of target"),
        L("Das kleine Frame für das Ziel deines Ziels.", "The small frame for the target of your target.") },
    { "focus", L("Fokus", "Focus"), L("Das Frame deines Fokusziels.", "The frame of your focus.") },
    { "focustarget", L("Fokusziel", "Focus target"),
        L("Das kleine Frame für das Ziel deines Fokus.", "The small frame for the target of your focus.") },
    { "pet", L("Begleiter", "Pet"), L("Das kleine Frame für deinen Begleiter.", "The small frame for your pet.") },
    { "boss", L("Bosse", "Bosses"),
        L("Die Frames der Bossgegner, untereinander gestapelt.", "The frames of the boss enemies, stacked.") },
}

local function has(tbl, key)
    local node = tbl
    for part in string.gmatch(key, "[^%.]+") do
        if type(node) ~= "table" or node[part] == nil then
            return false
        end
        node = node[part]
    end
    return true
end

local function controls(unit)
    local defaults = UF.defaults[unit]
    local out, last = {}, nil
    for i = 1, #SPEC do
        local s = SPEC[i]
        if has(defaults, s.key) then
            if s.section ~= last then
                last = s.section
                out[#out + 1] = { type = "header", label = SECTION[s.section] }
            end
            local ctl = { type = s.type, path = ROOT .. unit .. "." .. s.key, label = s.label,
                desc = (unit == "boss" and s.descBoss) or s.desc, protected = s.protected, alpha = s.alpha,
                step = s.step, unit = s.unit, format = s.format, values = s.values, min = s.min, max = s.max }
            if s.hidden then
                local fn = s.hidden
                ctl.hidden = function() return fn(unit) end
            end
            if s.disabled then
                local fn = s.disabled
                ctl.disabled = function() return fn(unit) end
            end
            -- the big frames (player, target) may grow larger than the others (Module.lua holderSpec)
            local class = (unit == "player" or unit == "target") and 1 or 2
            if type(s.min) == "table" then
                ctl.min = s.min[class]
            end
            if type(s.max) == "table" then
                ctl.max = s.max[class]
            end
            out[#out + 1] = ctl
        end
    end
    return out
end

for i, def in ipairs(UNITS) do
    local unit = def[1]
    local id = "unitframes." .. unit
    Schema.Page({ id = id, parent = "unitframes", order = i * 10, icon = "units", module = "unitframes",
        title = def[2], desc = def[3] })
    Schema.Add(id, controls(unit))
end
