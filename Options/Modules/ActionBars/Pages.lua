local ADDON, ns = ...

local L, Schema, AB = ns.L, ns.Schema, ns.AB

-- Settings pages of the action bars: one page with the shared options, one child page per bar. Every control
-- has a label and a one-sentence description; the ones that change protected frames are marked.

Schema.Page({ id = "actionbars", order = 130, icon = "actionbars", module = "actionbars",
    title = L("Aktionsleisten", "Action bars"),
    tabs = { { "_root", L("Allgemein", "General") }, { "bars", L("Leisten", "Bars") },
        { "petstance", L("Begleiter und Haltung", "Pet and stance"), L("Pet, Haltung", "Pet, stance") },
        { "menu", L("Menü und Taschen", "Menu and bags"), L("Menü, Taschen", "Menu, bags") },
        { "more", L("Weitere", "More") } },
    desc = L("Bis zu acht eigene Aktionsleisten mit Seitenwechsel und Abklingzeiten.",
        "Up to eight own action bars with paging and cooldowns.") })

Schema.Add("actionbars", {
    { type = "header", label = L("Anzeige", "Display") },
    { type = "toggle", path = "modules.actionbars.showGcd",
        label = L("Globale Abklingzeit anzeigen", "Show global cooldown") },
    { type = "toggle", path = "modules.actionbars.rangeTint",
        label = L("Außer Reichweite rot färben", "Tint out of range red") },
    { type = "header", label = L("Kampf", "Combat") },
    { type = "toggle", path = "modules.actionbars.lockInCombatNote",
        label = L("Hinweis bei verschobenen Änderungen", "Note about postponed changes"),
        desc = L("Meldet im Chat, wenn eine Änderung an den Leisten erst nach dem Kampf wirkt.",
            "Reports in the chat when a change to the bars only takes effect after combat.") }
})

local function barControls(n)
    local base = "modules.actionbars.bar" .. n .. "."
    return {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "toggle", path = base .. "enabled", protected = true, layoutItem = "actionbar" .. n,
            label = L("Anzeigen", "Show"),
            desc = L("Ist die Leiste aus, gilt die Tastenbelegung wieder für Blizzards Leiste.",
                "While the bar is off, the key bindings apply to Blizzard's bar again.") },
        { type = "select", path = base .. "visibility", protected = true,
            label = ns.Visibility.Label(), values = ns.Visibility.Values(AB.VISIBILITY) },
        { type = "slider", more = true, path = base .. "alpha", min = 0, max = 1, step = 0.05, format = "%.2f",
            label = L("Deckkraft", "Opacity") },
        { type = "slider", more = true, path = base .. "fadeOutOfCombat", min = 0, max = 1, step = 0.05, format = "%.2f",
            label = L("Reduziert außerhalb des Kampfes", "Reduced display out of combat"),
            desc = L("0 schaltet die reduzierte Darstellung aus.", "0 turns the reduced display off.") },

        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = base .. "buttons", min = 1, max = 12, step = 1, protected = true,
            label = L("Anzahl der Tasten", "Number of buttons") },
        { type = "slider", path = base .. "perRow", min = 1, max = 12, step = 1, protected = true,
            label = L("Tasten pro Zeile", "Buttons per row"),
            desc = L("1 ergibt eine senkrechte Leiste.", "1 makes a vertical bar.") },
        { type = "toggle", more = true, path = base .. "rowsUp", protected = true,
            label = L("Zeilen von unten nach oben", "Rows from the bottom up"),
            desc = L("Taste 1 steht in der untersten Zeile.", "Button 1 sits in the bottom row.") },
        { type = "slider", path = base .. "buttonSize", min = 24, max = 64, step = 1, unit = "px", protected = true,
            label = L("Tastengröße", "Button size") },
        { type = "slider", more = true, path = base .. "spacing", min = 0, max = 12, step = 1, unit = "px", protected = true,
            label = L("Abstand der Tasten", "Button spacing") },

        { type = "header", label = L("Beschriftung und leere Tasten", "Labels and empty buttons") },
        { type = "toggle", path = base .. "showHotkeys",
            label = L("Tastenbelegung anzeigen", "Show key bindings") },
        { type = "toggle", path = base .. "showMacroNames",
            label = L("Makronamen anzeigen", "Show macro names") },
        { type = "toggle", more = true, path = base .. "showCount",
            label = L("Anzahl anzeigen", "Show count"),
            desc = L("Zeigt Gegenstandsanzahl und Aufladungen.", "Shows item counts and charges.") },
        { type = "toggle", path = base .. "showEmpty",
            label = L("Leere Tasten anzeigen", "Show empty buttons"),
            desc = L("Beim Ziehen einer Aktion erscheinen leere Tasten immer.", "Empty buttons always appear while you drag an action.") },
    }
