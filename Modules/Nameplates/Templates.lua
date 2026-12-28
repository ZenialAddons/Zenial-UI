local ADDON, ns = ...

local L, NP = ns.L, ns.NP

local type, pairs = type, pairs
local floor = math.floor

-- The ready-made designs of the nameplates: fourteen complete, read-only designs a rule, the fallback or the manual override can
-- name (`tpl.<name>`), and a way to copy one into the design book as an own design. They are code, not profile data: nothing selects
-- one by itself, so a profile that names none shows what it always showed. A template has its own sizes (it reads no flat setting);
-- the bar is the `health` instance, and everything that covers the bar has the bar's size and hangs on the `health` widget.
--   NP.Templates.List()               { { id, name, note } ... } in a fixed order
--   NP.Templates.Get(id)              the design (the same table every time; do not change it), nil for an unknown id
--   NP.Templates.Duplicate(id, name)  copies it into the design book as an own design: the new id, or nil and a problem key
--                                     ("template", "name", "full", "book", "write")
--   NP.Templates.ExampleRules()       the four example rules (disabled), new tables every call

local T = {}
NP.Templates = T

local BOOK = "modules.nameplates.designBook"
local MAX_DESIGNS = 40

-- Sizes of the old look --------------------------------------------------------------------------------------------------

local LEVEL_W = 28 -- room for the level left of the name
local NAMES = { tiny = 12, small = 14, label = 16 } -- height of one line of name text per font

-- Builder ----------------------------------------------------------------------------------------------------------------------

-- An option table without what equals the kind's default (nil when nothing is left).
local function sparse(kind, options)
    if not options then
        return nil
    end
    local spec = NP.Widgets and NP.Widgets.Get(kind)
    local schema = spec and spec.schema
    local out
    for key, value in pairs(options) do
        local def = schema and schema[key]
        if not (def and def.type ~= "list" and def.default == value) then
            out = out or {}
            out[key] = value
        end
    end
    return out
end

