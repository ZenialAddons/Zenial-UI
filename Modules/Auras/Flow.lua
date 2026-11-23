local ADDON, ns = ...

local Auras = ns.Auras
local Perf = ns.Perf

-- Geometry shared by both display paths. Path B (own icons) runs it itself; path A (client container) gets the
-- same numbers handed to the client's flow layout, which follows the same rules (Blizzard_SharedXMLBase/
-- AnchorUtil.lua, AnchorUtil.ApplyFlowLayout): elements flow along a line until the next one would exceed the
-- maximum line size, then a new line starts; a group may force a new line.

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local type = type
local EMPTY = {}

-- growth -> the corner the display is anchored at, then the sign of the horizontal and the vertical offsets
local GROWTH = {
    RIGHT_DOWN = { "TOPLEFT", 1, -1 },
    LEFT_DOWN = { "TOPRIGHT", -1, -1 },
    RIGHT_UP = { "BOTTOMLEFT", 1, 1 },
    LEFT_UP = { "BOTTOMRIGHT", -1, 1 },
}
Auras.GROWTH = GROWTH
Auras.GROWTH_VALUES = { "RIGHT_DOWN", "LEFT_DOWN", "RIGHT_UP", "LEFT_UP" }

function Auras.Growth(name)
    return GROWTH[name] and name or "RIGHT_DOWN"
end

-- Sort rules shared by both paths. Path B passes Enum.UnitAuraSortRule, path A AuraContainerSortMethod; the
-- numbers are read from the client's enums when they exist (a name the client does not know sorts as Default).
Auras.SORTS = { "Default", "Expiration", "ExpirationOnly", "Name", "NameOnly", "BigDefensive", "Unsorted" }

local CONTAINER_SORT = { Default = "Default", Expiration = "Expiration", ExpirationOnly = "ExpirationOnly",
    Name = "Name", NameOnly = "NameOnly", BigDefensive = "BigDefensive", Unsorted = "AuraInstanceIDOnly" }

-- Returns the client's number for a sort rule name on the icon path, nil when the client has no such enum.
function Auras.UnitSortRule(name)
    local enum = Enum and Enum.UnitAuraSortRule
    if type(enum) ~= "table" or name == nil then
        return nil
    end
    return enum[name] or enum.Default
end

function Auras.UnitSortDirection(name)
    local enum = Enum and Enum.UnitAuraSortDirection
    if type(enum) ~= "table" then
        return nil
    end
    return enum[name == "Reverse" and "Reverse" or "Normal"]
end

function Auras.ContainerSortMethod(name)
    local enum = _G.AuraContainerSortMethod
    if type(enum) ~= "table" then
        return 0
    end
    return enum[CONTAINER_SORT[name] or "Default"] or enum.Default or 0
end

function Auras.ContainerSortDirection(name)
    local enum = _G.AuraContainerSortDirection
    if type(enum) ~= "table" then
        return name == "Reverse" and 1 or 0
    end
    return enum[name == "Reverse" and "Reverse" or "Normal"] or 0
end

local function number(value, default, lo, hi)
    if type(value) ~= "number" or value ~= value then
        value = default
    end
    if lo and value < lo then
        value = lo
    end
    if hi and value > hi then
        value = hi
    end
    return value
end

