local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- Smart layout: the place of minimap, quest tracker and damage meter comes from one column (Layout/Stack.lua).
Schema.Page({ id = "smartlayout", parent = "layouts", order = 10, icon = "layout",
    title = L("Smart Layout", "Smart Layout"),
    desc = L("Minimap, Questtracker und Schadensmesser als eine Spalte.",
        "Minimap, quest tracker and damage meter as one column."),
})

Schema.Add("smartlayout", {
    { type = "toggle", path = "smart.enabled", protected = true,
        label = L("Automatisch anordnen", "Arrange automatically"),
        desc = L("Minimap, Questtracker und Schadensmesser stehen untereinander in der oberen rechten Ecke.",
            "Minimap, quest tracker and damage meter stand below each other in the top right corner.") },
})
