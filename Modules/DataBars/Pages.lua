local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local DBars = ns.DBars

-- Settings page of the data bars module: one section per bar. The pet section is hidden for classes that have no pet
-- experience. Every default under modules.databars has exactly one control.
Schema.Page({ id = "databars", order = 90, icon = "dashboard", module = "databars",
    title = L("Statusleisten", "Status bars"),
    desc = L("Erfahrungs-, Ruf- und Begleiter-Erfahrungsleiste am unteren Bildschirmrand.",
        "Experience, reputation and pet experience bars at the bottom of the screen.") })

local function utilityLoaded()
    local _, loaded = C_AddOns.IsAddOnLoaded("ZenialUtility")
    return loaded == true
end

local function petHidden()
    return not DBars.Sources.petAvailable()
end

local function section(key, hidden, controls)
    local base = "modules.databars." .. key .. "."
    local out = { { type = "header", label = DBars.TITLE[key], hidden = hidden } }
    local function add(ctl)
        ctl.hidden = hidden
        out[#out + 1] = ctl
    end
    add({ type = "toggle", path = base .. "enabled",
        label = L("Leiste anzeigen", "Show bar"),
        desc = L("Schaltet diese Leiste ein oder aus.", "Switches this bar on or off.") })
    add({ type = "slider", path = base .. "width", min = 80, max = 1920, step = 1, unit = "px",
        label = L("Breite", "Width"),
        desc = L("Die Breite der Leiste; im Layout-Editor lässt sie sich auch ziehen.",
            "The width of the bar; you can also drag it in the layout editor.") })
    add({ type = "slider", path = base .. "height", min = 3, max = 60, step = 1, unit = "px",
        label = L("Höhe", "Height"),
        desc = L("Die Höhe der Leiste; schmale Leisten zeigen den Text oberhalb der Füllung.",
            "The height of the bar; slim bars draw the text over the fill.") })
    add({ type = "select", path = base .. "text",
        label = L("Text", "Text"),
        desc = L("Legt fest, welche Angaben als Text auf der Leiste stehen.",
            "Sets which figures are shown as text on the bar."),
        values = DBars.TEXT_MODES })
    add({ type = "toggle", path = base .. "textOnHover",
        label = L("Text nur bei Mausover", "Text on mouse-over only"),
        desc = L("Zeigt den Text nur, solange die Maus über der Leiste steht.",
            "Shows the text only while the mouse is over the bar.") })
    for i = 1, #controls do
        add(controls[i])
    end
    return out
end

local function add(list)
    Schema.Add("databars", list)
end

add({
    { type = "text", hidden = function() return not DBars.Blizzard.NeedsReload() end,
        text = function()
            return L("Blizzards Statusleisten sind ausgeblendet und kommen erst nach einem Neustart der Oberfläche zurück (/reload).",
                "Blizzard's status bars are hidden and only come back after a reload of the interface (/reload).")
        end },
    { type = "text", hidden = function() return not utilityLoaded() end,
        text = function()
            return L("ZenialUtility ist geladen und kann ebenfalls Erfahrungsangaben anzeigen; beide laufen unabhängig voneinander.",
                "ZenialUtility is loaded and can show experience information as well; both run independently of each other.")
        end },
})

add(section("xp", nil, {
    { type = "toggle", path = "modules.databars.xp.showAtMax",
        label = L("Auch auf Maximalstufe anzeigen", "Show at maximum level"),
        desc = L("Zeigt die Leiste auch dann, wenn die Maximalstufe erreicht ist; sie ist dann voll.",
            "Keeps the bar visible once the maximum level is reached; it is then full.") },
}))

add(section("rep", nil, {
    { type = "toggle", path = "modules.databars.rep.colorByStanding",
        label = L("Nach Ansehen färben", "Colour by standing"),
        desc = L("Färbt die Leiste je nach Ansehen bei der Fraktion von feindselig bis ehrfürchtig.",
            "Colours the bar by your standing with the faction, from hostile to exalted.") },
}))

add(section("pet", petHidden, {}))
