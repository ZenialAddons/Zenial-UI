local ADDON, ns = ...

local L, Schema, CD = ns.L, ns.Schema, ns.CD

-- Settings pages of the cooldown module: the module page, a page for the alert row, and per group a page with
-- the scalar options (the spell lists have their own pages in Editor.lua). Every default under modules.cooldowns
-- has exactly one control here; the spell lists are stored maps and are edited on the list pages.

Schema.Page({ id = "cooldowns", order = 50, icon = "cooldowns", module = "cooldowns",
    title = L("Cooldowns und Procs", "Cooldowns and procs"),
    tabs = { { "_root", L("Allgemein", "General") }, { "cooldowns.procs", L("Hinweisreihe", "Alert row") },
        { "groups", L("Gruppen", "Groups") }, { "lists", L("Zauberlisten", "Spell lists") } },
    desc = L("Bis zu vier Cooldown-Gruppen mit Zauber-Symbolen, Klassenvorlagen und eine Hinweisreihe.",
        "Up to four cooldown groups with spell icons, class templates and an alert row.") })

Schema.Add("cooldowns", {
    { type = "text",
        text = L("Die Gruppen und die Hinweisreihe haben eigene Unterseiten.",
            "The groups and the alert row have pages of their own.") },
})

Schema.Page({ id = "cooldowns.procs", parent = "cooldowns", order = 10, icon = "cooldowns", module = "cooldowns",
    title = L("Hinweisreihe", "Alert row"),
    desc = L("Zeigt Procs und zurückgesetzte Abklingzeiten als Symbole in der Bildmitte.",
        "Shows procs and reset cooldowns as icons in the centre of the screen.") })

Schema.Add("cooldowns.procs", {
    { type = "header", label = L("Hinweisreihe", "Alert row") },
    { type = "toggle", path = "modules.cooldowns.procs.enabled", layoutItem = "procs",
        label = L("Hinweisreihe verwenden", "Use the alert row") },
    { type = "slider", path = "modules.cooldowns.procs.size", min = 24, max = 96, step = 1, unit = "px",
        label = L("Symbolgröße", "Icon size") },
    { type = "slider", path = "modules.cooldowns.procs.max", min = 1, max = 8, step = 1,
        label = L("Höchstzahl", "Maximum"),
        desc = L("Die neuesten Procs stehen vorn.", "The newest procs come first.") },
    { type = "slider", path = "modules.cooldowns.procs.spacing", min = 0, max = 24, step = 1, unit = "px",
        label = L("Abstand", "Spacing") },
    { type = "toggle", path = "modules.cooldowns.procs.pulse",
        label = L("Leuchten pulsiert", "Pulsing glow"),
        desc = L("Wirkt nur, wenn Leuchteffekte aktiv sind.", "Only takes effect while glow effects are on.") },
    { type = "toggle", more = true, path = "modules.cooldowns.procs.maxStackGlow",
        label = L("Procs bei voller Stapelzahl hervorheben", "Highlight procs at full stacks"),
        desc = L("Hält für jeden Proc mit Stapeln einen Platz der Höchstzahl frei.",
            "Keeps one place of the maximum free for each proc with stacks.") },
    { type = "select", more = true, path = "modules.cooldowns.procs.visibility",
        label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat" }) },
})

local function groupControls(n)
    local base = "modules.cooldowns.groups." .. CD.KEY[n] .. "."
    return {
        { type = "header", label = L("Gruppe", "Group") },
        { type = "toggle", path = base .. "enabled", layoutItem = "cooldowns" .. n,
            label = L("Gruppe verwenden", "Use this group") },
        { type = "input", more = true, path = base .. "title", maxLength = 24,
            label = L("Name", "Name"),
            desc = L("Erscheint in den Einstellungen und im Layout-Editor.",
                "Shown in the settings and in the layout editor.") },
        { type = "action", label = L("Zauberliste bearbeiten", "Edit spell list"),
            desc = L("Die Liste gilt für die Klasse deines Charakters.",
                "The list applies to your character's class."),
            run = function()
                ns.Config.Open("cooldowns.list" .. n)
            end },

        { type = "header", label = L("Anzeige", "Display") },
        { type = "select", path = base .. "mode",
            label = L("Anzeigemodus", "Display mode"),
            values = {
                { "all", L("Alle immer", "Always all") },
                { "cooling", L("Nur laufende Abklingzeiten", "Only on cooldown") },
                { "ready", L("Nur bereite Zauber", "Only ready") },
            } },
        { type = "toggle", more = true, path = base .. "showSwipe",
            label = L("Abklingzeit-Kreis", "Cooldown swipe") },
        { type = "toggle", more = true, path = base .. "showCountdown",
            label = L("Zahlen der Abklingzeit", "Cooldown numbers") },
        { type = "toggle", more = true, path = base .. "desaturate",
            label = L("Abgedunkelt bei Abklingzeit", "Dimmed on cooldown") },
        { type = "toggle", more = true, path = base .. "flashOnReady",
            label = L("Aufblitzen bei Bereitschaft", "Flash when ready") },
        { type = "select", more = true, path = base .. "visibility",
            label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat" }) },

        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = base .. "size", min = 24, max = 64, step = 1, unit = "px",
            label = L("Symbolgröße", "Icon size") },
        { type = "slider", more = true, path = base .. "spacing", min = 0, max = 20, step = 1, unit = "px",
            label = L("Abstand", "Spacing") },
        { type = "slider", more = true, path = base .. "perRow", min = 1, max = CD.MAX_SPELLS, step = 1,
            label = L("Symbole pro Reihe", "Icons per row"),
            desc = L("Bei senkrechtem Wachstum beginnt eine neue Spalte.",
                "When the group grows vertically, a new column starts.") },
        { type = "select", more = true, path = base .. "growth",
            label = L("Wachstumsrichtung", "Growth direction"),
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
        module = "cooldowns", title = string.format(L("Gruppe %d", "Group %d"), n), tab = "groups", pill = tostring(n),
        pillState = "modules.cooldowns.groups." .. CD.KEY[n] .. ".enabled" })
    Schema.Add("cooldowns.group" .. n, groupControls(n))
    Schema.Page({ id = "cooldowns.list" .. n, parent = "cooldowns", order = 25 + n * 10, icon = "cooldowns",
        module = "cooldowns", title = string.format(L("Zauberliste %d", "Spell list %d"), n), tab = "lists", pill = tostring(n) })
end

-- The quick settings of the layout editor's properties panel (Layout/EditorPanelSettings.lua).
do
    local Panel = ns.Editor and ns.Editor.Panel
    if not (Panel and Panel.RegisterSettings) then
        return
    end
    for n = 1, CD.GROUPS do
        local base = "modules.cooldowns.groups." .. n .. "."
        Panel.RegisterSettings("cooldowns" .. n, function()
            return {
                Panel.PathEntry("size", L("Symbolgröße", "Icon size"), base .. "size", 24, 64),
                Panel.PathEntry("perRow", L("Symbole pro Reihe", "Icons per row"), base .. "perRow", 1, CD.MAX_SPELLS),
                ns.Visibility.PanelEntry(base .. "visibility", { "always", "combat", "nocombat" }),
            }
        end, "cooldowns.group" .. n)
    end
end
