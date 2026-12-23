local ADDON, ns = ...

local C, DB, L = ns.C, ns.DB, ns.L

local type, pairs, ipairs, floor = type, pairs, ipairs, math.floor

-- Shared base of the reminder module (modules.reminders, REMINDERS-PLAN.md sections 2 and 3): defaults, the validator of the
-- stored entries, the catalogue of the entries of a class and the accessors the other files of the module use. The entries
-- come from the shared buff data (ns.BuffData, BuffData.lua); nothing is written into that table.
--
-- Stored per profile:    modules.reminders.entries.<key> = { on = bool, bar = "1".."4", warn = seconds }   (open map; a
--                        field only while it differs from the default: `on` nil = automatic, `bar` nil = the bar of the
--                        data, `warn` nil = automatic by duration)
-- Stored per character:  DB.Char().reminders = { used = { [key] = true }, adopted = { ... } }   (see RM.CharStore), plus the
--                        blessings chosen for the group (blessClass, blessUnit: Modules/Reminders/GroupBuff.lua)
local RM = { BARS = 4, MAX_WARN = 3600 }
ns.RM = RM

-- Bar keys are strings: the database addresses everything by dot paths.
RM.KEY = { "1", "2", "3", "4" }
local IS_BAR = { ["1"] = true, ["2"] = true, ["3"] = true, ["4"] = true }
RM.IS_BAR = IS_BAR
RM.GROWTH = { "RIGHT", "LEFT", "DOWN", "UP" }

-- The bar of the data (`bar` of an entry; consumables have none) -> the bar key. Bar 4 is free.
RM.DATA_BAR = { general = "1", combat = "2", consumables = "3" }

-- Sizes are root units (the root is 1080 high), the same knobs as the cooldown groups; the size is the one of the bars of
-- ZENIAL Utility. Every key a setting can have is listed here: the database drops unknown keys.
local function bar(enabled)
    return { enabled = enabled, title = "", size = 36, spacing = 4, perRow = 8, growth = "RIGHT", showCountdown = true,
        visibility = "always" }
end

RM.defaults = {
    group = true,     -- count group members without the buff (out of combat only)
    mounted = false,  -- also remind while mounted
    resting = true,   -- also remind in rested areas
    bars = { ["1"] = bar(true), ["2"] = bar(true), ["3"] = bar(true), ["4"] = bar(false) },
    -- the button that buffs the group: hideDone = only while something is missing, greater = use the group versions
    groupBuff = { enabled = true, hideDone = false, greater = true, size = 40 },
}

DB.RegisterDefaults("modules.reminders", RM.defaults)

-- Limits the module applies itself (the settings page brings the slider limits of Core/Bounds.lua later).
RM.LIMITS = { size = { 16, 64 }, spacing = { 0, 20 }, perRow = { 1, 16 }, groupSize = { 24, 72 } }

-- Entries --------------------------------------------------------------------------------------------------------------------

local function validKey(key)
    return type(key) == "string" and key ~= "" and #key <= 64 and key:match("^[%w_]+$") ~= nil
end

local function cleanWarn(v)
    if type(v) ~= "number" or v ~= v then
        return nil
    end
    v = floor(v)
    if v < 1 then
        return nil
    end
    return v > RM.MAX_WARN and RM.MAX_WARN or v
end

-- One stored row: only the known fields with valid values; nil when nothing is left.
local function cleanRow(row)
    if type(row) ~= "table" then
        return nil
    end
    local out
    if type(row.on) == "boolean" then
        out = { on = row.on }
    end
    if IS_BAR[row.bar] then
        out = out or {}
        out.bar = row.bar
    end
    local warn = cleanWarn(row.warn)
    if warn then
        out = out or {}
        out.warn = warn
    end
    return out
end

local function validateEntries(map)
    local out = {}
    if type(map) ~= "table" then
        return out
    end
    for key, row in pairs(map) do
        local clean = validKey(key) and cleanRow(row) or nil
        if clean then
            out[key] = clean
        end
    end
    return out
end
RM.ValidateEntries = validateEntries

DB.RegisterOpen("modules.reminders.entries", validateEntries)

-- Catalogue ------------------------------------------------------------------------------------------------------------------
-- The entries that apply to a class, in the order of the data: the class entries, the general ones, the consumables. A record
-- wraps one data entry and never changes it: { key, data, section = "class" | "general" | "consumables", bar = default bar key }.
-- Built once per class; the tables are reused, never to be changed by the caller.

local catalogues = {}

