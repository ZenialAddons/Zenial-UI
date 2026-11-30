local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local MM = ns.MM

-- Settings page of the minimap module. Every default under modules.minimap has exactly one control.
Schema.Page({ id = "minimap", order = 300, icon = "minimap", module = "minimap",
    title = L("Minimap", "Minimap"),
    desc = L("Form, Rahmen, Zonentext und Zusatzschaltflächen im ZENIAL-Stil.",
        "Shape, frame, zone text and extra buttons in the ZENIAL style.") })

-- The size is the scale of the layout item "minimap" in the active layout (one place, the editor shows the same value).
-- "Custom" is only what the player chose in this session: it is not stored, the scale tells the rest.
local chosenCustom = false
local SAME = 0.001

local function layoutScale()
    local scale = select(7, ns.Layout.Get("minimap"))
    return type(scale) == "number" and scale or 1
end

local function setLayoutScale(scale)
    ns.Layout.Set("minimap", { scale = scale })
end

local function sizeKey()
    if chosenCustom then
        return "custom"
    end
    local scale = layoutScale()
    for _, key in ipairs({ "compact", "standard" }) do
        if math.abs(scale - MM.SIZE_SCALE[key]) < SAME then
            return key
        end
    end
    return "custom"
end

-- The slider appears and disappears with the select, which is no setting: the window is told like after a setting.
local function sizeChanged()
    local Config = ns.Config
    if Config and Config.OnSetting then
        Config.OnSetting("modules.minimap.size")
    end
end

-- Smart layout sets the width of the minimap in its column
local function columnSizes()
    local Stack = ns.Stack
    return Stack ~= nil and Stack.Sizes("minimap") == true
end

local function sizeLocked()
    return ns.Layout.Item("minimap") == nil or columnSizes()
end

Schema.Add("minimap", {
    { type = "text",
        text = function()
            return L("Die Position der Minimap stellst du im Layout-Editor von ZENIAL UI ein.",
                "Set the position of the minimap in ZENIAL UI's layout editor.")
        end },
    { type = "toggle", path = "modules.minimap.moveInLayout", protected = true,
        label = L("Position über ZENIAL UI", "Position through ZENIAL UI"),
        desc = L("Verschieben im Layout-Editor von ZENIAL UI, nicht im Bearbeitungsmodus von Blizzard.",
            "Move it in ZENIAL UI's layout editor, not in Blizzard's Edit Mode.") },
    { type = "select", protected = true, values = MM.SIZES, label = L("Größe", "Size"),
        desc = function()
            if columnSizes() then
                return L("Smart Layout bestimmt die Größe.", "Smart Layout sets the size.")
            end
        end,
        get = sizeKey,
        set = function(key)
            chosenCustom = key == "custom"
            if MM.SIZE_SCALE[key] then
                setLayoutScale(MM.SIZE_SCALE[key])
            end
            sizeChanged()
        end,
        disabled = sizeLocked },
    { type = "slider", protected = true, min = 0.5, max = 2, step = 0.05, label = L("Skalierung", "Scale"),
        get = layoutScale,
        set = setLayoutScale,
        hidden = function() return sizeKey() ~= "custom" end,
        disabled = sizeLocked },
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
    { type = "toggle", more = true, path = "modules.minimap.collectButtons",
        label = L("Addon-Knöpfe einsammeln", "Collect addon buttons"),
        desc = L("Ein Knopf neben der Karte öffnet sie als Liste, mit Umschalt + Rechtsklick bleibt ein Knopf an der Karte.",
            "A button beside the map opens them as a list, and Shift + right-click keeps a button at the map.") },
    { type = "toggle", path = "modules.minimap.buttonsOnHover",
        label = L("Schaltflächen nur bei Mausover", "Buttons on mouse-over only"),
        desc = L("Gilt für Schaltflächen anderer Addons an der Karte.",
            "Applies to buttons of other addons on the map.") },
    { type = "toggle", path = "modules.minimap.hideZoom",
        label = L("Zoom-Schaltflächen ausblenden", "Hide the zoom buttons"),
        desc = L("Blizzard zeigt sie nur, solange die Maus über der Karte ist.",
            "Blizzard shows them only while the mouse is over the map.") },
    { type = "toggle", path = "modules.minimap.hideCalendar",
        label = L("Kalender ausblenden", "Hide the calendar button") },
    { type = "toggle", path = "modules.minimap.hideTracking",
        label = L("Aufspüren ausblenden", "Hide the tracking button") },
})
