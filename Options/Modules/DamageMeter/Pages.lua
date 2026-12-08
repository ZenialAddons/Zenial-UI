local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- The settings page of the damage meter module. Meter type and fight of each window are chosen in the window head.
Schema.Page({ id = "damagemeter", order = 260, icon = "damage", module = "damagemeter",
    title = L("Schadensmesser", "Damage meter"),
    desc = L("Eigener Schadensmesser im Design, mit Fähigkeiten beim Überfahren und Details per Klick.",
        "Own damage meter in the design, with skills on hover and details on click.") })

local BASE = "modules.damagemeter."

Schema.Add("damagemeter", {
    { type = "header", label = L("Anzeige", "Display") },
    { type = "slider", path = BASE .. "windows", min = 1, max = 3, step = 1, label = L("Fenster", "Windows") },
    { type = "slider", path = BASE .. "width", min = 160, max = 400, step = 10, label = L("Breite", "Width") },
    { type = "select", path = BASE .. "visibility", label = ns.Visibility.Label(),
        values = ns.Visibility.Values({ "always", "combat", "nocombat", "mouseover" }) },
    { type = "slider", path = BASE .. "background", min = 0, max = 100, step = 5, unit = "%", menu = true,
        label = L("Deckkraft des Hintergrunds", "Background opacity") },
    { type = "header", label = L("Kopfzeile", "Header") },
    { type = "toggle", path = BASE .. "timer", label = L("Kampfdauer", "Fight duration") },
    { type = "header", label = L("Leisten", "Bars") },
    { type = "slider", path = BASE .. "rows", min = 3, max = 20, step = 1, label = L("Zeilen", "Rows") },
    { type = "slider", path = BASE .. "rowHeight", min = 14, max = 30, step = 1, label = L("Zeilenhöhe", "Row height") },
    { type = "toggle", path = BASE .. "classColors", label = L("Klassenfarben", "Class colours") },
    { type = "color", path = BASE .. "barColor", swatch = true, label = L("Leistenfarbe", "Bar colour") },
    { type = "toggle", path = BASE .. "icons", label = L("Spezialisierungssymbole", "Specialisation icons") },
    { type = "header", label = L("Leistentext", "Bar text") },
    { type = "select", path = BASE .. "numbers", label = L("Zahlen", "Numbers"),
        values = {
            { "total", L("Gesamt", "Total") },
            { "persecond", L("Pro Sekunde", "Per second") },
            { "both", L("Beides", "Both") },
        } },
    { type = "slider", path = BASE .. "textSize", min = 9, max = 16, step = 1, menu = true,
        label = L("Schriftgröße", "Text size") },
    { type = "header", label = L("Extras", "Extras") },
    { type = "select", path = BASE .. "resetOnInstance",
        label = L("Beim Betreten einer Instanz zurücksetzen", "Reset on entering an instance"),
        values = {
            { "never", L("Nie", "Never") },
            { "ask", L("Fragen", "Ask") },
            { "always", L("Immer", "Always") },
        } },
})
