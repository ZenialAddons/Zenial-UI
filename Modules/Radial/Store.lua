local ADDON, ns = ...

-- Data model of the radial menu, per character: DB.Char().radial = { rings = { [1..MAX_RINGS] = { slots = 3..8, entries = { [1..8] = entry } } } }.
-- Entries beyond `slots` stay saved (dormant) so lowering and raising the slot count loses nothing.
-- The saved table is repaired on every access (like Modules/DotForecast/Learn.lua does for char.dots).
--   { kind = "spell", id = spellID }     { kind = "item", id = itemID }     { kind = "mount", id = mountID }
--   { kind = "macro", name = string }    { kind = "raidtarget", marker = 0..8 }    { kind = "worldmarker", marker = 0..8 }
-- marker 0 clears all markers.
local DB = ns.DB

local type, pairs = type, pairs
local floor, min, max = math.floor, math.min, math.max

local RS = {}
ns.RadialStore = RS

RS.MAX_RINGS, RS.MIN_SLOTS, RS.MAX_SLOTS, RS.DEFAULT_SLOTS = 5, 3, 8, 4

local MAX_RINGS, MIN_SLOTS, MAX_SLOTS, DEFAULT_SLOTS = RS.MAX_RINGS, RS.MIN_SLOTS, RS.MAX_SLOTS, RS.DEFAULT_SLOTS

local listeners = {}

local function isInt(v, lo, hi)
    return type(v) == "number" and v == floor(v) and v >= lo and v <= hi
end

-- Returns a fresh, trimmed copy of a valid entry, or nil.
function RS.Clean(entry)
    if type(entry) ~= "table" then return nil end
    local kind = entry.kind
    if kind == "spell" or kind == "item" or kind == "mount" then
        if isInt(entry.id, 1, 2 ^ 31) then return { kind = kind, id = entry.id } end
    elseif kind == "macro" then
        if type(entry.name) == "string" and entry.name ~= "" then return { kind = kind, name = entry.name } end
    elseif kind == "raidtarget" or kind == "worldmarker" then
        if isInt(entry.marker, 0, 8) then return { kind = kind, marker = entry.marker } end
    end
    return nil
end

local function validRing(n)
    return isInt(n, 1, MAX_RINGS)
end

local function clampSlots(v)
    if type(v) ~= "number" or v ~= v then return DEFAULT_SLOTS end
    return max(MIN_SLOTS, min(MAX_SLOTS, floor(v)))
end

local function repair(ring)
    ring.slots = clampSlots(ring.slots)
    if type(ring.entries) ~= "table" then ring.entries = {} end
    local entries = ring.entries
    for k, v in pairs(entries) do
        local ok = isInt(k, 1, MAX_SLOTS)
        local clean = ok and RS.Clean(v) or nil
        if clean then entries[k] = clean else entries[k] = nil end
    end
    return ring
end

local function rings()
    local char = DB.Char()
    if type(char.radial) ~= "table" then char.radial = {} end
    if type(char.radial.rings) ~= "table" then char.radial.rings = {} end
    return char.radial.rings
end

function RS.Ring(n)
    if not validRing(n) then return { slots = DEFAULT_SLOTS, entries = {} } end
    local all = rings()
    if type(all[n]) ~= "table" then all[n] = {} end
    return repair(all[n])
end

local function changed(n)
    for i = 1, #listeners do listeners[i](n) end
end

function RS.Set(n, slot, entry)
    if not validRing(n) or not isInt(slot, 1, MAX_SLOTS) then return false end
    local clean = RS.Clean(entry)
    if not clean then return false end
    RS.Ring(n).entries[slot] = clean
    changed(n)
    return true
end

function RS.Clear(n, slot)
    if not validRing(n) or not isInt(slot, 1, MAX_SLOTS) then return end
    RS.Ring(n).entries[slot] = nil
    changed(n)
end

function RS.SetSlots(n, count)
    if not validRing(n) then return end
    RS.Ring(n).slots = clampSlots(count)
    changed(n)
end

-- True when at least one visible slot (1..slots) holds an entry.
function RS.Active(n)
    if not validRing(n) then return false end
    local ring = RS.Ring(n)
    for i = 1, ring.slots do
        if ring.entries[i] then return true end
    end
    return false
end

function RS.OnChange(fn)
    if type(fn) == "function" then listeners[#listeners + 1] = fn end
end
