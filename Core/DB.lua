local ADDON, ns = ...

local E = ns.E
local DB = { defaults = {}, open = {}, profileName = "Default" }
ns.DB = DB

local DEFAULT_PROFILE = "Default"
local MAX_NAME = 32
-- The profile of the "measure without modules" comparison (Core/Perf.lua): every module switch off, never listed.
local HIDDEN_PROFILE = "~Messung ohne Module"
DB.hiddenProfile = HIDDEN_PROFILE
local MAX_RUNS = 6
local ROLES = { TANK = true, HEALER = true, DAMAGER = true }
local RUN_FIELDS = { label = "string", time = "number", seconds = "number", fpsAvg = "number", fpsMin = "number",
    cpuMsPerSec = "number", memStart = "number", memEnd = "number", clientMs = "number",
    -- since issue #41 (older runs lack them and stay as history): module state, profiler throughout, comparison id,
    -- situation, the player's profile and the addon version of the run
    mode = "string", complete = "boolean", pair = "string", situation = "string", profile = "string", version = "string" }
local RUN_MODES = { with = true, without = true }
local MAX_RUN_TEXT = 96

-- Table helpers ---------------------------------------------------------------------

local function deepCopy(v)
    if type(v) ~= "table" then
        return v
    end
    local out = {}
    for key, value in pairs(v) do
        out[key] = deepCopy(value)
    end
    return out
end

local function deepEqual(a, b)
    if type(a) ~= type(b) then
        return false
    end
    if type(a) ~= "table" then
        return a == b
    end
    for key, value in pairs(a) do
        if not deepEqual(value, b[key]) then
            return false
        end
    end
    for key in pairs(b) do
        if a[key] == nil then
            return false
        end
    end
    return true
end

local function isArray(t)
    local count = 0
    for _ in pairs(t) do
        count = count + 1
    end
    return count == #t
end

-- Arrays (colours, lists) are leaf values: replaced as a whole, never merged.
local function isLeaf(default)
    return type(default) == "table" and next(default) ~= nil and isArray(default)
end

local function isColor(default)
    local n = #default
    if n < 3 or n > 4 then
        return false
    end
    for i = 1, n do
        if type(default[i]) ~= "number" then
            return false
        end
    end
    return true
end

