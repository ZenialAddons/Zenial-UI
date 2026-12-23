local ADDON, ns = ...

local C, DB, E, RM = ns.C, ns.DB, ns.E, ns.RM

local type, pairs, ipairs, next = type, pairs, ipairs, next

-- The one-time adoption of the reminders (REMINDERS-PLAN.md section 6). Runs when a profile becomes active (at login inside
-- DB.Resolve, before the modules start, and after every profile switch), once per profile and source, and once per character.
-- Only values that are still at their default in ZENIAL UI are written; nothing of ZENIAL Utility is ever changed.
--   From the old reminder of ZENIAL UI: a long-term buff or weapon spell switched off there (notify.spells.<CLASS>.<id>.off.auras)
--   switches its entry off.
--   From ZENIAL Utility (_G.ZenialUtilityDB, when it is loaded): buffGroup, buffMounted, buffResting,
--   reminders.<key>.on/bar/warn, size, direction and time left of the three standard bars (an own bar beyond them becomes bar 4,
--   any further one bar 1), the places ext_utility_<id> of the layouts, and per character what was used once.
--   The module switch of Utility (modBuffs, off by default there) is not taken: the reminders replace the reminder ZENIAL UI
--   always had, so they stay on until the player switches them off here.
-- Marks: DB.global.remindersAdopted[<profile>] = { ui = true, utility = true } and DB.Char().reminders.adopted.utility = true. A mark
-- is written only for a source that had something to look at, and goes with its profile (a deleted one, a setup rolled back).
local Adopt = {}
RM.Adopt = Adopt

local ROOT = "modules.reminders."
local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
local STANDARD = { general = "1", combat = "2", consumables = "3" }
local GROWTH = { RIGHT = true, LEFT = true, UP = true, DOWN = true }

-- Marks ------------------------------------------------------------------------------------------------------------------------

local function marked(name, source)
    local all = DB.global.remindersAdopted
    local marks = type(all) == "table" and all[name]
    return type(marks) == "table" and marks[source] == true
end

local function mark(name, source)
    local g = DB.global
    if type(g.remindersAdopted) ~= "table" then
        g.remindersAdopted = {}
    end
    if type(g.remindersAdopted[name]) ~= "table" then
        g.remindersAdopted[name] = {}
    end
    g.remindersAdopted[name][source] = true
end

-- The marks of profiles that are gone: a later profile of the same name is adopted again.
local function prune()
    local all = DB.global.remindersAdopted
    if type(all) ~= "table" then
        return
    end
    local there = {}
    for _, name in ipairs(DB.Profiles()) do
        there[name] = true
    end
    for name in pairs(all) do
        if not there[name] then
            all[name] = nil
        end
    end
    if next(all) == nil then
        DB.global.remindersAdopted = nil
    end
end

-- Helpers ----------------------------------------------------------------------------------------------------------------------

-- Writes `value` to `path` only while the path is at its default.
local function setDefault(path, value)
    if value == nil or not DB.IsDefault(path) then
        return false
    end
    if DB.Get(path) == value then
        return false
    end
    return DB.Set(path, value) == true
end

-- The record of a key in the data of any class (Utility stores the entries of every class in one profile).
local function anyRecord(key, own)
    local rec = RM.Record(key, own)
    if rec then
        return rec
    end
    for _, class in ipairs(CLASSES) do
        rec = RM.Record(key, class)
        if rec then
            return rec
        end
    end
end

-- Merges stored fields into an entry row; a field the profile already has stays. Returns true when something was written.
local function mergeEntry(rec, on, bar, warn)
    local key = rec.key
    local old = RM.Row(key)
    local row = {}
    if old then
        for k, v in pairs(old) do
            row[k] = v
        end
    end
    local changed = false
    if row.on == nil and type(on) == "boolean" and not (on == true and rec.data.def == true) then
        row.on, changed = on, true
    end
    if row.bar == nil and RM.IS_BAR[bar] and bar ~= rec.bar then
        row.bar, changed = bar, true
    end
    if row.warn == nil and type(warn) == "number" and warn >= 1 then
        row.warn, changed = warn, true
    end
    if not changed then
        return false
    end
    return DB.Set(ROOT .. "entries." .. key, RM.cleanRow(row)) == true
end

local function playerClass()
    local ok, _, token = pcall(UnitClass, "player")
    token = ok and C.plain(token) or nil
    return type(token) == "string" and token or nil
end

