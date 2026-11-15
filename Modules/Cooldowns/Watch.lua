local ADDON, ns = ...

local C, E, DB, CD = ns.C, ns.E, ns.DB, ns.CD

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall

-- Cooldowns: the watched abilities of the player's class (N-02). The union of
--   group    the spells of the enabled cooldown groups,
--   client   the cooldown manager of the client (C_CooldownViewer: categories Essential and Utility, known and visible
--            entries; the shown spell is the override when there is one),
--   learned  abilities the addon saw start a real cooldown after an own cast (DB.global.notify.learned).
-- Unknown (unlearned) spells never appear. The cooldown manager is optional: every call is protected, a client without
-- it simply leaves that source empty.
--
-- Stored account-wide (DB.global.notify):
--   learned[CLASS][spellID]   = true: "an ability with a real cooldown" (older versions stored seconds; any number counts
--                               as the same mark). Only this list feeds the watch list and the settings page.
--   learnedAt[CLASS][spellID] = running number of the last write; the lowest goes first when the class holds too many
--   learnedSeq                = the last number handed out
--   procs[CLASS][spellID]     = true for every spell a proc glow was seen for; procsAt / procsSeq order them like above
-- Stored per character and talent tree (the durations; they differ with haste, talents and gear, so never shared):
--   DB.Char().notify.dur[tree][spellID] = { obs = { last three observations in seconds }, conf = confirmed duration,
--                                           short = the last end that was too early, changes = n, variable = true,
--                                           at = running number }          (at most MAX_RECORDS per tree)
--   DB.Char().notify.seq              = the last number handed out
-- A confirmed duration needs three observations that agree; without one there is no reset notification (Alerts.lua).

local W = {}
CD.Watch = W

W.MAX_LEARNED = 40
W.MIN_LEARN = 4 -- seconds: shorter ends cannot be told safely from the global cooldown and its late detection
W.MAX_RECORDS = 60
local MAX_SECONDS = 86400

local VIEWER_CATEGORIES = { "Essential", "Utility" }
local VIEWER_FALLBACK = { Essential = 0, Utility = 1 }

local set = {}          -- spell id -> source; the override and base ids of one entry both answer
local entries = {}      -- { id =, source = } once per ability
local ids = {}          -- the same ids as a plain array
local built = false

-- Learned durations ---------------------------------------------------------------------------------------------------------

local function notifyRoot(create)
    local g = DB.global
    if type(g) ~= "table" then
        return nil
    end
    local n = g.notify
    if type(n) ~= "table" then
        if not create then
            return nil
        end
        n = {}
        g.notify = n
    end
    return n
end

local function classTable(key, class, create)
    local n = notifyRoot(create)
    if not n then
        return nil
    end
    local t = n[key]
    if type(t) ~= "table" then
        if not create then
            return nil
        end
        t = {}
        n[key] = t
    end
    local c = t[class]
    if type(c) ~= "table" then
        if not create then
            return nil
        end
        c = {}
        t[class] = c
    end
    return c
end

local function validSeconds(v)
    return not C.secret(v) and type(v) == "number" and v == v and v >= W.MIN_LEARN and v <= MAX_SECONDS
end

-- Drops the entries with the lowest running number until at most MAX_LEARNED remain; `keep` is never dropped. Entries
-- that do not pass `valid` go first.
local function trimTable(key, atKey, class, keep, valid)
    local entries_, at = classTable(key, class, true), classTable(atKey, class, true)
    local dropped = false
    for id, v in pairs(entries_) do
        if not valid(id, v) then
            entries_[id], at[id] = nil, nil
            dropped = true
        end
    end
    while true do
        local count, oldest, oldestAt = 0, nil, nil
        for id in pairs(entries_) do
            count = count + 1
            if id ~= keep then
                local n = type(at[id]) == "number" and at[id] or 0
                if oldestAt == nil or n < oldestAt then
                    oldest, oldestAt = id, n
                end
            end
        end
        if count <= W.MAX_LEARNED or oldest == nil then
            return dropped
        end
        entries_[oldest], at[oldest] = nil, nil
        dropped = true
    end
end

local function validLearned(id, v)
    return CD.ValidId(id) and (v == true or v == 0 or validSeconds(v))
