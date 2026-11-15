local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local MM = ns.MM

-- Settings page of the minimap module. Every default under modules.minimap has exactly one control.
Schema.Page({ id = "minimap", order = 100, icon = "minimap", module = "minimap",
    title = L("Minimap", "Minimap"),
    desc = L("Form, Rahmen, Zonentext und Zusatzschaltflächen im ZENIAL-Stil.",
        "Shape, frame, zone text and extra buttons in the ZENIAL style.") })

Schema.Add("minimap", {
    { type = "text",
        text = function()
            return L("Position und Größe der Minimap stellst du im Bearbeitungsmodus von WoW ein.",
                "Set the position and size of the minimap in WoW's Edit Mode.")
        end },
    { type = "header", label = L("Form und Rahmen", "Shape and frame") },
    { type = "select", path = "modules.minimap.shape", values = MM.SHAPES,
        label = L("Form", "Shape") },
    { type = "toggle", path = "modules.minimap.hideDial",
        label = L("Tag-Nacht-Scheibe ausblenden", "Hide the day and night dial") },
    { type = "header", label = L("Zonentext", "Zone text") },
    { type = "select", path = "modules.minimap.zoneText", values = MM.ZONE_MODES,
        label = L("Zonentext", "Zone text"),
        desc = L("Der Name ist nach Zonenart gefärbt und öffnet beim Klick die Weltkarte.",
            "The name is coloured by zone type and opens the world map on a click.") },
    { type = "header", label = L("Schaltflächen", "Buttons") },
    { type = "toggle", path = "modules.minimap.hideZoom",
        label = L("Zoom-Schaltflächen ausblenden", "Hide the zoom buttons"),
        desc = L("Blizzard zeigt sie nur, solange die Maus über der Karte ist.",
            "Blizzard shows them only while the mouse is over the map.") },
    { type = "toggle", path = "modules.minimap.hideCalendar",
        label = L("Kalender ausblenden", "Hide the calendar button") },
    { type = "toggle", path = "modules.minimap.hideTracking",
        label = L("Aufspüren ausblenden", "Hide the tracking button") },
})
