local ADDON, ns = ...

local L, Schema, CD = ns.L, ns.Schema, ns.CD

-- Settings pages of the cooldown module: the module page, a page for the proc display, and per group a page with
-- the scalar options (the spell lists have their own pages in Editor.lua). Every default under modules.cooldowns
-- has exactly one control here; the spell lists are stored maps and are edited on the list pages.

Schema.Page({ id = "cooldowns", order = 50, icon = "cooldowns", module = "cooldowns",
    title = L("Cooldowns und Procs", "Cooldowns and procs"),
    desc = L("Bis zu vier Cooldown-Gruppen mit Zauber-Symbolen, Klassenvorlagen und eine zentrale Proc-Anzeige.",
        "Up to four cooldown groups with spell icons, class templates and a central proc display.") })

Schema.Add("cooldowns", {
    { type = "text",
        text = L("Die Gruppen und die Proc-Anzeige haben eigene Unterseiten. Die Zaubernummern musst du nie eintippen: Die Zauberlisten wählst du aus deinem Zauberbuch.",
            "The groups and the proc display have pages of their own. You never type spell numbers: you pick the spells of a list from your spell book.") },
})

Schema.Page({ id = "cooldowns.procs", parent = "cooldowns", order = 10, icon = "cooldowns", module = "cooldowns",
    title = L("Procs", "Procs"),
    desc = L("Zeigt Zauber, die der Client als aktiviert meldet, groß in der Bildmitte.",
        "Shows spells that the client reports as activated, large in the centre of the screen.") })

Schema.Add("cooldowns.procs", {
    { type = "header", label = L("Proc-Anzeige", "Proc display") },
    { type = "toggle", path = "modules.cooldowns.procs.enabled",
        label = L("Proc-Anzeige verwenden", "Use the proc display"),
        desc = L("Zeigt das Symbol eines Zaubers in der Bildmitte, sobald der Client ihn als aktiviert meldet.",
            "Shows the icon of a spell in the centre as soon as the client reports it as activated.") },
    { type = "slider", path = "modules.cooldowns.procs.size", min = 24, max = 96, step = 1, unit = "px",
        label = L("Symbolgröße", "Icon size"),
        desc = L("Die Kantenlänge eines Proc-Symbols.", "The edge length of one proc icon.") },
    { type = "slider", path = "modules.cooldowns.procs.max", min = 1, max = 8, step = 1,
        label = L("Höchstzahl", "Maximum"),
        desc = L("Wie viele Procs gleichzeitig nebeneinander erscheinen; die neuesten stehen vorn.",
            "How many procs show side by side at once; the newest come first.") },
    { type = "slider", path = "modules.cooldowns.procs.spacing", min = 0, max = 24, step = 1, unit = "px",
        label = L("Abstand", "Spacing"),
        desc = L("Der Abstand zwischen den Proc-Symbolen.", "The space between the proc icons.") },
    { type = "toggle", path = "modules.cooldowns.procs.pulse",
        label = L("Leuchten pulsiert", "Pulsing glow"),
        desc = L("Lässt das Leuchten um ein Proc-Symbol pulsieren; es erscheint nur, wenn Leuchteffekte aktiv sind.",
            "Lets the glow around a proc icon pulse; it only appears while glow effects are on.") },
    { type = "toggle", path = "modules.cooldowns.procs.hideOutOfCombat",
        label = L("Außerhalb des Kampfes ausblenden", "Hide out of combat"),
        desc = L("Blendet die Proc-Anzeige außerhalb des Kampfes aus; sie zeigt sich im Kampf wieder.",
            "Hides the proc display out of combat; it shows again in combat.") },
})