-- Remaining-time text. The client writes it (duration text binding, Icons.lua: at most three characters, "45", "9m",
-- "1h"), so its size is a visual call only: a font relative to the icon, never wider than the icon, and either below
-- the icon (outside, in the cell's pad) or inside at the bottom edge.
local TIME_CHARS, CHAR_WIDTH = 3, 0.62

local function fontScale()
    local scale = ns.Theme and ns.Theme.fontScale
    return type(scale) == "number" and scale > 0 and scale or 1
end

-- Font size (root units) of the time and stack text of an icon of `size`.
function Auras.TimeFont(size)
    return max(8, min(14, floor(size * 0.42 + 0.5)))
end

-- Width the longest time text takes at the font of an icon of `size`.
function Auras.TimeWidth(size)
    return ceil(TIME_CHARS * CHAR_WIDTH * Auras.TimeFont(size) * fontScale())
end

-- Height of the strip below an icon that holds the time text.
function Auras.TimePad(size)
    return ceil(Auras.TimeFont(size) * fontScale()) + 3
end

-- Expiry display (one setting of the auras module for every display): "clock" (the dark sector grows as time passes),
-- "top" (a dark layer moves from the top edge down over the icon) or "off".
Auras.EXPIRY = { "clock", "top", "off" }
local EXPIRY = { clock = true, top = true, off = true }

function Auras.ExpiryMode()
    local db = ns.DB and ns.DB.profile
    local mode = db and db.modules and db.modules.auras and db.modules.auras.expiry
    return EXPIRY[mode] and mode or "clock"
end

-- The largest number of aura frames a display of this kind may show (performance profile knob).
function Auras.KindLimit(kind)
    local k = Perf.k
    local limit = kind == "group" and k.auraMaxGroup or k.auraMaxUnit
    return type(limit) == "number" and limit or 8
end

-- spec.lists = { allow, block, highlight } (arrays of spell ids) -> sets keyed by spell id, built once per normalise. They
-- apply on the own icon path only (Display.lua); the client container filters by itself and never reads them.
local function idSet(list)
    local set
    for i = 1, type(list) == "table" and min(#list, 64) or 0 do
        local id = list[i]
        if type(id) == "number" and id >= 1 and id % 1 == 0 then
            set = set or {}
            set[id] = true
        end
    end
    return set
end

-- spec -> a normalized copy: numbers clamped, growth known, groups complete with the effective maximum
-- min(group max, perf knob). The group tables of `into` are reused when it is given.
function Auras.Normalize(spec, into)
    local out = into or {}
    spec = type(spec) == "table" and spec or {}
    out.size = number(spec.size, 24, 8, 128)
    out.spacing = number(spec.spacing, 2, 0, 32)
    out.perRow = floor(number(spec.perRow, 8, 1, 40))
    out.growth = Auras.Growth(spec.growth)
    out.kind = spec.kind == "group" and "group" or "unit"
    -- an explicit mode of the spec wins; otherwise the setting of the auras module (a spec that says showDuration = false
    -- shows no expiry at all)
    local expiry = spec.expiry
    if not EXPIRY[expiry] then
        expiry = spec.showDuration == false and "off" or Auras.ExpiryMode()
    end
    out.expiry = expiry
    out.showDuration = expiry ~= "off"
    out.showTime = spec.showTime == true
    out.showStacks = spec.showStacks ~= false
    out.dispelBorder = spec.dispelBorder == true
    out.tooltips = spec.tooltips ~= false
    out.cancelable = spec.cancelable == true
    out.enchants = spec.enchants == true
    out.engine = spec.engine
    out.timeBelow = out.showTime and spec.timeBelow == true
    local given = type(spec.lists) == "table" and spec.lists or EMPTY
    local allow, block, highlight = idSet(given.allow), idSet(given.block), idSet(given.highlight)
    out.lists = (allow or block or highlight) and { allow = allow, block = block, highlight = highlight } or nil
    local limit = Auras.KindLimit(out.kind)
    local groups = out.groups or {}
    out.groups = groups
    local defs = spec.groups
    if type(defs) ~= "table" or #defs == 0 then
        defs = { { key = "all", filter = spec.filter, max = spec.max, size = spec.size, sort = spec.sort,
            sortDirection = spec.sortDirection } }
    end
    local count, nslots = 0, 0
    local slots = out.slots or {}
    out.slots = slots
    for i = 1, #defs do
        local def = defs[i]
        if type(def) == "table" and type(def.filter) == "string" and def.filter ~= "" and def.slot == true then
            -- one button showing the top aura of the filter, placed by hand (container path only)
            nslots = nslots + 1
            local sl = slots[nslots]
            if not sl then
                sl = {}
                slots[nslots] = sl
            end
            sl.key = type(def.key) == "string" and def.key or ("s" .. nslots)
            sl.filter = def.filter
            sl.size = number(def.size, out.size, 8, 128)
            sl.pad = 0
            sl.candidate = def.candidate
            sl.border = def.border
            sl.showTime = def.showTime == true
            sl.place = def.place
            sl.sort = def.sort or "Default"
            sl.sortDirection = def.sortDirection or "Normal"
        elseif type(def) == "table" and type(def.filter) == "string" and def.filter ~= "" then
            count = count + 1
            local g = groups[count]
            if not g then
                g = { icons = {}, n = 0, shown = 0 }
                groups[count] = g
            end
            g.key = type(def.key) == "string" and def.key or ("g" .. count)
            g.filter = def.filter
            g.size = number(def.size, out.size, 8, 128)
            g.max = floor(min(number(def.max, spec.max or 8, 0, 80), limit))
            g.sort = def.sort or "Default"
            g.sortDirection = def.sortDirection or "Normal"
            g.order = number(def.order, count)
            g.own = def.own == true
            g.emphasis = def.emphasis == true
            if def.forceNew ~= nil then
                g.forceNew = def.forceNew == true
            else
                g.forceNew = count > 1 and not spec.rowWidth
            end
            g.candidate = def.candidate
            g.border = def.border
            g.showTime = def.showTime
            g.sortRule = Auras.UnitSortRule(g.sort)
            g.sortDir = Auras.UnitSortDirection(g.sortDirection)
        end
    end
    for i = count + 1, #groups do
        groups[i].max, groups[i].n = 0, 0
        groups[i].pad = 0
    end
    -- the cell of an icon grows by the strip for the time text when it sits below; the gap between icons never
    -- lets neighbouring time texts touch
    local need = 0
    for i = 1, count do
        local g = groups[i]
        g.pad = out.timeBelow and Auras.TimePad(g.size) or 0
        if out.showTime then
            need = max(need, Auras.TimeWidth(g.size) - g.size + 2)
        end
    end
    out.spacing = max(out.spacing, need)
    out.ng = count
    for i = nslots + 1, #slots do
        slots[i] = nil
    end
    out.nslots = nslots
    -- a single-row display (rowWidth) never starts a new line: perRow does not apply
    out.maxLine = spec.rowWidth and number(spec.rowWidth, 240, 1) or out.perRow * out.size + (out.perRow - 1) * out.spacing
    return out
end

-- Runs the flow. `field` names the count to place ("n" for the visible auras, "max" for the capacity). With
-- `apply` every icon in group.icons is anchored; the width and height of the used area come back either way.
-- Allocates nothing.
function Auras.Flow(spec, apply, parent, field)
    local info = GROWTH[spec.growth]
    local corner, dx, dy = info[1], info[2], info[3]
    local spacing, limit = spec.spacing, spec.maxLine + 0.001
    local x, y, lineSize, lineCross, placed = 0, 0, 0, 0, false
    local width, height = 0, 0
    local groups = spec.groups
    for g = 1, spec.ng do
        local group = groups[g]
        local count = group[field]
        if count > 0 then
            if placed and group.forceNew then
                y, x, lineSize, lineCross = y + lineCross + spacing, 0, 0, 0
            end
            local s, pad = group.size, group.pad
            local cell = s + pad
            for i = 1, count do
                local nextSize = lineSize > 0 and lineSize + s or s
                if lineSize > 0 and nextSize > limit then
                    y, x, lineSize, lineCross = y + lineCross + spacing, 0, 0, 0
                    nextSize = s
                end
                if apply then
                    local icon = group.icons[i]
                    icon:ClearAllPoints()
                    -- growing up, the time strip is the lower part of the cell
                    icon:SetPoint(corner, parent, corner, dx * x, dy * y + (dy > 0 and pad or 0))
                end
                x = x + s + spacing
                lineSize = nextSize + spacing
                if cell > lineCross then
                    lineCross = cell
                end
                if lineSize - spacing > width then
                    width = lineSize - spacing
                end
                if y + lineCross > height then
                    height = y + lineCross
                end
                placed = true
            end
        end
    end
    return max(width, 1), max(height, 1)
end

-- The anchor corner of a growth setting.
function Auras.Corner(growth)
    return GROWTH[Auras.Growth(growth)][1]
end
