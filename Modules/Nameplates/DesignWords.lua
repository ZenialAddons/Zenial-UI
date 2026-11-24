local ADDON, ns = ...

local L, NP = ns.L, ns.NP

local type, ipairs, pairs = type, ipairs, pairs

-- The words of the visual designer: a name for every part (kind), a label for every setting (option) of every part, a label for
-- every value a setting can take, and a sentence for every problem key of the draft. German and English through L, at the time of
-- the call. The registry only knows the kind titles; the labels of the settings are written here, in the words of the flat
-- settings page (Pages.lua) where a setting means the same thing there.
--   NP.DesignWords.Kind(kind)              the registry's title
--   NP.DesignWords.Option(kind, key)       the label of a setting, nil for a key the kind does not have
--   NP.DesignWords.Value(kind, key, value) the label of one value of a setting with a fixed list of values, nil otherwise
--   NP.DesignWords.Hidden(kind, key)       true for the settings the legacy design sets for itself (nothing a player would choose)
--   NP.DesignWords.Group(kind)             the menu group of a kind (bars texts icons auras), GroupName(key), Groups()
--   NP.DesignWords.Problem(key)            the sentence for a problem key of NP.Draft
--   NP.DesignWords.Field(name)             a field of every part (width, height, x, y, gap, offset, align, priority, enabled, visible,
--                                          placement, zone, relativeTo, point, relativePoint, name, start, plate)
--   NP.DesignWords.Zone(zone) / Align(align) / Point(point) / Mode(mode)   the words of the placement values
local Words = {}
NP.DesignWords = Words

local function say(pair)
    return pair and L(pair[1], pair[2]) or nil
end

local function p(de, en)
    return { de, en }
end

-- Kinds ------------------------------------------------------------------------------------------------------------------------

function Words.Kind(kind)
    local spec = type(kind) == "string" and NP.Widgets.Get(kind) or nil
    return spec and spec.title or nil
end

-- Settings ---------------------------------------------------------------------------------------------------------------------

local FONT_SIZE = p("Schriftgröße", "Font size")
local FONT = p("Schriftgröße", "Font size")
local ALIGNMENT = p("Textausrichtung", "Text alignment")
local ICON_SIZE = p("Symbolgröße", "Icon size")
local OWN_LOOK = p("Wie bei den allgemeinen Einstellungen", "As in the general settings")

local OPTIONS = {
    name = {
        show = p("Name anzeigen", "Show name"),
        font = FONT,
        colorMode = p("Farbe", "Colour"),
        justify = ALIGNMENT,
        shorten = p("Lange Namen kürzen", "Shorten long names"),
        badge = p("Größe des Symbols vor dem Namen", "Size of the icon before the name"),
        legacy = OWN_LOOK,
        row = p("Platz des Namens", "Position of the name"),
        x0 = p("Beginn der Zeile", "Start of the row"),
        x1 = p("Ende der Zeile", "End of the row"),
        wide = p("Breiter Name", "Wide name"),
        rankIcon = p("Rang-Symbol", "Rank icon"),
    },
    level = {
        right = p("Stufe rechts vom Namen", "Level right of the name"),
        justify = ALIGNMENT,
        font = FONT,
    },
    health = {
        textFormat = p("Anzeige", "Display"),
        textJustify = ALIGNMENT,
        rank = p("Rangrahmen", "Rank border"),
        textX = p("Versatz des Lebenstexts", "Health text offset"),
        textWidth = p("Breite des Lebenstexts", "Health text width"),
        targetArrows = p("Pfeile", "Arrows"),
        targetOutline = p("Umrandung", "Outline"),
        lowThreshold = p("Bei Leben unter", "When health below"),
        absorb = p("Absorption", "Absorb"),
        absorbStyle = p("Darstellung", "Style"),
        range = p("Reichweite", "Range"),
        rangeStrength = p("Stärke", "Strength"),
    },
    castbar = {
        target = p("Ziel des Zaubers", "Cast target"),
        large = p("Bei Gegnern hervorheben", "Emphasise on enemies"),
        legacy = OWN_LOOK,
        icon = p("Symbol", "Icon"),
        showName = p("Zaubername", "Spell name"),
        showTime = p("Restzeit", "Time left"),
        shield = p("Schild", "Shield"),
        shieldBar = p("Leiste", "Bar"),
    },
    threatState = { style = p("Darstellung", "Style"), fontSize = FONT_SIZE },
    threatValue = { format = p("Anzeige", "Display"), fontSize = FONT_SIZE, justify = ALIGNMENT },
    tankMarker = { always = p("Auch ohne Tank-Rolle", "Also without the tank role") },
    targetOfTarget = {
        fontSize = FONT_SIZE,
        justify = ALIGNMENT,
        emphasize = p("Hervorheben, wenn du Ziel bist", "Highlight when you are the target"),
    },
    powerBar = { text = p("Text", "Text") },
    guildName = { fontSize = FONT_SIZE, justify = ALIGNMENT, brackets = p("In Klammern", "In brackets") },
    questProgress = { fontSize = FONT_SIZE, justify = ALIGNMENT },
    statusIcons = { combat = p("Kampfsymbol", "Combat icon"), pvp = p("PvP-Symbol", "PvP icon"), iconSize = ICON_SIZE },
}

