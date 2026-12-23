local ADDON, ns = ...

local L, Schema, CD = ns.L, ns.Schema, ns.CD

-- Settings pages of the cooldown module: the module page, a page for the alert row, and per group a page with
-- the scalar options (the spell lists have their own pages in Editor.lua). Every default under modules.cooldowns
-- has exactly one control here; the spell lists are stored maps and are edited on the list pages.

Schema.Page({ id = "cooldowns", order = 160, icon = "cooldowns", module = "cooldowns",
    title = L("Cooldowns und Procs", "Cooldowns and procs"),
    tabs = { { "cooldowns.procs", L("Hinweisreihe", "Alert row") },
        { "cooldowns.trackedbuffs", L("Stärkungen", "Buffs") }, { "cooldowns.trackedbars", L("Leisten", "Bars") },
        { "groups", L("Gruppen", "Groups") }, { "lists", L("Zauberlisten", "Spell lists") } },
    desc = L("Bis zu vier Cooldown-Gruppen mit Zauber-Symbolen, Klassenvorlagen und eine Hinweisreihe.",
        "Up to four cooldown groups with spell icons, class templates and an alert row.") })

Schema.Page({ id = "cooldowns.procs", parent = "cooldowns", order = 10, icon = "cooldowns", module = "cooldowns",
    title = L("Hinweisreihe", "Alert row"),
    desc = L("Zeigt Procs und zurückgesetzte Abklingzeiten als Symbole in der Bildmitte.",
        "Shows procs and reset cooldowns as icons in the centre of the screen.") })

-- Blizzard's own cooldown bars (Essential and Utility): a note and one button on top of the first page and of the group
-- pages. Nothing shows while the module is off or the bars do not exist ("missing"). The button writes
-- modules.cooldowns.hideBlizzard; the bars follow at once or, in combat, after it.
local function barState()
    local module = ns.Cooldowns
    local state = module and module.State and module.State()
    if not (state and state.active) or not CD.BlizzBars then
        return "missing"
    end
    return CD.BlizzBars.State()
end

local function afterCombatNote()
    if CD.BlizzBars and CD.BlizzBars.Pending() then
        return L("Folgt nach dem Kampf.", "Applies after combat.")
    end
    return ""
end

local function setHidden(on)
    return function()
        ns.DB.Set("modules.cooldowns.hideBlizzard", on)
        ns.Config.OnSetting("modules.cooldowns.hideBlizzard")
    end
end

local function barControls(n)
    return {
        { type = "action", key = "blizzBarsHide" .. n, noSearch = true, button = L("Ausblenden", "Hide"),
            label = L("Blizzards Abklingzeit-Leisten werden zusätzlich angezeigt.",
                "Blizzard's cooldown bars are shown as well."),
            desc = afterCombatNote, hidden = function() return barState() ~= "shown" end, run = setHidden(true) },
        { type = "action", key = "blizzBarsShow" .. n, noSearch = true, button = L("Wieder zeigen", "Show again"),
            label = L("Blizzards Leisten sind ausgeblendet, wo eine Gruppe ihre Liste zeigt.",
                "Blizzard's bars are hidden where a group shows their list."),
            desc = afterCombatNote, hidden = function() return barState() ~= "hidden" end, run = setHidden(false) },
    }
end

