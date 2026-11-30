local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- The settings page of the threat module.

Schema.Page({ id = "threat", order = 230, icon = "threat", module = "threat",
    title = L("Bedrohung", "Threat"),
    desc = L("Zeigt, wie viel Bedrohung du und deine Gruppe auf dem Ziel haben, und warnt, bevor du Aggro ziehst.",
        "Shows how much threat you and your group have on the target, and warns before you pull aggro.") })

local function mod()
    return ns.Threat
end

local BASE = "modules.threat."

local function soundValues()
    local list = ns.Sound and ns.Sound.LIST or {}
    local out = {}
    for i = 1, #list do
        out[i] = { list[i].key, list[i].label }
    end
    return out
end

local function warnOff()
    return ns.Controls.Value(BASE .. "warn") ~= true
end

Schema.Add("threat", {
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
            return L("Die Liste erscheint im Kampf mit einem angreifbaren Ziel. Position und Größe stellst du im Layout-Editor ein.",
                "The list shows in combat with an attackable target. Set position and size in the layout editor.")
        end },
    { type = "header", label = L("Liste", "List") },
    { type = "slider", path = BASE .. "rows", min = 1, max = 10, step = 1,
        label = L("Zeilen", "Rows") },
    { type = "toggle", path = BASE .. "showValue", label = L("Prozentwert", "Percentage") },
    { type = "select", path = BASE .. "visibility", label = ns.Visibility.Label(),
        values = ns.Visibility.Values({ "always", "combat", "nocombat", "mouseover" }) },
    { type = "header", label = L("Größe", "Size") },
    { type = "slider", path = BASE .. "width", min = 80, max = 600, step = 1, unit = "px",
        label = L("Breite", "Width") },
    { type = "slider", path = BASE .. "height", min = 8, max = 40, step = 1, unit = "px",
        label = L("Höhe", "Height") },
    { type = "slider", path = BASE .. "spacing", min = 0, max = 20, step = 1, unit = "px",
        label = L("Abstand der Zeilen", "Row spacing") },
    { type = "header", label = L("Warnung", "Warning") },
    { type = "toggle", path = BASE .. "warn",
        label = L("Vor Aggro warnen", "Warn before aggro"),
        desc = L("Ein Hinweis mit Ton, wenn deine Bedrohung auf einem Ziel hoch wird. Nicht, solange du sie hältst.",
            "A notice with sound when your threat on a target gets high. Not while you hold it.") },
    { type = "slider", path = BASE .. "warnAt", min = 50, max = 100, step = 5, unit = "%",
        label = L("Warnen ab", "Warn at"),
        desc = L("Ist dein Anteil nicht lesbar, warnt stattdessen die Stufe „Aggro droht“.",
            "If your share cannot be read, the warning uses the \"aggro soon\" state instead."),
        hidden = warnOff },
    { type = "select", path = "notify.kinds.threat.sound", values = soundValues(),
        label = L("Ton bei Warnung", "Warning sound"),
        hidden = warnOff },
})

ns.Visibility.RegisterPanel("threat", "modules.threat.visibility", { "always", "combat", "nocombat", "mouseover" }, "threat")
