local ADDON, ns = ...

local L, Schema, CB = ns.L, ns.Schema, ns.CB

-- Settings pages of the castbars module: one page with the shared option and one child page per bar.

Schema.Page({ id = "castbars", order = 40, icon = "castbar", module = "castbars",
    title = L("Castbars", "Cast bars"),
    desc = L("Für Spieler, Ziel, Fokus, Begleiter und Bosse.",
        "For player, target, focus, pet and bosses.") })

Schema.Add("castbars", {
    { type = "header", label = L("PvP", "PvP") },
    { type = "toggle", path = "modules.castbars.emphasizeEnemy",
        label = L("Gegnerische Zauber hervorheben", "Emphasise enemy casts"),
        desc = L("Zeichnet die Castbars feindlicher Ziele und Fokusziele mit stärkerem Rahmen und größerem Namen.",
            "Draws the cast bars of enemy targets and focus targets with a stronger border and a larger name.") },
})

local TITLE = {
    player = L("Spieler", "Player"), target = L("Ziel", "Target"), focus = L("Fokus", "Focus"),
    pet = L("Begleiter", "Pet"), boss = L("Bosse", "Bosses"),
}

local function controls(key)
    local base = "modules.castbars." .. key .. "."
    local out = {
        { type = "toggle", path = base .. "enabled",
            label = L("Castbar anzeigen", "Show cast bar") },
        { type = "header", label = L("Größe", "Size") },
    }
    if key ~= "boss" then
        out[#out + 1] = { type = "slider", path = base .. "width", min = 80, max = 600, step = 1, unit = "px",
            label = L("Breite", "Width"),
            desc = L("Das Symbol zählt zur Breite.", "The icon counts towards the width.") }
    end
    out[#out + 1] = { type = "slider", path = base .. "height", min = 6, max = key == "boss" and 40 or 60, step = 1,
        unit = "px",
        label = L("Höhe", "Height"),
        desc = L("Das Symbol ist so groß wie die Höhe.", "The icon is as large as the height.") }
    local more = {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "select", path = base .. "icon",
            label = L("Zaubersymbol", "Spell icon"),
            values = { { "left", L("Links", "Left") }, { "right", L("Rechts", "Right") },
                { "none", L("Kein Symbol", "No icon") } } },
        { type = "toggle", path = base .. "showName",
            label = L("Zaubername", "Spell name") },
        { type = "toggle", path = base .. "showTime",
            label = L("Restzeit", "Remaining time") },
        { type = "toggle", path = base .. "showShield",
            label = L("Schild bei nicht unterbrechbaren Zaubern", "Shield for uninterruptible casts") },
        { type = "toggle", path = base .. "flashOnInterrupt",
            label = L("Unterbrechung anzeigen", "Show interruptions"),
            desc = L("Die Leiste wird rot und zeigt kurz „Unterbrochen“ oder „Fehlgeschlagen“.",
                "The bar turns red and briefly shows \"Interrupted\" or \"Failed\".") },
        { type = "header", label = L("Farben", "Colours") },
        { type = "color", path = base .. "colorCast", alpha = false,
            label = L("Farbe: Zauber", "Colour: cast") },
        { type = "color", path = base .. "colorChannel", alpha = false,
            label = L("Farbe: Kanalisierung", "Colour: channel") },
        { type = "color", path = base .. "colorShielded", alpha = false,
            label = L("Farbe: nicht unterbrechbar", "Colour: uninterruptible") },
    }
    for i = 1, #more do
        out[#out + 1] = more[i]
    end
    return out
end

for i, key in ipairs(CB.KEYS) do
    local id = "castbars." .. key
    Schema.Page({ id = id, parent = "castbars", order = i * 10, icon = "castbar", module = "castbars",
        title = TITLE[key] })
    Schema.Add(id, controls(key))
end
