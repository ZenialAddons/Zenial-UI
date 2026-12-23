local ADDON, ns = ...

local L, Schema, UF = ns.L, ns.Schema, ns.UF

-- Settings pages of the unit frames module: one parent page and one child page per unit. The controls of all
-- units come from one description table; a unit gets a control only for the keys that exist in its defaults.

local ROOT = "modules.unitframes."

local function kit()
    return ns.Config and ns.Config.Kit
end

Schema.Page({ id = "unitframes", order = 100, icon = "units", module = "unitframes",
    title = L("Einheitenframes", "Unit frames"),
    tabs = { { "_root", L("Allgemein", "General") }, { "frames", L("Frames", "Frames") } },
    desc = L("Frames für Spieler, Ziel, Fokus, Begleiter und Bosse.",
        "Frames for player, target, focus, pet and bosses.") })

Schema.Add("unitframes", {
    { type = "action", button = L("Layout bearbeiten", "Edit layout"),
        label = L("Layout bearbeiten", "Edit layout"),
        desc = L("Schließt die Einstellungen und öffnet den Layout-Editor.",
            "Closes the settings and opens the layout editor."),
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

Schema.Add("unitframes", {
    { type = "toggle", path = ROOT .. "highlightElite",
        label = L("Elite und seltene Gegner hervorheben", "Highlight elite and rare mobs"),
        desc = L("Färbt Rand und Umriss und zeigt ein Symbol neben der Stufe; Ziel, Fokus und Bosse.",
            "Colours the edge and outline and shows a badge beside the level; target, focus and bosses.") },
})

-- Group leader, assistant and role icon show something only for a unit that can be a member of the group. A pet and
-- the bosses never are; the other frames can show a group member (a focus, a target of the target).
local function groupMember(unit)
    return unit ~= "pet" and unit ~= "boss"
end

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
    display = L("Anzeige", "Display"),
    size = L("Größe und Anordnung", "Size and arrangement"),
    health = L("Leben", "Health"),
    power = L("Ressource", "Resource"),
    name = L("Name und Stufe", "Name and level"),
    portrait = L("Porträt", "Portrait"),
    combo = L("Combopunkte", "Combo points"),
    show = L("Statussymbole", "Status icons"),
}

-- The resource bar is off at a height of 0.
local function powerOff(unit)
    local height = ns.Controls.Value(ROOT .. unit .. ".powerHeight")
    return type(height) ~= "number" or height <= 0
end

local function color(unit)
    return ns.Controls.Value(ROOT .. unit .. ".health.color")
end

local function trailOff(unit)
    return ns.Controls.Value(ROOT .. unit .. ".damageTrail.enabled") ~= true
end

-- Frames without unit events (target of target, focus target) get no hit numbers.
local function hitOff(unit)
    return UF.IsEventless(unit) or ns.Controls.Value(ROOT .. unit .. ".hitText.enabled") ~= true
end

-- key: path below modules.unitframes.<unit>; big/small: slider limits as the layout item of the unit allows them
-- (Module.lua holderSpec); hidden: function(unit) returning true when the control does not apply; menu / swatch:
-- fine setting or colour field of the row before it.
local SPEC = {
    { section = "display", type = "toggle", key = "enabled", protected = true,
        label = L("Anzeigen", "Show"),
        desc = L("Auch bei ausgeschaltetem Frame bleibt Blizzards Frame verborgen.",
            "Blizzard's frame stays hidden even when this frame is off.") },
    { section = "display", type = "select", key = "visibility",
        label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat", "mouseover" }) },
    { section = "size", type = "slider", key = "width", protected = true, step = 1, unit = "px",
        min = { 120, 80 }, max = { 480, 400 },
        label = L("Breite", "Width") },
    { section = "size", type = "slider", key = "height", protected = true, step = 1, unit = "px",
        min = { 24, 20 }, max = { 120, 100 },
        label = L("Höhe", "Height"),
        desc = L("Hohe Frames zeigen Name und Lebenswert in zwei Zeilen.",
            "Tall frames show name and health in two lines."),
        descBoss = L("Hohe Frames zeigen Name und Lebenswert in zwei Zeilen.",
            "Tall frames show name and health in two lines.") },

    { section = "health", type = "select", key = "health.color",
        label = L("Farbe des Lebensbalkens", "Health bar colour"),
        values = {
            { "class", L("Klassenfarbe", "Class colour") },
            { "reaction", L("Freund oder Feind", "Friend or foe") },
            { "static", L("Feste Farbe", "Fixed colour") },
            { "gradient", L("Verlauf nach Leben", "Gradient by health") },
        } },
    { section = "health", type = "toggle", menu = true, key = "health.staticAccent",
        label = L("Akzentfarbe verwenden", "Use accent colour"),
        desc = L("Ersetzt die eigene Farbe.", "Replaces the own colour."),
        hidden = function(unit) return color(unit) ~= "static" end },
    { section = "health", type = "color", swatch = true, key = "health.staticColor", alpha = false,
        label = L("Eigene Farbe", "Own colour"),
        hidden = function(unit) return color(unit) ~= "static" end,
        disabled = function(unit) return ns.Controls.Value(ROOT .. unit .. ".health.staticAccent") == true end },
    { section = "health", type = "select", key = "health.text",
        label = L("Lebenstext", "Health text"),
        values = valueFormats(L("Fehlendes Leben", "Missing health")) },
    { section = "health", type = "toggle", key = "lowHealth.enabled",
        label = L("Warnung bei wenig Leben", "Low health warning"),
        desc = L("Der Rand des Frames leuchtet auf.", "The border of the frame glows.") },
    { section = "health", type = "toggle", key = "damageTrail.enabled",
        label = L("Schadensspur", "Damage trail"),
        desc = L("Verlorenes Leben bleibt kurz sichtbar und läuft dann nach.",
            "Lost health stays visible for a moment, then runs down.") },
    { section = "health", type = "slider", menu = true, key = "damageTrail.hold", min = 0.2, max = 3, step = 0.1, unit = "s",
        label = L("Haltezeit", "Hold time"),
        hidden = function(unit) return trailOff(unit) end },
    { section = "health", type = "select", menu = true, key = "damageTrail.color",
        label = L("Farbe der Spur", "Trail colour"),
        values = {
            { "red", L("Rot", "Red") },
            { "light", L("Hellere Balkenfarbe", "Lighter bar colour") },
        },
        hidden = function(unit) return trailOff(unit) end },

    { section = "power", type = "slider", key = "powerHeight", min = 0, max = 20, step = 1, unit = "px",
        label = L("Höhe des Ressourcenbalkens", "Resource bar height"),
        desc = function()
            local min = UF.POWER_TEXT_MIN_HEIGHT
            return L(string.format("Text im Balken erscheint erst ab %d px Höhe.", min),
                string.format("Text in the bar only shows from %d px height.", min))
        end },
    { section = "power", type = "select", key = "power.text",
        label = L("Ressourcentext", "Resource text"),
        values = valueFormats(L("Fehlende Ressource", "Missing resource")),
        desc = function(unit)
            local min = UF.POWER_TEXT_MIN_HEIGHT
            local height = ns.Controls.Value(ROOT .. unit .. ".powerHeight")
            if type(height) ~= "number" or height >= min then
                return ""
            end
            return L(string.format("Der Balken ist zu niedrig: Text erscheint ab %d px.", min),
                string.format("The bar is too low: text shows from %d px.", min))
        end,        hidden = powerOff },

    { section = "power", type = "toggle", key = "power.fiveSecond",
        label = L("Fünf-Sekunden-Regel anzeigen", "Show five-second rule"),
        desc = L("Ein Streifen füllt sich nach jedem Zauber, der Mana kostet.",
            "A strip fills after every spell that costs mana."),
        hidden = powerOff },

    { section = "combo", type = "toggle", key = "combo.enabled",
        label = L("Combopunkte anzeigen", "Show combo points"),
        desc = L("Nur Schurke und Druide.", "Rogue and druid only.") },
    { section = "combo", type = "select", menu = true, key = "combo.style",
        label = L("Anzeige", "Display"),
        values = function() return ns.ComboStyle.Values() end,
        hidden = function(unit) return ns.Controls.Value(ROOT .. unit .. ".combo.enabled") ~= true end },
    { section = "combo", type = "select", menu = true, key = "combo.position",
        label = L("Lage", "Position"),
        values = {
            { "inside", L("Im Frame unten", "Inside, bottom") },
            { "above", L("Über dem Frame", "Above the frame") },
            { "below", L("Unter dem Frame", "Below the frame") },
        },
        hidden = function(unit) return ns.Controls.Value(ROOT .. unit .. ".combo.enabled") ~= true end },
    { section = "combo", type = "color", swatch = true, key = "combo.colorFull", alpha = false,
        label = L("Farbe bei voller Leiste", "Colour when full"),
        hidden = function(unit) return ns.Controls.Value(ROOT .. unit .. ".combo.enabled") ~= true end },
    { section = "combo", type = "toggle", key = "combo.pulseFull",
        label = L("Bei vollen Punkten pulsieren", "Pulse at full points"),
        hidden = function(unit) return ns.Controls.Value(ROOT .. unit .. ".combo.enabled") ~= true end },

    { section = "name", type = "toggle", key = "name.enabled",
        label = L("Name anzeigen", "Show name") },
    { section = "name", type = "select", menu = true, key = "name.color",
        label = L("Farbe des Namens", "Name colour"),
        desc = L("Nur Spielernamen lassen sich nach Klasse färben.", "Only player names can be coloured by class."),
        values = {
            { "class", L("Klassenfarbe", "Class colour") },
            { "white", L("Standard-Textfarbe", "Default text colour") },
        },
        hidden = function(unit) return ns.Controls.Value(ROOT .. unit .. ".name.enabled") ~= true end },
    { section = "name", type = "toggle", key = "level",
        label = L("Stufe anzeigen", "Show level"),
        desc = L("Auf Frames unter 40 Höhe ist dafür kein Platz.",
            "Frames below a height of 40 have no room for it.") },

    { section = "portrait", type = "select", key = "portrait",
        label = L("Porträt", "Portrait"),
        values = {
            { "theme", L("Wie unter Aussehen", "As in Appearance") },
            { "class", L("Klassensymbol", "Class icon") },
            { "face", L("2D-Porträt", "2D portrait") },
            { "model", L("3D-Modell", "3D model") },
            { "none", L("Kein Porträt", "No portrait") },
        } },
    { section = "portrait", type = "toggle", key = "hitText.enabled",
        label = L("Trefferzahlen", "Hit numbers"),
        desc = L("Schaden, Heilung und Ausweichen am Porträt, ohne Porträt am Lebensbalken.",
            "Damage, healing and avoidance on the portrait, without a portrait on the health bar."),
        hidden = function(unit) return UF.IsEventless(unit) end },
    { section = "portrait", type = "toggle", menu = true, key = "hitText.heals",
        label = L("Heilung anzeigen", "Show healing"),
        hidden = function(unit) return hitOff(unit) end },
    { section = "portrait", type = "slider", menu = true, key = "hitText.size", min = 10, max = 40, step = 1, unit = "px",
        label = L("Größe der Trefferzahlen", "Hit number size"),
        hidden = function(unit) return hitOff(unit) end },

    { section = "show", type = "toggle", key = "threat",
        label = L("Bedrohung", "Threat"),
        desc = L("Ein farbiger Rand zeigt Bedrohung an.", "A coloured border shows threat.") },
    { section = "show", type = "toggle", key = "threatText",
        label = L("Bedrohung in Prozent", "Threat percentage"),
        desc = L("Zeigt deinen Anteil an der Bedrohung dieses Gegners.", "Shows your share of this enemy's threat.") },
    { section = "show", type = "toggle", key = "raidTarget",
        label = L("Schlachtzugssymbol", "Raid marker") },
    { section = "show", type = "toggle", key = "role",
        label = L("Rollensymbol", "Role icon"),
        hidden = function(unit) return not groupMember(unit) end },
    { section = "show", type = "toggle", key = "status.combat",
        label = L("Kampfsymbol", "Combat icon"),
        hidden = function(unit) return unit ~= "player" end },
    { section = "show", type = "toggle", key = "status.resting",
        label = L("Ruhesymbol", "Resting icon"),
        hidden = function(unit) return unit ~= "player" end },
    { section = "show", type = "toggle", key = "status.leader",
        label = L("Gruppenleiter", "Group leader"),
        desc = L("Gilt auch für Assistenten.", "Applies to assistants too."),
        hidden = function(unit) return not groupMember(unit) end },
    { section = "show", type = "toggle", key = "status.state",
        label = L("Tot und Offline", "Dead and offline") },
    { section = "show", type = "toggle", key = "status.pvp",
        label = L("PvP-Status", "PvP status") },
    { section = "show", type = "toggle", key = "healPrediction",
        label = L("Heilungsvorschau", "Heal prediction") },
}

local UNITS = {
    { "player", L("Spieler", "Player") },
    { "target", L("Ziel", "Target") },
    { "targettarget", L("Ziel des Ziels", "Target of target") },
    { "focus", L("Fokus", "Focus") },
    { "focustarget", L("Fokusziel", "Focus target") },
    { "pet", L("Begleiter", "Pet") },
    { "boss", L("Bosse", "Bosses") },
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
                -- the target frame has three companions with a page of their own: one click away, after the display section
                if unit == "target" and s.section == "size" then
                    out[#out + 1] = { type = "links", label = L("Gehört zum Ziel", "Belongs to the target"), items = {
                        { label = L("Zielbuffs", "Target buffs"), page = "auras.targetBuffs" },
                        { label = L("Zieldebuffs", "Target debuffs"), page = "auras.target" },
                        { label = L("Ziel-Castbar", "Target cast bar"), page = "castbars.target" },
                    } }
                end
                out[#out + 1] = { type = "header", label = SECTION[s.section] }
            end
            local desc = (unit == "boss" and s.descBoss) or s.desc
            if type(desc) == "function" then
                local fn = desc
                desc = function() return fn(unit) end
            end
            local ctl = { type = s.type, menu = s.menu, swatch = s.swatch, path = ROOT .. unit .. "." .. s.key, label = s.label,
                desc = desc, protected = s.protected, alpha = s.alpha,
                step = s.step, unit = s.unit, format = s.format, values = s.values, min = s.min, max = s.max }
            if s.key == "enabled" then
                ctl.layoutItem = unit
            end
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
        title = def[2], tab = "frames", pillState = ROOT .. unit .. ".enabled", copyGroup = "frames",
        copyBase = ROOT .. unit .. "." })
    Schema.Add(id, controls(unit))
end

-- The choice also stands in the layout editor's side bar (the bosses have none).
for _, unit in ipairs({ "player", "target", "targettarget", "focus", "focustarget", "pet" }) do
    ns.Visibility.RegisterPanel(unit, ROOT .. unit .. ".visibility", { "always", "combat", "nocombat", "mouseover" }, "unitframes." .. unit)
end
