local ADDON, ns = ...

local L, Schema, CBar = ns.L, ns.Schema, ns.CBar

-- Settings page of the class bar module: one section per component. A section is hidden while the component does
-- not exist for the player's class; every default under modules.classbar has exactly one control.
Schema.Page({ id = "classbar", order = 190, icon = "classbar", module = "classbar",
    title = L("Klassenleiste", "Class bar"),
    desc = L("Klassenspezifische Anzeigen wie Combopunkte, Totems, Zusatz-Mana, Begleiter-Zufriedenheit und Seelensplitter.",
        "Class resources such as combo points, totems, extra mana, pet happiness and soul shards.") })

local function applies(id)
    return function()
        return not CBar.Applies(id)
    end
end

local function section(id, controls)
    local hidden = applies(id)
    local out = { { type = "header", label = CBar.Title(id), hidden = hidden } }
    for i = 1, #controls do
        controls[i].hidden = hidden
        out[#out + 1] = controls[i]
    end
    return out
end

local function add(list)
    Schema.Add("classbar", list)
end

add({
    { type = "text", hidden = function() return CBar.AnyApplies() end,
        text = function()
            return L("Für die Klasse deines Charakters gibt es keine Klassenanzeige.",
                "There is no class display for your character's class.")
        end },
    { type = "header", label = L("Allgemein", "General"), hidden = function() return not CBar.AnyApplies() end },
    { type = "select", more = true, path = "modules.classbar.visibility", hidden = function() return not CBar.AnyApplies() end,
        label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat", "mouseover" }) },
    { type = "toggle", more = true, path = "modules.classbar.background", hidden = function() return not CBar.AnyApplies() end,
        label = L("Hintergrund", "Background") },
})

add(section("combo", {
    { type = "toggle", path = "modules.classbar.combo.enabled", layoutItem = "classbar",
        label = L("Combopunkte anzeigen", "Show combo points") },
    { type = "slider", path = "modules.classbar.combo.width", min = 40, max = 400, step = 1, unit = "px",
        label = L("Breite", "Width") },
    { type = "slider", path = "modules.classbar.combo.height", min = 4, max = 40, step = 1, unit = "px",
        label = L("Höhe", "Height") },
    { type = "select", path = "modules.classbar.combo.style", label = L("Stil", "Style"),
        values = ns.ComboStyle.Values() },
    { type = "color", more = true, path = "modules.classbar.combo.colorFull", alpha = false,
        label = L("Farbe bei voller Leiste", "Colour when full") },
}))

add(section("totems", {
    { type = "toggle", path = "modules.classbar.totems.enabled", layoutItem = "classbar",
        label = L("Totems anzeigen", "Show totems") },
    { type = "slider", path = "modules.classbar.totems.size", min = 16, max = 64, step = 1, unit = "px",
        label = L("Symbolgröße", "Icon size") },
    { type = "slider", more = true, path = "modules.classbar.totems.spacing", min = 0, max = 20, step = 1, unit = "px",
        label = L("Abstand", "Spacing") },
    { type = "toggle", more = true, path = "modules.classbar.totems.showTimer",
        label = L("Restzeit als Zahl", "Time left as number") },
    { type = "toggle", more = true, path = "modules.classbar.totems.destroyOnRightClick", protected = true,
        label = L("Rechtsklick zerstört das Totem", "Right click destroys the totem"),
        desc = L("Die Änderung gilt erst nach dem Kampf.", "The change applies only after combat.") },
    { type = "toggle", more = true, path = "modules.classbar.totems.markRange",
        label = L("Totems außer Reichweite markieren", "Mark totems out of range") },
    { type = "slider", more = true, path = "modules.classbar.totems.range", min = 10, max = 40, step = 1, unit = "yd",
        label = L("Reichweite", "Range"),
        desc = L("Gemessen ab dem Ort, an dem du das Totem gestellt hast.", "Measured from where you placed the totem.") },
}))

add(section("mana", {
    { type = "toggle", path = "modules.classbar.mana.enabled", layoutItem = "classbar",
        label = L("Zusatz-Mana anzeigen", "Show extra mana"),
        desc = L("Zeigt in Katzen- und Bärengestalt eine schmale Manaleiste an.",
            "Shows a slim mana bar while you are in cat or bear form.") },
    { type = "slider", path = "modules.classbar.mana.height", min = 4, max = 30, step = 1, unit = "px",
        label = L("Höhe", "Height") },
    { type = "toggle", more = true, path = "modules.classbar.mana.text",
        label = L("Prozenttext", "Percent text") },
}))

add(section("happiness", {
    { type = "toggle", path = "modules.classbar.happiness.enabled", layoutItem = "classbar",
        label = L("Zufriedenheit anzeigen", "Show happiness"),
        desc = L("Zeigt eine Markierung neben dem Begleiterframe.", "Shows a marker next to the pet frame.") },
}))

add(section("shards", {
    { type = "toggle", path = "modules.classbar.shards.enabled", layoutItem = "classbar",
        label = L("Seelensplitter anzeigen", "Show soul shards"), },
}))

-- The choice also stands in the layout editor's side bar.
ns.Visibility.RegisterPanel("classbar", "modules.classbar.visibility", { "always", "combat", "nocombat", "mouseover" }, "classbar")