-- The pages start with the heading "Anzeige" and its switch (test_zenialui_pages_sections): the notes follow right after.
local function withBars(n, controls)
    local out, bars = {}, barControls(n)
    for i = 1, #controls do
        out[#out + 1] = controls[i]
        if i == 2 then
            for j = 1, #bars do
                out[#out + 1] = bars[j]
            end
        end
    end
    return out
end

Schema.Add("cooldowns.procs", withBars(0, {
    { type = "header", label = L("Anzeige", "Display") },
    { type = "toggle", path = "modules.cooldowns.procs.enabled", layoutItem = "procs",
        label = L("Anzeigen", "Show") },
    { type = "select", path = "modules.cooldowns.procs.visibility",
        label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat" }) },
    { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
    { type = "slider", path = "modules.cooldowns.procs.size", min = 24, max = 96, step = 1, unit = "px",
        label = L("Symbolgröße", "Icon size") },
    { type = "slider", path = "modules.cooldowns.procs.max", min = 1, max = 8, step = 1,
        label = L("Höchstzahl", "Maximum"),
        desc = L("Die neuesten Procs stehen vorn.", "The newest procs come first.") },
    { type = "slider", path = "modules.cooldowns.procs.spacing", min = 0, max = 24, step = 1, unit = "px",
        label = L("Abstand", "Spacing") },
    { type = "header", label = L("Extras", "Extras") },
    { type = "toggle", path = "modules.cooldowns.procs.maxStackGlow",
        label = L("Procs bei voller Stapelzahl hervorheben", "Highlight procs at full stacks"),
        desc = L("Hält für jeden Proc mit Stapeln einen Platz der Höchstzahl frei.",
            "Keeps one place of the maximum free for each proc with stacks.") },
}))

local function groupControls(n)
    local base = "modules.cooldowns.groups." .. CD.KEY[n] .. "."
    return {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "toggle", path = base .. "enabled", layoutItem = "cooldowns" .. n,
            label = L("Anzeigen", "Show") },
        { type = "select", path = base .. "visibility",
            label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat" }) },
        { type = "input", path = base .. "title", maxLength = 24, noCopy = true,
            label = L("Name", "Name"),
            desc = L("Erscheint in den Einstellungen und im Layout-Editor.",
                "Shown in the settings and in the layout editor.") },
        { type = "select", path = base .. "source",
            label = L("Zauberquelle", "Spell source"),
            desc = L("Blizzard-Listen änderst du in Blizzards Abklingzeiten-Einstellungen.",
                "Change Blizzard's lists in Blizzard's cooldown settings."),
            values = {
                { "essential", L("Blizzard: Essenziell", "Blizzard: Essential") },
                { "utility", L("Blizzard: Strategisch", "Blizzard: Utility") },
                { "own", L("Eigene Liste", "Own list") },
            } },
        { type = "action", label = L("Zauberliste bearbeiten", "Edit spell list"),
            desc = L("Die Liste gilt für die Klasse deines Charakters.",
                "The list applies to your character's class."),
            run = function()
                ns.Config.Open("cooldowns.list" .. n)
            end },

        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = base .. "size", min = 24, max = 64, step = 1, unit = "px",
            label = L("Symbolgröße", "Icon size") },
        { type = "slider", path = base .. "spacing", min = 0, max = 20, step = 1, unit = "px",
            label = L("Abstand", "Spacing") },
        { type = "slider", path = base .. "perRow", min = 1, max = CD.MAX_SPELLS, step = 1,
            label = L("Symbole pro Zeile", "Icons per row"),
            desc = L("Bei senkrechtem Wachstum beginnt eine neue Spalte.",
                "When the group grows vertically, a new column starts.") },
        { type = "select", path = base .. "growth",
            label = L("Wachstumsrichtung", "Growth direction"),
            values = {
                { "RIGHT", L("Nach rechts", "To the right") },
                { "LEFT", L("Nach links", "To the left") },
                { "DOWN", L("Nach unten", "Downwards") },
                { "UP", L("Nach oben", "Upwards") },
            } },

        { type = "header", label = L("Inhalt und Text", "Content and text") },
        { type = "select", path = base .. "mode",
            label = L("Anzeigemodus", "Display mode"),
            values = {
                { "all", L("Alle immer", "Always all") },
                { "cooling", L("Nur laufende Abklingzeiten", "Only on cooldown") },
                { "ready", L("Nur bereite Zauber", "Only ready") },
            } },
        { type = "toggle", path = base .. "showSwipe",
            label = L("Abklingzeit-Kreis", "Cooldown swipe") },
        { type = "toggle", path = base .. "showCountdown",
            label = L("Zahlen der Abklingzeit", "Cooldown numbers") },
        { type = "toggle", path = base .. "desaturate",
            label = L("Abgedunkelt bei Abklingzeit", "Dimmed on cooldown") },
        { type = "toggle", path = base .. "flashOnReady",
            label = L("Aufblitzen bei Bereitschaft", "Flash when ready") },
    }
end

for n = 1, CD.GROUPS do
    Schema.Page({ id = "cooldowns.group" .. n, parent = "cooldowns", order = 20 + n * 10, icon = "cooldowns",
        module = "cooldowns", title = string.format(L("Gruppe %d", "Group %d"), n), tab = "groups", pill = tostring(n),
        pillState = "modules.cooldowns.groups." .. CD.KEY[n] .. ".enabled", copyGroup = "groups",
        copyBase = "modules.cooldowns.groups." .. CD.KEY[n] .. "." })
    Schema.Add("cooldowns.group" .. n, withBars(n, groupControls(n)))
    Schema.Page({ id = "cooldowns.list" .. n, parent = "cooldowns", order = 25 + n * 10, icon = "cooldowns",
        module = "cooldowns", title = string.format(L("Zauberliste %d", "Spell list %d"), n), tab = "lists", pill = tostring(n) })
end

-- The two elements of the client's tracked effects: a row of icons and bars (Modules/Cooldowns/TrackedElements.lua).
local function trackedControls(kind)
    local icons = kind == "buffs"
    local base = "modules.cooldowns." .. CD.TRACKED_KEY[kind] .. "."
    local out = {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "toggle", path = base .. "enabled", layoutItem = icons and "trackedbuffs" or "trackedbars",
            label = L("Anzeigen", "Show") },
        { type = "select", path = base .. "visibility",
            label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat" }) },
        { type = "select", path = base .. "source",
            label = L("Effekte", "Effects"),
            desc = L("Die Anordnung änderst du in Blizzards Abklingzeiten-Einstellungen.",
                "Change the arrangement in Blizzard's cooldown settings."),
            values = {
                { "blizzard", L("Blizzards Anordnung", "Blizzard's arrangement") },
                { "own", L("Eigene Liste", "Own list") },
            } },
        { type = "action", label = L("Liste bearbeiten", "Edit list"),
            desc = L("Die Liste gilt für die Klasse deines Charakters.",
                "The list applies to your character's class."),
            run = function()
                ns.Config.Open(icons and "cooldowns.trackedbuffslist" or "cooldowns.trackedbarslist")
            end },
        { type = "select", path = base .. "display",
            label = L("Anzeigemodus", "Display mode"),
            desc = L("Bei „Alle“ bleibt jeder Effekt abgedunkelt stehen, solange er nicht aktiv ist.",
                "With \"All\", every effect stays dimmed in its place while it is not active."),
            values = {
                { "active", L("Nur aktive", "Only active") },
                { "all", L("Alle mit festem Platz", "All, fixed places") },
            } },

        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
    }
    local function add(control)
        out[#out + 1] = control
    end
    if icons then
        add({ type = "slider", path = base .. "size", min = 24, max = 64, step = 1, unit = "px",
            label = L("Symbolgröße", "Icon size") })
    else
        add({ type = "slider", path = base .. "width", min = 80, max = 400, step = 1, unit = "px",
            label = L("Breite", "Width") })
        add({ type = "slider", path = base .. "height", min = 12, max = 48, step = 1, unit = "px",
            label = L("Höhe", "Height") })
    end
    add({ type = "slider", path = base .. "spacing", min = 0, max = 20, step = 1, unit = "px",
        label = L("Abstand", "Spacing") })
    if icons then
        add({ type = "slider", path = base .. "perRow", min = 1, max = CD.MAX_SPELLS, step = 1,
            label = L("Symbole pro Zeile", "Icons per row"),
            desc = L("Bei senkrechtem Wachstum beginnt eine neue Spalte.",
                "When the row grows vertically, a new column starts.") })
    end
    add({ type = "select", path = base .. "growth",
        label = L("Wachstumsrichtung", "Growth direction"),
        values = {
            { "RIGHT", L("Nach rechts", "To the right") },
            { "LEFT", L("Nach links", "To the left") },
            { "DOWN", L("Nach unten", "Downwards") },
            { "UP", L("Nach oben", "Upwards") },
        } })
    add({ type = "header", label = L("Inhalt und Text", "Content and text") })
    if icons then
        add({ type = "toggle", path = base .. "showSwipe", label = L("Restzeit-Kreis", "Time swipe") })
    else
        add({ type = "select", path = base .. "content", label = L("Inhalt", "Content"),
            values = {
                { "both", L("Symbol und Name", "Icon and name") },
                { "icon", L("Nur Symbol", "Icon only") },
                { "name", L("Nur Name", "Name only") },
            } })
    end
    add({ type = "toggle", path = base .. "showCountdown", label = L("Restzeit-Zahl", "Time number") })
    return out
end

Schema.Page({ id = "cooldowns.trackedbuffs", parent = "cooldowns", order = 12, icon = "cooldowns", module = "cooldowns",
    title = L("Verfolgte Stärkungseffekte", "Tracked buffs"),
    desc = L("Zeigt Stärkungseffekte deines Charakters mit Stapeln und Restzeit als Symbolreihe, auch im Kampf.",
        "Shows your character's buffs with stacks and remaining time as a row of icons, in combat too.") })
Schema.Add("cooldowns.trackedbuffs", trackedControls("buffs"))

Schema.Page({ id = "cooldowns.trackedbars", parent = "cooldowns", order = 14, icon = "cooldowns", module = "cooldowns",
    title = L("Verfolgte Leisten", "Tracked bars"),
    desc = L("Zeigt Stärkungseffekte deines Charakters mit Stapeln und Restzeit als Leisten, auch im Kampf.",
        "Shows your character's buffs with stacks and remaining time as bars, in combat too.") })
Schema.Add("cooldowns.trackedbars", trackedControls("bars"))

-- the lists of the two elements (custom pages in Editor.lua)
Schema.Page({ id = "cooldowns.trackedbuffslist", parent = "cooldowns", order = 60, icon = "cooldowns",
    module = "cooldowns", title = L("Liste Stärkungseffekte", "Buff list"), tab = "lists",
    pill = L("Stärkungen", "Buffs") })
Schema.Page({ id = "cooldowns.trackedbarslist", parent = "cooldowns", order = 61, icon = "cooldowns",
    module = "cooldowns", title = L("Liste Leisten", "Bar list"), tab = "lists",
    pill = L("Leisten", "Bars") })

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
                Panel.PathEntry("perRow", L("Symbole pro Zeile", "Icons per row"), base .. "perRow", 1, CD.MAX_SPELLS),
                ns.Visibility.PanelEntry(base .. "visibility", { "always", "combat", "nocombat" }),
            }
        end, "cooldowns.group" .. n)
    end
    local buffs, bars = "modules.cooldowns.trackedBuffs.", "modules.cooldowns.trackedBars."
    Panel.RegisterSettings("trackedbuffs", function()
        return {
            Panel.PathEntry("size", L("Symbolgröße", "Icon size"), buffs .. "size", 24, 64),
            Panel.PathEntry("perRow", L("Symbole pro Zeile", "Icons per row"), buffs .. "perRow", 1, CD.MAX_SPELLS),
            ns.Visibility.PanelEntry(buffs .. "visibility", { "always", "combat", "nocombat" }),
        }
    end, "cooldowns.trackedbuffs")
    Panel.RegisterSettings("trackedbars", function()
        return {
            Panel.PathEntry("width", L("Breite", "Width"), bars .. "width", 80, 400),
            Panel.PathEntry("height", L("Höhe", "Height"), bars .. "height", 12, 48),
            ns.Visibility.PanelEntry(bars .. "visibility", { "always", "combat", "nocombat" }),
        }
    end, "cooldowns.trackedbars")
end
