local ADDON, ns = ...

local L, Schema, CB = ns.L, ns.Schema, ns.CB

-- Settings pages of the castbars module: one page with the shared option and one child page per bar.

Schema.Page({ id = "castbars", order = 40, icon = "castbar", module = "castbars",
    title = L("Castbars", "Castbars"),
    desc = L("Zauberleisten für Spieler, Ziel, Fokus, Begleiter und Bosse.",
        "Cast bars for player, target, focus, pet and bosses.") })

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

local DESC = {
    player = L("Die Castbar für deine eigenen Zauber.", "The cast bar for your own spells."),
    target = L("Die Castbar für die Zauber deines Ziels.", "The cast bar for the spells of your target."),
    focus = L("Die Castbar für die Zauber deines Fokus.", "The cast bar for the spells of your focus."),
    pet = L("Die kleine Castbar für die Zauber deines Begleiters.", "The small cast bar for the spells of your pet."),
    boss = L("Die Castbars unter den Boss-Frames.", "The cast bars under the boss frames."),
}

local function controls(key)
    local base = "modules.castbars." .. key .. "."
    local out = {
        { type = "toggle", path = base .. "enabled",
            label = L("Castbar anzeigen", "Show cast bar"),
            desc = L("Schaltet diese Castbar ein oder aus.", "Switches this cast bar on or off.") },
        { type = "header", label = L("Größe", "Size") },
    }
    if key ~= "boss" then
        out[#out + 1] = { type = "slider", path = base .. "width", min = 80, max = 600, step = 1, unit = "px",
            label = L("Breite", "Width"),
            desc = L("Die Breite der Castbar einschließlich Symbol.", "The width of the cast bar including its icon.") }
    end
    out[#out + 1] = { type = "slider", path = base .. "height", min = 6, max = key == "boss" and 40 or 60, step = 1,
        unit = "px",
        label = L("Höhe", "Height"),
        desc = L("Die Höhe der Castbar; das Symbol ist so groß wie die Höhe.",
            "The height of the cast bar; the icon is as large as the height.") }
    local more = {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "select", path = base .. "icon",
            label = L("Zaubersymbol", "Spell icon"),
            desc = L("Legt fest, auf welcher Seite das Symbol des Zaubers steht.",
                "Sets on which side the spell icon is shown."),
            values = { { "left", L("Links", "Left") }, { "right", L("Rechts", "Right") },
                { "none", L("Kein Symbol", "No icon") } } },
        { type = "toggle", path = base .. "showName",
            label = L("Zaubername", "Spell name"),
            desc = L("Zeigt den Namen des Zaubers auf der Leiste.", "Shows the name of the spell on the bar.") },
        { type = "toggle", path = base .. "showTime",
            label = L("Restzeit", "Remaining time"),
            desc = L("Zeigt die verbleibende Zeit des Zaubers; sie wird vom Client selbst aktualisiert.",
                "Shows the time left on the spell; the client keeps it up to date.") },
        { type = "toggle", path = base .. "showShield",
            label = L("Schild bei nicht unterbrechbaren Zaubern", "Shield for uninterruptible casts"),
            desc = L("Zeigt ein Schild, solange der Zauber nicht unterbrochen werden kann.",
                "Shows a shield while the spell cannot be interrupted.") },
        { type = "toggle", path = base .. "flashOnInterrupt",
            label = L("Unterbrechung anzeigen", "Show interruptions"),
            desc = L("Färbt die Leiste rot und zeigt kurz „Unterbrochen“ oder „Fehlgeschlagen“, wenn ein Zauber endet.",
                "Turns the bar red and briefly shows \"Interrupted\" or \"Failed\" when a spell ends early.") },
        { type = "header", label = L("Farben", "Colours") },
        { type = "color", path = base .. "colorCast", alpha = false,
            label = L("Farbe: Zauber", "Colour: cast"),
            desc = L("Die Farbe der Leiste bei normalen Zaubern.", "The bar colour for ordinary casts.") },
        { type = "color", path = base .. "colorChannel", alpha = false,
            label = L("Farbe: Kanalisierung", "Colour: channel"),
            desc = L("Die Farbe der Leiste bei kanalisierten Zaubern.", "The bar colour for channelled spells.") },
        { type = "color", path = base .. "colorShielded", alpha = false,
            label = L("Farbe: nicht unterbrechbar", "Colour: uninterruptible"),
            desc = L("Die Farbe der Leiste bei Zaubern, die sich nicht unterbrechen lassen.",
                "The bar colour for spells that cannot be interrupted.") },
    }
    for i = 1, #more do
        out[#out + 1] = more[i]
    end
    return out
end

for i, key in ipairs(CB.KEYS) do
    local id = "castbars." .. key
    Schema.Page({ id = id, parent = "castbars", order = i * 10, icon = "castbar", module = "castbars",
        title = TITLE[key],
        desc = DESC[key] })
    Schema.Add(id, controls(key))
end
