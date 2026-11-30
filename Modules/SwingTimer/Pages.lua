local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- The settings page of the swing timer module.

Schema.Page({ id = "swingtimer", order = 220, icon = "castbar", module = "swingtimer",
    title = L("Swing-Timer", "Swing timer"),
    desc = L("Zeigt, wann dein nächster Schlag kommt: je eine Zeile für Haupthand, Nebenhand und Fernkampf.",
        "Shows when your next swing comes: one row each for main hand, off hand and ranged.") })

local function mod()
    return ns.SwingTimer
end

local BASE = "modules.swingtimer."

Schema.Add("swingtimer", {
    { type = "text",
        hidden = function()
            local m = mod()
            return not (m and m.reason and m.enabled)
        end,
        text = function()
            local m = mod()
            return (m and m.reason) or ""
        end },
    { type = "text",
        text = function()
            return L("Eine Zeile erscheint mit dem ersten Schlag der Waffe. Position und Größe stellst du im Layout-Editor ein.",
                "A row appears with the first swing of the weapon. Set position and size in the layout editor.")
        end },
    { type = "header", label = L("Zeilen", "Rows") },
    { type = "toggle", path = BASE .. "showMain", label = L("Haupthand", "Main hand") },
    { type = "toggle", path = BASE .. "showOff", label = L("Nebenhand", "Off hand") },
    { type = "toggle", path = BASE .. "showRanged", label = L("Fernkampf", "Ranged") },
    { type = "toggle", path = BASE .. "oneRow",
        label = L("Hände in einer Zeile", "Hands in one row"),
        desc = L("Die Nebenhand läuft als dünner Balken unten in der Zeile der Haupthand.",
            "The off hand runs as a thin bar at the bottom of the main hand row.") },
    { type = "select", path = BASE .. "grow", label = L("Wachsen nach", "Grow"),
        values = { { "down", L("Unten", "Down") }, { "up", L("Oben", "Up") } },
        desc = L("Unten: Haupthand oben, der Rahmen behält seine Oberkante. Oben: Haupthand unten, der Rahmen behält seine Unterkante.",
            "Down: main hand on top, the frame keeps its top edge. Up: main hand at the bottom, the frame keeps its bottom edge.") },
    { type = "header", label = L("Größe", "Size") },
    { type = "slider", path = BASE .. "width", min = 60, max = 600, step = 1, unit = "px",
        label = L("Breite", "Width") },
    { type = "slider", path = BASE .. "height", min = 4, max = 40, step = 1, unit = "px",
        label = L("Höhe", "Height") },
    { type = "slider", path = BASE .. "spacing", min = 0, max = 20, step = 1, unit = "px",
        label = L("Abstand der Zeilen", "Row spacing") },
    { type = "header", label = L("Anzeige", "Display") },
    { type = "toggle", path = BASE .. "showTime", label = L("Restzeit", "Remaining time") },
    { type = "select", path = BASE .. "visibility", label = ns.Visibility.Label(),
        values = ns.Visibility.Values({ "always", "combat", "nocombat", "mouseover" }) },
    { type = "header", label = L("Farben", "Colours") },
    { type = "color", more = true, path = BASE .. "colorMain", alpha = false,
        label = L("Farbe: Haupthand", "Colour: main hand") },
    { type = "color", more = true, path = BASE .. "colorOff", alpha = false,
        label = L("Farbe: Nebenhand", "Colour: off hand") },
    { type = "color", more = true, path = BASE .. "colorRanged", alpha = false,
        label = L("Farbe: Fernkampf", "Colour: ranged") },
})

ns.Visibility.RegisterPanel("swingtimer", "modules.swingtimer.visibility", { "always", "combat", "nocombat", "mouseover" }, "swingtimer")