end

for n = 1, AB.NUM_BARS do
    Schema.Page({ id = "actionbars.bar" .. n, parent = "actionbars", order = n * 10, module = "actionbars",
        title = AB.Title(n), tab = "bars", pill = tostring(n), pillState = "modules.actionbars.bar" .. n .. ".enabled",
        copyGroup = "bars", copyBase = "modules.actionbars.bar" .. n .. "." })
    Schema.Add("actionbars.bar" .. n, barControls(n))
end

-- The pet bar and the stance bar: one child page each, the same options (modules.actionbars.petbar / .stancebar).
local function specialControls(key)
    local base = "modules.actionbars." .. key .. "."
    return {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "toggle", path = base .. "enabled", protected = true, layoutItem = key,
            label = L("Anzeigen", "Show"),
            desc = L("Ist die Leiste aus, gilt die Tastenbelegung wieder für Blizzards Leiste.",
                "While the bar is off, the key bindings apply to Blizzard's bar again.") },
        { type = "select", path = base .. "visibility", protected = true,
            label = ns.Visibility.Label(), values = ns.Visibility.Values(AB.SPECIAL_VISIBILITY) },
        { type = "slider", more = true, path = base .. "alpha", min = 0, max = 1, step = 0.05, format = "%.2f",
            label = L("Deckkraft", "Opacity") },
        { type = "slider", more = true, path = base .. "fadeOutOfCombat", min = 0, max = 1, step = 0.05, format = "%.2f",
            label = L("Reduziert außerhalb des Kampfes", "Reduced display out of combat"),
            desc = L("0 schaltet die reduzierte Darstellung aus.", "0 turns the reduced display off.") },

        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = base .. "perRow", min = 1, max = 10, step = 1, protected = true,
            label = L("Tasten pro Zeile", "Buttons per row"),
            desc = L("1 ergibt eine senkrechte Leiste.", "1 makes a vertical bar.") },
        { type = "slider", path = base .. "buttonSize", min = 24, max = 64, step = 1, unit = "px", protected = true,
            label = L("Tastengröße", "Button size") },
        { type = "slider", more = true, path = base .. "spacing", min = 0, max = 12, step = 1, unit = "px", protected = true,
            label = L("Abstand der Tasten", "Button spacing") },

        { type = "header", label = L("Beschriftung und leere Tasten", "Labels and empty buttons") },
        { type = "toggle", path = base .. "showHotkeys",
            label = L("Tastenbelegung anzeigen", "Show key bindings") },
    }
end

local SPECIAL_ORDER = { petbar = 90, stancebar = 100 }

for _, key in ipairs(AB.SPECIAL_KEYS) do
    Schema.Page({ id = "actionbars." .. key, parent = "actionbars", order = SPECIAL_ORDER[key], module = "actionbars",
        title = AB.SpecialTitle(key), tab = "petstance", pill = key == "petbar" and L("Begleiter", "Pet") or L("Haltung", "Stance"),
        pillState = "modules.actionbars." .. key .. ".enabled", copyGroup = "special",
        copyBase = "modules.actionbars." .. key .. "." })
    Schema.Add("actionbars." .. key, specialControls(key))
end

-- The micro menu, the bag bar and the totem bar: one child page each (modules.actionbars.micromenu / .bagbar / .totembar);
-- the leave-vehicle button has one too (modules.actionbars.vehicleleave, after the loop below).
-- They only gather or move Blizzard's own frames; everything that touches them waits for the end of combat.
local function orientation(base)
    return { type = "select", path = base .. "orientation", protected = true,
        label = L("Ausrichtung", "Orientation"),
        values = {
            { "horizontal", L("Waagerecht", "Horizontal") },
            { "vertical", L("Senkrecht", "Vertical") },
        } }
