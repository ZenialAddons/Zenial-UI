local ADDON, ns = ...

local L, DB, Schema, RM = ns.L, ns.DB, ns.Schema, ns.RM
if not (RM and RM.Eval) then
    return -- the module is not loaded (tests that leave it out): no page
end

-- Settings of the reminder module (REMINDERS-PLAN.md section 4), built like the page "Cooldowns und Procs": the main page with
-- the general switches, a tab "Leisten" with one page per bar (the same rows as a cooldown group) and a tab "Einträge"
-- (Entries.lua). Every scalar under modules.reminders has exactly one row here; the entries are an open map that only the
-- functions of the module write.

Schema.Page({ id = "reminders", order = 185, icon = "afk", module = "reminders", elements = false,
    title = L("Erinnerungen", "Reminders"),
    tabs = { { "_root", L("Allgemein", "General") }, { "bars", L("Leisten", "Bars") },
        { "reminders.entries", L("Einträge", "Entries") } },
    desc = L("Zeigt, was fehlt oder bald abläuft: Stärkungen, Gifte, Aufspüren, Verbrauchsmaterial.",
        "Shows what is missing or about to run out: buffs, poisons, tracking, consumables.") })

local function soundValues()
    local list = ns.Sound and ns.Sound.LIST or {}
    local out = {}
    for i = 1, #list do
        out[i] = { list[i].key, list[i].label }
    end
    return out
end

-- The sound plays once as a test when it is chosen, as on the page of the notifications.
local function setSound(value)
    DB.Set("notify.kinds.missing.sound", value)
    if ns.Sound and ns.Sound.Test then
        ns.Sound.Test(value)
    end
end

Schema.Add("reminders", {
    { type = "links", label = L("Laufende Stärkungen und Procs zeigt", "Running buffs and procs are shown by"),
        items = { { label = L("Cooldowns und Procs", "Cooldowns and procs"), page = "cooldowns" } } },
    { type = "header", label = L("Wann erinnern", "When to remind") },
    { type = "toggle", path = "modules.reminders.group",
        label = L("Gruppe mitzählen", "Count the group"),
        desc = L("Zeigt, wie vielen Gruppenmitgliedern in Reichweite deine Stärkung fehlt, nur außerhalb des Kampfes.",
            "Shows how many group members in range lack your buff, out of combat only.") },
    { type = "toggle", path = "modules.reminders.mounted",
        label = L("Auch beim Reiten", "Also while mounted") },
    { type = "toggle", path = "modules.reminders.resting",
        label = L("Auch in Gasthäusern und Städten", "Also in inns and cities") },
    { type = "header", label = L("Klick und Ton", "Click and sound") },
    { type = "toggle", path = "notify.fixClick",
        label = L("Per Klick beheben", "Fix by click"),
        desc = L("Linksklick auf eine Erinnerung wirkt den fehlenden Zauber.",
            "Left click on a reminder casts the missing spell.") },
    { type = "select", path = "notify.kinds.missing.sound", values = soundValues, set = setSound,
        label = L("Ton, wenn etwas fehlt", "Sound when something is missing"),
        badge = function()
            if DB.Get("notify.enabled") ~= true then
                return L("Benachrichtigungen sind aus", "Notifications are off"), "muted"
            end
        end },
})

-- The bars ------------------------------------------------------------------------------------------------------------------

local function barControls(n)
    local base = "modules.reminders.bars." .. RM.KEY[n] .. "."
    local size, spacing, perRow = RM.LIMITS.size, RM.LIMITS.spacing, RM.LIMITS.perRow
    return {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "toggle", path = base .. "enabled", layoutItem = "reminders" .. n,
            label = L("Anzeigen", "Show") },
        { type = "select", path = base .. "visibility",
            label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat" }) },
        { type = "input", path = base .. "title", maxLength = 24, noCopy = true,
            label = L("Name", "Name"),
            desc = string.format(L("Leer: „%s“.", "Empty: \"%s\"."), RM.DefaultTitle(n)) },

        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = base .. "size", min = size[1], max = size[2], step = 1, unit = "px",
            label = L("Symbolgröße", "Icon size") },
        { type = "slider", path = base .. "spacing", min = spacing[1], max = spacing[2], step = 1, unit = "px",
            label = L("Abstand", "Spacing") },
        { type = "slider", path = base .. "perRow", min = perRow[1], max = perRow[2], step = 1,
            label = L("Symbole pro Zeile", "Icons per row"),
            desc = L("Bei senkrechtem Wachstum beginnt eine neue Spalte.",
                "When the bar grows vertically, a new column starts.") },
        { type = "select", path = base .. "growth",
            label = L("Wachstumsrichtung", "Growth direction"),
            values = {
                { "RIGHT", L("Nach rechts", "To the right") },
                { "LEFT", L("Nach links", "To the left") },
                { "DOWN", L("Nach unten", "Downwards") },
                { "UP", L("Nach oben", "Upwards") },
            } },

        { type = "header", label = L("Inhalt und Text", "Content and text") },
        { type = "toggle", path = base .. "showCountdown",
            label = L("Restzeit-Zahl", "Time number") },
    }
end

for n = 1, RM.BARS do
    local key = RM.KEY[n]
    Schema.Page({ id = "reminders.bar" .. n, parent = "reminders", order = 10 + n, icon = "afk", module = "reminders",
        title = string.format(L("Leiste %d", "Bar %d"), n), tab = "bars", pill = RM.DefaultTitle(n),
        pillState = "modules.reminders.bars." .. key .. ".enabled", copyGroup = "bars",
        copyBase = "modules.reminders.bars." .. key .. "." })
    Schema.Add("reminders.bar" .. n, barControls(n))
end

-- The quick settings of the layout editor's properties panel (Layout/EditorPanelSettings.lua).
do
    local Panel = ns.Editor and ns.Editor.Panel
    if Panel and Panel.RegisterSettings then
        local size, perRow = RM.LIMITS.size, RM.LIMITS.perRow
        for n = 1, RM.BARS do
            local base = "modules.reminders.bars." .. RM.KEY[n] .. "."
            Panel.RegisterSettings("reminders" .. n, function()
                return {
                    Panel.PathEntry("size", L("Symbolgröße", "Icon size"), base .. "size", size[1], size[2]),
                    Panel.PathEntry("perRow", L("Symbole pro Zeile", "Icons per row"), base .. "perRow", perRow[1], perRow[2]),
                    ns.Visibility.PanelEntry(base .. "visibility", { "always", "combat", "nocombat" }),
                }
            end, "reminders.bar" .. n)
        end
    end
end