-- The old reminder of ZENIAL UI ------------------------------------------------------------------------------------------------

local SLOT_OF = { [0] = "main", [1] = "off" } -- Enum.WeaponSlot of the imbue memory -> hand of the data

local function offIn(spells, id)
    local entry = spells[tostring(id)]
    return type(entry) == "table" and type(entry.off) == "table" and entry.off.auras == true
end

local function anyOff(spells, data)
    for _, chain in ipairs(data.ranks or {}) do
        for _, id in ipairs(chain) do
            if offIn(spells, id) then
                return true
            end
        end
    end
    for _, id in ipairs(data.also or {}) do
        if offIn(spells, id) then
            return true
        end
    end
    return false
end

-- Returns true when something was switched off there.
local function adoptOldUI()
    local found = false
    local notify = DB.profile and DB.profile.notify
    local all = type(notify) == "table" and notify.spells
    if type(all) ~= "table" then
        return false
    end
    local imbues = type(DB.global) == "table" and type(DB.global.notify) == "table" and DB.global.notify.imbues or nil
    for class, spells in pairs(all) do
        if type(class) == "string" and type(spells) == "table" and next(spells) then
            local cat = RM.Catalog(class)
            local store = type(imbues) == "table" and imbues[class] or nil
            local current = type(store) == "table" and type(store.current) == "table" and store.current or nil
            for _, rec in ipairs(cat) do
                local data = rec.data
                if rec.section == "class" then
                    local off = false
                    if data.kind == "weapon" then
                        for slot, id in pairs(current or {}) do
                            if SLOT_OF[slot] == data.slot and type(id) == "number" and offIn(spells, id) then
                                off = true
                            end
                        end
                    else
                        off = anyOff(spells, data)
                    end
                    if off then
                        found = true
                        mergeEntry(rec, false)
                    end
                end
            end
        end
    end
    return found
end

-- ZENIAL Utility ---------------------------------------------------------------------------------------------------------------

local function utilityDB()
    local db = _G.ZenialUtilityDB
    return type(db) == "table" and db or nil
end

