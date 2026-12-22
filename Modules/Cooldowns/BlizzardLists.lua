local ADDON, ns = ...

local C, CD = ns.C, ns.CD

local type, ipairs, pairs, tonumber = type, ipairs, pairs, tonumber

-- The lists of Blizzard's cooldown manager (categories Essential and Utility) that a group follows when its source is
-- "essential" or "utility". They are read into a cache and only out of combat; in combat the cache answers.
--
-- First choice is the player's own arrangement from the settings window of the manager (CooldownViewerSettings:
-- GetDataProvider():GetDisplayData(): the order of orderedCooldownIDs, the category of each entry after the player moved
-- it; hidden entries sit in HiddenActive / HiddenPassive and drop out). Its getters build Blizzard's tables when the provider
-- is dirty, and that would run Blizzard's code from tainted code: a dirty or incomplete provider is never read.
--
-- While Blizzard's bars are not shown, the provider stays dirty after a reload until the settings window opens. Then the
-- same arrangement is put together here, in tables of our own, from the saved layout the client has already loaded
-- (CooldownViewerSettings:GetLayoutManager()) and the static data, as CheckBuildDisplayData does it. Only plain getters
-- of the layout manager are called; IsLoaded and GetBestLayoutForSpec write to Blizzard's tables and are left alone.
--
-- Without a loaded layout manager the last list stays, or, without one, the base set of the client
-- (C_CooldownViewer.GetCooldownViewerCategorySet(cat, false), the known entries in the client's own order).

local KEY_PROVIDER, KEY_BASE = "cooldowns.blizzlist.provider", "cooldowns.blizzlist.base"
local KEY_LAYOUT = "cooldowns.blizzlist.layout"
local KEY_TRACKED_BASE = "cooldowns.blizzlist.trackedbase"

local CATEGORY = { essential = "Essential", utility = "Utility" }
local FALLBACK_VALUE = { Essential = 0, Utility = 1, TrackedBuff = 2, TrackedBar = 3 }
-- The tracked categories (elements "Verfolgte Stärkungseffekte" and "Verfolgte Leisten"): their lists hold entries with
-- every spell id, not one spell.
local TRACKED_CATEGORY = { buffs = "TrackedBuff", bars = "TrackedBar" }

-- cache[source] = { ids }, how[source] = "player" | "base", sig = the ids of both lists as one string
local cache, how, sig = {}, {}, ""
-- the tracked lists: tcache[kind] = { { spellID, ids }, ... }, thow[kind] like how, tchoices[kind] = the base set (what
-- the class can track), tsig = their signature
local tcache, thow, tchoices, tsig = {}, {}, {}, ""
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

-- A tracked entry: the spell it shows (the base spell, else the override) and every spell id it answers to (its own, the
-- override and the linked ones), so a filter by spell id catches the aura whichever id the client reports. Only known,
-- visible entries; nil otherwise.
local function entryOf(info)
    if type(info) ~= "table" or info.isInvisible == true or info.isKnown ~= true then
        return nil
    end
    local base, override = info.spellID, info.overrideSpellID
    local shown = plainId(base) and base or (plainId(override) and override or nil)
    if not shown then
        return nil
    end
    local ids, have = {}, {}
    local function take(id)
        if plainId(id) and not have[id] then
            have[id] = true
            ids[#ids + 1] = id
        end
    end
    take(base)
    take(override)
    local linked = info.linkedSpellIDs
    if type(linked) == "table" and not C.secret(linked) then
        for j = 1, #linked do
            take(linked[j])
        end
    end
    table.sort(ids)
    return { spellID = shown, ids = ids }
end

local function addEntry(out, seen, info)
    local entry = entryOf(info)
    if entry and not seen[entry.spellID] and #out < CD.MAX_SPELLS then
        seen[entry.spellID] = true
        out[#out + 1] = entry
    end
end

-- The player's arrangement of one category; nil when the provider is missing, dirty or incomplete.
local function fromProvider(category, adder)
    adder = adder or add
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
            adder(out, seen, info)
        end
    end
    return out
end

-- The categories in the order of CooldownViewerSettingsDataProvider_GetCategories.
local ALL_CATEGORIES = { "Essential", "Utility", "TrackedBuff", "TrackedBar", "EquipSlotEssential", "EquipSlotTracked",
    "SpecAgnosticEssential", "SpecAgnosticTracked" }
-- Entries of these categories are hidden while they carry the flag HideByDefault; the others stay where they are.
local HIDES = { Essential = true, Utility = true, TrackedBuff = true, TrackedBar = true }
local DEFAULT_LAYOUT = 0

-- The bit HideByDefault (2) of Enum.CooldownSetSpellFlags.
local function hiddenByDefault(info)
    return type(info.flags) == "number" and math.floor(info.flags / 2) % 2 == 1
end

-- The saved layout in use for the class and specialisation tag; nil: the client's default arrangement.
local function layoutFor(manager, tag)
    local function matching(id)
        local layout = id ~= nil and manager:GetLayout(id) or nil
        return type(layout) == "table" and layout.classAndSpecTag == tag and layout or nil
    end
    local active = matching(manager:GetActiveLayoutID())
    if active then
        return active
    end
    local last = manager:GetPreviouslyActiveLayoutIDForSpec(tag)
    if last == DEFAULT_LAYOUT then
        return nil
    end
    local layout = matching(last)
    if layout then
        return layout
    end
    for id in pairs(manager.layouts) do
        layout = matching(id)
        if layout then
            return layout
        end
    end
    return nil
end

-- The player's arrangement from the loaded layouts: { ordered = { cooldownID }, infos = { [id] = info },
-- category = { [id] = category } }; nil while the layout manager or the specialisation is not there yet.
local function readLayout()
    local settings, util, viewer = _G.CooldownViewerSettings, _G.CooldownViewerUtil, C_CooldownViewer
    if type(settings) ~= "table" or type(settings.GetLayoutManager) ~= "function" or type(util) ~= "table"
        or type(viewer) ~= "table" then
        return nil
    end
    local manager = settings:GetLayoutManager()
    if type(manager) ~= "table" or type(manager.layouts) ~= "table" then
        return nil
    end
    local tag = util.GetCurrentClassAndSpecTag()
    if type(tag) ~= "number" then
        return nil
    end
    local out = { ordered = {}, infos = {}, category = {} }
    local defaults = {}
    for _, name in ipairs(ALL_CATEGORIES) do
        local value = categoryValue(name)
        for _, id in ipairs(value ~= nil and viewer.GetCooldownViewerCategorySet(value, true) or {}) do
            local info = viewer.GetCooldownViewerCooldownInfo(id)
            if type(info) == "table" and not out.infos[id] then
                defaults[#defaults + 1] = id
                out.infos[id] = info
                local hidden = HIDES[name] and hiddenByDefault(info)
                out.category[id] = not hidden and value or nil
            end
        end
    end
    -- no static data yet
    if #defaults == 0 then
        return nil
    end
    local layout = layoutFor(manager, tag)
    local placed = {}
    local function place(ids)
        for i = 1, #ids do
            local id = ids[i]
            if out.infos[id] and not placed[id] then
                placed[id] = true
                out.ordered[#out.ordered + 1] = id
            end
        end
    end
    -- the player's order first; entries the layout does not know yet follow in the client's order
    if layout and type(layout.orderedCooldownIDs) == "table" then
        place(layout.orderedCooldownIDs)
    end
    place(defaults)
    for id, block in pairs(layout and layout.cooldownInfo or {}) do
        if type(block) == "table" and block.category ~= nil then
            out.category[id] = tonumber(block.category)
        end
    end
    return out
end

local function fromLayout(data, category, adder)
    adder = adder or add
    local out, seen = {}, {}
    for i = 1, #data.ordered do
        local id = data.ordered[i]
        if data.category[id] == category then
            adder(out, seen, data.infos[id])
        end
    end
    return out
end

-- The base set of the client for one category; nil when the client has no manager.
local function fromBase(category, adder)
    adder = adder or add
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
        adder(out, seen, viewer.GetCooldownViewerCooldownInfo(ids[i]))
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

local function trackedSignature()
    local parts = {}
    for _, kind in ipairs(CD.TRACKED) do
        local list = tcache[kind]
        if list then
            local items = {}
            for i = 1, #list do
                items[i] = list[i].spellID .. ":" .. table.concat(list[i].ids, ",")
            end
            parts[#parts + 1] = kind .. "=" .. table.concat(items, ";")
        end
    end
    return table.concat(parts, "|")
end

-- Reads both lists again. Out of combat only (returns false in combat). Returns true when a list changed.
function CD.BlizzardRead()
    if C.inCombat() then
        return false
    end
    read = true
    local layout
    for source, name in pairs(CATEGORY) do
        local category = categoryValue(name)
        local list = category ~= nil and C.guard(KEY_PROVIDER, fromProvider, category) or nil
        local kind = "player"
        if not list and category ~= nil then
            if layout == nil then
                layout = C.guard(KEY_LAYOUT, readLayout) or false
            end
            list = layout and C.guard(KEY_LAYOUT, fromLayout, layout, category) or nil
        end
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
    -- the tracked lists: the same three steps (the player's arrangement, the loaded layout, the base set)
    for _, kind in ipairs(CD.TRACKED) do
        local category = categoryValue(TRACKED_CATEGORY[kind])
        local list = category ~= nil and C.guard(KEY_PROVIDER, fromProvider, category, addEntry) or nil
        local origin = "player"
        if not list and category ~= nil then
            if layout == nil then
                layout = C.guard(KEY_LAYOUT, readLayout) or false
            end
            list = layout and C.guard(KEY_LAYOUT, fromLayout, layout, category, addEntry) or nil
        end
        local base = category ~= nil and C.guard(KEY_TRACKED_BASE, fromBase, category, addEntry) or nil
        if not list and tcache[kind] == nil then
            list, origin = base, "base"
        end
        if list then
            tcache[kind], thow[kind] = list, origin
        end
        if base then
            tchoices[kind] = base
        end
    end
    local tnow = trackedSignature()
    local trackedChanged = tnow ~= tsig
    tsig = tnow
    return changed, trackedChanged
end

-- The cached list for "essential" or "utility" (never to be changed); nil while nothing was read. The first call reads
-- once when it is not combat.
function CD.BlizzardList(source)
    if not read and not C.inCombat() then
        CD.BlizzardRead()
    end
    return cache[source]
end

-- The cached tracked entries of an element ("buffs" or "bars") in the player's order, hidden ones left out: { { spellID =,
-- ids = { ... } }, ... } (never to be changed); nil while nothing was read. The first call reads once when it is not combat.
function CD.BlizzardEntries(kind)
    if not read and not C.inCombat() then
        CD.BlizzardRead()
    end
    return tcache[kind]
end

-- Everything the class can track in the category (the client's base set, known entries), for the own list's add list.
function CD.TrackedChoices(kind)
    if not read and not C.inCombat() then
        CD.BlizzardRead()
    end
    return tchoices[kind] or {}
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
    tcache, thow, tchoices, tsig = {}, {}, {}, ""
end
