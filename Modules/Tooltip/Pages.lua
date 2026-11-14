local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local TT = ns.TT

-- Settings page of the tooltip module. Every default under modules.tooltip has exactly one control.
Schema.Page({ id = "tooltip", order = 110, icon = "tooltip", module = "tooltip",
    title = L("Tooltips", "Tooltips"),
    desc = L("Gestaltet die Tooltips im ZENIAL-Stil: Rahmen, Schrift, Lebensleiste, Einheitenfarben und Position.",
        "Restyles tooltips in the ZENIAL style: frame, font, health bar, unit colours and position.") })

local function utilityLoaded()
    local _, loaded = C_AddOns.IsAddOnLoaded("ZenialUtility")
    return loaded == true
end

Schema.Add("tooltip", {
    { type = "text", hidden = function() return not utilityLoaded() end,
        text = function()
            return L("ZenialUtility ist geladen und kann Tooltips ebenfalls verschieben und die Lebensleiste umgestalten; stelle dort nur eines von beidem ein.",
                "ZenialUtility is loaded and can also move tooltips and restyle the health bar; set up only one of the two.")
        end },
    { type = "header", label = L("Aussehen", "Look") },
    { type = "slider", path = "modules.tooltip.fontScale", min = 0.8, max = 1.5, step = 0.05,
        label = L("Schriftgröße", "Font size"),
        desc = L("Skaliert die Schrift in allen Tooltips.", "Scales the text in all tooltips.") },
    { type = "select", path = "modules.tooltip.healthBar", values = TT.HEALTH_MODES,
        label = L("Lebensleiste", "Health bar"),
        desc = L("Zeigt die Lebensleiste unter Einheiten-Tooltips als schmale Leiste oder blendet sie aus.",
            "Shows the health bar under unit tooltips as a slim bar or hides it.") },
    { type = "toggle", path = "modules.tooltip.qualityBorder",
        label = L("Rand nach Qualität", "Border by quality"),
        desc = L("Färbt den Rahmen von Gegenstands-Tooltips nach der Qualität des Gegenstands.",
            "Colours the frame of item tooltips by the quality of the item.") },
    { type = "header", label = L("Einheiten", "Units") },
    { type = "toggle", path = "modules.tooltip.showTarget",
        label = L("Ziel anzeigen", "Show target"),
        desc = L("Fügt Einheiten-Tooltips eine Zeile mit dem Ziel der Einheit hinzu, sofern ihr Name lesbar ist.",
            "Adds a line with the unit's target to unit tooltips when its name is readable.") },
    { type = "header", label = L("Position", "Position") },
    { type = "select", path = "modules.tooltip.anchor", values = TT.ANCHORS,
        label = L("Position", "Position"),
        desc = L("Legt fest, ob Tooltips an der Standardposition, am Mauszeiger oder an einer festen Position im Layout-Editor erscheinen.",
            "Sets whether tooltips appear at the default position, at the cursor or at a fixed position set in the layout editor.") },
    { type = "header", label = L("Kampf", "Combat") },
    { type = "toggle", path = "modules.tooltip.hideInCombat",
        label = L("Im Kampf ausblenden", "Hide in combat"),
        desc = L("Zeigt im Kampf keine Tooltips von Einheiten in der Spielwelt; Tooltips der Oberfläche bleiben sichtbar.",
            "Shows no tooltips of units in the game world in combat; tooltips of the interface stay visible.") },
    { type = "select", path = "modules.tooltip.combatModifier", values = TT.MODIFIERS,
        label = L("Taste für Kampf-Tooltips", "Key for combat tooltips"),
        desc = L("Mit gehaltener Taste erscheinen die Tooltips auch im Kampf.",
            "While the key is held, the tooltips appear in combat as well.") },
})