local function add(list, byKey, data, section)
    if type(data) ~= "table" or not validKey(data.key) or byKey[data.key] then
        return
    end
    local rec = { key = data.key, data = data, section = section,
        bar = RM.DATA_BAR[section == "consumables" and "consumables" or data.bar] or "1" }
    list[#list + 1] = rec
    byKey[data.key] = rec
end

function RM.Catalog(class)
    class = type(class) == "string" and class or "GENERAL"
    local cat = catalogues[class]
    if cat then
        return cat.list, cat.byKey
    end
    local list, byKey = {}, {}
    local data = type(ns.BuffData) == "table" and ns.BuffData or {}
    local own = type(data.classes) == "table" and data.classes[class]
    for _, section in ipairs({ { own, "class" }, { data.general, "general" }, { data.consumables, "consumables" } }) do
        if type(section[1]) == "table" then
            for _, entry in ipairs(section[1]) do
                add(list, byKey, entry, section[2])
            end
        end
    end
    catalogues[class] = { list = list, byKey = byKey }
    return list, byKey
end

-- The record of `key` in the catalogue of `class` (default: the player's class); nil when the class has no such entry.
function RM.Record(key, class)
    local _, byKey = RM.Catalog(class or RM.Class())
    return byKey[key]
end

-- The class file name of the player; "GENERAL" while it is unknown (only the general entries and consumables then).
function RM.Class()
    local class = ns.Situation and ns.Situation.class
    if type(class) == "string" and class ~= "" and not C.secret(class) then
        return class
    end
    local ok, _, token = pcall(UnitClass, "player")
    token = ok and C.plain(token) or nil
    if type(token) == "string" and token ~= "" then
        return token
    end
    return "GENERAL"
end

-- Accessors ------------------------------------------------------------------------------------------------------------------

function RM.Root()
    local modules = DB.profile and DB.profile.modules
    return modules and modules.reminders
end

-- The settings table of bar n (1..4; always the current profile's table).
function RM.BarCfg(n)
    local root = RM.Root()
    local bars = root and root.bars
    return bars and bars[RM.KEY[n]]
end

function RM.BarIndex(key)
    for n = 1, RM.BARS do
        if RM.KEY[n] == key then
            return n
        end
    end
end

local function clamped(value, default, lo, hi)
    if type(value) ~= "number" or value ~= value then
        value = default
    end
    value = floor(value + 0.5)
    if value < lo then
        return lo
    end
    return value > hi and hi or value
end

-- size, spacing, perRow and growth of bar n, clamped to the limits.
function RM.Geometry(n)
    local cfg, def = RM.BarCfg(n), RM.defaults.bars[RM.KEY[n]]
    cfg = cfg or def
    local growth = def.growth
    for _, g in ipairs(RM.GROWTH) do
        if cfg.growth == g then
            growth = g
        end
    end
    return clamped(cfg.size, def.size, RM.LIMITS.size[1], RM.LIMITS.size[2]),
        clamped(cfg.spacing, def.spacing, RM.LIMITS.spacing[1], RM.LIMITS.spacing[2]),
        clamped(cfg.perRow, def.perRow, RM.LIMITS.perRow[1], RM.LIMITS.perRow[2]), growth
end

-- The settings of the group buff button (always the current profile's table).
function RM.GroupCfg()
    local root = RM.Root()
    local cfg = root and root.groupBuff
    return type(cfg) == "table" and cfg or RM.defaults.groupBuff
end

-- Do the bars count the members without a buff: the setting, and only while no group buff button deals with the group.
function RM.CountsGroup(cfg)
    local Button = RM.GroupButton
    return cfg.group == true and not (Button ~= nil and Button.Handles())
end

local CLASS_NAME = {
    WARRIOR = { "Krieger", "Warrior" }, PALADIN = { "Paladin", "Paladin" }, PRIEST = { "Priester", "Priest" },
    SHAMAN = { "Schamane", "Shaman" }, DRUID = { "Druide", "Druid" }, ROGUE = { "Schurke", "Rogue" },
    MAGE = { "Magier", "Mage" }, WARLOCK = { "Hexenmeister", "Warlock" }, HUNTER = { "Jäger", "Hunter" },
}
RM.CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }

-- The name of a class to show; an unknown one by its token.
function RM.ClassName(class)
    local t = CLASS_NAME[class]
    return t and L(t[1], t[2]) or class
end

-- The size of the group buff button, clamped to the limits.
function RM.GroupSize()
    return clamped(RM.GroupCfg().size, RM.defaults.groupBuff.size, RM.LIMITS.groupSize[1], RM.LIMITS.groupSize[2])
end

local DEFAULT_TITLE = {
    { "Allgemein", "General" }, { "Kampf", "Combat" }, { "Verbrauchsmaterial", "Consumables" }, { "Eigene", "Own" },
}

-- The name of bar n: the own one, else the default name.
function RM.Title(n)
    local cfg = RM.BarCfg(n)
    local title = cfg and cfg.title
    if type(title) == "string" and title ~= "" then
        return title
    end
    local t = DEFAULT_TITLE[n]
    return t and L(t[1], t[2]) or tostring(n)
end

-- The default name of bar n, whatever the player called it (the editor and the settings page show it as a hint).
function RM.DefaultTitle(n)
    local t = DEFAULT_TITLE[n]
    return t and L(t[1], t[2]) or tostring(n)
end

-- The stored row of an entry (read only), or nil.
function RM.Row(key)
    local root = RM.Root()
    local entries = root and root.entries
    local row = entries and entries[key]
    return type(row) == "table" and row or nil
end

local function entryPath(key)
    return "modules.reminders.entries." .. key
end

-- Writes one field of a row; a field equal to its default is removed, an empty row disappears.
local function setField(key, field, value)
    if not validKey(key) then
        return false
    end
    local old = RM.Row(key)
    local row = {}
    if old then
        for k, v in pairs(old) do
            row[k] = v
        end
    end
    row[field] = value
    row = cleanRow(row)
    return DB.Set(entryPath(key), row) == true
end

-- The store of this character, created and repaired: for writers only. Readers take RM.Used, which stores nothing.
function RM.CharStore()
    local char = DB.Char()
    local store = char.reminders
    if type(store) ~= "table" then
        store = {}
        char.reminders = store
    end
    if type(store.used) ~= "table" then
        store.used = {}
    end
    if type(store.adopted) ~= "table" then
        store.adopted = {}
    end
    return store
end

local function storedUsed()
    local store = DB.Char().reminders
    local used = type(store) == "table" and store.used
    return type(used) == "table" and used or nil
end

-- Stands in while nothing is stored: always empty itself. A write (Ev.LearnUsed gets this table) goes into the real store.
local NONE_USED = setmetatable({}, {
    __index = function(_, key)
        local used = storedUsed()
        return used and used[key]
    end,
    __newindex = function(_, key, value)
        local used = storedUsed()
        if not used and value ~= nil then
            used = RM.CharStore().used
        end
        if used then
            used[key] = value
        end
    end,
})

-- What this character has used once (consumables, stones and oils): key -> true, to read. Asking stores nothing.
function RM.Used()
    return storedUsed() or NONE_USED
end

-- Remembers that this character used an entry; true when that is new.
function RM.MarkUsed(key)
    local used = storedUsed()
    if used and used[key] == true then
        return false
    end
    RM.CharStore().used[key] = true
    return true
end

-- Is the entry on: the switch of the player decides first; without one an entry is on when the data marks it (`def`) or
-- when this character used it once.
function RM.IsOn(rec, used)
    local row = RM.Row(rec.key)
    if row and row.on ~= nil then
        return row.on == true
    end
    if rec.data.def == true then
        return true
    end
    used = used or RM.Used()
    return used[rec.key] == true
end

-- Switches an entry on or off. `on` of a `def` entry is stored only while it is off; any other entry keeps its switch, also
-- "off" (it beats "used once"). nil goes back to automatic.
function RM.SetOn(key, on)
    local rec = RM.Record(key)
    if on == nil then
        return setField(key, "on", nil)
    end
    on = on == true
    if on and rec and rec.data.def == true then
        return setField(key, "on", nil)
    end
    return setField(key, "on", on)
end

-- The bar key of an entry ("1".."4").
function RM.BarOf(rec)
    local row = RM.Row(rec.key)
    if row and IS_BAR[row.bar] then
        return row.bar
    end
    return rec.bar
end

function RM.SetBar(key, barKey)
    local rec = RM.Record(key)
    if barKey ~= nil and not IS_BAR[barKey] then
        return false
    end
    if rec and barKey == rec.bar then
        barKey = nil
    end
    return setField(key, "bar", barKey)
end

-- The own warning time of an entry in seconds, nil for automatic.
function RM.Warn(key)
    local row = RM.Row(key)
    return row and row.warn or nil
end

-- seconds nil or below 1: automatic.
function RM.SetWarn(key, seconds)
    return setField(key, "warn", cleanWarn(seconds))
end

-- Forgets what this character used once (the reset of the settings page).
function RM.ForgetUsed()
    local used = storedUsed()
    if used then
        for key in pairs(used) do
            used[key] = nil
        end
    end
    if ns.Reminders and ns.Reminders.Request then
        ns.Reminders.Request()
    end
end

RM.cleanRow = cleanRow