-- The highlights of the bar: a switch each with the title of the section, and the same three settings.
local HIGHLIGHTS = {
    target = p("Ziel", "Target"),
    mouse = p("Mauszeiger", "Mouse pointer"),
    focus = p("Fokus", "Focus"),
    aggro = p("Aggro", "Aggro"),
    cast = p("Zauber", "Cast"),
    low = p("Niedrige Gesundheit", "Low health"),
    boss = p("Boss", "Boss"),
}
local HIGHLIGHT_PARTS = {
    Style = p("Darstellung", "Style"),
    Color = p("Farbe", "Colour"),
    Thickness = p("Randstärke", "Outline thickness"),
}
for key, title in pairs(HIGHLIGHTS) do
    OPTIONS.health[key] = title
    for suffix, part in pairs(HIGHLIGHT_PARTS) do
        OPTIONS.health[key .. suffix] = part
    end
end

-- The aura rows: the settings of the generic display, and six groups with the same five settings each.
local AURA_GROUPS = {
    own = p("Eigene Schwächungen", "Your debuffs"),
    all = p("Alle Schwächungen", "All debuffs"),
    purge = p("Auflösbare Stärkungen", "Purgeable buffs"),
    steal = p("Stehlbare Stärkungen", "Stealable buffs"),
    important = p("Wichtige Stärkungen", "Important buffs"),
    dispel = p("Entfernbare Schwächungen", "Removable debuffs"),
}
local AURA_PARTS = {
    Max = p("Höchstzahl", "Maximum"),
    Size = p("Symbolgröße", "Icon size"),
    Sort = p("Sortierung", "Sort order"),
    SortDirection = p("Sortierrichtung", "Sort direction"),
    ShowTime = p("Restzeit", "Time left"),
}
OPTIONS.auras = {
    legacy = OWN_LOOK,
    size = ICON_SIZE,
    spacing = p("Abstand der Symbole", "Icon spacing"),
    perRow = p("Symbole pro Reihe", "Icons per row"),
    rowWidth = p("Breite der Reihe", "Row width"),
    growth = p("Richtung", "Direction"),
    showStacks = p("Stapelzahl anzeigen", "Show stack counts"),
    allow = p("Immer anzeigen", "Always show"),
    block = p("Nie anzeigen", "Never show"),
    highlight = p("Hervorheben", "Highlight"),
}
for key, group in pairs(AURA_GROUPS) do
    OPTIONS.auras[key] = group
    for suffix, part in pairs(AURA_PARTS) do
        OPTIONS.auras[key .. suffix] = p(group[1] .. ": " .. part[1], group[2] .. ": " .. part[2])
    end
end

local HIDDEN = {
    name = { legacy = true, row = true, x0 = true, x1 = true, wide = true },
    -- the place of the old health text and the old target arrows without the outline, only set by the legacy design
    health = { textX = true, textWidth = true, targetOutline = true },
    level = { right = true }, -- only read by the legacy name row
    castbar = { legacy = true },
    auras = { legacy = true },
}

local function optionsOf(kind)
    if type(kind) ~= "string" then
        return nil
    end
    return OPTIONS[kind]
end

-- does the kind's schema have the setting?
local function hasSetting(kind, key)
    local spec = type(kind) == "string" and NP.Widgets.Get(kind) or nil
    return type(key) == "string" and spec ~= nil and type(spec.schema) == "table" and spec.schema[key] ~= nil
end

function Words.Option(kind, key)
    local list = optionsOf(kind)
    if not hasSetting(kind, key) then
        return nil
    end
    return say(list and list[key] or nil)
end

function Words.Hidden(kind, key)
    return HIDDEN[kind] ~= nil and HIDDEN[kind][key] == true
end

