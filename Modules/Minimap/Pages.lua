local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local MM = ns.MM

-- Settings page of the minimap module. Every default under modules.minimap has exactly one control.
Schema.Page({ id = "minimap", order = 100, icon = "minimap", module = "minimap",
    title = L("Minimap", "Minimap"),
    desc = L("Gestaltet Blizzards Minimap im ZENIAL-Stil: Form, Rahmen, Zonentext und Zusatzschaltflächen.",
        "Restyles Blizzard's minimap in the ZENIAL style: shape, frame, zone text and extra buttons.") })

Schema.Add("minimap", {
    { type = "text",
        text = function()
            return L("Position und Größe der Minimap stellst du im Bearbeitungsmodus von WoW ein.",
                "Set the position and size of the minimap in WoW's Edit Mode.")
        end },
    { type = "header", label = L("Form und Rahmen", "Shape and frame") },
    { type = "select", path = "modules.minimap.shape", values = MM.SHAPES,
        label = L("Form", "Shape"),
        desc = L("Legt fest, ob die Karte quadratisch oder rund dargestellt wird.",
            "Sets whether the map is drawn square or round.") },
    { type = "toggle", path = "modules.minimap.hideDial",
        label = L("Tag-Nacht-Scheibe ausblenden", "Hide the day and night dial"),
        desc = L("Blendet die Scheibe aus, die Tag und Nacht anzeigt.",
            "Hides the dial that shows day and night.") },
    { type = "header", label = L("Zonentext", "Zone text") },
    { type = "select", path = "modules.minimap.zoneText", values = MM.ZONE_MODES,
        label = L("Zonentext", "Zone text"),
        desc = L("Legt fest, wo der Name der Zone steht; er ist nach Zonenart gefärbt und öffnet beim Klick die Weltkarte.",
            "Sets where the zone name is shown; it is coloured by zone type and opens the world map on a click.") },
    { type = "header", label = L("Schaltflächen", "Buttons") },
    { type = "toggle", path = "modules.minimap.hideZoom",
        label = L("Zoomtasten ausblenden", "Hide the zoom buttons"),
        desc = L("Blendet die Tasten zum Vergrößern und Verkleinern aus; das Mausrad zoomt weiter.",
            "Hides the buttons that zoom in and out; the mouse wheel keeps zooming.") },
    { type = "toggle", path = "modules.minimap.hideCalendar",
        label = L("Kalender ausblenden", "Hide the calendar button"),
        desc = L("Blendet die Kalender-Schaltfläche an der Karte aus.",
            "Hides the calendar button on the map.") },
    { type = "toggle", path = "modules.minimap.hideTracking",
        label = L("Aufspüren ausblenden", "Hide the tracking button"),
        desc = L("Blendet die Schaltfläche für das Aufspüren aus.",
            "Hides the button for tracking.") },
})
