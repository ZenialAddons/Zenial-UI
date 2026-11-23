local ADDON, ns = ...

local E = ns.E
local DB = { defaults = {}, open = {}, profileName = "Default" }
ns.DB = DB

local DEFAULT_PROFILE = "Default"
local MAX_NAME = 32
local MAX_RUNS = 6
local ROLES = { TANK = true, HEALER = true, DAMAGER = true }
local RUN_FIELDS = { label = "string", time = "number", seconds = "number", fpsAvg = "number", fpsMin = "number",
    cpuMsPerSec = "number", memStart = "number", memEnd = "number", clientMs = "number" }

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
    roles = { -- optional overrides per role; "" = as for all roles
        TANK = { solo = "", party = "", dungeon = "", raid = "", pvp = "" },
        HEALER = { solo = "", party = "", dungeon = "", raid = "", pvp = "" },
        DAMAGER = { solo = "", party = "", dungeon = "", raid = "", pvp = "" },
    } })

-- Sanitizing ---------------------------------------------------------------------------

local function bounds(path)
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
                if type(list[i][field]) == kind then
                    run[field] = list[i][field]
                end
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

-- Renamed settings ---------------------------------------------------------------------------------------------------
-- A stored profile (and an imported one) is brought to the current names before the check drops unknown keys:
-- { old path, new path, convert(value) }. A `*` stands for one path segment (the same ones in both paths). The
-- converted value goes to the new path unless the profile already has one there. The adjustments
-- (profile.adjust.<kind>.<name>[path]) store whole paths as keys and follow the same list.
local function visibilityFrom(on)
    return function(value)
        return value == true and on or "always"
    end
end

DB.RENAMED = {
    { "modules.classbar.hideOutOfCombat", "modules.classbar.visibility", visibilityFrom("combat") },
    { "modules.cooldowns.groups.*.hideOutOfCombat", "modules.cooldowns.groups.*.visibility", visibilityFrom("combat") },
    { "modules.cooldowns.procs.hideOutOfCombat", "modules.cooldowns.procs.visibility", visibilityFrom("combat") },
    { "modules.actionbars.micromenu.mouseover", "modules.actionbars.micromenu.visibility", visibilityFrom("mouseover") },
    { "modules.actionbars.bagbar.mouseover", "modules.actionbars.bagbar.visibility", visibilityFrom("mouseover") },
}

local function substitute(keys, names)
    local out, k = {}, 0
    for i = 1, #keys do
        if keys[i] == "*" then
            k = k + 1
            out[i] = names[k]
        else
            out[i] = keys[i]
        end
    end
    return out
end