end

local function spacing(base, more)
    return { type = "slider", more = more, path = base .. "spacing", min = -10, max = 16, step = 1, unit = "px", protected = true,
        label = L("Abstand der Tasten", "Button spacing") }
end

local function visibility(base)
    return { type = "select", more = true, path = base .. "visibility",
        label = ns.Visibility.Label(), values = ns.Visibility.Values(AB.EXTRA_VISIBILITY) }
end

local MENU_BLOCK_LABEL = L("Mikromenü und Taschen zusammen", "Micro menu and bags together")
local MENU_BLOCK_DESC = L("Geld, Mikromenü und Taschen untereinander und gleich breit, wenn beide waagerecht stehen.",
    "Money, micro menu and bags below each other and equally wide while both are horizontal.")

local function microControls()
    local base = "modules.actionbars.micromenu."
    return {
        { type = "header", label = L("Mikromenü", "Micro menu") },
        { type = "toggle", path = base .. "enabled", protected = true, reload = true, layoutItem = "micromenu",
            label = L("Eigenes Mikromenü verwenden", "Use own micro menu"),
            desc = L("Macht das Mikromenü im Layout-Editor verschiebbar.", "Makes the micro menu movable in the layout editor.") },
        -- the look of the buttons is a setting of the skins module; it is offered here because this is where it is looked for
        { type = "toggle", path = "modules.skins.micromenuButtons",
            label = L("Eigene Symbole", "Own icons"),
            desc = L("Flache Tasten mit eigenen Symbolen statt der Grafik von Blizzard.",
                "Flat buttons with own icons instead of Blizzard's art."),
            hidden = function()
                local DB = ns.DB
                return not (DB.Get("modules.skins.enabled") == true and ns.Controls.Value("modules.skins.micromenu") == true)
            end },
        orientation(base),
        spacing(base),
        visibility(base),
        -- one setting, its own row is on the page of the bag bar
        { type = "toggle", path = "modules.actionbars.menuBlock", like = "modules.actionbars.menuBlock",
            label = MENU_BLOCK_LABEL, desc = MENU_BLOCK_DESC },
    }
end

local function bagControls()
    local base = "modules.actionbars.bagbar."
    return {
        { type = "header", label = L("Taschenleiste", "Bag bar") },
        { type = "toggle", path = base .. "enabled", protected = true, reload = true, layoutItem = "bagbar",
            label = L("Eigene Taschenleiste verwenden", "Use own bag bar") },
        { type = "select", path = base .. "buttons", protected = true,
            label = L("Aufbau", "Layout"),
            desc = L("Kompakt zeigt nur Rucksack, Reagenzienbeutel und Schlüsselbund.",
                "Compact shows only the backpack, the reagent bag and the key ring."),
            values = {
                { "all", L("Alle Taschen", "All bags") },
                { "compact", L("Kompakt", "Compact") },
            } },
        -- the look of the buttons is a setting of the skins module; it is offered here because this is where it is looked for
        { type = "toggle", more = true, path = "modules.skins.bagbarButtons",
            label = L("Eigene Symbole", "Own icons"),
            desc = L("Flache Tasten mit eigenen Symbolen statt der Grafik von Blizzard.",
                "Flat buttons with own icons instead of Blizzard's art."),
            hidden = function()
                local DB = ns.DB
                return not (DB.Get("modules.skins.enabled") == true and ns.Controls.Value("modules.skins.bags") == true)
            end },
        orientation(base),
        spacing(base, true),
        visibility(base),
        { type = "toggle", path = "modules.actionbars.menuBlock", protected = true,
            label = MENU_BLOCK_LABEL, desc = MENU_BLOCK_DESC },

        { type = "header", label = L("Inhalt", "Content") },
        { type = "toggle", more = true, path = base .. "freeSlots",
            label = L("Freie Plätze je Tasche anzeigen", "Show free slots per bag") },
        { type = "toggle", more = true, path = base .. "ammo",
            label = L("Munition anzeigen", "Show ammunition") },
        { type = "toggle", more = true, path = base .. "money",
            label = L("Geld anzeigen", "Show money") },
    }