local function add(s, inst)
    local spec = NP.Widgets.Get(inst.kind)
    if spec and spec.Upgrade then
        inst.sized = true -- the size of the template is meant (see the Upgrade of the kind)
    end
    inst.options = sparse(inst.kind, inst.options)
    s.list[#s.list + 1] = inst
    return inst
end

-- A part on a zone of the plate.
local function zoned(s, id, kind, w, h, zone, gap, align, priority, options, bounds)
    return add(s, { id = id, kind = kind, width = w, height = h, priority = priority, bounds = bounds, options = options,
        placement = { mode = "zone", zone = zone, gap = gap, align = align or "start", offset = 0 } })
end

-- A part that stands at a point of the bar (the `health` widget): `point` of the part on the same point of the bar (`rel` = another).
local function onBar(s, id, kind, w, h, point, x, y, options, bounds, rel)
    return add(s, { id = id, kind = kind, width = w, height = h, placement = { mode = "fixed" }, relativeTo = "health", point = point,
        relativePoint = rel or point, x = x, y = y, bounds = bounds, options = options })
end

-- Parts. `s` = { w, h, list, zones }: the bar and what has been built so far.

-- The bar starts without health text and without rank border; healthText and classMark switch them on.
local function bar(s)
    s.health = add(s, { id = "health", kind = "health", width = s.w, height = s.h, placement = { mode = "fixed" },
        relativeTo = "plate", point = "BOTTOMLEFT", relativePoint = "BOTTOMLEFT", x = 0, y = 0, bounds = { hit = "xy" },
        options = { textFormat = "none" } })
end

-- Sets options of the bar (what equals the default is left out again).
local function barOptions(s, options)
    local inst = s.health
    local merged = {}
    for key, value in pairs(inst.options or {}) do
        merged[key] = value
    end
    for key, value in pairs(options) do
        merged[key] = value
    end
    inst.options = sparse("health", merged)
end

-- The name above the bar, with the level before it when `level` is set; the rank icon before it where the bar has the rank border.
local function nameRow(s, font, color, level)
    local nameH = NAMES[font]
    zoned(s, "name", "name", level and (s.w - LEVEL_W) or s.w, nameH, "above", 0, level and "end" or "start", 0,
        { font = font, colorMode = color, rankIcon = s.rank == true })
    if level then
        -- in the row of the name, at its left end
        onBar(s, "level", "level", LEVEL_W, nameH, "BOTTOMLEFT", 0, s.zones.above.start, { font = font }, nil, "TOPLEFT")
    end
end

-- The health text on the bar: centred, or at its right end.
local function healthText(s, format, right)
    barOptions(s, { textFormat = format, textJustify = right and "RIGHT" or "CENTER" })
end

-- The border of elite units around the bar (and, through nameRow, the icon before the name).
local function classMark(s)
    s.rank = true
    barOptions(s, { rank = true })
end

-- The old outlines around the bar, now highlights of the bar, with their old widths: the target outline (2 px) and the one under
-- the mouse pointer (1 px).
local OUTLINES = { targetHighlight = { "target", 2 }, hoverHighlight = { "mouse", 1 } }

local function outline(s, kind)
    local key, thickness = OUTLINES[kind][1], OUTLINES[kind][2]
    barOptions(s, { [key] = true, [key .. "Thickness"] = thickness })
end

-- The former effect kinds are highlights of the bar: the switch and the options of the kind under the key of the section; any other
-- kind lies on the bar with its size.
local HIGHLIGHTS = { effectTarget = "target", effectFocus = "focus", effectMouseover = "mouse", effectAggro = "aggro",
    effectCastWarning = "cast", effectLowHealth = "low", effectBoss = "boss" }
local SUFFIX = { style = "Style", color = "Color", thickness = "Thickness", threshold = "Threshold" }

local function effect(s, kind, options)
    local key = HIGHLIGHTS[kind]
    if not key then
        onBar(s, kind, kind, s.w, s.h, "BOTTOMLEFT", 0, 0, options)
        return
    end
    local o = { [key] = true }
    for name, value in pairs(options or {}) do
        o[key .. SUFFIX[name]] = value
    end
    barOptions(s, o)
end

-- The cast bar below the bar; with `target` it has the line of the target under it.
local function castBar(s, height, options)
    local o = options or {}
    zoned(s, "castbar", "castbar", s.w, height + (o.target and 12 or 0), "below", 3, "start", 0, o)
end

-- The aura rows above the bar. `groups` = the switches of the groups and the number; the rows fit the width of the bar.
local function auraRows(s, size, groups)
    local o = { size = size, ownSize = floor(size * 1.2 + 0.5), perRow = floor(s.w / (size + 2)), rowWidth = s.w }
    for key, value in pairs(groups) do
        o[key] = value
    end
    zoned(s, "auras", "auras", s.w, nil, "above", 0, "start", 20, o)
end

local ONLY_OWN = { purge = false, steal = false, important = false }

local function crowd(s, priority)
    zoned(s, "crowdControl", "crowdControl", 32, 32, "left", 4, "center", priority or 0)
end

local function raidMark(s, size)
    zoned(s, "raidMarker", "raidMarker", size, size, "above", 2, "center", 40)
end

local function questMark(s)
    zoned(s, "questMark", "questMark", 8, 14, "left", 2, "center", 0, nil, { stack = "y", visual = "xy" })
end

-- The quest mark of the presets: right of the bar, above its upper edge (where the old look put it); hostile plates only.
local function questMarkRight(s)
    onBar(s, "questMark", "questMark", 8, 14, "BOTTOMLEFT", 2, 2, nil, { stack = "y", visual = "xy" }, "TOPRIGHT")
end

-- A part on the right of the bar, vertically centred on it.
local function right(s, id, kind, w, h, priority, options)
    zoned(s, id, kind, w, h, "right", 2, "center", priority, options, { stack = "y", visual = "xy" })
end

-- The fourteen templates --------------------------------------------------------------------------------------------------------

-- id -> function(s). The first four keep the parts and the places of the former ready-made flat designs.
local BUILD = {}

BUILD.plain = function(s)
    bar(s)
    classMark(s)
    nameRow(s, "small", "default")
    healthText(s, "percent")
    outline(s, "targetHighlight")
    castBar(s, 10, { target = true })
    auraRows(s, 18, {})
    crowd(s)
    raidMark(s, 19)
    questMarkRight(s)
end

BUILD.compact = function(s)
    bar(s)
    classMark(s)
    nameRow(s, "tiny", "default")
    outline(s, "targetHighlight")
    castBar(s, 8, { target = true })
    auraRows(s, 14, { max = 3 })
    crowd(s)
    raidMark(s, 14)
end

BUILD.numbers = function(s)
    bar(s)
    classMark(s)
    nameRow(s, "small", "default", true)
    healthText(s, "both", true)
    outline(s, "targetHighlight")
    outline(s, "hoverHighlight")
    castBar(s, 10, { target = true })
    auraRows(s, 20, {})
    crowd(s)
    raidMark(s, 24)
    questMarkRight(s)
end

BUILD.bare = function(s)
    bar(s)
    outline(s, "targetHighlight")
    auraRows(s, 18, {})
    crowd(s)
end

BUILD.modern = function(s)
    bar(s)
    nameRow(s, "small", "default")
    healthText(s, "percent")
    effect(s, "effectTarget")
    castBar(s, 10)
    auraRows(s, 16, { purge = false, steal = false })
    crowd(s, 10)
    raidMark(s, 20)
    questMark(s)
end

BUILD.minimal = function(s)
    bar(s)
    nameRow(s, "tiny", "default")
    effect(s, "effectTarget")
    castBar(s, 8, { icon = "off", showName = false, showTime = false })
end

BUILD.pvp = function(s)
    s.zones.below.start = 4
    bar(s)
    nameRow(s, "small", "class")
    healthText(s, "percent")
    onBar(s, "powerBar", "powerBar", s.w, 3, "TOPLEFT", 0, -1, nil, { stack = "y", visual = "y" }, "BOTTOMLEFT")
    effect(s, "effectTarget")
    effect(s, "effectFocus")
    castBar(s, 10, { target = true })
    auraRows(s, 18, {})
    crowd(s)
    raidMark(s, 20)
    right(s, "statusIcons", "statusIcons", 30, 14, 50)
end

BUILD.tank = function(s)
    bar(s)
    nameRow(s, "small", "default")
    effect(s, "effectTarget")
    effect(s, "effectAggro")
    effect(s, "effectCastWarning")
    castBar(s, 10, { target = true })
    auraRows(s, 16, ONLY_OWN)
    raidMark(s, 20)
    right(s, "threatState", "threatState", 44, 12, 10)
    right(s, "tankMarker", "tankMarker", 14, 14, 20)
    right(s, "threatValue", "threatValue", 36, 12, 30)
end

BUILD.raid = function(s)
    bar(s)
    nameRow(s, "small", "default")
    healthText(s, "both")
    effect(s, "effectTarget")
    castBar(s, 12)
    auraRows(s, 20, { purge = false, steal = false, important = false, max = 5 })
    raidMark(s, 24)
end

BUILD.questing = function(s)
    bar(s)
    nameRow(s, "tiny", "default")
    questMark(s)
    auraRows(s, 14, { purge = false, steal = false, important = false, max = 3 })
end

BUILD.highcontrast = function(s)
    bar(s)
    nameRow(s, "label", "white")
    healthText(s, "both")
    effect(s, "effectTarget", { thickness = 3 })
    outline(s, "hoverHighlight")
    castBar(s, 12)
end

BUILD.boss = function(s)
    bar(s)
    nameRow(s, "small", "default")
    healthText(s, "both")
    barOptions(s, { absorb = true })
    effect(s, "effectBoss")
    effect(s, "effectCastWarning")
    castBar(s, 14, { target = true, large = true })
    raidMark(s, 24)
end

BUILD.combo = function(s)
    bar(s)
    nameRow(s, "small", "default")
    healthText(s, "percent")
    effect(s, "effectTarget")
    zoned(s, "comboPoints", "comboPoints", 60, 13, "below", 2, "center", 0, { energy = true, energyHide = true })
    castBar(s, 10)
    raidMark(s, 20)
end

BUILD.nameonly = function(s)
    bar(s)
    nameRow(s, "label", "default", true)
    effect(s, "effectTarget")
    raidMark(s, 20)
end

-- id, bar width, bar height, build function key, name and sentence (the first four are the texts of the presets)
-- The five styles of the plate (PlateStyle.lua): the form comes from the option `style` of the bar, the template puts name and level
-- where the form of the style expects them.
local function styled(s, style, options)
    bar(s)
    options = options or {}
    options.style = style
    options.look = "global" -- the colours of the style are those of the visual design of the profile
    barOptions(s, options)
    effect(s, "effectTarget", { thickness = 2 })
end

local function rest(s, gapAbove, gapBelow)
    castBar(s, 10)
    s.list[#s.list].placement.gap = gapBelow or 3
    auraRows(s, 16, { purge = false, steal = false })
    s.list[#s.list].placement.gap = gapAbove or 0
    crowd(s, 10)
    raidMark(s, 20)
    questMark(s)
end

BUILD.blade = function(s)
    styled(s, "blade", { textFormat = "percent", textJustify = "RIGHT", targetArrows = "both" })
    zoned(s, "name", "name", s.w - LEVEL_W, NAMES.small, "above", 0, "start", 0, { font = "small", justify = "LEFT", rankIcon = false })
    onBar(s, "level", "level", LEVEL_W, NAMES.small, "BOTTOMRIGHT", 0, s.zones.above.start, { font = "small", justify = "RIGHT" }, nil,
        "TOPRIGHT")
    rest(s, 5, 7)
end

BUILD.double = function(s)
    s.zones.left = { start = 38 } -- the level and its chip stand left of the bar: the left row starts behind them
    styled(s, "double", { textFormat = "percent", textJustify = "RIGHT" })
    nameRow(s, "small", "default")
    -- (left of the bar: it counts in the width the plate draws on)
    onBar(s, "level", "level", 20, s.h, "BOTTOMRIGHT", -11, 0, { font = "small", justify = "RIGHT" }, { visual = "x" }, "BOTTOMLEFT")
    rest(s)
end

BUILD.brackets = function(s)
    s.zones.above.start, s.zones.below.start = 6, 5
    styled(s, "brackets", { textFormat = "percent" })
    nameRow(s, "small", "default")
    rest(s)
end

BUILD.rail = function(s)
    s.zones.above.start = 0
    styled(s, "rail")
    local name = zoned(s, "name", "name", 70, NAMES.small, "above", 0, "start", 0, { font = "small", justify = "LEFT", rankIcon = false })
    name.placement.offset = LEVEL_W - 1 -- (behind the level, which stands 3 in from the left end)
    onBar(s, "level", "level", LEVEL_W - 4, NAMES.small, "BOTTOMLEFT", 3, 0, { font = "small" }, nil, "TOPLEFT")
    rest(s, 3)
end

BUILD.cells = function(s)
    styled(s, "cells")
    nameRow(s, "small", "default", true)
    rest(s)
end

local ORDER = {
    { "plain", 120, 12 }, { "compact", 100, 8 }, { "numbers", 150, 16 }, { "bare", 120, 12 },
    { "modern", 130, 16 }, { "blade", 130, 16 }, { "double", 130, 16 }, { "brackets", 130, 14 }, { "rail", 130, 8 }, { "cells", 130, 14 }, { "minimal", 110, 6 }, { "pvp", 120, 12 }, { "tank", 130, 14 }, { "raid", 160, 16 },
    { "questing", 100, 8 }, { "highcontrast", 140, 14 }, { "boss", 180, 18 }, { "nameonly", 100, 3 }, { "combo", 130, 14 },
}

local TEXTS = {
    plain = { L("Schlicht", "Plain"), L("Name über dem Balken, Prozent im Balken.", "Name above the bar, percent in the bar.") },
    compact = { L("Kompakt", "Compact"), L("Schmaler Balken, kleiner Name, kein Lebenstext.", "Narrow bar, small name, no health text.") },
    numbers = { L("Mit Zahlen", "With numbers"), L("Leben als Zahl und Prozent, Stufe, Restzeiten.",
        "Health as number and percent, level, times left.") },
    bare = { L("Leer", "Bare"), L("Nur der Lebensbalken, zum Selbstbauen.", "Only the health bar, to build on.") },
    modern = { L("Modern", "Modern"), L("Der Allrounder: Name, Prozent, Zauberleiste, eigene Debuffs.",
        "The all-rounder: name, percent, cast bar, your own debuffs.") },
    blade = { L("Klinge", "Blade"), L("Gehäuse um Name, Stufe und Balken mit schrägem Ende.",
        "A body round name, level and bar with a slanted end.") },
    double = { L("Doppelschnitt", "Double cut"), L("Schräger Balken, die Stufe als Plättchen davor.",
        "Slanted bar, the level on a chip before it.") },
    brackets = { L("Klammern", "Brackets"), L("Gekappte Ecken und Eckklammern um den Balken.", "Cut corners and corner brackets round the bar.") },
    rail = { L("Schiene", "Rail"), L("Namensplatte auf einem schmalen Lebensbalken.", "A name plate on a narrow health bar.") },
    cells = { L("Zellen", "Cells"), L("Schräger Balken in zehn Zellen.", "Slanted bar in ten cells.") },
    minimal = { L("Minimal", "Minimal"), L("Dünner Balken mit Name und Zauberleiste.", "Thin bar with name and cast bar.") },
    pvp = { L("PvP", "PvP"), L("Klassenfarbe, Ressource, Kontrollverlust und Fokus.", "Class colour, power, crowd control and focus.") },
    tank = { L("Tank", "Tank"), L("Bedrohung und Zauberwarnung, nur eigene Debuffs.", "Threat and cast warning, only your own debuffs.") },
    raid = { L("Schlachtzug", "Raid"), L("Großer Balken, Leben als Zahl, wichtige Debuffs.", "Large bar, health as a number, key debuffs.") },
    questing = { L("Quests", "Questing"), L("Kleiner Balken mit Name, Quest-Symbol und Auren.",
        "Small bar with name, quest mark and auras.") },
    highcontrast = { L("Hoher Kontrast", "High contrast"), L("Weißer Name, kräftige Zielmarkierung, Zahlen im Balken.",
        "White name, strong target mark, numbers in the bar.") },
    boss = { L("Boss", "Boss"), L("Großer Balken mit Absorb, Zauberleiste und Warnungen.", "Large bar with absorb, cast bar and warnings.") },
    combo = { L("Ziel mit Combopunkten", "Target with combo points"), L("Combopunkte und Energie unter dem Balken des Ziels.",
        "Combo points and energy under the bar of your target.") },
    nameonly = { L("Nur Name", "Name only"), L("Der Name im Vordergrund über einer dünnen Lebenslinie.",
        "The name up front over a thin health line.") },
}

local function textsOf(key)
    local t = TEXTS[key]
    return t and t[1] or key, t and t[2] or ""
end

local built = {}

local function make(key, w, h)
    local s = { w = w, h = h, list = {}, zones = { above = { start = 2 }, below = { start = 0 } } }
    BUILD[key](s)
    return { id = "tpl." .. key, name = (textsOf(key)), revision = 1, schemaVersion = 2, zones = s.zones, widgets = s.list }
end

local SPEC = {}
for i = 1, #ORDER do
    SPEC["tpl." .. ORDER[i][1]] = ORDER[i]
end

function T.Get(id)
    local spec = type(id) == "string" and SPEC[id]
    if not spec then
        return nil
    end
    local design = built[id]
    if not design then
        design = make(spec[1], spec[2], spec[3])
        built[id] = design
    end
    return design
end

function T.List()
    local out = {}
    for i = 1, #ORDER do
        local key = ORDER[i][1]
        local name, note = textsOf(key)
        out[i] = { id = "tpl." .. key, name = name, note = note }
    end
    return out
end

-- Copy ---------------------------------------------------------------------------------------------------------------------------

function T.Duplicate(id, name)
    local template = T.Get(id)
    if not template then
        return nil, "template"
    end
    local label = template.name
    if name ~= nil then
        label = NP.CleanName(name)
        if not label then
            return nil, "name"
        end
    end
    local book = NP.Book()
    local version = book.schemaVersion
    if type(version) == "number" and version > NP.BOOK_SCHEMA then
        return nil, "book"
    end
    local designs, count = {}, 0
    for key, design in pairs(type(book.designs) == "table" and book.designs or {}) do
        designs[key] = design
        count = count + 1
    end
    if count >= MAX_DESIGNS then
        return nil, "full"
    end
    local newId = NP.FreshDesignId(book)
    local design = NP.DeepCopy(NP.DesignData(id, book) or template) -- an edited template is copied as it is edited
    if NP.IsPristineTemplate(id) then
        design = NP.AdoptLook(design)
    end
    design.id, design.name, design.revision = newId, label, 1
    designs[newId] = design
    local nb = {}
    for key, value in pairs(book) do
        nb[key] = value
    end
    nb.designs = designs
    nb.notice = nil
    nb.schemaVersion = NP.BOOK_SCHEMA -- a book of an older version would lose this copy
    local ok = ns.DB.Set(BOOK, nb)
    if not ok then
        return nil, "write"
    end
    return newId
end

-- Example rules ------------------------------------------------------------------------------------------------------------------

local function cond(dim, is)
    return { dim = dim, is = is }
end

-- Dungeon + tank, PvP instance + hostile player, world + quest unit, raid + boss; each one disabled.
function T.ExampleRules()
    return {
        { id = "ex_tank", name = L("Dungeon als Tank", "Dungeon as tank"), enabled = false, priority = 0, design = "tpl.tank",
            when = { op = "all", items = { cond("instance", "party"), cond("role", "TANK") } } },
        { id = "ex_pvp", name = L("Gegnerische Spieler im PvP", "Hostile players in PvP"), enabled = false, priority = 0,
            design = "tpl.pvp", when = { op = "all", items = { { op = "any", items = { cond("instance", "pvp"), cond("instance", "arena") } },
                cond("reaction", "hostile"), cond("unitType", "player") } } },
        { id = "ex_quest", name = L("Questgegner in der Welt", "Quest enemies in the world"), enabled = false, priority = 0,
            design = "tpl.questing", when = { op = "all", items = { cond("instance", "world"), cond("quest", true) } } },
        { id = "ex_boss", name = L("Bosse im Schlachtzug", "Bosses in a raid"), enabled = false, priority = 0, design = "tpl.boss",
            when = { op = "all", items = { cond("instance", "raid"), cond("classification", "boss") } } },
    }
end