local function groupControls(n)
    local base = "modules.cooldowns.groups." .. CD.KEY[n] .. "."
    return {
        { type = "header", label = L("Gruppe", "Group") },
        { type = "toggle", path = base .. "enabled",
            label = L("Gruppe verwenden", "Use this group"),
            desc = L("Schaltet die Gruppe ein oder aus.", "Turns the group on or off.") },
        { type = "input", path = base .. "title", maxLength = 24,
            label = L("Name", "Name"),
            desc = L("Ein kurzer Name für die Gruppe, der in den Einstellungen und im Layout-Editor erscheint.",
                "A short name for the group, shown in the settings and in the layout editor.") },
        { type = "action", label = L("Zauberliste bearbeiten", "Edit spell list"),
            desc = L("Öffnet die Zauberliste dieser Gruppe für die Klasse deines Charakters.",
                "Opens the spell list of this group for your character's class."),
            run = function()
                ns.Config.Open("cooldowns.list" .. n)
            end },

        { type = "header", label = L("Anzeige", "Display") },
        { type = "select", path = base .. "mode",
            label = L("Anzeigemodus", "Display mode"),
            desc = L("Legt fest, welche Zauber der Liste sichtbar sind: alle, nur die laufenden oder nur die bereiten.",
                "Sets which spells of the list show: all, only those on cooldown, or only those that are ready."),
            values = {
                { "all", L("Alle immer", "Always all") },
                { "cooling", L("Nur laufende Abklingzeiten", "Only on cooldown") },
                { "ready", L("Nur bereite Zauber", "Only ready") },
            } },
        { type = "toggle", path = base .. "showSwipe",
            label = L("Abklingzeit-Kreis", "Cooldown swipe"),
            desc = L("Zeichnet den Kreis, der die verbleibende Abklingzeit auf dem Symbol zeigt.",
                "Draws the swipe that shows the remaining cooldown on the icon.") },
        { type = "toggle", path = base .. "showCountdown",
            label = L("Zahlen der Abklingzeit", "Cooldown numbers"),
            desc = L("Zeigt die verbleibende Zeit als Zahl; die Zahlen kommen vom Client.",
                "Shows the remaining time as a number; the client draws the numbers.") },
        { type = "toggle", path = base .. "desaturate",
            label = L("Abgedunkelt bei Abklingzeit", "Dimmed on cooldown"),
            desc = L("Färbt das Symbol grau und dunkler ein, solange der Zauber nicht bereit ist.",
                "Turns the icon grey and darker while the spell is not ready.") },
        { type = "toggle", path = base .. "flashOnReady",
            label = L("Aufblitzen bei Bereitschaft", "Flash when ready"),
            desc = L("Lässt das Symbol einmal aufblitzen, sobald der Zauber wieder bereit ist.",
                "Flashes the icon once as soon as the spell is ready again.") },
        { type = "toggle", path = base .. "hideOutOfCombat",
            label = L("Außerhalb des Kampfes ausblenden", "Hide out of combat"),
            desc = L("Blendet die Gruppe außerhalb des Kampfes aus; im Kampf erscheint sie wieder.",
                "Hides the group out of combat; it shows again in combat.") },

        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = base .. "size", min = 24, max = 64, step = 1, unit = "px",
            label = L("Symbolgröße", "Icon size"),
            desc = L("Die Kantenlänge eines Symbols.", "The edge length of one icon.") },
        { type = "slider", path = base .. "spacing", min = 0, max = 20, step = 1, unit = "px",
            label = L("Abstand", "Spacing"),
            desc = L("Der Abstand zwischen den Symbolen.", "The space between the icons.") },
        { type = "slider", path = base .. "perRow", min = 1, max = CD.MAX_SPELLS, step = 1,
            label = L("Symbole pro Reihe", "Icons per row"),
            desc = L("Nach so vielen Symbolen beginnt eine neue Reihe, bei senkrechtem Wachstum eine neue Spalte.",
                "A new row starts after this many icons, a new column when the group grows vertically.") },
        { type = "select", path = base .. "growth",
            label = L("Wachstumsrichtung", "Growth direction"),
            desc = L("Die Richtung, in die die Symbole der Gruppe nacheinander angeordnet werden.",
                "The direction in which the icons of the group follow one another."),
            values = {
                { "RIGHT", L("Nach rechts", "To the right") },
                { "LEFT", L("Nach links", "To the left") },
                { "DOWN", L("Nach unten", "Downwards") },
                { "UP", L("Nach oben", "Upwards") },
            } },
    }
end

for n = 1, CD.GROUPS do
    Schema.Page({ id = "cooldowns.group" .. n, parent = "cooldowns", order = 20 + n * 10, icon = "cooldowns",
        module = "cooldowns", title = string.format(L("Gruppe %d", "Group %d"), n),
        desc = string.format(L("Anzeige, Größe und Anordnung der Cooldown-Gruppe %d.",
            "Display, size and arrangement of cooldown group %d."), n) })
    Schema.Add("cooldowns.group" .. n, groupControls(n))
    Schema.Page({ id = "cooldowns.list" .. n, parent = "cooldowns", order = 25 + n * 10, icon = "cooldowns",
        module = "cooldowns", title = string.format(L("Zauberliste %d", "Spell list %d"), n),
        desc = string.format(L("Die Zauber von Gruppe %d für die Klasse deines Charakters.",
            "The spells of group %d for your character's class."), n) })
end
