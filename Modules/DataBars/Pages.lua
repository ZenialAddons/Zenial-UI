local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local DBars = ns.DBars

-- Settings page of the data bars module: one section per bar. The pet section is hidden for classes that have no pet
-- experience. Every default under modules.databars has exactly one control.
Schema.Page({ id = "databars", order = 330, icon = "statusbars", module = "databars",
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
    add({ type = "toggle", path = base .. "enabled", layoutItem = ({ xp = "xpbar", rep = "repbar", pet = "petxpbar" })[key],
        label = L("Leiste anzeigen", "Show bar") })
    add({ type = "select", more = true, path = base .. "visibility",
        label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat", "mouseover" }) })
    add({ type = "slider", more = true, path = base .. "width", min = 80, max = 1920, step = 1, unit = "px",
        label = L("Breite", "Width"),
        desc = L("Im Layout-Editor lässt sich die Breite auch ziehen.", "You can also drag the width in the layout editor.") })
    add({ type = "slider", more = true, path = base .. "height", min = 3, max = 60, step = 1, unit = "px",
        label = L("Höhe", "Height") })
    add({ type = "select", more = key == "pet", path = base .. "text",
        label = L("Text", "Text"),
        values = DBars.TEXT_MODES })
    add({ type = "toggle", more = true, path = base .. "textOnHover",
        label = L("Text nur bei Mausover", "Text on mouse-over only") })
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
            return L("Blizzards Statusleisten kommen erst nach /reload zurück.",
                "Blizzard's status bars only come back after /reload.")
        end },
    { type = "text", hidden = function() return not utilityLoaded() end,
        text = function()
            return L("ZenialUtility zeigt ebenfalls Erfahrungsangaben, beide laufen unabhängig.",
                "ZenialUtility also shows experience information, and both run independently.")
        end },
})

add(section("xp", nil, {
    { type = "toggle", more = true, path = "modules.databars.xp.showAtMax",
        label = L("Auch auf Maximalstufe anzeigen", "Show at maximum level"),
        desc = L("Die Leiste ist dann voll.", "The bar is then full.") },
}))

add(section("rep", nil, {
    { type = "toggle", more = true, path = "modules.databars.rep.colorByStanding",
        label = L("Nach Ansehen färben", "Colour by standing") },
}))

add(section("pet", petHidden, {}))

-- The choice also stands in the layout editor's side bar (the layout ids of the bars).
for key, id in pairs({ xp = "xpbar", rep = "repbar", pet = "petxpbar" }) do
    ns.Visibility.RegisterPanel(id, "modules.databars." .. key .. ".visibility", { "always", "combat", "nocombat", "mouseover" }, "databars")
end