local function split(path)
    local keys = {}
    if path and path ~= "" then
        for part in string.gmatch(path, "[^%.]+") do
            keys[#keys + 1] = part
        end
    end
    return keys
end

local function join(base, key)
    if base == "" then
        return key
    end
    return base .. "." .. key
end

local function mergeInto(dst, src)
    for key, value in pairs(src) do
        if type(value) == "table" and type(dst[key]) == "table" and not isLeaf(value) then
            mergeInto(dst[key], value)
        else
            dst[key] = deepCopy(value)
        end
    end
end

function DB.RegisterDefaults(path, tbl)
    local keys = split(path)
    if #keys == 0 then
        mergeInto(DB.defaults, tbl)
        return
    end
    local node = DB.defaults
    for i = 1, #keys - 1 do
        if type(node[keys[i]]) ~= "table" then
            node[keys[i]] = {}
        end
        node = node[keys[i]]
    end
    local last = keys[#keys]
    if type(tbl) == "table" and type(node[last]) == "table" and not isLeaf(tbl) then
        mergeInto(node[last], tbl)
    else
        node[last] = deepCopy(tbl)
    end
end

-- A free-form map below `path` (for example the layouts): not merged with defaults,
-- passed through `validator(value) -> sanitized` on load and on every write.
function DB.RegisterOpen(path, validator)
    DB.open[path] = { validator = validator }
    DB.RegisterDefaults(path, {})
end

DB.RegisterDefaults("general", { perfProfile = "balanced", animLevel = 2, reduceMotion = false, sizeStep = 2,
    hudAspect = "16:9", contrast = "standard", colorVision = "none" })
DB.RegisterDefaults("activeLayout", "Default")
DB.RegisterDefaults("auto", { enabled = false, solo = "", party = "", dungeon = "", raid = "", pvp = "",
    roles = { -- optional overrides per role; "" = as for all roles. `all` is the layout of the whole role (every situation)
        TANK = { all = "", solo = "", party = "", dungeon = "", raid = "", pvp = "" },
        HEALER = { all = "", solo = "", party = "", dungeon = "", raid = "", pvp = "" },
        DAMAGER = { all = "", solo = "", party = "", dungeon = "", raid = "", pvp = "" },
    } })

-- Sanitizing ---------------------------------------------------------------------------

local function bounds(path)
    local fixed = ns.Bounds and ns.Bounds[path]
    if fixed then
        return fixed[1], fixed[2]
    end
    local schema = ns.Schema
    if schema and schema.Bounds then
        return schema.Bounds(path)
    end
end

local function clamp(path, value)
    local lo, hi = bounds(path)
    if type(lo) == "number" and value < lo then
        return lo
    end
    if type(hi) == "number" and value > hi then
        return hi
    end
    return value
end

local function validArray(value, default, path)
    if not isArray(value) then
        return false
    end
    if isColor(default) then
        if #value < 3 or #value > 4 then
            return false
        end
        for i = 1, #value do
            local v = value[i]
            if type(v) ~= "number" or v ~= v or v < 0 or v > 1 then
                return false
            end
        end
        return true
    end
    local kind = type(default[1])
    for i = 1, #value do
        if type(value[i]) ~= kind then
            return false
        end
    end
    return #value <= 256
end

-- Returns the sparse override (nil when it equals the default or is invalid) and
-- whether the value was acceptable.
local function cleanSparse(value, default, path)
    local open = DB.open[path]
    if open then
        if type(value) ~= "table" then
            return nil, false
        end
        local out = deepCopy(value)
        if open.validator then
            out = open.validator(out)
        end
        if type(out) ~= "table" or next(out) == nil then
            return nil, type(out) == "table"
        end
        return out, true
    end
    if type(default) == "table" then
        if type(value) ~= "table" then
            return nil, false
        end
        if isLeaf(default) then
            if not validArray(value, default, path) then
                return nil, false
            end
            if deepEqual(value, default) then
                return nil, true
            end
            return deepCopy(value), true
        end
        local out
        for key, v in pairs(value) do
            local d
            if type(key) == "string" then
                d = default[key] -- may legitimately be false
            end
            if d ~= nil then
                local sub = cleanSparse(v, d, join(path, key))
                if sub ~= nil then
                    out = out or {}
                    out[key] = sub
                end
            end
        end
        return out, true
    end
    if type(value) ~= type(default) then
        return nil, false
    end
    if type(value) == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            return nil, false
        end
        value = clamp(path, value)
    end
    if value == default then
        return nil, true
    end
    return value, true
end

local function overlay(dst, src, def)
    for key, value in pairs(src) do
        local d = def and def[key]
        if type(value) == "table" and type(dst[key]) == "table" and not isLeaf(d) then
            overlay(dst[key], value, d)
        else
            dst[key] = deepCopy(value)
        end
    end
end

local function build(saved)
    local profile = deepCopy(DB.defaults)
    if saved then
        overlay(profile, saved, DB.defaults)
    end
    return profile
end

local function cleanRuns(list)
    local out = {}
    if type(list) ~= "table" then
        return out
    end
    for i = 1, #list do
        if type(list[i]) == "table" and #out < MAX_RUNS then
            local run = {}
            for field, kind in pairs(RUN_FIELDS) do
                local value = list[i][field]
                if type(value) == kind and (kind ~= "string" or field == "label" or #value <= MAX_RUN_TEXT) then
                    run[field] = value
                end
            end
            if run.mode and not RUN_MODES[run.mode] then
                run.mode = nil
            end
            out[#out + 1] = run
        end
    end
    return out
end

local function validName(name)
    if type(name) ~= "string" then
        return nil, ns.L("Der Profilname fehlt.", "The profile name is missing.")
    end
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" or #name > MAX_NAME or name:find("%c") then
        return nil, ns.L("Ungültiger Profilname.", "Invalid profile name.")
    end
    return name
end

-- A name the player may type: the reserved name of the hidden profile is not available.
local function userName(name)
    local clean, err = validName(name)
    if clean == HIDDEN_PROFILE then
        return nil, ns.L("Ungültiger Profilname.", "Invalid profile name.")
    end
    return clean, err
end

-- Load-time validation --------------------------------------------------------------------

-- What a character stores for the notifications (Modules/Cooldowns/Watch.lua): the measured cooldown durations per
-- talent tree, `{ seq = n, dur = { [tree] = { [spellID] = record } } }`. Only numbers, the flag and the short list of
-- observations survive a load; anything else is dropped.
local RECORD_NUMBERS = { "conf", "short", "changes", "at" }

-- The client settings the damage text module changed for this character: { [cvar name] = original value }. Strings only.
local function cleanCvarOriginals(saved)
    if type(saved) ~= "table" then
        return nil
    end
    local out
    for name, value in pairs(saved) do
        if type(name) == "string" and type(value) == "string" then
            out = out or {}
            out[name] = value
        end
    end
    return out
end

local function cleanCharNotify(saved)
    if type(saved) ~= "table" or type(saved.dur) ~= "table" then
        return nil
    end
    local out = { seq = type(saved.seq) == "number" and saved.seq or 0, dur = {} }
    for tree, records in pairs(saved.dur) do
        if (type(tree) == "number" or type(tree) == "string") and type(records) == "table" then
            local kept = {}
            for id, rec in pairs(records) do
                if type(id) == "number" and type(rec) == "table" then
                    local clean = { obs = {} }
                    if type(rec.obs) == "table" then
                        for i = 1, 3 do
                            if type(rec.obs[i]) == "number" then
                                clean.obs[#clean.obs + 1] = rec.obs[i]
                            end
                        end
                    end
                    for _, field in ipairs(RECORD_NUMBERS) do
                        if type(rec[field]) == "number" then
                            clean[field] = rec[field]
                        end
                    end
                    clean.variable = rec.variable == true or nil
                    kept[id] = clean
                end
            end
            out.dur[tree] = kept
        end
    end
    return out
end

local function serverNow()
    return type(GetServerTime) == "function" and GetServerTime() or time()
end

-- A number from an API that may be missing or raise.
local function plainNumber(fn, ...)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, ...)
    if ok and type(value) == "number" and value == value then
        return value
    end
    return nil
end

function DB.Validate()
    local db = ZenialUIDB
    if type(db) ~= "table" then
        db = {}
        ZenialUIDB = db
    end
    if type(db.schema) ~= "number" then
        db.schema = 1
    end
    if type(db.global) ~= "table" then
        db.global = {}
    end
    db.global.perfRuns = cleanRuns(db.global.perfRuns)
    -- the value the client's damage meter CVar had before the damage meter module switched it off (account-wide like the
    -- CVar; Modules/DamageMeter/Module.lua puts it back)
    if type(db.global.damageMeterCvarOriginal) ~= "string" then
        db.global.damageMeterCvarOriginal = nil
    end
    local withoutSaved = db.global.perfWithout
    if type(db.probe) ~= "table" then
        db.probe = {}
    end
    db.probe.ui = nil -- the earlier measurement of the scroll passes (UI-B-06); the saved variables exist here
    if type(db.profiles) ~= "table" then
        db.profiles = {}
    end
    local profiles = {}
    for name, saved in pairs(db.profiles) do
        if type(name) == "string" and validName(name) == name then
            profiles[name] = cleanSparse(saved, DB.defaults, "") or {}
        end
    end
    profiles[DEFAULT_PROFILE] = profiles[DEFAULT_PROFILE] or {}
    db.profiles = profiles
    if type(db.chars) ~= "table" then
        db.chars = {}
    end
    local chars = {}
    for key, char in pairs(db.chars) do
        if type(key) == "string" and type(char) == "table" then
            chars[key] = {
                profile = profiles[char.profile] and char.profile or DEFAULT_PROFILE,
                setupDone = char.setupDone == true,
                role = ROLES[char.role] and char.role or nil,
                notify = cleanCharNotify(char.notify),
                -- learned DoT ticks (Modules/DotForecast/Learn.lua sanitises the table on first access)
                dots = type(char.dots) == "table" and char.dots or nil,
                -- client settings the damage text module overwrote (Modules/DamageText/CVars.lua), put back when it is switched off
                cvarOriginals = cleanCvarOriginals(char.cvarOriginals),
                -- loot roll history, window position and the /reload snapshot (Modules/LootRoll; the model repairs the lists on use)
                lootRoll = type(char.lootRoll) == "table" and char.lootRoll or nil,
                -- quests the quest tracker added by itself and those the player took off by hand (Modules/Skins/TrackerAuto.lua)
                trackerAuto = type(char.trackerAuto) == "table" and char.trackerAuto or nil,
                -- radial menu rings per character (Modules/Radial/Store.lua repairs the table on access)
                radial = type(char.radial) == "table" and char.radial or nil,
                -- reminders: consumables used once and the adoption mark (Modules/Reminders repairs the table on access)
                reminders = type(char.reminders) == "table" and char.reminders or nil,
                -- last login of this character (server time); a record without one gets "now" (see DB.Expire)
                seen = type(char.seen) == "number" and char.seen == char.seen and char.seen or serverNow(),
            }
        end
    end
    db.chars = chars
    -- the records of the comparison measurement, one per character (Core/Perf.lua): kept only while that character still
    -- exists and still uses the hidden profile
    local without = {}
    if type(withoutSaved) == "table" then
        for key, rec in pairs(withoutSaved) do
            if type(key) == "string" and type(rec) == "table" and type(rec.profile) == "string" and chars[key]
                and chars[key].profile == HIDDEN_PROFILE then
                without[key] = { profile = rec.profile, pending = rec.pending == true, done = rec.done == true,
                    started = type(rec.started) == "number" and rec.started or 0 }
            end
        end
    end
    db.global.perfWithout = without
    DB.global = db.global
    DB.profileName = DEFAULT_PROFILE
    DB.profile = build(profiles[DEFAULT_PROFILE])
end

-- A non-empty string from an API that may be missing, raise or return "" (Forever hotfix: realm names are empty).
local function plainString(fn, ...)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, ...)
    if ok and type(value) == "string" and value ~= "" then
        return value
    end
    return nil
end

local function realmName()
    return plainString(GetNormalizedRealmName) or plainString(GetRealmName)
end

-- The game mode (Forever: PvE, PvP, ...) names the world while the realm names are empty. Same API and range check as
-- ZENIAL Community (CommunityDirectory.lua), read here on its own: ZENIAL UI works without Community.
local function gameMode()
    local rules = _G.C_GameRules
    local id = type(rules) == "table" and plainNumber(rules.GetCurrentGameModeRecordID)
    return id and id >= 1 and id <= 1000000 and id == math.floor(id) and id or nil
end

-- The realm learned for the game mode of this session (DB.Resolve learns it at every login with a known realm).
local function learnedRealm(db)
    local mode = gameMode()
    local map = mode and type(db.global.worldRealms) == "table" and db.global.worldRealms or nil
    local realm = map and map[mode]
    return type(realm) == "string" and realm ~= "" and realm or nil
end

-- Names never contain "-": a key without one (or a GUID key) was created while no realm was known.
local function realmless(key)
    return string.sub(key, 1, 5) == "guid:" or not string.find(key, "-", 1, true)
end

-- Moves the record created without a realm onto the key with the realm. The record that is merged away is copied to
-- global.charBackups first. An existing record of the target key stays as it is (it is the older, established one).
local function mergeRecord(db, from, to)
    local chars = db.chars
    if from == to or type(chars[from]) ~= "table" then
        return
    end
    if type(db.global.charBackups) ~= "table" then
        db.global.charBackups = {}
    end
    if db.global.charBackups[from] == nil then
        db.global.charBackups[from] = deepCopy(chars[from])
    end
    if chars[to] == nil then
        chars[to] = chars[from]
    end
    chars[from] = nil
    -- the record of the comparison measurement (Core/Perf.lua) follows its character; an existing target record stays
    local without = db.global.perfWithout
    if type(without) == "table" and without[from] ~= nil then
        if without[to] == nil then
            without[to] = without[from]
        end
        without[from] = nil
    end
end

-- A record of an earlier version under the plain name (the old fallback key) that no other character claims: this
-- character without a remembered key keeps it. A "Name-Realm" record is never adopted without a realm.
local function unclaimed(db, keys, guid, ...)
    for i = 1, select("#", ...) do
        local candidate = select(i, ...)
        if type(candidate) == "string" and realmless(candidate) and type(db.chars[candidate]) == "table" then
            local claimed = false
            for other, key in pairs(keys) do
                if key == candidate and other ~= guid then
                    claimed = true
                end
            end
            if not claimed then
                return candidate
            end
        end
    end
    return nil
end

-- The one "Name-Realm" record of this first name that no other GUID claims (the 1.2.1 behaviour for players without
-- ZENIAL Community, whose realm names are blank and who never had a remembered key). Used for the session only.
local function sessionAdopt(db, keys, guid, ...)
    for i = 1, select("#", ...) do
        local prefix = select(i, ...) .. "-"
        local found, count = nil, 0
        for key in pairs(db.chars) do
            if string.sub(key, 1, #prefix) == prefix and #key > #prefix then
                found, count = key, count + 1
            end
        end
        if count > 0 then
            if count == 1 then
                for other, claimed in pairs(keys) do
                    if claimed == found and other ~= guid then
                        return nil
                    end
                end
                return found
            end
            return nil
        end
    end
    return nil
end

-- The key of the saved record. With a realm it is "Name-Realm" as always. While the game gives no realm, the realm comes
-- from the key last used by this character (by its GUID) when that has a realm, else from ZENIAL Community (same GUID),
-- else from the game mode (learned at an earlier login), and nothing is guessed: a character whose realm stays unknown
-- gets a key of its GUID. A record created without a realm moves to the "Name-Realm" key once the realm is known.
-- `remember` (DB.Resolve only) stores the key by GUID and does the merge; without it nothing is written (DB.Peek).
local function charKey(remember)
    local name = plainString(UnitName, "player") or "Unknown"
    local full = plainString(GetUnitName, "player", true) or name
    local guid = plainString(UnitGUID, "player")
    local db = ZenialUIDB
    local keys = type(db.global.charKeys) == "table" and db.global.charKeys or {}
    local remembered = guid and keys[guid]
    if type(remembered) ~= "string" or remembered == "" then
        remembered = nil
    end
    local realm = realmName()
    local key, sessionOnly
    if realm then
        key = name .. "-" .. realm
    elseif remembered and not realmless(remembered) then
        key = remembered
    else
        -- ZENIAL Community keeps the realm of each character (by full name) from before the realm names went blank.
        -- Its answer counts only for this very character (same GUID).
        local communityRealm, communityKnows
        pcall(function()
            local me = type(ZenialCommunity) == "table" and ZenialCommunity.me
            if type(me) == "table" and guid and me.guid == guid and type(me.realm) == "string" then
                communityKnows = true
                if me.realm ~= "" then
                    communityRealm = me.realm
                end
            end
        end)
        realm = communityRealm and (communityRealm:gsub("%s", "")) or learnedRealm(db)
        if realm then
            key = name .. "-" .. realm
        else
            key = remembered or unclaimed(db, keys, guid, full, name)
            if not key and not communityKnows then
                -- a match by first name is a guess: used for this session, never remembered
                key = sessionAdopt(db, keys, guid, full, name)
                sessionOnly = key ~= nil
            end
            key = key or (guid and ("guid:" .. guid)) or full
        end
    end
    if remember then
        if guid then
            if remembered and remembered ~= key and realmless(remembered) and not realmless(key) then
                mergeRecord(db, remembered, key)
            end
            if not sessionOnly then
                keys[guid] = key
                db.global.charKeys = keys
            end
        end
    elseif remembered and remembered ~= key and realmless(remembered) and not realmless(key) and db.chars[remembered]
        and not db.chars[key] then
        key = remembered -- read only: the merge happens at DB.Resolve
    end
    return key
end

local function activate(name)
    DB.profileName = name
    DB.profile = build(ZenialUIDB.profiles[name])
    if DB.Adjust then
        DB.Adjust.Rebuild() -- the effective values: the adjustments of the active situation and role on top
    end
end

-- Records of other characters expire after 180 days without a login, with their global.charKeys entries (mirrors
-- ZENIAL Community, PublicLFGContact.lua). Kept always: the current character, and a record with radial menu rings that
-- hold entries or quests taken off the tracker by hand (the player made them on purpose, so age does not remove them). Never in combat. Returns the count.
DB.EXPIRE_AFTER = 180 * 86400

local function hasRadialEntries(char)
    local rings = type(char.radial) == "table" and char.radial.rings
    if type(rings) ~= "table" then
        return false
    end
    for _, ring in pairs(rings) do
        if type(ring) == "table" and type(ring.entries) == "table" and next(ring.entries) ~= nil then
            return true
        end
    end
    return false
end

local function hasTrackerOff(char)
    local auto = char.trackerAuto
    return type(auto) == "table" and type(auto.off) == "table" and next(auto.off) ~= nil
end

function DB.Expire(keep)
    local db = ZenialUIDB
    if (ns.C and ns.C.inCombat and ns.C.inCombat()) or type(db) ~= "table" or type(db.chars) ~= "table" then
        return 0
    end
    local cutoff = serverNow() - DB.EXPIRE_AFTER
    local removed, count = {}, 0
    for key, char in pairs(db.chars) do
        if key ~= keep and type(char.seen) == "number" and char.seen < cutoff and not hasRadialEntries(char)
            and not hasTrackerOff(char) then
            removed[key] = true
        end
    end
    for key in pairs(removed) do
        db.chars[key] = nil
        count = count + 1
    end
    local keys = db.global and db.global.charKeys
    if count > 0 and type(keys) == "table" then
        for guid, key in pairs(keys) do
            if removed[key] then
                keys[guid] = nil
            end
        end
    end
    return count
end

function DB.Resolve()
    local db = ZenialUIDB
    DB.charKey = charKey(true)
    -- the realm of the game mode, learned at every login that knows the realm (used while the realm names are empty)
    local mode, realm = gameMode(), realmName()
    if mode and realm then
        if type(db.global.worldRealms) ~= "table" then
            db.global.worldRealms = {}
        end
        db.global.worldRealms[mode] = realm
    end
    local char = db.chars[DB.charKey]
    if not char then
        char = { profile = DEFAULT_PROFILE, setupDone = false }
        db.chars[DB.charKey] = char
    end
    char.seen = serverNow()
    DB.Expire(DB.charKey)
    if not db.profiles[char.profile] then
        char.profile = DEFAULT_PROFILE
    end
    activate(char.profile)
    -- activate builds a new DB.profile table, and the design layer (theme, pixel root) was set up from the
    -- one that Validate built: consumers re-fetch on this message.
    E.Fire("ZUI_PROFILE_CHANGED", char.profile)
end

-- The saved record of this character and the saved overrides of its profile, read straight from the saved variables: usable
-- from ADDON_LOADED on, before Validate and Resolve ran (the damage text module needs its font setting that early). Nothing is
-- built or changed except the key bookkeeping that Resolve does as well. Returns nil, nil when nothing usable is saved yet.
function DB.Peek()
    local db = _G.ZenialUIDB
    if type(db) ~= "table" or type(db.global) ~= "table" or type(db.chars) ~= "table" or type(db.profiles) ~= "table" then
        return nil, nil
    end
    local ok, key = pcall(charKey, false)
    local char = ok and db.chars[key]
    if type(char) ~= "table" then
        return nil, nil
    end
    local profile = type(char.profile) == "string" and db.profiles[char.profile] or db.profiles[DEFAULT_PROFILE]
    return char, type(profile) == "table" and profile or nil
end

function DB.Char()
    if DB.charKey and ZenialUIDB.chars[DB.charKey] then
        return ZenialUIDB.chars[DB.charKey]
    end
    DB.fallbackChar = DB.fallbackChar or { profile = DEFAULT_PROFILE, setupDone = false }
    return DB.fallbackChar
end

-- Paths -------------------------------------------------------------------------------------

local function defaultAt(keys)
    local node = DB.defaults
    for i = 1, #keys do
        if type(node) ~= "table" then
            return nil
        end
        node = node[keys[i]]
    end
    return node
end

-- Index of the key that ends an open map along this path, if any.
local function openIndex(keys)
    local path = ""
    for i = 1, #keys do
        path = join(path, keys[i])
        if DB.open[path] then
            return i, path
        end
    end
end

local function savedRoot()
    return ZenialUIDB.profiles[DB.profileName]
end

local function getIn(root, keys)
    local node = root
    for i = 1, #keys do
        if type(node) ~= "table" then
            return nil
        end
        node = node[keys[i]]
    end
    return node
end

local function setIn(root, keys, value)
    local node = root
    for i = 1, #keys - 1 do
        if type(node[keys[i]]) ~= "table" then
            node[keys[i]] = {}
        end
        node = node[keys[i]]
    end
    node[keys[#keys]] = value
end

-- Writes (or removes) a sparse override and prunes sub-tables left empty.
local function setSaved(keys, value)
    local root = savedRoot()
    if value ~= nil then
        setIn(root, keys, value)
        return
    end
    local chain, node = { root }, root
    for i = 1, #keys - 1 do
        node = type(node) == "table" and node[keys[i]] or nil
        chain[#chain + 1] = node
        if node == nil then
            return
        end
    end
    if type(node) ~= "table" then
        return
    end
    node[keys[#keys]] = nil
    for i = #chain, 2, -1 do
        if next(chain[i]) ~= nil then
            break
        end
        chain[i - 1][keys[i - 1]] = nil
    end
end

-- The helpers of Core/Adjust.lua (which loads after Situation.lua and works on the same tables).
DB.util = { deepCopy = deepCopy, deepEqual = deepEqual, split = split, getIn = getIn, setIn = setIn, defaultAt = defaultAt,
    openIndex = openIndex, savedRoot = savedRoot, isLeaf = isLeaf, isColor = isColor, validArray = validArray, clamp = clamp }

function DB.Get(path)
    return getIn(DB.profile, split(path))
end

-- The value without any adjustment of a role or situation: the setting of the profile, else the default. A table
-- (not a colour or list) is built from the default and the saved part, so it is a fresh copy; so is every other table.
function DB.Base(path)
    local keys = split(path)
    local default = defaultAt(keys)
    local root = savedRoot()
    local saved = root and getIn(root, keys)
    if type(default) == "table" and not isLeaf(default) then
        local out = deepCopy(default)
        if type(saved) == "table" then
            overlay(out, saved, default)
        end
        return out
    end
    if saved ~= nil then
        return deepCopy(saved)
    end
    return deepCopy(default)
end

function DB.IsDefault(path)
    return getIn(savedRoot(), split(path)) == nil
end

local function fireSetting(path)
    E.Fire("ZUI_SETTING_CHANGED", path)
end

local function setOpen(keys, rootIndex, value)
    local rootKeys = {}
    for i = 1, rootIndex do
        rootKeys[i] = keys[i]
    end
    local rootPath = table.concat(rootKeys, ".")
    local root = deepCopy(getIn(savedRoot(), rootKeys) or {})
    if rootIndex == #keys then
        root = value
    else
        local rest = {}
        for i = rootIndex + 1, #keys do
            rest[#rest + 1] = keys[i]
        end
        if value == nil then
            local parent = getIn(root, { unpack(rest, 1, #rest - 1) })
            if type(parent) == "table" then
                parent[rest[#rest]] = nil
            end
        else
            setIn(root, rest, deepCopy(value))
        end
    end
    local clean = type(root) == "table" and cleanSparse(root, nil, rootPath) or nil
    setSaved(rootKeys, clean)
    setIn(DB.profile, rootKeys, deepCopy(clean or {}))
end

function DB.Set(path, value)
    if not DB.profile then
        return false
    end
    local keys = split(path)
    if #keys == 0 or keys[1] == "adjust" then
        return false -- the adjustments are written through DB.Adjust.Set
    end
    local rootIndex = openIndex(keys)
    if rootIndex then
        if rootIndex == #keys and type(value) ~= "table" then
            return false, "type"
        end
        setOpen(keys, rootIndex, value)
        fireSetting(path)
        return true
    end
    local default = defaultAt(keys)
    if default == nil then
        return false, "unknown"
    end
    local sparse, valid = cleanSparse(value, default, path)
    if not valid then
        return false, "type"
    end
    local complete
    if type(default) == "table" then
        complete = deepCopy(default)
        if sparse ~= nil then
            overlay(complete, sparse, default)
        end
    else
        complete = type(value) == "number" and clamp(path, value) or value
    end
    setIn(DB.profile, keys, complete)
    setSaved(keys, sparse)
    if DB.Adjust then
        DB.Adjust.Keep(path) -- a lane that overrides the path (or one below it) keeps its value
    end
    fireSetting(path)
    return true
end

function DB.Reset(path)
    local keys = split(path)
    if #keys == 0 or not DB.profile or keys[1] == "adjust" then
        return false
    end
    local rootIndex = openIndex(keys)
    if rootIndex then
        setOpen(keys, rootIndex, rootIndex == #keys and {} or nil)
        fireSetting(path)
        return true
    end
    local default = defaultAt(keys)
    if default == nil then
        return false, "unknown"
    end
    setIn(DB.profile, keys, deepCopy(default))
    setSaved(keys, nil)
    if DB.Adjust then
        DB.Adjust.Keep(path)
    end
    fireSetting(path)
    return true
end

-- Profiles ------------------------------------------------------------------------------------

function DB.Profiles()
    local names = {}
    for name in pairs(ZenialUIDB.profiles) do
        if name ~= HIDDEN_PROFILE then
            names[#names + 1] = name
        end
    end
    table.sort(names)
    return names
end

-- How many characters use the profile; the profile page and the setup assistant show the same number.
function DB.UsedBy(name)
    local count = 0
    for _, char in pairs(ZenialUIDB.chars) do
        if char.profile == name then
            count = count + 1
        end
    end
    return count
end

-- The profiles of the other characters that finished the setup (existing ones only, as DB.SetProfile needs them),
-- the most used first. The new character offers them instead of setting up from scratch.
function DB.SetUpProfiles()
    local seen, names = {}, {}
    for key, char in pairs(ZenialUIDB.chars) do
        local name = char.profile
        if key ~= DB.charKey and char.setupDone == true and not seen[name] and ZenialUIDB.profiles[name]
            and name ~= HIDDEN_PROFILE then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    local counts = {}
    for _, name in ipairs(names) do
        counts[name] = DB.UsedBy(name)
    end
    table.sort(names, function(a, b)
        if counts[a] ~= counts[b] then
            return counts[a] > counts[b]
        end
        return a < b
    end)
    return names
end

-- The hidden profile of the comparison measurement, built anew as a copy of profile `from` with every module switch off.
-- `ids` are the module ids. It is not listed and cannot be renamed, deleted, exported or imported.
function DB.PrepareHiddenProfile(ids, from)
    local copy = ZenialUIDB.profiles[from] and deepCopy(ZenialUIDB.profiles[from]) or {}
    if type(copy.modules) ~= "table" then
        copy.modules = {}
    end
    for _, id in ipairs(ids) do
        if type(copy.modules[id]) ~= "table" then
            copy.modules[id] = {}
        end
        copy.modules[id].enabled = false
    end
    ZenialUIDB.profiles[HIDDEN_PROFILE] = copy
    return HIDDEN_PROFILE
end

-- The record of the comparison measurement of this character (nil without one).
function DB.WithoutRecord()
    local map = ZenialUIDB and ZenialUIDB.global and ZenialUIDB.global.perfWithout
    return type(map) == "table" and DB.charKey and map[DB.charKey] or nil
end

function DB.SetWithoutRecord(rec)
    local global = ZenialUIDB.global
    if type(global.perfWithout) ~= "table" then
        global.perfWithout = {}
    end
    global.perfWithout[DB.charKey] = rec
end

function DB.SetProfile(name)
    if not ZenialUIDB.profiles[name] then
        return false, ns.L("Profil nicht gefunden.", "Profile not found.")
    end
    -- leaving the hidden profile by any way ends the comparison measurement of this character
    if DB.profileName == HIDDEN_PROFILE and name ~= HIDDEN_PROFILE and DB.WithoutRecord() then
        DB.SetWithoutRecord(nil)
    end
    DB.Char().profile = name
    activate(name)
    E.Fire("ZUI_PROFILE_CHANGED", name)
    return true
end

-- `copy` (a copy of the saved profile `name`) without the layout of a running layout trial (Presets.Trial, marked in
-- global.presetTrial): a copy or an export points to the layout that applies without the trial. The hold of the trial lives
-- only in the session and is never part of the saved profile.
local function withoutTrial(name, copy)
    local trial = ZenialUIDB.global and ZenialUIDB.global.presetTrial
    if type(trial) ~= "table" or trial.profile ~= name or type(trial.name) ~= "string" or type(copy) ~= "table" then
        return copy
    end
    if type(copy.layouts) == "table" then
        copy.layouts[trial.name] = nil
    end
    if copy.activeLayout == trial.name then
        copy.activeLayout = nil
    end
    return copy
end

function DB.NewProfile(name, copyFrom)
    local clean, err = userName(name)
    if not clean then
        return false, err
    end
    if ZenialUIDB.profiles[clean] then
        return false, ns.L("Ein Profil mit diesem Namen existiert bereits.", "A profile with this name already exists.")
    end
    if copyFrom ~= nil and (copyFrom == HIDDEN_PROFILE or not ZenialUIDB.profiles[copyFrom]) then
        return false, ns.L("Profil nicht gefunden.", "Profile not found.")
    end
    ZenialUIDB.profiles[clean] = copyFrom and withoutTrial(copyFrom, deepCopy(ZenialUIDB.profiles[copyFrom])) or {}
    return true
end

function DB.DeleteProfile(name)
    if name == DEFAULT_PROFILE then
        return false, ns.L("Das Standardprofil kann nicht gelöscht werden.", "The default profile cannot be deleted.")
    end
    if name == HIDDEN_PROFILE or not ZenialUIDB.profiles[name] then
        return false, ns.L("Profil nicht gefunden.", "Profile not found.")
    end
    for _, char in pairs(ZenialUIDB.chars) do
        if char.profile == name then
            char.profile = DEFAULT_PROFILE
        end
    end
    local wasActive = DB.profileName == name
    ZenialUIDB.profiles[name] = nil
    -- the "client values taken over" marker of the damage text module belongs to the profile (Modules/DamageText/CVars.lua)
    local adopted = ZenialUIDB.global and ZenialUIDB.global.damageTextAdopted
    if type(adopted) == "table" then
        adopted[name] = nil
    end
    if wasActive then
        activate(DEFAULT_PROFILE)
        E.Fire("ZUI_PROFILE_CHANGED", DEFAULT_PROFILE)
    end
    return true
end

function DB.RenameProfile(old, new)
    if old == DEFAULT_PROFILE then
        return false, ns.L("Das Standardprofil kann nicht umbenannt werden.", "The default profile cannot be renamed.")
    end
    if old == HIDDEN_PROFILE or not ZenialUIDB.profiles[old] then
        return false, ns.L("Profil nicht gefunden.", "Profile not found.")
    end
    local clean, err = userName(new)
    if not clean then
        return false, err
    end
    if ZenialUIDB.profiles[clean] then
        return false, ns.L("Ein Profil mit diesem Namen existiert bereits.", "A profile with this name already exists.")
    end
    ZenialUIDB.profiles[clean] = ZenialUIDB.profiles[old]
    ZenialUIDB.profiles[old] = nil
    local adopted = ZenialUIDB.global and ZenialUIDB.global.damageTextAdopted
    if type(adopted) == "table" then
        adopted[clean], adopted[old] = adopted[old], nil
    end
    for _, char in pairs(ZenialUIDB.chars) do
        if char.profile == old then
            char.profile = clean
        end
    end
    for _, rec in pairs(ZenialUIDB.global.perfWithout or {}) do
        if rec.profile == old then
            rec.profile = clean
        end
    end
    -- a running layout trial (Presets.Trial) goes on under the new name of its profile
    local trial = ZenialUIDB.global.presetTrial
    if type(trial) == "table" and trial.profile == old then
        trial.profile = clean
    end
    if DB.profileName == old then
        DB.profileName = clean
        E.Fire("ZUI_PROFILE_CHANGED", clean)
    end
    return true
end

local EXPORT_TAG = 1

function DB.Export(name)
    name = name or DB.profileName
    local saved = name ~= HIDDEN_PROFILE and ZenialUIDB.profiles[name]
    if not saved then
        return nil, ns.L("Profil nicht gefunden.", "Profile not found.")
    end
    return ns.Serialize.Encode({ zui = EXPORT_TAG, name = name, profile = withoutTrial(name, deepCopy(saved)) })
end

-- The decoded export and the profile name it goes to (`name`, or the name stored in the text when `name` is nil).
local function importTarget(text, name)
    local data, err = ns.Serialize.Decode(text)
    if not data then
        return nil, err
    end
    if data.zui ~= EXPORT_TAG or type(data.profile) ~= "table" then
        return nil, ns.L("Das ist kein ZENIAL-UI-Profil.", "This is not a ZENIAL UI profile.")
    end
    local clean, nameErr = userName(name or data.name)
    if not clean then
        return nil, nameErr
    end
    return data, clean
end

-- `base` with the first free number appended ("Raid 2", "Raid 3", …), within the length limit of a profile name.
local function freeCopyName(base)
    for n = 2, 999 do
        local suffix = " " .. n
        local head = base:sub(1, MAX_NAME - #suffix)
        -- a cut in the middle of a multi-byte character drops that character
        local lead = head:find("[\192-\255][\128-\191]*$")
        if lead then
            local b = head:byte(lead)
            local need = b >= 240 and 4 or b >= 224 and 3 or 2
            if #head - lead + 1 < need then
                head = head:sub(1, lead - 1)
            end
        end
        local candidate = userName(head:gsub("%s+$", "") .. suffix)
        if candidate and not ZenialUIDB.profiles[candidate] then
            return candidate
        end
    end
    return nil
end

-- What an import of `text` to `name` would do, without writing: nil and the error, or { name = the resolved profile
-- name, exists, active (the profile of this character), users (DB.UsedBy), copy = a free numbered name for
-- "import as a copy" }. The profile page shows it before anything is replaced.
function DB.ImportInfo(text, name)
    local data, clean = importTarget(text, name)
    if not data then
        return nil, clean
    end
    local exists = ZenialUIDB.profiles[clean] ~= nil
    return { name = clean, exists = exists, active = exists and clean == DB.profileName, users = DB.UsedBy(clean),
        copy = exists and freeCopyName(clean) or clean }
end

-- Returns true, the profile name and what the import left out ({ dropped, orphaned } of Layout.ImportCheck), or false, message.
-- Never replaces an existing profile unless `overwrite` is the resolved profile name itself (DB.ImportInfo(text,
-- name).name): a confirmation belongs to one target, not to a switch.
function DB.Import(text, name, overwrite)
    local data, clean = importTarget(text, name)
    if not data then
        return false, clean
    end
    if ZenialUIDB.profiles[clean] and overwrite ~= clean then
        return false, ns.L("Ein Profil mit diesem Namen existiert bereits.", "A profile with this name already exists.")
    end
    -- layouts the layout code leaves out (invalid name, over the limit) are named to the caller; entries of `auto` on
    -- them are set to "use the default" here instead of staying orphaned (Layout.CleanImport)
    local left = ns.Layout and ns.Layout.CleanImport and ns.Layout.CleanImport(data.profile) or nil
    ZenialUIDB.profiles[clean] = cleanSparse(data.profile, DB.defaults, "") or {}
    if clean == DB.profileName then
        activate(clean)
        E.Fire("ZUI_PROFILE_CHANGED", clean)
    end
    return true, clean, left
end
