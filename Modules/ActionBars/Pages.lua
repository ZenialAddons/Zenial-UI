local ADDON, ns = ...

local L, Schema, AB = ns.L, ns.Schema, ns.AB

-- Settings pages of the action bars: one page with the shared options, one child page per bar. Every control
-- has a label and a one-sentence description; the ones that change protected frames are marked.

Schema.Page({ id = "actionbars", order = 40, icon = "actionbars", module = "actionbars",
    title = L("Aktionsleisten", "Action bars"),
    desc = L("Bis zu acht eigene Aktionsleisten mit Seitenwechsel, Abklingzeiten und Proc-Hervorhebung.",
        "Up to eight own action bars with paging, cooldowns and proc highlights.") })

Schema.Add("actionbars", {
    { type = "header", label = L("Anzeige", "Display") },
    { type = "toggle", path = "modules.actionbars.showGcd",
        label = L("Globale Abklingzeit anzeigen", "Show global cooldown"),
        desc = L("Zeigt den Abklingzeit-Kreis auch während der globalen Abklingzeit.",
            "Shows the cooldown swipe during the global cooldown as well.") },
    { type = "toggle", path = "modules.actionbars.rangeTint",
        label = L("Außer Reichweite rot färben", "Tint out of range red"),
        desc = L("Färbt das Symbol einer Fähigkeit rot, wenn das Ziel außer Reichweite ist.",
            "Tints the icon of an ability red while the target is out of range.") },
    { type = "header", label = L("Kampf", "Combat") },
    { type = "toggle", path = "modules.actionbars.lockInCombatNote",
        label = L("Hinweis bei verschobenen Änderungen", "Note about postponed changes"),
        desc = L("Meldet im Chat, wenn eine Änderung an den Leisten erst nach dem Kampf wirkt.",
            "Reports in the chat when a change to the bars only takes effect after combat.") },
    { type = "text",
        text = L("Leisten lassen sich im Kampf weder erzeugen noch verschieben oder umstellen; solche Änderungen werden nach dem Kampf angewendet.",
            "Bars cannot be created, moved or reconfigured in combat; such changes are applied after combat.") },
})

local function barControls(n)
    local base = "modules.actionbars.bar" .. n .. "."
    return {
        { type = "header", label = L("Leiste", "Bar") },
        { type = "toggle", path = base .. "enabled", protected = true,
            label = L("Leiste verwenden", "Use this bar"),
            desc = L("Schaltet die Leiste ein oder aus; ihre Tastenbelegung geht dann an Blizzards Leiste zurück.",
                "Turns the bar on or off; its key bindings then go back to Blizzard's bar.") },
        { type = "select", path = base .. "visibility", protected = true,
            label = L("Sichtbarkeit", "Visibility"),
            desc = L("Legt fest, wann die Leiste zu sehen ist.", "Sets when the bar is visible."),
            values = {
                { "always", L("Immer", "Always") },
                { "combat", L("Nur im Kampf", "Only in combat") },
                { "nocombat", L("Nur außerhalb des Kampfes", "Only out of combat") },
                { "mouseover", L("Bei Mausberührung", "On mouse-over") },
                { "hidden", L("Versteckt", "Hidden") },
            } },
        { type = "slider", path = base .. "alpha", min = 0, max = 1, step = 0.05, format = "%.2f",
            label = L("Deckkraft", "Opacity"),
            desc = L("Wie deutlich die Leiste zu sehen ist; 1 ist vollständig sichtbar.",
                "How clearly the bar shows; 1 is fully visible.") },
        { type = "slider", path = base .. "fadeOutOfCombat", min = 0, max = 1, step = 0.05, format = "%.2f",
            label = L("Reduziert außerhalb des Kampfes", "Reduced display out of combat"),
            desc = L("Deckkraft der Leiste außerhalb des Kampfes; 0 schaltet die reduzierte Darstellung aus.",
                "Opacity of the bar out of combat; 0 turns the reduced display off.") },

        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = base .. "buttons", min = 1, max = 12, step = 1, protected = true,
            label = L("Anzahl der Tasten", "Number of buttons"),
            desc = L("Wie viele der zwölf Tasten der Leiste angezeigt werden.",
                "How many of the twelve buttons of the bar are shown.") },
        { type = "slider", path = base .. "perRow", min = 1, max = 12, step = 1, protected = true,
            label = L("Tasten pro Zeile", "Buttons per row"),
            desc = L("Wie viele Tasten in einer Zeile stehen; 1 ergibt eine senkrechte Leiste.",
                "How many buttons sit in one row; 1 makes a vertical bar.") },
        { type = "slider", path = base .. "buttonSize", min = 24, max = 64, step = 1, unit = "px", protected = true,
            label = L("Tastengröße", "Button size"),
            desc = L("Kantenlänge einer Taste.", "Edge length of one button.") },
        { type = "slider", path = base .. "spacing", min = 0, max = 12, step = 1, unit = "px", protected = true,
            label = L("Abstand der Tasten", "Button spacing"),
            desc = L("Der Abstand zwischen zwei Tasten.", "The distance between two buttons.") },

        { type = "header", label = L("Inhalt", "Content") },
        { type = "toggle", path = base .. "showHotkeys",
            label = L("Tastenbelegung anzeigen", "Show key bindings"),
            desc = L("Zeigt die Taste, die der Aktion zugewiesen ist, in der Ecke der Taste.",
                "Shows the key assigned to the action in the corner of the button.") },
        { type = "toggle", path = base .. "showMacroNames",
            label = L("Makronamen anzeigen", "Show macro names"),
            desc = L("Zeigt den Namen eines Makros am unteren Rand der Taste.",
                "Shows the name of a macro at the bottom of the button.") },
        { type = "toggle", path = base .. "showCount",
            label = L("Anzahl anzeigen", "Show count"),
            desc = L("Zeigt Gegenstandsanzahl und Aufladungen auf der Taste.",
                "Shows item counts and charges on the button.") },
        { type = "toggle", path = base .. "showEmpty",
            label = L("Leere Tasten anzeigen", "Show empty buttons"),
            desc = L("Zeigt auch Tasten ohne Aktion; beim Ziehen einer Aktion erscheinen sie immer.",
                "Also shows buttons without an action; while you drag an action they always appear.") },
    }
