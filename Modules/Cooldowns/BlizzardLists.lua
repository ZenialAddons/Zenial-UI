local ADDON, ns = ...

local C, CD = ns.C, ns.CD

local type, ipairs, pairs = type, ipairs, pairs

-- The lists of Blizzard's cooldown manager (categories Essential and Utility) that a group follows when its source is
-- "essential" or "utility". They are read into a cache and only out of combat; in combat the cache answers.
--
-- First choice is the player's own arrangement from the settings window of the manager (CooldownViewerSettings:
-- GetDataProvider():GetDisplayData(): the order of orderedCooldownIDs, the category of each entry after the player moved
-- it; hidden entries sit in HiddenActive / HiddenPassive and drop out). Its getters build Blizzard's tables when the provider
-- is dirty, and that would run Blizzard's code from tainted code: a dirty or incomplete provider is never read. Then the
-- last list stays, or, without one, the base set of the client (C_CooldownViewer.GetCooldownViewerCategorySet(cat, false),
-- the known entries in the client's own order). SpecAgnosticEssential is not part of it.

local KEY_PROVIDER, KEY_BASE = "cooldowns.blizzlist.provider", "cooldowns.blizzlist.base"

local CATEGORY = { essential = "Essential", utility = "Utility" }
local FALLBACK_VALUE = { Essential = 0, Utility = 1 }

-- cache[source] = { ids }, how[source] = "player" | "base", sig = the ids of both lists as one string
local cache, how, sig = {}, {}, ""
local read = false

local function categoryValue(name)
    local enum = Enum and Enum.CooldownViewerCategory
    local v = type(enum) == "table" and enum[name] or nil
    if type(v) == "number" then
        return v
    end
    return FALLBACK_VALUE[name]
end

local function plainId(v)
    return type(v) == "number" and not C.secret(v) and CD.ValidId(v)
end

-- The spell a cooldown entry stands for: the base spell when the character knows it, else its override spell.
local function spellOf(info)
    if type(info) ~= "table" or info.isInvisible == true then
        return nil
    end
    local base, override = info.spellID, info.overrideSpellID
    if plainId(base) and CD.Known(base) then
        return base
    end
    if plainId(override) then
        return override
    end
    if plainId(base) then
        return base
    end
    return nil
end

local function add(out, seen, info)
    local id = spellOf(info)
    if id and not seen[id] and #out < CD.MAX_SPELLS then
        seen[id] = true
        out[#out + 1] = id
    end
end

-- The player's arrangement of one category; nil when the provider is missing, dirty or incomplete.
local function fromProvider(category)
    local settings = _G.CooldownViewerSettings
    if type(settings) ~= "table" or type(settings.GetDataProvider) ~= "function" then
        return nil
    end
    local provider = settings:GetDataProvider()
    if type(provider) ~= "table" or type(provider.IsDirty) ~= "function" or type(provider.GetDisplayData) ~= "function" then
        return nil
    end
    if provider:IsDirty() ~= false then
        return nil
    end
    local data = provider:GetDisplayData()
    local ordered = type(data) == "table" and data.orderedCooldownIDs
    local infos = type(data) == "table" and data.cooldownInfoByID
    if type(ordered) ~= "table" or type(infos) ~= "table" then
        return nil
    end
    local out, seen = {}, {}
    for i = 1, #ordered do
        local info = infos[ordered[i]]
        if type(info) == "table" and info.category == category then
            add(out, seen, info)
        end
    end
    return out
end

-- The base set of the client for one category; nil when the client has no manager.
local function fromBase(category)
    local viewer = C_CooldownViewer
    if type(viewer) ~= "table" or type(viewer.GetCooldownViewerCategorySet) ~= "function"
        or type(viewer.GetCooldownViewerCooldownInfo) ~= "function" then
        return nil
    end
    if type(viewer.IsCooldownViewerAvailable) == "function" and viewer.IsCooldownViewerAvailable() == false then
        return nil
    end
    local ids = viewer.GetCooldownViewerCategorySet(category, false)
    if type(ids) ~= "table" then
        return nil
    end
    local out, seen = {}, {}
    for i = 1, #ids do
        add(out, seen, viewer.GetCooldownViewerCooldownInfo(ids[i]))
    end
    return out
end

local function signature()
    local parts = {}
    for _, source in ipairs(CD.SOURCES) do
        if cache[source] then
            parts[#parts + 1] = source .. "=" .. table.concat(cache[source], ",")
        end
    end
    return table.concat(parts, ";")
end

-- Reads both lists again. Out of combat only (returns false in combat). Returns true when a list changed.
function CD.BlizzardRead()
    if C.inCombat() then
        return false
    end
    read = true
    for source, name in pairs(CATEGORY) do
        local category = categoryValue(name)
        local list = category ~= nil and C.guard(KEY_PROVIDER, fromProvider, category) or nil
        local kind = "player"
        if not list and cache[source] == nil then
            list = category ~= nil and C.guard(KEY_BASE, fromBase, category) or nil
            kind = "base"
        end
        -- no readable list: the last one stays
        if list then
            cache[source], how[source] = list, kind
        end
    end
    local now = signature()
    local changed = now ~= sig
    sig = now
    return changed
end

-- The cached list for "essential" or "utility" (never to be changed); nil while nothing was read. The first call reads
-- once when it is not combat.
function CD.BlizzardList(source)
    if not read and not C.inCombat() then
        CD.BlizzardRead()
    end
    return cache[source]
end

-- Where the cached list came from: "player" (the player's arrangement), "base" (the client's base set) or nil.
function CD.BlizzardListKind(source)
    return how[source]
end

-- The name of Blizzard's list a source follows, for the texts of the pages.
function CD.BlizzardListName(source)
    if source == "utility" then
        return ns.L("Strategisch", "Utility")
    end
    return ns.L("Essenziell", "Essential")
end

-- Forgets everything that was read (profile reset in tests, module disable).
function CD.BlizzardForget()
    cache, how, sig, read = {}, {}, "", false
end