-- The key of this character in Utility's lists: "Name-Realm"; without the realm (Forever may report "") the one key of this
-- name it knows, nil when there is none or more than one.
local function utilityScope(db)
    local ok, name = pcall(UnitName, "player")
    name = ok and C.plain(name) or nil
    if type(name) ~= "string" or name == "" then
        return nil
    end
    local okRealm, realm = pcall(GetRealmName)
    realm = okRealm and C.plain(realm) or nil
    local lists = { db.charProfiles, db.charData }
    if type(realm) == "string" and realm ~= "" then
        local key = name .. "-" .. realm
        for _, list in ipairs(lists) do
            if type(list) == "table" and list[key] ~= nil then
                return key
            end
        end
    end
    local found
    local prefix = name .. "-"
    for _, list in ipairs(lists) do
        if type(list) == "table" then
            for key in pairs(list) do
                if type(key) == "string" and key:sub(1, #prefix) == prefix then
                    if found and found ~= key then
                        return nil
                    end
                    found = key
                end
            end
        end
    end
    return found
end

-- The values of the character's profile in Utility: its stored snapshot, else the live values of the file.
local function utilityValues(db, scope)
    local profiles = type(db.profiles) == "table" and db.profiles or {}
    local name = scope and type(db.charProfiles) == "table" and db.charProfiles[scope] or nil
    local snap = type(name) == "string" and profiles[name] or nil
    if type(snap) ~= "table" and scope then
        snap = profiles.Default
    end
    if type(snap) ~= "table" then
        snap = db
    end
    return function(key)
        local v = snap[key]
        if v == nil then
            v = db[key]
        end
        return v
    end
end

-- Utility's bar ids -> bar keys: the three standard bars keep theirs, the first own bar becomes 4, any further one 1.
local function barMap(bars)
    local map, own = {}, nil
    for k, v in pairs(STANDARD) do
        map[k] = v
    end
    if type(bars) == "table" then
        for _, bar in ipairs(bars) do
            if type(bar) == "table" and type(bar.id) == "string" and not STANDARD[bar.id] then
                if not own then
                    own = bar
                    map[bar.id] = "4"
                else
                    map[bar.id] = "1"
                end
            end
        end
    end
    return map, own
end

local function adoptBar(n, bar)
    local base = ROOT .. "bars." .. RM.KEY[n] .. "."
    if type(bar.size) == "number" then
        setDefault(base .. "size", math.max(16, math.min(64, math.floor(bar.size + 0.5))))
    end
    if GROWTH[bar.grow] then
        setDefault(base .. "growth", bar.grow)
    end
    if type(bar.countdown) == "boolean" then
        setDefault(base .. "showCountdown", bar.countdown)
    end
end

local ITEM_FIELDS = { "point", "anchor", "x", "y", "hidden" }

-- The place of a Utility bar in every layout becomes the place of its reminder bar, where that one has none yet.
local function adoptPlaces(map)
    local layouts = DB.profile and DB.profile.layouts
    if type(layouts) ~= "table" then
        return
    end
    local names = {}
    for name in pairs(layouts) do
        names[#names + 1] = name
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local items = type(layouts[name]) == "table" and layouts[name].items
        if type(items) == "table" then
            for id, key in pairs(map) do
                local ext = items["ext_utility_" .. id]
                local n = RM.BarIndex(key)
                -- an own bar beyond the fourth has no place of its own
                local mine = n and (STANDARD[id] or key == "4")
                if mine and type(ext) == "table" and items["reminders" .. n] == nil then
                    local copy, any = {}, false
                    for _, field in ipairs(ITEM_FIELDS) do
                        if ext[field] ~= nil then
                            copy[field], any = ext[field], true
                        end
                    end
                    if any then
                        DB.Set("layouts." .. name .. ".items.reminders" .. n, copy)
                    end
                end
            end
        end
    end
end

local function adoptUtilityProfile(db, scope)
    local get = utilityValues(db, scope)
    for _, pair in ipairs({ { "buffGroup", "group" }, { "buffMounted", "mounted" }, { "buffResting", "resting" } }) do
        local v = get(pair[1])
        if type(v) == "boolean" then
            setDefault(ROOT .. pair[2], v)
        end
    end
    local bars = get("warnBars")
    local map, own = barMap(bars)
    if type(bars) == "table" then
        for _, bar in ipairs(bars) do
            if type(bar) == "table" and STANDARD[bar.id] then
                adoptBar(RM.BarIndex(STANDARD[bar.id]), bar)
            end
        end
    end
    local onOwn = false
    local rows = get("reminders")
    local class = playerClass()
    if type(rows) == "table" then
        for key, row in pairs(rows) do
            local rec = type(key) == "string" and type(row) == "table" and anyRecord(key, class) or nil
            if rec then
                local bar = nil
                if type(row.bar) == "string" then
                    bar = map[row.bar] or "1"
                end
                if bar == "4" then
                    onOwn = true
                end
                mergeEntry(rec, row.on, bar, row.warn)
            end
        end
    end
    -- the own bar takes its name and look along when entries moved onto it
    if own and onOwn then
        setDefault(ROOT .. "bars.4.enabled", true)
        if type(own.name) == "string" and own.name ~= "" and own.name ~= own.id then
            setDefault(ROOT .. "bars.4.title", own.name)
        end
        adoptBar(4, own)
    end
    adoptPlaces(map)
end

local function adoptUtilityChar(db, scope)
    local data = scope and type(db.charData) == "table" and db.charData[scope]
    local list = type(data) == "table" and data.consumables
    if type(list) ~= "table" then
        return
    end
    local changed = false
    for key, v in pairs(list) do
        if v == true and type(key) == "string" and RM.MarkUsed(key) then
            changed = true
        end
    end
    if changed then
        E.Fire("ZUI_REMINDERS_USED")
    end
end

-- Run ------------------------------------------------------------------------------------------------------------------------------

function Adopt.Run()
    local name = DB.profileName
    if type(name) ~= "string" or name == DB.hiddenProfile or not DB.profile then
        return
    end
    if type(DB.global) ~= "table" then
        return
    end
    prune()
    if not marked(name, "ui") and adoptOldUI() then
        mark(name, "ui")
    end
    local db = utilityDB()
    if not db then
        return
    end
    local scope = utilityScope(db)
    if not marked(name, "utility") then
        mark(name, "utility")
        adoptUtilityProfile(db, scope)
    end
    local adopted = RM.CharStore().adopted
    if not adopted.utility then
        adopted.utility = true
        adoptUtilityChar(db, scope)
    end
end

local function run()
    local ok, err = pcall(Adopt.Run)
    if not ok then
        C.LogFailure("reminders.adopt", err)
    end
end

E.On("ZUI_PROFILE_CHANGED", run, "reminders.adopt")