end

local function nextSeq(root, field)
    local seq = type(root[field]) == "number" and root[field] or 0
    seq = seq + 1
    root[field] = seq
    return seq
end

-- Marks a spell as an ability with a real cooldown (account-wide, per class). The watch list changes when it is new.
function W.Mark(id)
    local class = CD.Class()
    if not class or C.secret(id) or not CD.ValidId(id) then
        return false
    end
    local learned = classTable("learned", class, true)
    local at = classTable("learnedAt", class, true)
    local seq = nextSeq(notifyRoot(true), "learnedSeq")
    local had = validLearned(id, learned[id])
    if not had then
        learned[id] = true
    end
    at[id] = seq
    local dropped = not had and trimTable("learned", "learnedAt", class, id, validLearned) or false
    if not had or dropped then
        W.Refresh()
    end
    return not had
end

-- Durations per character and talent tree -------------------------------------------------------------------------------

local function charRoot(create)
    local char = DB.Char()
    if type(char) ~= "table" then
        return nil
    end
    local n = char.notify
    if type(n) ~= "table" then
        if not create then
            return nil
        end
        n = {}
        char.notify = n
    end
    if type(n.dur) ~= "table" then
        if not create then
            return nil
        end
        n.dur = {}
    end
    return n
end

-- The talent tree of the player (1 to 3), 0 while it is unknown.
local function treeKey()
    local situation = ns.Situation
    if type(situation) == "table" and type(situation.MainTree) == "function" then
        local ok, _, tree = pcall(situation.MainTree)
        if ok and type(tree) == "number" and not C.secret(tree) then
            return tree
        end
    end
    return 0
end

local function num(v)
    return not C.secret(v) and type(v) == "number" and v == v and v > 0 and v <= MAX_SECONDS
end