-- The order of the settings of a kind where the alphabet of the labels would scatter them: the general settings first, then each
-- group of aura rows with its switch, its number, its size, its time, its sort order.
local AURA_ORDER = { "size", "spacing", "perRow", "rowWidth", "growth", "showStacks" }
for _, group in ipairs({ "own", "all", "purge", "steal", "important", "dispel" }) do
    for _, suffix in ipairs({ "", "Max", "Size", "ShowTime", "Sort", "SortDirection" }) do
        AURA_ORDER[#AURA_ORDER + 1] = group .. suffix
    end
end

-- The settings of a kind in the order the settings area shows them, nil for the alphabetical order of the labels.
function Words.Order(kind)
    if kind == "auras" then
        local out = {}
        for i = 1, #AURA_ORDER do
            out[i] = AURA_ORDER[i]
        end
        return out
    end
    return nil
end

-- The sections of the settings area of the bars: a title, the switch that shows the rest (nil: always shown) and the keys under it.
--   NP.DesignWords.Sections(kind) -> { { key, title, switch, keys }, ... } for health and castbar, nil for any other kind
local SECTION_TITLES = {
    text = p("Lebenstext", "Health text"),
    rank = p("Rangrahmen", "Rank border"),
    absorb = p("Absorption", "Absorb"),
    range = p("Reichweite", "Range"),
    uninterruptible = p("Nicht unterbrechbar", "Not interruptible"),
}
local function highlightKeys(key)
    return { key .. "Style", key .. "Color", key .. "Thickness" }
end
local SECTIONS = {
    health = {
        { key = "text", keys = { "textFormat", "textJustify" } },
        { key = "target", switch = "target", keys = { "targetStyle", "targetColor", "targetThickness", "targetArrows" } },
        { key = "mouse", switch = "mouse", keys = highlightKeys("mouse") },
        { key = "focus", switch = "focus", keys = highlightKeys("focus") },
        { key = "aggro", switch = "aggro", keys = highlightKeys("aggro") },
        { key = "cast", switch = "cast", keys = highlightKeys("cast") },
        { key = "low", switch = "low", keys = { "lowStyle", "lowColor", "lowThickness", "lowThreshold" } },
        { key = "boss", switch = "boss", keys = highlightKeys("boss") },
        { key = "rank", switch = "rank", keys = {} },
        { key = "absorb", switch = "absorb", keys = { "absorbStyle" } },
        { key = "range", switch = "range", keys = { "rangeStrength" } },
    },
    castbar = {
        { key = "uninterruptible", keys = { "shield", "shieldBar" } },
    },
}

function Words.Sections(kind)
    local list = type(kind) == "string" and SECTIONS[kind] or nil
    if not list then
        return nil
    end
    local out = {}
    for i, section in ipairs(list) do
        local keys = {}
        for j, key in ipairs(section.keys) do
            keys[j] = key
        end
        local title = SECTION_TITLES[section.key] or HIGHLIGHTS[section.key]
        out[i] = { key = section.key, title = say(title), switch = section.switch, keys = keys }
    end
    return out
end

-- Values ------------------------------------------------------------------------------------------------------------------------

local SORTS = {
    Default = p("Standard", "Default"),
    Expiration = p("Nach Restzeit", "By time left"),
    ExpirationOnly = p("Nur nach Restzeit", "Only by time left"),
    Name = p("Nach Name", "By name"),
    NameOnly = p("Nur nach Name", "Only by name"),
    BigDefensive = p("Große Schutzzauber zuerst", "Big defensives first"),
    Unsorted = p("Unsortiert", "Unsorted"),
}
local SORT_DIRECTION = { Normal = p("Normal", "Normal"), Reverse = p("Umgekehrt", "Reversed") }
local JUSTIFY = { LEFT = p("Links", "Left"), CENTER = p("Mitte", "Centre"), RIGHT = p("Rechts", "Right") }

-- by "kind.key", else by the key alone
local VALUES = {
    font = { tiny = p("Klein", "Small"), small = p("Normal", "Normal"), body = p("Größer", "Larger"), label = p("Groß", "Large") },
    colorMode = {
        default = p("Standard", "Default"),
        white = p("Weiß", "White"),
        class = p("Klassenfarbe bei Spielern", "Class colour for players"),
        reaction = p("Nach Gesinnung", "By reaction"),
    },
    justify = JUSTIFY,
    ["name.row"] = {
        none = p("Nicht gesetzt", "Not set"),
        above = p("Über dem Balken", "Above the bar"),
        below = p("Unter dem Balken", "Below the bar"),
        inside = p("Im Balken", "Inside the bar"),
    },
    ["health.textJustify"] = JUSTIFY,
    ["health.textFormat"] = {
        none = p("Kein Text", "No text"),
        percent = p("Prozent", "Percent"),
        current = p("Aktuelles Leben", "Current health"),
        both = p("Aktuell und Prozent", "Current and percent"),
        deficit = p("Fehlendes Leben", "Missing health"),
    },
    ["threatValue.format"] = { percent = p("Prozent", "Percent"), value = p("Wert", "Value") },
    ["castbar.icon"] = { left = p("Links", "Left"), right = p("Rechts", "Right"), off = p("Aus", "Off") },
    ["castbar.shield"] = { icon = p("Zaubersymbol", "Spell icon"), left = p("Links", "Left"), right = p("Rechts", "Right") },
    ["castbar.shieldBar"] = { gray = p("Ausgrauen", "Grey out"), hatch = p("Schraffieren", "Hatch"), none = p("Nichts", "Nothing") },
    ["auras.growth"] = {
        RIGHT_DOWN = p("Nach rechts und unten", "Right and down"),
        LEFT_DOWN = p("Nach links und unten", "Left and down"),
        RIGHT_UP = p("Nach rechts und oben", "Right and up"),
        LEFT_UP = p("Nach links und oben", "Left and up"),
    },
    ["threatState.style"] = { label = p("Text", "Text"), icon = p("Symbol", "Icon") },
    ["health.absorbStyle"] = { bar = p("Balken", "Bar"), text = p("Text", "Text") },
    ["powerBar.text"] = { none = p("Kein Text", "No text"), current = p("Aktuell", "Current"), percent = p("Prozent", "Percent") },
    ["health.targetArrows"] = {
        none = p("Keine", "None"),
        left = p("Links", "Left"),
        right = p("Rechts", "Right"),
        both = p("Beide", "Both"),
    },
}
for key in pairs(HIGHLIGHTS) do
    VALUES["health." .. key .. "Style"] = { outline = p("Rahmen", "Outline"), glow = p("Leuchten", "Glow") }
end

function Words.Value(kind, key, value)
    if type(value) ~= "string" or not hasSetting(kind, key) then
        return nil
    end
    local set = VALUES[kind .. "." .. key] or VALUES[key]
    if not set and kind == "auras" then
        if key:find("SortDirection$") then
            set = SORT_DIRECTION
        elseif key:find("Sort$") then
            set = SORTS
        end
    end
    return say(set and set[value] or nil)
end

-- Groups of the kinds (the menu "+ Part") ------------------------------------------------------------------------------------------

local GROUP_KEYS = { "bars", "texts", "icons", "auras" }
local GROUP_NAMES = {
    bars = p("Balken", "Bars"),
    texts = p("Texte", "Texts"),
    icons = p("Symbole", "Icons"),
    auras = p("Auren", "Auras"),
}
local GROUP_OF = {}
for key, kinds in pairs({
    bars = { "health", "castbar", "powerBar" },
    texts = { "name", "level", "threatValue", "threatState", "targetOfTarget", "guildName", "questProgress" },
    icons = { "raidMarker", "questMark", "tankMarker", "focusMarker", "statusIcons", "roleIcon" },
    auras = { "auras", "crowdControl" },
}) do
    for _, kind in ipairs(kinds) do
        GROUP_OF[kind] = key
    end
end

-- The group of a kind: the key of one of Groups(), nil for a kind that is none of them.
function Words.Group(kind)
    if type(kind) ~= "string" then
        return nil
    end
    return GROUP_OF[kind]
end

function Words.GroupName(key)
    return say(type(key) == "string" and GROUP_NAMES[key] or nil)
end

-- The group keys in the order of the menu.
function Words.Groups()
    local out = {}
    for i = 1, #GROUP_KEYS do
        out[i] = GROUP_KEYS[i]
    end
    return out
end

-- Fields, placement words ---------------------------------------------------------------------------------------------------------

local FIELDS = {
    width = p("Breite", "Width"),
    height = p("Höhe", "Height"),
    x = p("Verschiebung waagerecht", "Horizontal shift"),
    y = p("Verschiebung senkrecht", "Vertical shift"),
    gap = p("Abstand", "Gap"),
    offset = p("Versatz", "Shift"),
    align = p("Ausrichtung", "Alignment"),
    priority = p("Reihenfolge", "Order"),
    enabled = p("Eingeschaltet", "Enabled"),
    visible = p("Sichtbar", "Visible"),
    placement = p("Platz", "Position"),
    zone = p("Bereich", "Area"),
    relativeTo = p("Hängt an", "Attached to"),
    point = p("Punkt", "Point"),
    relativePoint = p("Punkt am Ziel", "Point on the target"),
    name = p("Name", "Name"),
    start = p("Beginn", "Start"),
    plate = p("Plakette", "Plate"),
}

function Words.Field(name)
    return say(type(name) == "string" and FIELDS[name] or nil)
end

local ZONE = {
    above = p("Über dem Balken", "Above the bar"),
    below = p("Unter dem Balken", "Below the bar"),
    left = p("Links vom Balken", "Left of the bar"),
    right = p("Rechts vom Balken", "Right of the bar"),
}
local ALIGN = { start = p("Anfang", "Start"), center = p("Mitte", "Centre"), ["end"] = p("Ende", "End") }
local POINT = {
    TOPLEFT = p("Oben links", "Top left"),
    TOP = p("Oben Mitte", "Top centre"),
    TOPRIGHT = p("Oben rechts", "Top right"),
    LEFT = p("Mitte links", "Middle left"),
    CENTER = p("Mitte", "Centre"),
    RIGHT = p("Mitte rechts", "Middle right"),
    BOTTOMLEFT = p("Unten links", "Bottom left"),
    BOTTOM = p("Unten Mitte", "Bottom centre"),
    BOTTOMRIGHT = p("Unten rechts", "Bottom right"),
}
local MODE = { zone = p("Im Bereich", "In an area"), fixed = p("Frei", "Free") }

function Words.Zone(zone)
    return say(type(zone) == "string" and ZONE[zone] or nil)
end

function Words.Align(align)
    return say(type(align) == "string" and ALIGN[align] or nil)
end

function Words.Point(point)
    return say(type(point) == "string" and POINT[point] or nil)
end

function Words.Mode(mode)
    return say(type(mode) == "string" and MODE[mode] or nil)
end

-- Problems -----------------------------------------------------------------------------------------------------------------------

local PROBLEMS = {
    part = p("Diesen Baustein gibt es nicht.", "There is no such part."),
    value = p("Dieser Wert ist nicht erlaubt.", "This value is not allowed."),
    unknown = p("Diese Einstellung gibt es bei dem Baustein nicht.", "The part has no such setting."),
    base = p("Der Lebensbalken bleibt immer an seinem Platz.", "The health bar always stays in place."),
    content = p("Die Größe richtet sich nach dem Inhalt.", "The size follows the content."),
    single = p("Diesen Baustein kannst du nicht noch einmal anlegen.", "This part cannot be added again."),
    placement = p("Der Baustein steht nicht in einem Bereich.", "The part does not stand in an area."),
    broken = p("Das Design ist gerade fehlerhaft.", "The design has an error right now."),
    name = p("Der Name ist leer oder zu lang.", "The name is empty or too long."),
    design = p("Das ist kein Design.", "This is not a design."),
    large = p("Das Design ist zu groß.", "The design is too large."),
    invalid = p("Das Design ist beschädigt.", "The design is damaged."),
    shape = p("Eine Angabe hat die falsche Form.", "A value has the wrong form."),
    range = p("Ein Wert liegt außerhalb des erlaubten Bereichs.", "A value is outside its allowed range."),
    id = p("Ein Baustein hat einen ungültigen oder doppelten Namen.", "A part has an invalid or repeated name."),
    kind = p("Diese Version kennt diesen Baustein nicht.", "This version does not know this part."),
    count = p("Ein Design hat höchstens 64 Bausteine.", "A design holds at most 64 parts."),
    zone = p("Ein Baustein steht in einem unbekannten Bereich.", "A part is in an unknown area."),
    point = p("Ein Punkt zum Anhängen ist ungültig.", "A point to attach to is not valid."),
    self = p("Ein Baustein kann nicht an sich selbst hängen.", "A part cannot hang on itself."),
    target = p("Den Baustein, an dem er hängt, gibt es nicht.", "The part it hangs on does not exist."),
    cycle = p("Die Bausteine hängen im Kreis aneinander.", "The parts hang on each other in a circle."),
    align = p("Diese Ausrichtung gibt es nicht.", "There is no such alignment."),
    options = p("Eine Einstellung eines Bausteins ist ungültig.", "A setting of a part is not valid."),
}

function Words.Problem(key)
    return say(type(key) == "string" and PROBLEMS[key] or nil)
end

-- The keys the draft can answer (for the test that checks every one has words).
Words.PROBLEM_KEYS = {}
for key in pairs(PROBLEMS) do
    Words.PROBLEM_KEYS[#Words.PROBLEM_KEYS + 1] = key
end
table.sort(Words.PROBLEM_KEYS)