-- Every table position the old path reaches, with the segments its `*` took.
local function reach(node, keys, i, names, found)
    while i <= #keys do
        if type(node) ~= "table" then
            return
        end
        if keys[i] == "*" then
            for name, child in pairs(node) do
                if type(name) == "string" then
                    local own = {}
                    for j = 1, #names do
                        own[j] = names[j]
                    end
                    own[#own + 1] = name
                    reach(child, keys, i + 1, own, found)
                end
            end
            return
        end
        node = node[keys[i]]
        i = i + 1
    end
    if node ~= nil then
        found[#found + 1] = names
    end
end

local function migrateTree(saved, rule)
    local oldKeys, newKeys = split(rule[1]), split(rule[2])
    local found = {}
    reach(saved, oldKeys, 1, {}, found)
    for _, names in ipairs(found) do
        local old, new = substitute(oldKeys, names), substitute(newKeys, names)
        local parent = saved
        for i = 1, #old - 1 do
            parent = parent[old[i]]
        end
        local value = parent[old[#old]]
        parent[old[#old]] = nil
        local target = saved
        for i = 1, #new - 1 do
            if type(target[new[i]]) ~= "table" then
                target[new[i]] = {}
            end
            target = target[new[i]]
        end
        if target[new[#new]] == nil then
            target[new[#new]] = rule[3] and rule[3](value) or value
        end
    end
end

local function migrateLanes(saved, rule)
    local adjust = saved.adjust
    if type(adjust) ~= "table" then
        return
    end
    local pattern = "^" .. string.gsub(string.gsub(rule[1], "%.", "%%."), "%*", "([^%%.]+)") .. "$"
    for _, group in pairs(adjust) do
        for _, map in pairs(type(group) == "table" and group or {}) do
            if type(map) == "table" then
                local moves = {}
                for path, value in pairs(map) do
                    if type(path) == "string" and string.find(path, pattern) then
                        moves[#moves + 1] = { path, value }
                    end
                end
                for _, move in ipairs(moves) do
                    local names, k = { string.match(move[1], pattern) }, 0
                    local new = string.gsub(rule[2], "%*", function()
                        k = k + 1
                        return names[k]
                    end)
                    map[move[1]] = nil
                    if map[new] == nil then
                        map[new] = rule[3] and rule[3](move[2]) or move[2]
                    end
                end
            end
        end
    end
end

-- Changes `saved` in place; it is the stored table of a profile (or a decoded import), never the live profile.
function DB.MigrateRenamed(saved)
    if type(saved) == "table" then
        for _, rule in ipairs(DB.RENAMED) do
            migrateTree(saved, rule)
            migrateLanes(saved, rule)
        end
    end
    return saved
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
    if type(db.probe) ~= "table" then
        db.probe = {}
    end
    if type(db.profiles) ~= "table" then
        db.profiles = {}
    end
    local profiles = {}
    for name, saved in pairs(db.profiles) do
        if type(name) == "string" and validName(name) == name then
            profiles[name] = cleanSparse(DB.MigrateRenamed(saved), DB.defaults, "") or {}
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
            }
        end
    end
    db.chars = chars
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

-- The key of the saved record. With a realm it is "Name-Realm" as always. While the game gives no realm, the key last used
-- by this character (by its GUID) is kept; otherwise the single saved key of that name; otherwise the full name without a realm.
local function charKey()
    local name = plainString(UnitName, "player") or "Unknown"
    local full = plainString(GetUnitName, "player", true) or name
    local guid = plainString(UnitGUID, "player")
    local db = ZenialUIDB
    local keys = type(db.global.charKeys) == "table" and db.global.charKeys or {}
    local realm = realmName()
    if realm then
        local key = name .. "-" .. realm
        if guid then
            keys[guid] = key
            db.global.charKeys = keys
        end
        return key
    end
    local remembered = guid and keys[guid]
    if type(remembered) == "string" and remembered ~= "" then
        return remembered
    end
    -- ZENIAL Community keeps the realm of each character (by full name) from before the realm names went blank.
    -- Its answer counts only for this very character (same GUID). If it knows the character without a realm, the
    -- character is new: keys hold only the first name, so a name search could hand it another character's record.
    local known, communityRealm = false, nil
    local okCommunity = pcall(function()
        local me = type(ZenialCommunity) == "table" and ZenialCommunity.me
        if type(me) == "table" and guid and me.guid == guid and type(me.realm) == "string" then
            known = true
            if me.realm ~= "" then
                communityRealm = me.realm
            end
        end
    end)
    if okCommunity and communityRealm then
        local key = name .. "-" .. (communityRealm:gsub("%s", ""))
        if guid then
            keys[guid] = key
            db.global.charKeys = keys
        end
        return key
    end
    local found, count, firstName = nil, 0, false
    for _, prefix in ipairs(known and {} or { full .. "-", name .. "-" }) do
        for key in pairs(db.chars) do
            if string.sub(key, 1, #prefix) == prefix and #key > #prefix then
                found, count = key, count + 1
            end
        end
        if count > 0 then
            firstName = prefix == name .. "-"
            break
        end
    end
    local key = count == 1 and found or full
    -- A match by first name alone is a guess: use it for this session but never remember it for the GUID.
    if guid and not (count == 1 and firstName) then
        keys[guid] = key
        db.global.charKeys = keys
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

function DB.Resolve()
    local db = ZenialUIDB
    DB.charKey = charKey()
    local char = db.chars[DB.charKey]
    if not char then
        char = { profile = DEFAULT_PROFILE, setupDone = false }
        db.chars[DB.charKey] = char
    end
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
    local ok, key = pcall(charKey)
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
        names[#names + 1] = name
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
        if key ~= DB.charKey and char.setupDone == true and not seen[name] and ZenialUIDB.profiles[name] then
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

function DB.SetProfile(name)
    if not ZenialUIDB.profiles[name] then
        return false, ns.L("Profil nicht gefunden.", "Profile not found.")
    end
    DB.Char().profile = name
    activate(name)
    E.Fire("ZUI_PROFILE_CHANGED", name)
    return true
end

function DB.NewProfile(name, copyFrom)
    local clean, err = validName(name)
    if not clean then
        return false, err
    end
    if ZenialUIDB.profiles[clean] then
        return false, ns.L("Ein Profil mit diesem Namen existiert bereits.", "A profile with this name already exists.")
    end
    if copyFrom ~= nil and not ZenialUIDB.profiles[copyFrom] then
        return false, ns.L("Profil nicht gefunden.", "Profile not found.")
    end
    ZenialUIDB.profiles[clean] = copyFrom and deepCopy(ZenialUIDB.profiles[copyFrom]) or {}
    return true
end

function DB.DeleteProfile(name)
    if name == DEFAULT_PROFILE then
        return false, ns.L("Das Standardprofil kann nicht gelöscht werden.", "The default profile cannot be deleted.")
    end
    if not ZenialUIDB.profiles[name] then
        return false, ns.L("Profil nicht gefunden.", "Profile not found.")
    end
    for _, char in pairs(ZenialUIDB.chars) do
        if char.profile == name then
            char.profile = DEFAULT_PROFILE
        end
    end
    local wasActive = DB.profileName == name
    ZenialUIDB.profiles[name] = nil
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
    if not ZenialUIDB.profiles[old] then
        return false, ns.L("Profil nicht gefunden.", "Profile not found.")
    end
    local clean, err = validName(new)
    if not clean then
        return false, err
    end
    if ZenialUIDB.profiles[clean] then
        return false, ns.L("Ein Profil mit diesem Namen existiert bereits.", "A profile with this name already exists.")
    end
    ZenialUIDB.profiles[clean] = ZenialUIDB.profiles[old]
    ZenialUIDB.profiles[old] = nil
    for _, char in pairs(ZenialUIDB.chars) do
        if char.profile == old then
            char.profile = clean
        end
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
    local saved = ZenialUIDB.profiles[name]
    if not saved then
        return nil, ns.L("Profil nicht gefunden.", "Profile not found.")
    end
    return ns.Serialize.Encode({ zui = EXPORT_TAG, name = name, profile = deepCopy(saved) })
end

-- Never replaces an existing profile unless `overwrite` is true.
function DB.Import(text, name, overwrite)
    local data, err = ns.Serialize.Decode(text)
    if not data then
        return false, err
    end
    if data.zui ~= EXPORT_TAG or type(data.profile) ~= "table" then
        return false, ns.L("Das ist kein ZENIAL-UI-Profil.", "This is not a ZENIAL UI profile.")
    end
    local clean, nameErr = validName(name or data.name)
    if not clean then
        return false, nameErr
    end
    if ZenialUIDB.profiles[clean] and not overwrite then
        return false, ns.L("Ein Profil mit diesem Namen existiert bereits.", "A profile with this name already exists.")
    end
    ZenialUIDB.profiles[clean] = cleanSparse(DB.MigrateRenamed(data.profile), DB.defaults, "") or {}
    if clean == DB.profileName then
        activate(clean)
        E.Fire("ZUI_PROFILE_CHANGED", clean)
    end
    return true, clean
end
