local ADDON, ns = ...

local L, NP = ns.L, ns.NP

local type, pairs, ipairs = type, pairs, ipairs
local floor = math.floor

-- The ready-made designs of the nameplates: thirteen complete, read-only designs a rule, the fallback or the manual override can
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
local MAX_NAME = 60

-- Sizes the legacy design uses (Legacy.lua) -----------------------------------------------------------------------------------

local LEVEL_W = 28 -- room for the level left of the name
local NUM_W = 36   -- room for the number of the DoT forecast
local FORECAST_W = 2 + NUM_W + 24
local NAMES = { tiny = 12, small = 14, label = 16 } -- height of one line of name text per font
local HEALTH_W = { percent = 34, current = 38, both = 70, deficit = 42 }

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

local function bar(s)
    add(s, { id = "health", kind = "health", width = s.w, height = s.h, placement = { mode = "fixed" }, relativeTo = "plate",
        point = "BOTTOMLEFT", relativePoint = "BOTTOMLEFT", x = 0, y = 0, bounds = { hit = "xy" } })
end

-- The name above the bar, with the level before it when `level` is set.
local function nameRow(s, font, color, level)
    local nameH = NAMES[font]
    zoned(s, "name", "name", level and (s.w - LEVEL_W) or s.w, nameH, "above", 0, level and "end" or "start", 0,
        { font = font, colorMode = color })
    if level then
        -- in the row of the name, at its left end
        onBar(s, "level", "level", LEVEL_W, nameH, "BOTTOMLEFT", 0, s.zones.above.start, { font = font }, nil, "TOPLEFT")
    end
end

local function healthText(s, format, right)
    if right then
        onBar(s, "healthText", "healthText", HEALTH_W[format], s.h, "RIGHT", -3, 0, { format = format, justify = "RIGHT" })
    else
        onBar(s, "healthText", "healthText", s.w, s.h, "CENTER", 0, 0, { format = format })
    end
end

local function classMark(s)
    onBar(s, "classification", "classification", s.w, s.h, "BOTTOMLEFT", 0, 0)
end

-- The old outline around the bar (one unit out on every side) and the one under the mouse pointer.
local function outline(s, id, kind, options)
    onBar(s, id, kind, s.w + 2, s.h + 2, "BOTTOMLEFT", -1, -1, options)
end

local function effect(s, kind, options)
    onBar(s, kind, kind, s.w, s.h, "BOTTOMLEFT", 0, 0, options)
end

-- The cast bar below the bar; with `target` it has the line of the target under it.
local function castBar(s, height, options)
    local o = options or {}
    zoned(s, "castbar", "castbar", s.w, height + (o.target and 12 or 0), "below", 3, "start", 0, o)
end

-- The aura rows above the bar. `groups` = the switches of the groups and their numbers; the rows fit the width of the bar.
local function auraRows(s, size, groups)
    local o = { size = size, perRow = floor(s.w / (size + 2)), rowWidth = s.w }
    for key, value in pairs(groups) do
        o[key] = value
    end
    zoned(s, "auras", "auras", s.w, nil, "above", 0, "start", 20, o)
end

local ONLY_OWN = { purge = false, steal = false, important = false }

local function crowd(s)
    zoned(s, "crowdControl", "crowdControl", 32, 32, "left", 4, "center", 0)
end

local function raidMark(s, size)
    zoned(s, "raidMarker", "raidMarker", size, size, "above", 2, "center", 40)
end

local function questMark(s)
    zoned(s, "questMark", "questMark", 14, 14, "left", 2, "center", 9, nil, { stack = "y", visual = "xy" })
end

-- The quest mark of the presets: right of the bar, above its upper edge (where the legacy design puts it); hostile plates only.
local function questMarkRight(s)
    onBar(s, "questMark", "questMark", 14, 14, "BOTTOMLEFT", 2, 2, nil, { stack = "y", visual = "xy" }, "TOPRIGHT")
end

-- The number of the DoT forecast stands behind everything on the right; nothing goes further right.
local function forecast(s)
    zoned(s, "dotForecast", "dotForecast", FORECAST_W, s.h, "right", 0, "start", 100, { place = "right" }, { visual = "x" })
end

-- A part on the right of the bar, vertically centred on it.
local function right(s, id, kind, w, h, priority, options)
    zoned(s, id, kind, w, h, "right", 2, "center", priority, options, { stack = "y", visual = "xy" })
end

-- The thirteen templates --------------------------------------------------------------------------------------------------------

-- id -> function(s). The four presets keep the parts and the places of the presets of Designs.lua; the ids of their parts are the
-- ones of the legacy design.
local BUILD = {}

BUILD.plain = function(s)
    bar(s)
    classMark(s)
    nameRow(s, "small", "default")
    healthText(s, "percent")
    outline(s, "targetHighlight", "targetHighlight")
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
    outline(s, "targetHighlight", "targetHighlight")
    castBar(s, 8, { target = true })
    auraRows(s, 14, { ownMax = 3 })
    crowd(s)
    raidMark(s, 14)
end

BUILD.numbers = function(s)
    bar(s)
    classMark(s)
    nameRow(s, "small", "default", true)
    healthText(s, "both", true)
    outline(s, "targetHighlight", "targetHighlight")
    outline(s, "hoverHighlight", "hoverHighlight")
    castBar(s, 10, { target = true })
    auraRows(s, 20, {})
    crowd(s)
    raidMark(s, 24)
    questMarkRight(s)
