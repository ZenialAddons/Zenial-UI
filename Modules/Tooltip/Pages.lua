local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local TT = ns.TT

-- Settings page of the tooltip module. Every default under modules.tooltip has exactly one control.
Schema.Page({ id = "tooltip", order = 110, icon = "tooltip", module = "tooltip",
    title = L("Tooltips", "Tooltips"),
    desc = L("Rahmen, Schrift, Lebensleiste, Einheitenfarben und Position.",
        "Frame, font, health bar, unit colours and position.") })

local function utilityLoaded()
    local _, loaded = C_AddOns.IsAddOnLoaded("ZenialUtility")
    return loaded == true
end

local function notAtCursor()
    return ns.Controls.Value("modules.tooltip.anchor") ~= "cursor"
end

Schema.Add("tooltip", {
    { type = "text", hidden = function() return not utilityLoaded() end,
        text = function()
            return L("ZenialUtility kann Tooltips ebenfalls verschieben und die Lebensleiste umgestalten. Stelle nur eines von beidem ein.",
                "ZenialUtility can also move tooltips and restyle the health bar. Set up only one of the two.")
        end },
    { type = "header", label = L("Aussehen", "Look") },
    { type = "slider", path = "modules.tooltip.fontScale", min = 0.8, max = 1.5, step = 0.05,
        label = L("Schriftgröße", "Font size") },
    { type = "select", more = true, path = "modules.tooltip.healthBar", values = TT.HEALTH_MODES,
        label = L("Lebensleiste", "Health bar") },
    { type = "toggle", more = true, path = "modules.tooltip.qualityBorder",
        label = L("Rand nach Qualität", "Border by quality"),
        desc = L("Gilt für Gegenstands-Tooltips.", "Applies to item tooltips.") },
    { type = "toggle", path = "modules.tooltip.showStock",
        label = L("Bestand anderer Charaktere", "Stock of other characters"),
        desc = L("Zeigt im Gegenstands-Tooltip, wie viele du auf jedem deiner Charaktere hast, braucht ZENIAL Community mit Inventar.",
            "Shows in item tooltips how many you hold on each of your characters, needs ZENIAL Community with inventory.") },
    { type = "header", label = L("Einheiten", "Units") },
    { type = "toggle", path = "modules.tooltip.showTarget",
        label = L("Ziel anzeigen", "Show target") },
    { type = "slider", more = true, path = "modules.tooltip.closeAfter", min = 0, max = 5, step = 0.5,
        label = L("Schließen nach", "Close after"),
        desc = L("Sekunden, nachdem der Mauszeiger die Einheit verlassen hat. 0 schließt sofort.",
            "Seconds after the pointer has left the unit. 0 closes at once.") },
    { type = "header", label = L("Position", "Position") },
    { type = "select", path = "modules.tooltip.anchor", values = TT.ANCHORS,
        label = L("Position", "Position"),
        desc = L("Die feste Position legst du im Layout-Editor fest.", "Set the fixed position in the layout editor.") },
    { type = "select", more = true, path = "modules.tooltip.cursorSide", values = TT.CURSOR_SIDES, disabled = notAtCursor,
        label = L("Seite", "Side") },
    { type = "select", more = true, path = "modules.tooltip.cursorDir", values = TT.CURSOR_DIRS, disabled = notAtCursor,
        label = L("Richtung", "Direction") },
    { type = "slider", more = true, path = "modules.tooltip.cursorX", min = 0, max = 100, step = 1, disabled = notAtCursor,
        label = L("Abstand seitlich", "Horizontal distance") },
    { type = "slider", more = true, path = "modules.tooltip.cursorY", min = 0, max = 100, step = 1, disabled = notAtCursor,
        label = L("Abstand senkrecht", "Vertical distance") },
    { type = "header", label = L("Kampf", "Combat") },
    { type = "toggle", path = "modules.tooltip.hideInCombat",
        label = L("Im Kampf ausblenden", "Hide in combat"),
        desc = L("Betrifft nur Tooltips von Einheiten in der Spielwelt.", "Only affects tooltips of units in the game world.") },
    { type = "select", more = true, path = "modules.tooltip.combatModifier", values = TT.MODIFIERS,
        label = L("Taste für Kampf-Tooltips", "Key for combat tooltips"),
        desc = L("Mit gehaltener Taste erscheinen die Tooltips auch im Kampf.",
            "While the key is held, the tooltips appear in combat as well.") },
})