-- Stored data that is wrong is cleaned when a record is fetched.
local function sane(rec)
    local obs = {}
    if type(rec.obs) == "table" then
        for i = 1, #rec.obs do
            if num(rec.obs[i]) and #obs < 3 then
                obs[#obs + 1] = rec.obs[i]
            end
        end
    end
    rec.obs = obs
    rec.conf = num(rec.conf) and rec.conf or nil
    rec.short = num(rec.short) and rec.short or nil
    rec.changes = type(rec.changes) == "number" and rec.changes or 0
    rec.variable = rec.variable == true or nil
    rec.at = type(rec.at) == "number" and rec.at or 0
end

local function trimRecords(tree, keep)
    while true do
        local count, oldest, oldestAt = 0, nil, nil
        for id, rec in pairs(tree) do
            count = count + 1
            if id ~= keep then
                local at = type(rec) == "table" and type(rec.at) == "number" and rec.at or 0
                if oldestAt == nil or at < oldestAt then
                    oldest, oldestAt = id, at
                end
            end
        end
        if count <= W.MAX_RECORDS or oldest == nil then
            return
        end
        tree[oldest] = nil
    end
end

-- The record of a spell for this character and tree; with create it is made when missing. Every fetch with create
-- counts as a use (the least recently used record goes first).
function W.Record(id, create)
    if C.secret(id) or not CD.ValidId(id) then
        return nil
    end
    local n = charRoot(create)
    if not n then
        return nil
    end
    local key = treeKey()
    local tree = n.dur[key]
    if type(tree) ~= "table" then
        if not create then
            return nil
        end
        tree = {}
        n.dur[key] = tree
    end
    local rec = tree[id]
    if type(rec) ~= "table" then
        if not create then
            return nil
        end
        rec = {}
        tree[id] = rec
    end
    sane(rec)
    if create then
        rec.at = nextSeq(n, "seq")
        trimRecords(tree, id)
    end
    return rec
end

-- Read only, for the probe (P-35): records of this character and tree, confirmed ones, variable ones and those with fewer
-- than three observations. Nothing is created or cleaned; at most MAX_RECORDS entries are looked at.
function W.RecordStats()
    local records, confirmed, variable, few = 0, 0, 0, 0
    local n = charRoot(false)
    local tree = n and n.dur and n.dur[treeKey()]
    if type(tree) == "table" then
        for _, rec in pairs(tree) do
            if type(rec) == "table" and records < W.MAX_RECORDS then
                records = records + 1
                if rec.variable == true then
                    variable = variable + 1
                elseif type(rec.conf) == "number" then
                    confirmed = confirmed + 1
                end
                if type(rec.obs) ~= "table" or #rec.obs < 3 then
                    few = few + 1
                end
            end
        end
    end
    return records, confirmed, variable, few
end

-- The confirmed duration of a spell in seconds; nil while there is none or the spell is variable.
function W.Duration(id)
    local rec = W.Record(id, false)
    if rec and rec.conf and not rec.variable then
        return rec.conf
    end
    return nil
end

-- Sets a confirmed duration directly (tests, and anything that knows the exact value).
function W.SetConfirmed(id, seconds)
    if not validSeconds(seconds) then
        return false
    end
    local rec = W.Record(id, true)
    if not rec then
        return false
    end
    rec.obs = { seconds, seconds, seconds }
    rec.conf, rec.short, rec.changes, rec.variable = seconds, nil, 0, nil
    W.Mark(id)
    return true
end

-- A talent or specialisation change may have changed cooldowns: the records of this character's current tree go. The
-- abilities stay in the watch list.
function W.ForgetDurations()
    local n = charRoot(false)
    if n then
        n.dur[treeKey()] = nil
    end
end

-- Name and icon for the lists: one pcall per call, never a breaker (a failing spell must not blank every list).
local function nameOf(id)
    local ok, name = pcall(C_Spell.GetSpellName, id)
    if ok and type(name) == "string" and not C.secret(name) and name ~= "" then
        return name
    end
    return string.format(ns.L("Zauber %d", "Spell %d"), id)
end

local function iconOf(id)
    local ok, texture = pcall(C_Spell.GetSpellTexture, id)
    if ok and texture ~= nil and not C.secret(texture) then
        return texture
    end
    return CD.UNKNOWN_ICON
end

-- The lists belong to a running cooldown module: without it the settings page has nothing to switch.
local function running()
    local m = ns.Cooldowns
    return type(m) == "table" and type(m.State) == "function" and m.State().active == true
end

local function byName(a, b)
    local x, y = string.lower(a.name), string.lower(b.name)
    if x ~= y then
        return x < y
    end
    return a.spellID < b.spellID
end

-- Seen procs ------------------------------------------------------------------------------------------------------------------

local function validProc(id, v)
    return CD.ValidId(id) and v == true
end

-- Remembers that a proc glow was seen for this spell (only spells the player knows). The message goes out when the
-- list grows.
function W.RecordProc(id)
    local class = CD.Class()
    if not class or C.secret(id) or not CD.ValidId(id) or not CD.Known(id) then
        return false
    end
    local procs = classTable("procs", class, true)
    local at = classTable("procsAt", class, true)
    local seq = nextSeq(notifyRoot(true), "procsSeq")
    local isNew = procs[id] ~= true
    procs[id] = true
    at[id] = seq
    if isNew then
        trimTable("procs", "procsAt", class, id, validProc)
        E.Fire("ZUI_WATCH_CHANGED")
    end
    return isNew
end

-- { { spellID =, name =, icon = }, ... } sorted by name: the spells a proc was seen for, that the player still knows.
function W.Procs()
    local class = CD.Class()
    local procs = class and classTable("procs", class, false)
    local out = {}
    if procs and running() then
        for id, v in pairs(procs) do
            if validProc(id, v) and CD.Known(id) then
                out[#out + 1] = { spellID = id, name = nameOf(id), icon = iconOf(id) }
            end
        end
    end
    table.sort(out, byName)
    return out
end

-- Sources -------------------------------------------------------------------------------------------------------------------

local function add(newSet, newEntries, id, source, alias)
    if newSet[id] then
        return false
    end
    newSet[id] = source
    if alias and not newSet[alias] then
        newSet[alias] = source
    end
    newEntries[#newEntries + 1] = { id = id, source = source }
    return true
end

local function collectGroups(newSet, newEntries, class)
    for n = 1, CD.GROUPS do
        local cfg = CD.Cfg(n)
        if cfg and cfg.enabled == true then
            local list = CD.List(n, class)
            for i = 1, list and #list or 0 do
                local id = list[i]
                if CD.ValidId(id) and CD.Known(id) then
                    add(newSet, newEntries, id, "group")
                end
            end
        end
    end
end

local function categoryValue(name)
    local enum = Enum and Enum.CooldownViewerCategory
    local v = type(enum) == "table" and enum[name] or nil
    if type(v) == "number" then
        return v
    end
    return VIEWER_FALLBACK[name]
end

local function viewerAvailable(viewer)
    if type(viewer.IsCooldownViewerAvailable) ~= "function" then
        return true
    end
    local ok, available = pcall(viewer.IsCooldownViewerAvailable)
    return ok and available ~= false
end

local function plainId(v)
    return not C.secret(v) and CD.ValidId(v)
end

local function collectClient(newSet, newEntries)
    local viewer = C_CooldownViewer
    if type(viewer) ~= "table" or type(viewer.GetCooldownViewerCategorySet) ~= "function"
        or type(viewer.GetCooldownViewerCooldownInfo) ~= "function" or not viewerAvailable(viewer) then
        return
    end
    for _, name in ipairs(VIEWER_CATEGORIES) do
        local category = categoryValue(name)
        local ok, list = pcall(viewer.GetCooldownViewerCategorySet, category, false)
        if ok and type(list) == "table" then
            for i = 1, #list do
                local cooldownID = list[i]
                local okInfo, info = pcall(viewer.GetCooldownViewerCooldownInfo, cooldownID)
                if okInfo and type(info) == "table" and info.isKnown == true and info.isInvisible ~= true then
                    local base, override = info.spellID, info.overrideSpellID
                    local shown = plainId(override) and override or (plainId(base) and base or nil)
                    if shown and not newSet[shown] and not (plainId(base) and newSet[base]) then
                        add(newSet, newEntries, shown, "client", plainId(base) and base or nil)
                    end
                end
            end
        end
    end
end

local function collectLearned(newSet, newEntries, class)
    local learned = classTable("learned", class, false)
    if not learned then
        return
    end
    for id, seconds in pairs(learned) do
        if validLearned(id, seconds) and CD.Known(id) then
            add(newSet, newEntries, id, "learned")
        end
    end
end

local function differs(a, b)
    for id, source in pairs(a) do
        if b[id] ~= source then
            return true
        end
    end
    for id in pairs(b) do
        if a[id] == nil then
            return true
        end
    end
    return false
end

-- Builds the watched set again (groups edited, spells changed, cooldown manager data loaded, something learned).
-- Returns true when the set changed; the message ZUI_WATCH_CHANGED goes out then. Never raises.
function W.Refresh()
    local newSet, newEntries = {}, {}
    local class = CD.Class()
    if class then
        local ok, err = pcall(function()
            collectGroups(newSet, newEntries, class)
            collectClient(newSet, newEntries)
            collectLearned(newSet, newEntries, class)
        end)
        if not ok then
            C.LogFailure(CD.KEY_WATCH, err)
            return false
        end
    end
    built = true
    if not differs(set, newSet) then
        return false
    end
    for id in pairs(set) do
        set[id] = nil
    end
    for id, source in pairs(newSet) do
        set[id] = source
    end
    entries = newEntries
    ids = {}
    for i = 1, #entries do
        ids[i] = entries[i].id
    end
    E.Fire("ZUI_WATCH_CHANGED")
    return true
end

-- Queries ---------------------------------------------------------------------------------------------------------------------

function W.Has(id)
    if C.secret(id) or type(id) ~= "number" then
        return false
    end
    return set[id] ~= nil
end

-- The watched spell ids, once per ability (read only).
function W.Ids()
    return ids
end

-- { { spellID =, name =, icon =, source = "group" | "client" | "learned" }, ... } sorted by name, for the settings page.
function W.List()
    local out = {}
    if not running() then
        return out
    end
    if not built then
        W.Refresh()
    end
    for i = 1, #entries do
        local e = entries[i]
        out[i] = { spellID = e.id, name = nameOf(e.id), icon = iconOf(e.id), source = e.source }
    end
    table.sort(out, byName)
    return out
end

-- Forgets the watched set (module switched off).
function W.Clear()
    for id in pairs(set) do
        set[id] = nil
    end
    entries, ids, built = {}, {}, false
end