end

BUILD.bare = function(s)
    bar(s)
    outline(s, "targetHighlight", "targetHighlight")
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
    crowd(s)
    raidMark(s, 20)
    questMark(s)
    forecast(s)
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
    effect(s, "effectUninterruptible")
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
    auraRows(s, 20, { purge = false, steal = false, important = false, ownMax = 5 })
    raidMark(s, 24)
    forecast(s)
end

BUILD.questing = function(s)
    bar(s)
    nameRow(s, "tiny", "default")
    questMark(s)
    zoned(s, "questProgress", "questProgress", s.w, 12, "below", 1, "center", 5, nil, { stack = "y", visual = "y" })
    auraRows(s, 14, { purge = false, steal = false, important = false, ownMax = 3 })
    forecast(s)
end

BUILD.highcontrast = function(s)
    bar(s)
    nameRow(s, "label", "white")
    healthText(s, "both")
    effect(s, "effectTarget", { thickness = 3 })
    outline(s, "hoverHighlight", "hoverHighlight")
    castBar(s, 12)
end

BUILD.boss = function(s)
    bar(s)
    nameRow(s, "small", "default")
    healthText(s, "both")
    effect(s, "absorb")
    effect(s, "effectBoss")
    effect(s, "effectCastWarning")
    effect(s, "effectUninterruptible")
    castBar(s, 14, { target = true, large = true })
    raidMark(s, 24)
    forecast(s)
end

BUILD.nameonly = function(s)
    bar(s)
    nameRow(s, "label", "default", true)
    effect(s, "effectTarget")
    raidMark(s, 20)
end

-- id, bar width, bar height, build function key, name and sentence (the first four are the texts of the presets)
local ORDER = {
    { "plain", 120, 12 }, { "compact", 100, 8 }, { "numbers", 150, 16 }, { "bare", 120, 12 },
    { "modern", 130, 12 }, { "minimal", 110, 6 }, { "pvp", 120, 12 }, { "tank", 130, 14 }, { "raid", 160, 16 },
    { "questing", 100, 8 }, { "highcontrast", 140, 14 }, { "boss", 180, 18 }, { "nameonly", 100, 3 },
}

local TEXTS = {
    modern = { L("Modern", "Modern"), L("Der Allrounder: Name, Prozent, Zauberleiste, eigene Debuffs.",
        "The all-rounder: name, percent, cast bar, your own debuffs.") },
    minimal = { L("Minimal", "Minimal"), L("Dünner Balken mit Name und Zauberleiste.", "Thin bar with name and cast bar.") },
    pvp = { L("PvP", "PvP"), L("Klassenfarbe, Ressource, Kontrollverlust und Fokus.", "Class colour, power, crowd control and focus.") },
    tank = { L("Tank", "Tank"), L("Bedrohung und Zauberwarnung, nur eigene Debuffs.", "Threat and cast warning, only your own debuffs.") },
    raid = { L("Schlachtzug", "Raid"), L("Großer Balken, Leben als Zahl, wichtige Debuffs.", "Large bar, health as a number, key debuffs.") },
    questing = { L("Quests", "Questing"), L("Kleiner Balken mit Questfortschritt und DoT-Vorschau.",
        "Small bar with quest progress and DoT forecast.") },
    highcontrast = { L("Hoher Kontrast", "High contrast"), L("Weißer Name, kräftige Zielmarkierung, Zahlen im Balken.",
        "White name, strong target mark, numbers in the bar.") },
    boss = { L("Boss", "Boss"), L("Großer Balken mit Absorb, Zauberleiste und Warnungen.", "Large bar with absorb, cast bar and warnings.") },
    nameonly = { L("Nur Name", "Name only"), L("Der Name im Vordergrund über einer dünnen Lebenslinie.",
        "The name up front over a thin health line.") },
}

local function textsOf(key)
    local list = NP.DESIGNS
    for i = 1, list and #list or 0 do
        if list[i].key == key then
            return list[i].title, list[i].desc
        end
    end
    local t = TEXTS[key]
    return t and t[1] or key, t and t[2] or ""
end

local built = {}

local function make(key, w, h)
    local s = { w = w, h = h, list = {}, zones = { above = { start = 2 }, below = { start = 0 } } }
    BUILD[key](s)
    return { id = "tpl." .. key, name = (textsOf(key)), revision = 1, schemaVersion = 1, zones = s.zones, widgets = s.list }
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

local function copy(v)
    if type(v) ~= "table" then
        return v
    end
    local out = {}
    for key, value in pairs(v) do
        out[key] = copy(value)
    end
    return out
end

-- The first design id of the form d<n> the book does not hold.
local function freeId(designs)
    local n = 1
    while designs["d" .. n] do
        n = n + 1
    end
    return "d" .. n
end

function T.Duplicate(id, name)
    local template = T.Get(id)
    if not template then
        return nil, "template"
    end
    local label = template.name
    if name ~= nil then
        if type(name) ~= "string" or not name:find("%S") or #name > MAX_NAME then
            return nil, "name"
        end
        label = name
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
    local newId = freeId(designs)
    local design = copy(template)
    design.id, design.name, design.revision = newId, label, 1
    designs[newId] = design
    local nb = {}
    for key, value in pairs(book) do
        nb[key] = value
    end
    nb.designs = designs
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