end

local function totemControls()
    return {
        { type = "header", label = L("Totemleiste", "Totem bar") },
        { type = "toggle", path = "modules.actionbars.totembar.enabled", protected = true,
            label = L("Totemleiste im Layout verschieben", "Move the totem bar in the layout"),
            desc = L("Verschieben im Layout-Editor von ZENIAL UI, nicht im Bearbeitungsmodus von Blizzard.",
                "Move it in ZENIAL UI's layout editor, not in Blizzard's Edit Mode.") },
    }
end

local EXTRA_PAGES = {
    { key = "micromenu", order = 110, controls = microControls, tab = "menu" },
    { key = "bagbar", order = 120, controls = bagControls, tab = "menu" },
    { key = "totembar", order = 130, controls = totemControls, tab = "more" },
}

for _, page in ipairs(EXTRA_PAGES) do
    Schema.Page({ id = "actionbars." .. page.key, parent = "actionbars", order = page.order, module = "actionbars",
        title = AB.ExtraTitle(page.key), tab = page.tab })
    Schema.Add("actionbars." .. page.key, page.controls())
end

-- The leave-vehicle button is a child page as well (modules.actionbars.vehicleleave), but no "extra" of the module.
Schema.Page({ id = "actionbars.vehicleleave", parent = "actionbars", order = 140, module = "actionbars",
    title = AB.VehicleTitle(), tab = "more" })
Schema.Add("actionbars.vehicleleave", {
    { type = "header", label = L("Fahrzeug verlassen", "Leave vehicle") },
    { type = "toggle", path = "modules.actionbars.vehicleleave.enabled", protected = true,
        label = L("Knopf im Layout verschieben", "Move the button in the layout"),
        desc = L("Verschieben im Layout-Editor von ZENIAL UI, nicht im Bearbeitungsmodus von Blizzard.",
            "Move it in ZENIAL UI's layout editor, not in Blizzard's Edit Mode.") },
})

-- The quick settings of the layout editor's properties panel (Layout/EditorPanelSettings.lua); the bar applies them
-- like the settings page does.
do
    local Panel = ns.Editor and ns.Editor.Panel
    if not (Panel and Panel.RegisterSettings) then
        return
    end
    local entry = Panel.PathEntry
    for n = 1, AB.NUM_BARS do
        local base = "modules.actionbars.bar" .. n .. "."
        Panel.RegisterSettings("actionbar" .. n, function()
            return {
                entry("buttons", L("Tasten", "Buttons"), base .. "buttons", 1, 12),
                entry("perRow", L("Pro Zeile", "Per row"), base .. "perRow", 1, 12),
                entry("buttonSize", L("Tastengröße", "Button size"), base .. "buttonSize", 24, 64),
                entry("spacing", L("Abstand", "Spacing"), base .. "spacing", 0, 12),
                ns.Visibility.PanelEntry(base .. "visibility", AB.VISIBILITY),
            }
        end, "actionbars.bar" .. n)
    end
    for _, key in ipairs({ "micromenu", "bagbar" }) do
        ns.Visibility.RegisterPanel(key, "modules.actionbars." .. key .. ".visibility", AB.EXTRA_VISIBILITY, "actionbars." .. key)
    end
    for _, key in ipairs(AB.SPECIAL_KEYS) do
        local base = "modules.actionbars." .. key .. "."
        Panel.RegisterSettings(key, function()
            return {
                entry("perRow", L("Pro Zeile", "Per row"), base .. "perRow", 1, AB.SPECIAL[key].max),
                entry("buttonSize", L("Tastengröße", "Button size"), base .. "buttonSize", 24, 64),
                entry("spacing", L("Abstand", "Spacing"), base .. "spacing", 0, 12),
                ns.Visibility.PanelEntry(base .. "visibility", AB.SPECIAL_VISIBILITY),
            }
        end, "actionbars." .. key)
    end
end
