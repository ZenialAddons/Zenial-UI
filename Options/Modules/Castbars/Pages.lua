local ADDON, ns = ...

local L, Schema, CB = ns.L, ns.Schema, ns.CB

-- Settings pages of the castbars module: one page with the shared option and one child page per bar.

Schema.Page({ id = "castbars", order = 150, icon = "castbar", module = "castbars",
    title = L("Castbars", "Cast bars"),
    tabs = { { "_root", L("Allgemein", "General") }, { "bars", L("Leisten", "Bars") } },
    desc = L("Für Spieler, Ziel, Fokus, Begleiter und Bosse.",
        "For player, target, focus, pet and bosses.") })

Schema.Add("castbars", {
    { type = "header", label = L("Gegner", "Enemies") },
    { type = "toggle", path = "modules.castbars.emphasizeEnemy",
        label = L("Gegnerische Zauber hervorheben", "Emphasise enemy casts"),
        desc = L("Höhere Leiste, bei unterbrechbaren Zaubern mit Rahmen und Marke; an Ziel, Fokus und Namensplaketten.",
            "Taller bar, with a border and a mark on interruptible casts; on target, focus and nameplates.") },
    { type = "header", label = L("PvP", "PvP") },
    Schema.LinkRow(L("Stärkerer Rahmen und größerer Zaubername folgen „Kontrolleffekte hervorheben“",
        "Stronger border and larger spell name follow \"Emphasise control effects\""), "auras"),
})

local TITLE = {
    player = L("Spieler", "Player"), target = L("Ziel", "Target"), focus = L("Fokus", "Focus"),
    pet = L("Begleiter", "Pet"), boss = L("Bosse", "Bosses"),
}

local THEME_NAME = {
    fire = L("Feuer", "Fire"), frost = L("Frost", "Frost"), arcane = L("Arkan", "Arcane"), holy = L("Heilig", "Holy"),
    shadow = L("Schatten", "Shadow"), fel = L("Teufelsfeuer", "Fel fire"), lunar = L("Mond", "Lunar"),
    nature = L("Natur", "Nature"), thunder = L("Gewitter", "Thunder"), earth = L("Erde", "Earth"),
    water = L("Wasser", "Water"), steel = L("Stahl", "Steel"), blood = L("Blut", "Blood"), poison = L("Gift", "Poison"),
}

-- Plain, (player bar: by class and talents) and the themes of the art data.
local function styleValues(key)
    local values = { { "plain", L("Schlicht", "Plain") } }
    if key == "player" then
        values[#values + 1] = { "auto", L("Automatisch", "Automatic"), L("Nach Klasse und Talenten.", "By class and talents.") }
    end
    local data = ns.CastArt
    for _, id in ipairs(data and data.order or {}) do
        values[#values + 1] = { id, THEME_NAME[id] or id }
    end
    return values
end

local function controls(key)
    local base = "modules.castbars." .. key .. "."
    local function themed()
        -- the same decision as the drawing (CB.Art.ThemeFor): a bar too small for art wears none, so its colours apply
        local V = ns.Controls.Value
        -- the preview follows the design that is picked or pending, as the preview bar does
        local VD = ns.VisualDesigns
        local held = VD ~= nil and CB.Art.HoldsAuto(VD.ViewFor({ preview = true }))
        return CB.Art.ThemeFor(key == "player", V(base .. "art"), key ~= "boss" and V(base .. "width") or nil,
            V(base .. "height"), V(base .. "icon"), held) ~= nil
    end
    local out = {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "toggle", path = base .. "enabled",
            label = L("Anzeigen", "Show") },
        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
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
        { type = "header", label = L("Inhalt und Text", "Content and text") },
        { type = "select", path = base .. "art",
            label = L("Stil", "Style"),
            values = styleValues(key) },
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
        { type = "select", path = base .. "shieldBar",
            label = L("Leiste bei nicht unterbrechbaren Zaubern", "Bar for uninterruptible casts"),
            values = { { "hatch", L("Schraffiert", "Hatched") }, { "gray", L("Grau", "Grey") },
                { "none", L("Unverändert", "Unchanged") } } },
        { type = "toggle", path = base .. "flashOnInterrupt",
            label = L("Unterbrechung anzeigen", "Show interruptions"),
            desc = (key == "player" or key == "pet")
                and L("Die Leiste wird rot und zeigt kurz „Unterbrochen“ oder „Fehlgeschlagen“.",
                    "The bar turns red and briefly shows \"Interrupted\" or \"Failed\".")
                -- other units: only an interruption the game reports (a channel that just stops fades out)
                or L("Die Leiste wird rot und zeigt kurz „Unterbrochen“, wenn das Spiel die Unterbrechung meldet.",
                    "The bar turns red and briefly shows \"Interrupted\" when the game reports the interruption.") },
        { type = "header", label = L("Farben", "Colours") },
        { type = "color", path = base .. "colorCast", alpha = false,
            label = L("Farbe: Zauber", "Colour: cast"),
            desc = L("Nur im Stil Schlicht.", "Only in the plain style."), disabled = themed },
        { type = "color", path = base .. "colorChannel", alpha = false,
            label = L("Farbe: Kanalisierung", "Colour: channel"),
            desc = L("Nur im Stil Schlicht.", "Only in the plain style."), disabled = themed },
        { type = "color", path = base .. "colorShielded", alpha = false,
            label = L("Farbe: nicht unterbrechbar", "Colour: uninterruptible") },
    }
    for i = 1, #more do
        out[#out + 1] = more[i]
    end
    -- extras, all off: the rank for the player and the pet, latency and channel ticks for the player
    local extras = {}
    if key == "player" or key == "pet" then
        extras[#extras + 1] = { type = "toggle", path = base .. "showRank",
            label = L("Zauberrang im Namen", "Spell rank in the name") }
    end
    if key == "player" then
        extras[#extras + 1] = { type = "toggle", path = base .. "showLatency",
            label = L("Latenz-Streifen", "Latency strip"),
            desc = L("Ein Streifen am Ende der Leiste zeigt die Wartezeit zum Server.",
                "A strip at the end of the bar shows the wait for the server.") }
        extras[#extras + 1] = { type = "toggle", path = base .. "showTicks",
            label = L("Ticks bei Kanalzaubern", "Channel ticks"),
            desc = L("Marken für jeden Schadenstick.", "Marks for every damage tick.") }
    end
    if #extras > 0 then
        out[#out + 1] = { type = "header", label = L("Extras", "Extras") }
        for i = 1, #extras do
            out[#out + 1] = extras[i]
        end
    end
    return out
end

for i, key in ipairs(CB.KEYS) do
    local id = "castbars." .. key
    Schema.Page({ id = id, parent = "castbars", order = i * 10, icon = "castbar", module = "castbars",
        title = TITLE[key], tab = "bars", pillState = "modules.castbars." .. key .. ".enabled",
        copyGroup = "bars", copyBase = "modules.castbars." .. key .. "." })
    Schema.Add(id, controls(key))
end
