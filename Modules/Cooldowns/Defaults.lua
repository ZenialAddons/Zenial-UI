local ADDON, ns = ...

local C, DB, L = ns.C, ns.DB, ns.L

local type, floor, pairs, ipairs = type, math.floor, pairs, ipairs

-- Shared base of the cooldown module (modules.cooldowns): defaults, the validators of the stored spell lists and the
-- accessors every file of the module uses. Sizes are root units (the root is 1080 high). Every key a setting can have
-- is listed here: the database drops unknown keys and checks the types.
--
-- Stored per group and class:   modules.cooldowns.groups.<n>.spells.<CLASS> = { spellId, ... }   (open map)
-- Stored per class:             modules.cooldowns.init.<CLASS> = true   (the class got its template lists)
-- Source of a group:            modules.cooldowns.groups.<n>.source = "essential" | "utility" | "own"   (which list the
--                               group shows: Blizzard's Essential or Utility list, or the stored own list)
local CD = { GROUPS = 4, MAX_SPELLS = 16, MAX_SPELL_ID = 1000000000 }
ns.CD = CD

CD.CLASSES = { "WARRIOR", "PALADIN", "PRIEST", "SHAMAN", "DRUID", "ROGUE", "MAGE", "WARLOCK", "HUNTER" }
local isClass = {}
for _, class in ipairs(CD.CLASSES) do
    isClass[class] = true
end
CD.isClass = isClass

-- Group keys are strings: the database addresses everything by dot paths.
CD.KEY = { "1", "2", "3", "4" }

CD.MODES = { "all", "cooling", "ready" }
CD.GROWTH = { "RIGHT", "LEFT", "DOWN", "UP" }
CD.SOURCES = { "essential", "utility", "own" }
CD.SOURCE_DEFAULT = { "essential", "utility", "own", "own" }

local function group(enabled, source)
    return {
        enabled = enabled, source = source, title = "", mode = "all", size = 36, spacing = 4, perRow = 8, growth = "RIGHT",
        showSwipe = true, showCountdown = true, desaturate = true, flashOnReady = true, visibility = "always",
    }
end

CD.defaults = {
    groups = { ["1"] = group(true, "essential"), ["2"] = group(true, "utility"), ["3"] = group(false, "own"),
        ["4"] = group(false, "own") },
    procs = { enabled = true, size = 44, max = 4, spacing = 6, pulse = true, visibility = "always", maxStackGlow = false },
    hideBlizzard = false,
}

DB.RegisterDefaults("modules.cooldowns", CD.defaults)

-- Validators ----------------------------------------------------------------------------------------------------------

local function validId(v)
    return type(v) == "number" and v == v and v >= 1 and v <= CD.MAX_SPELL_ID and v == floor(v)
end
CD.ValidId = validId

-- One list: positive integers only, no duplicates, at most MAX_SPELLS; anything else is dropped.
local function cleanList(list)
    local out, seen = {}, {}
    if type(list) ~= "table" then
        return out
    end
    for i = 1, #list do
        local id = list[i]
        if validId(id) and not seen[id] and #out < CD.MAX_SPELLS then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    return out
end

-- A map class -> list. Unknown classes and non-table values go away; an empty list is kept (the player made it).
local function validateSpells(map)
    local out = {}
    if type(map) ~= "table" then
        return out
    end
    for class, list in pairs(map) do
        if isClass[class] and type(list) == "table" then
            out[class] = cleanList(list)
        end
    end
    return out
end

local function validateInit(map)
    local out = {}
    if type(map) ~= "table" then
        return out
    end
    for class, flag in pairs(map) do
        if isClass[class] and flag == true then
            out[class] = true
        end
    end
    return out
end
CD.ValidateSpells, CD.ValidateInit = validateSpells, validateInit

for n = 1, CD.GROUPS do
    DB.RegisterOpen("modules.cooldowns.groups." .. CD.KEY[n] .. ".spells", validateSpells)
end
DB.RegisterOpen("modules.cooldowns.init", validateInit)

-- Accessors -----------------------------------------------------------------------------------------------------------

function CD.Root()
    local modules = DB.profile and DB.profile.modules
    return modules and modules.cooldowns
end

-- The settings table of group n (always the current profile's table).
function CD.Cfg(n)
    local root = CD.Root()
    local groups = root and root.groups
    return groups and groups[CD.KEY[n]]
end

function CD.Procs()
    local root = CD.Root()
    return root and root.procs
end

-- The class file name of the player; nil while it is unknown.
function CD.Class()
    local class = ns.Situation and ns.Situation.class
    if type(class) == "string" and not C.secret(class) and isClass[class] then
        return class
    end
    local _, token = C.guard("cooldowns.class", UnitClass, "player")
    token = C.plain(token)
    if type(token) == "string" and isClass[token] then
        return token
    end
    return nil
end

-- The stored list of group n for the player's class; nil when none was stored yet.
function CD.List(n, class)
    class = class or CD.Class()
    local cfg = CD.Cfg(n)
    local spells = cfg and cfg.spells
    return class and spells and spells[class] or nil
end

-- The source of group n: one of CD.SOURCES; a stored value that is not one of them counts as the default of the group.
function CD.Source(n)
    local cfg = CD.Cfg(n)
    local source = cfg and cfg.source
    for _, v in ipairs(CD.SOURCES) do
        if source == v then
            return v
        end
    end
    return CD.SOURCE_DEFAULT[n] or "own"
end

local EMPTY = {}

-- The list group n shows for the class, and where it comes from: "own" (the stored list), "blizzard" (the list of
-- Blizzard's cooldown manager, CD.BlizzardList) or "fallback" (Blizzard's list is empty or unreadable: the class
-- template, not stored). The returned table is never to be changed.
function CD.Effective(n, class)
    class = class or CD.Class()
    local source = CD.Source(n)
    if source == "own" then
        return CD.List(n, class) or EMPTY, "own"
    end
    local list = CD.BlizzardList and CD.BlizzardList(source)
    if type(list) == "table" and #list > 0 then
        return list, "blizzard"
    end
    local kind = CD.TemplateKind and CD.TemplateKind(n, ns.Situation and ns.Situation.role)
    if class and kind and CD.KnownTemplate then
        return CD.KnownTemplate(class, kind), "fallback"
    end
    return EMPTY, "fallback"
end

function CD.ListPath(n, class)
    return "modules.cooldowns.groups." .. CD.KEY[n] .. ".spells." .. class
end

-- Writes a list for the class (a copy, validated by the database).
function CD.SetList(n, list, class)
    class = class or CD.Class()
    if not class then
        return false
    end
    return DB.Set(CD.ListPath(n, class), cleanList(list))
end

function CD.Title(n)
    local cfg = CD.Cfg(n)
    local title = cfg and cfg.title
    if type(title) == "string" and title ~= "" then
        return title
    end
    return string.format(L("Cooldown-Gruppe %d", "Cooldown group %d"), n)
end

-- One shared place for the failure keys, so the diagnostics page lists them under stable names.
CD.KEY_KNOWN = "cooldowns.known"
CD.KEY_INFO = "cooldowns.info"
CD.KEY_DURATION = "cooldowns.duration"
CD.KEY_CHARGES = "cooldowns.charges"
CD.KEY_CHARGE_DURATION = "cooldowns.chargeDuration"
CD.KEY_OVERLAY = "cooldowns.overlay"
CD.KEY_BOOK = "cooldowns.book"

CD.KEY_ALERTS = "cooldowns.alerts"
CD.KEY_WATCH = "cooldowns.watch"
CD.KEY_NOTIFY = "cooldowns.notify"
CD.KEY_FX = "cooldowns.fx"
CD.KEY_STATES = "cooldowns.states"

-- Notification helpers --------------------------------------------------------------------------------------------------
-- The shared service (ns.Notify, ns.FX) is looked up at call time and may be missing: every helper then does nothing.

local logged = {}

-- pcall without a breaker: a failing notification never switches anything off. Each key logs its first three failures.
function CD.Safe(key, fn, ...)
    local ok, a, b = pcall(fn, ...)
    if ok then
        return a, b
    end
    local n = (logged[key] or 0) + 1
    logged[key] = n
    if n <= 3 then
        C.LogFailure(key, a)
    end
    return nil
end

-- True when the notification of this kind applies to the spell. False without the service.
function CD.NotifyOn(kind, id)
    local N = ns.Notify
    if type(N) ~= "table" or type(N.On) ~= "function" then
        return false
    end
    return CD.Safe(CD.KEY_NOTIFY, N.On, kind, id) == true
end

-- True only when this spell is switched off for the area of the kind while notifications and the area are on (the
-- per-spell switch). Notifications or the area off as a whole are not a denial: what existed before the notification
-- system stays. Without ns.Notify.SpellOff (an older service) every "does not apply" counts.
function CD.NotifyDenies(kind, id)
    local N = ns.Notify
    if type(N) ~= "table" or type(N.On) ~= "function" then
        return false
    end
    if type(N.SpellOff) == "function" then
        local area = kind == "proc" and "procs" or "cooldowns"
        local profile = DB.profile
        local notify = profile and profile.notify
        local group = type(notify) == "table" and notify[area]
        if type(notify) ~= "table" or notify.enabled ~= true or type(group) ~= "table" or group.mode == "off" then
            return false
        end
        local ok, off = pcall(N.SpellOff, id, area)
        return ok and off == true
    end
    local ok, result = pcall(N.On, kind, id)
    return ok and result == false
end

-- Hands one event to the service (target may be nil: sound only). Returns what Notify.Fire returned: true when
-- something was played, false when the service declined (off, quiet time, flood protection) or is missing.
function CD.NotifyFire(kind, target, id, silent)
    local N = ns.Notify
    if type(N) ~= "table" or type(N.Fire) ~= "function" then
        return false
    end
    return CD.Safe(CD.KEY_NOTIFY, N.Fire, kind, target, { spellID = id, silent = silent == true }) == true
end