end

for n = 1, AB.NUM_BARS do
    Schema.Page({ id = "actionbars.bar" .. n, parent = "actionbars", order = n * 10, module = "actionbars",
        title = AB.Title(n),
        desc = string.format(L("Größe, Sichtbarkeit und Inhalt der Aktionsleiste %d.",
            "Size, visibility and content of action bar %d."), n) })
    Schema.Add("actionbars.bar" .. n, barControls(n))
end

-- The pet bar and the stance bar: one child page each, the same options (modules.actionbars.petbar / .stancebar).
local function specialControls(key)
    local base = "modules.actionbars." .. key .. "."
    local pet = key == "petbar"
    return {
        { type = "header", label = L("Leiste", "Bar") },
        { type = "toggle", path = base .. "enabled", protected = true,
            label = L("Leiste verwenden", "Use this bar"),
            desc = pet and L("Schaltet die Begleiterleiste von ZENIAL UI ein oder aus; ihre Tastenbelegung geht dann an Blizzards Leiste zurück.",
                "Turns the ZENIAL UI pet bar on or off; its key bindings then go back to Blizzard's bar.")
                or L("Schaltet die Haltungsleiste von ZENIAL UI ein oder aus; ihre Tastenbelegung geht dann an Blizzards Leiste zurück.",
                "Turns the ZENIAL UI stance bar on or off; its key bindings then go back to Blizzard's bar.") },
        { type = "select", path = base .. "visibility", protected = true,
            label = L("Sichtbarkeit", "Visibility"),
            desc = pet and L("Legt fest, wann die Begleiterleiste zu sehen ist; \"Immer\" zeigt sie, solange der Client sie anzeigen würde.",
                "Sets when the pet bar is visible; \"Always\" shows it whenever the client would show it.")
                or L("Legt fest, wann die Haltungsleiste zu sehen ist; \"Immer\" zeigt sie, solange der Client sie anzeigen würde.",
                "Sets when the stance bar is visible; \"Always\" shows it whenever the client would show it."),
            values = {
                { "always", L("Immer", "Always") },
                { "combat", L("Nur im Kampf", "Only in combat") },
                { "mouseover", L("Bei Mausberührung", "On mouse-over") },
                { "hidden", L("Versteckt", "Hidden") },
            } },
        { type = "slider", path = base .. "alpha", min = 0, max = 1, step = 0.05, format = "%.2f",
            label = L("Deckkraft", "Opacity"),
            desc = L("Wie deutlich die Leiste zu sehen ist; 1 ist vollständig sichtbar.",
                "How clearly the bar shows; 1 is fully visible.") },
        { type = "slider", path = base .. "fadeOutOfCombat", min = 0, max = 1, step = 0.05, format = "%.2f",
            label = L("Reduziert außerhalb des Kampfes", "Reduced display out of combat"),
            desc = L("Deckkraft der Leiste außerhalb des Kampfes; 0 schaltet die reduzierte Darstellung aus.",
                "Opacity of the bar out of combat; 0 turns the reduced display off.") },

        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = base .. "perRow", min = 1, max = 10, step = 1, protected = true,
            label = L("Tasten pro Zeile", "Buttons per row"),
            desc = L("Wie viele Tasten in einer Zeile stehen; 1 ergibt eine senkrechte Leiste.",
                "How many buttons sit in one row; 1 makes a vertical bar.") },
        { type = "slider", path = base .. "buttonSize", min = 24, max = 64, step = 1, unit = "px", protected = true,
            label = L("Tastengröße", "Button size"),
            desc = L("Kantenlänge einer Taste.", "Edge length of one button.") },
        { type = "slider", path = base .. "spacing", min = 0, max = 12, step = 1, unit = "px", protected = true,
            label = L("Abstand der Tasten", "Button spacing"),
            desc = L("Der Abstand zwischen zwei Tasten.", "The distance between two buttons.") },

        { type = "header", label = L("Inhalt", "Content") },
        { type = "toggle", path = base .. "showHotkeys",
            label = L("Tastenbelegung anzeigen", "Show key bindings"),
            desc = L("Zeigt die Taste, die der Aktion zugewiesen ist, in der Ecke der Taste.",
                "Shows the key assigned to the action in the corner of the button.") },
    }
end

local SPECIAL_ORDER = { petbar = 90, stancebar = 100 }

for _, key in ipairs(AB.SPECIAL_KEYS) do
    Schema.Page({ id = "actionbars." .. key, parent = "actionbars", order = SPECIAL_ORDER[key], module = "actionbars",
        title = AB.SpecialTitle(key),
        desc = key == "petbar" and L("Größe, Sichtbarkeit und Tastenanzeige der Begleiterleiste.",
            "Size, visibility and key display of the pet bar.")
            or L("Größe, Sichtbarkeit und Tastenanzeige der Haltungsleiste.",
            "Size, visibility and key display of the stance bar.") })
    Schema.Add("actionbars." .. key, specialControls(key))
end
