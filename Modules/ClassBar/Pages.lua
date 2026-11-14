local ADDON, ns = ...

local L, Schema, CBar = ns.L, ns.Schema, ns.CBar

-- Settings page of the class bar module: one section per component. A section is hidden while the component does
-- not exist for the player's class; every default under modules.classbar has exactly one control.
Schema.Page({ id = "classbar", order = 60, icon = "units", module = "classbar",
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
    { type = "toggle", path = "modules.classbar.hideOutOfCombat", hidden = function() return not CBar.AnyApplies() end,
        label = L("Außerhalb des Kampfes ausblenden", "Hide out of combat"),
        desc = L("Blendet die Klassenleiste aus, solange sie nichts anzeigt, zum Beispiel bei null Combopunkten und ohne Totems.",
            "Fades the class bar out while it has nothing to show, for example with no combo points and no totems.") },
    { type = "toggle", path = "modules.classbar.background", hidden = function() return not CBar.AnyApplies() end,
        label = L("Hintergrund", "Background"),
        desc = L("Zeichnet eine Fläche hinter alle Komponenten der Klassenleiste.",
            "Draws a panel behind all components of the class bar.") },
})

add(section("combo", {
    { type = "toggle", path = "modules.classbar.combo.enabled",
        label = L("Combopunkte anzeigen", "Show combo points"),
        desc = L("Zeigt die Combopunkte als segmentierte Leiste an.", "Shows the combo points as a segmented bar.") },
    { type = "slider", path = "modules.classbar.combo.width", min = 40, max = 400, step = 1, unit = "px",
        label = L("Breite", "Width"),
        desc = L("Die Breite der Combopunkt-Leiste.", "The width of the combo point bar.") },
    { type = "slider", path = "modules.classbar.combo.height", min = 4, max = 40, step = 1, unit = "px",
        label = L("Höhe", "Height"),
        desc = L("Die Höhe der Combopunkt-Leiste.", "The height of the combo point bar.") },
    { type = "color", path = "modules.classbar.combo.colorFull", alpha = false,
        label = L("Farbe bei voller Leiste", "Colour when full"),
        desc = L("Die Farbe der Leiste, sobald alle Combopunkte gesammelt sind.",
            "The bar colour once all combo points are gathered.") },
}))

add(section("totems", {
    { type = "toggle", path = "modules.classbar.totems.enabled",
        label = L("Totems anzeigen", "Show totems"),
        desc = L("Zeigt die aktiven Totems mit ihrer Restzeit an.", "Shows the active totems with their time left.") },
    { type = "slider", path = "modules.classbar.totems.size", min = 16, max = 64, step = 1, unit = "px",
        label = L("Symbolgröße", "Icon size"),
        desc = L("Die Kantenlänge eines Totemsymbols.", "The edge length of one totem icon.") },
    { type = "slider", path = "modules.classbar.totems.spacing", min = 0, max = 20, step = 1, unit = "px",
        label = L("Abstand", "Spacing"),
        desc = L("Der Abstand zwischen den Totemsymbolen.", "The space between the totem icons.") },
    { type = "toggle", path = "modules.classbar.totems.showTimer",
        label = L("Restzeit als Zahl", "Time left as number"),
        desc = L("Zeigt die verbleibende Zeit als Zahl auf dem Symbol; der Client aktualisiert sie selbst.",
            "Shows the time left as a number on the icon; the client keeps it up to date.") },
    { type = "toggle", path = "modules.classbar.totems.destroyOnRightClick", protected = true,
        label = L("Rechtsklick zerstört das Totem", "Right click destroys the totem"),
        desc = L("Ein Rechtsklick auf ein Totemsymbol zerstört das Totem; die Änderung gilt nach dem Kampf.",
            "A right click on a totem icon destroys the totem; the change applies after combat.") },
}))

add(section("mana", {
    { type = "toggle", path = "modules.classbar.mana.enabled",
        label = L("Zusatz-Mana anzeigen", "Show extra mana"),
        desc = L("Zeigt in Katzen- und Bärengestalt eine schmale Manaleiste an.",
            "Shows a slim mana bar while you are in cat or bear form.") },
    { type = "slider", path = "modules.classbar.mana.height", min = 4, max = 30, step = 1, unit = "px",
        label = L("Höhe", "Height"),
        desc = L("Die Höhe der Manaleiste.", "The height of the mana bar.") },
    { type = "toggle", path = "modules.classbar.mana.text",
        label = L("Prozenttext", "Percent text"),
        desc = L("Zeigt den Manawert in Prozent auf der Leiste.", "Shows the mana value in percent on the bar.") },
}))

add(section("happiness", {
    { type = "toggle", path = "modules.classbar.happiness.enabled",
        label = L("Zufriedenheit anzeigen", "Show happiness"),
        desc = L("Zeigt neben dem Begleiterframe eine Markierung für die Zufriedenheit deines Begleiters.",
            "Shows a marker for your pet's happiness next to the pet frame.") },
}))

add(section("shards", {
    { type = "toggle", path = "modules.classbar.shards.enabled",
        label = L("Seelensplitter anzeigen", "Show soul shards"),
        desc = L("Zeigt die Anzahl der Seelensplitter in deinen Taschen.", "Shows how many soul shards are in your bags.") },
}))
