local ADDON, ns = ...

local C, DB, RM = ns.C, ns.DB, ns.RM

local type, pairs, pcall, tonumber, floor = type, pairs, pcall, tonumber, math.floor
local secret = C.secret
local Ev = RM.Eval

-- Buffing the group: who gets which buff, and what the button casts next. Pure functions without frames; everything the client is
-- asked goes through a reader (Grp.Client, on top of Ev.Client), so the rules can be checked without the client. Detection is by
-- spell ID, names only for ranks the data does not list. Nothing here allocates in the repeated path (ScanUnit, ScanAll, Roster,
-- Run): the context keeps its tables. The tables a caller gets are read only.
--
--   ctx = Grp.NewContext()          one per user. Then, all of it out of combat:
--   Grp.Spells(ctx)                 what the player can cast: on login, SPELLS_CHANGED, a changed reminder entry; Roster must follow
--   Grp.Roster(ctx)                 who is in the group (GROUP_ROSTER_UPDATE, roles, levels); reads the auras of everybody
--   Grp.ScanUnit(ctx, unit)         the auras of one member (UNIT_AURA); false when the unit is no member
--   Grp.ScanAll(ctx)                the auras of everybody (after a fight)
--   Grp.Run(ctx, cfg)               states and orders; cfg = RM.GroupCfg(). Returns ctx.n. Also after a change of range, bags, PvP
--                                   flag or choice, and at ctx.nextWake (a member that was put back returns).
--   Grp.Refresh(ctx, cfg)           Roster and Run
--
--   ctx.kinds[i]    a buff the player deals with: { key ("might", "priest_fort"), best (highest learned single spell, nil: not
--                   learned), greater (learned group version), reagent, count (of it in the bags), group (the group version while it
--                   can be cast) }. Empty: nothing to do for this character, show nothing.
--   ctx.choose      a paladin: one blessing per member, and the player can choose it (Grp.CanChoose)
--   ctx.locked      fight or secret auras: no orders, the states are those of the last run
--   ctx.count       members (0 without a group); ctx.open: missing buffs the queue serves
--   ctx.orders[1..ctx.n]            the queue, [1] is next: { member, unit, guid, spell, greater (true: group version), kind, covers
--                                   (members it serves), reagent }
--   ctx.roster[1..ctx.count]        the members in the order of the group (steady):
--       unit, guid, id (for Fail, Pin, Find), name, fullName ("Name-Realm" or nil), class (token or "UNKNOWN"), level, sub, role, me,
--       near (reachable), pvp, skip ("pvp": the queue leaves the member out, a click may still buff it), and what to show, of several
--       buffs the first missing one:
--       state   "mine" (there, from me) | "other" (there, from somebody else; `by` is the name or nil) | "missing" | "unreachable"
--               (missing or unreadable, and too far away, offline or dead) | "unknown" (unreadable) | "none" (nothing planned)
--       kind    key of the planned buff; spell: what a click on the member casts (nil: nothing)
--       choice  "unit", "class" or nil (automatic)
--   ctx.classes[1..ctx.classCount]  the rows of the overview: { class, count, kind, choice (true: chosen for the class), spell (group
--                                   version, nil: not learned or no reagent), reagent, unit, guid }; a click casts `spell` on `unit`
--
--   Grp.SamePlayer(ctx, rec)        rec = order, member or class row: is the same player still behind rec.unit (ask before a cast)
--   Grp.Fail(ctx, id)               the cast failed: the member stands at the end of the queue for Grp.DEFER seconds
--   Grp.Sent(ctx, id, key, greater) the cast went out: the member (group version: everybody near it reaches) counts as served for
--                                   Grp.WAIT seconds, until the aura is there (then Run)
--   Grp.HasClass()                  can this class buff a group at all, whatever is learned
--   Grp.Pin(ctx, id or nil)         keeps a member at the front while its blessing is being chosen
--   Grp.Find(ctx, id)               the member, also when nothing is left to do for it
--   Grp.CycleUnit(ctx, member, dir), Grp.CycleClass(ctx, class, dir)   dir 1 or -1: automatic -> every learned blessing -> automatic;
--                                   true when the choice changed (then Run)
--   Grp.SetClass(class, key or nil), Grp.ClassChoice(class)            the same choice for the settings page
--   Grp.ResetUnit(member), Grp.ResetClass(class), Grp.ForgetAll()      back to automatic
--
-- Stored per character: DB.Char().reminders.blessClass[CLASS] = key, blessUnit["Name-Realm"] = { key, server time }. Reading never
-- stores anything; the first choice of the player does.
local Grp = { DEFER = 6, WAIT = 2, MAX_UNITS = 200, GROUP_MIN = 3 }
RM.Group = Grp

-- How many levels a rank may be above its target; nil: no limit, the highest learned rank. Classic hands a low target the rank that
-- fits by itself (limit there: 10 levels). For WoW Forever no limit is proven, so none is applied.
Grp.LEVEL_GAP = nil

local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID", "UNKNOWN" }
local IS_CLASS = {}
for i = 1, #CLASSES do
    IS_CLASS[CLASSES[i]] = true
end

local function wipe(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

-- Resets the values and keeps the keys: filling the table again needs no new memory.
local function reset(t, value)
    for k in pairs(t) do
        t[k] = value
    end
end

local function blessings()
    local list = ns.BuffData and ns.BuffData.blessings
    return type(list) == "table" and list or nil
end

local function isBlessing(key)
    local list = blessings()
    if type(key) == "string" and list then
        for i = 1, #list do
            if list[i].key == key then
                return true
            end
        end
    end
    return false
end

-- The stored choice ------------------------------------------------------------------------------------------------------------

local function serverNow()
    return type(GetServerTime) == "function" and tonumber(GetServerTime()) or time()
end

local function dropOldest(units)
    local oldest, at
    for key, row in pairs(units) do
        if not at or row[2] < at or (row[2] == at and key < oldest) then
            oldest, at = key, row[2]
        end
    end
    if oldest then
        units[oldest] = nil
    end
end

local function countOf(t)
    local n = 0
    for _ in pairs(t) do
        n = n + 1
    end
    return n
end

local function repairClasses(raw)
    local out = {}
    for class, key in pairs(raw) do
        if IS_CLASS[class] and class ~= "UNKNOWN" and isBlessing(key) then
            out[class] = key
        end
    end
    return out
end

local function repairUnits(raw)
    local out = {}
    for name, row in pairs(raw) do
        if type(name) == "string" and #name <= 100 and name:find("^[^%-]+%-.") and type(row) == "table" and isBlessing(row[1]) then
            local at = row[2]
            if type(at) ~= "number" or at ~= at or at < 0 or at == math.huge then
                at = 0
            end
            out[name] = { row[1], at }
        end
    end
    for _ = Grp.MAX_UNITS + 1, countOf(out) do
        dropOldest(out)
    end
    return out
end

-- The choices of this character, by class and by player, to read. Reading stores nothing: `view` is a repaired copy of what is
-- stored (`raw`), made again when the store has another table (another character, a reload). The first real choice stores it.
local NONE = {}
local view = { class = NONE, unit = NONE }
local raw = {}

local function stores()
    local store = DB.Char().reminders
    local class, unit
    if type(store) == "table" then
        class, unit = store.blessClass, store.blessUnit
    end
    if class ~= raw.class then
        raw.class, view.class = class, type(class) == "table" and repairClasses(class) or NONE
    end
    if unit ~= raw.unit then
        raw.unit, view.unit = unit, type(unit) == "table" and repairUnits(unit) or NONE
    end
    return view.class, view.unit
end
Grp.Stores = stores

-- The table to write into, "class" or "unit".
local function writable(which)
    stores()
    if view[which] == NONE then
        view[which] = {}
    end
    RM.CharStore()[which == "class" and "blessClass" or "blessUnit"] = view[which]
    raw[which] = view[which]
    return view[which]
end

function Grp.ClassChoice(class)
    return (stores())[class]
end

-- key nil: automatic. True when something changed.
function Grp.SetClass(class, key)
    if not IS_CLASS[class or false] or class == "UNKNOWN" or (key ~= nil and not isBlessing(key)) then
        return false
    end
    if (stores())[class] == key then
        return false
    end
    writable("class")[class] = key
    return true
end

function Grp.ResetClass(class)
    return Grp.SetClass(class, nil)
end

local function setUnit(member, key)
    local name = member and member.fullName
    if type(name) ~= "string" then
        return false
    end
    local _, units = stores()
    local old = units[name]
    if (old and old[1]) == key then
        return false
    end
    units = writable("unit")
    if key == nil then
        units[name] = nil
        return true
    end
    if not old then
        while countOf(units) >= Grp.MAX_UNITS do
            dropOldest(units)
        end
    end
    units[name] = { key, serverNow() }
    return true
end

function Grp.ResetUnit(member)
    return setUnit(member, nil)
end

function Grp.ForgetAll()
    local store = DB.Char().reminders
    if type(store) == "table" then
        store.blessClass, store.blessUnit = nil, nil
    end
end

-- Context and spells -----------------------------------------------------------------------------------------------------------

function Grp.NewContext(reader)
    return {
        read = reader or Grp.Client,
        kinds = {}, kindOf = {},   -- key -> index
        byID = {}, byName = {},    -- aura -> index of the kind
        choose = false, locked = false,
        pool = {},                 -- member tables, reused
        roster = {}, list = {},    -- the members: as in the group, and in the order of the queue
        count = 0,
        units = {}, subs = {},     -- scratch of the roster
        orders = {}, spare = {}, n = 0, open = 0, -- spare: order tables, reused
        classes = {}, rows = {}, classCount = 0,  -- rows: class -> its table, reused
        tally = {},                -- kind -> area (see areaOf) -> members that need it
        done = {},                 -- kind -> area -> the group version stands in the queue
        area = {},                 -- class -> the kind its group version brings
        defer = {},                -- member id -> until when it stands at the end
        sent = {}, sentAt = {},    -- member id -> the buff that was just cast on it, and until when that counts
        pin = nil, nextWake = nil,
    }
end

-- The learned ranks of a chain by the level the client gives them (without a level: in the order of the data).
local function learnRanks(read, chain, spells, levels)
    for i = 1, #chain do
        local id = chain[i]
        if read.playerSpell(id) then
            local level = read.spellLevel(id)
            local at = #spells + 1
            while at > 1 and level and levels[at - 1] and levels[at - 1] > level do
                spells[at], levels[at] = spells[at - 1], levels[at - 1]
                at = at - 1
            end
            spells[at], levels[at] = id, level or false
        end
    end
end

local function addKind(ctx, data)
    local read = ctx.read
    local kind = { key = data.key, data = data, spells = {}, levels = {}, count = 0 }
    local chain = data.ranks[1]
    learnRanks(read, chain, kind.spells, kind.levels)
    kind.best = kind.spells[#kind.spells]
    local index = #ctx.kinds + 1
    ctx.kinds[index] = kind
    ctx.kindOf[kind.key] = index
    ctx.tally[index], ctx.done[index] = ctx.tally[index] or {}, ctx.done[index] or {}
    for i = 1, #chain do
        ctx.byID[chain[i]] = index
    end
    local name = read.spellName(chain[1])
    if name then
        ctx.byName[name] = index
    end
    local also = data.also
    if also then
        local reagents = ns.BuffData.groupReagents or {}
        for i = 1, #also do
            ctx.byID[also[i]] = index
            if reagents[also[i]] and read.playerSpell(also[i]) then
                kind.greater, kind.reagent = also[i], reagents[also[i]]
            end
        end
        name = read.spellName(also[1])
        if name then
            ctx.byName[name] = index
        end
    end
    return kind
end

function Grp.HasClass()
    local class = RM.Class()
    if class == "PALADIN" then
        return blessings() ~= nil
    end
    local cat = RM.Catalog(class)
    for i = 1, #cat do
        if cat[i].data.group then
            return true
        end
    end
    return false
end

function Grp.Spells(ctx)
    ctx.kinds = {}
    wipe(ctx.kindOf)
    wipe(ctx.byID)
    wipe(ctx.byName)
    ctx.count, ctx.n, ctx.open, ctx.classCount = 0, 0, 0, 0
    local class = RM.Class()
    ctx.choose = class == "PALADIN" and blessings() ~= nil
    if ctx.choose then
        -- all of them: a blessing the player has not learned may lie on a member from another paladin
        local list, any = blessings(), false
        for i = 1, #list do
            any = addKind(ctx, list[i]).best ~= nil or any
        end
        if not any then
            ctx.kinds = {}
        end
        return
    end
    local cat = RM.Catalog(class)
    for i = 1, #cat do
        local rec = cat[i]
        if rec.data.group and RM.IsOn(rec) and Ev.IsLearned(ctx.read, rec.data) then
            addKind(ctx, rec.data)
        end
    end
end

local function spellFor(kind, level)
    local gap = Grp.LEVEL_GAP
    if gap and level and level > 0 then
        local spells, levels = kind.spells, kind.levels
        for i = #spells, 1, -1 do
            if not levels[i] or levels[i] <= level + gap then
                return spells[i]
            end
        end
        return spells[1]
    end
    return kind.best
end

-- Members ------------------------------------------------------------------------------------------------------------------------

-- One aura of a member (called by the reader). source nil: who cast it is unknown.
function Grp.AddAura(ctx, m, spell, name, source)
    local k = spell and ctx.byID[spell] or name and ctx.byName[name]
    if not k then
        return
    end
    local read = ctx.read
    if source == nil then
        m.src[k] = m.src[k] or "unknown"
    elseif read.isMe(source) then
        m.src[k], m.from[k] = "me", false
    elseif m.src[k] ~= "me" then
        m.src[k], m.from[k] = "other", read.unitName(source) or false
    end
end

local function clearAuras(ctx, m)
    for k = 1, #ctx.kinds do
        m.src[k], m.from[k] = false, false
    end
end

local function scan(ctx, m)
    clearAuras(ctx, m)
    local read = ctx.read
    m.readable = not read.aurasLocked() and read.unitAuras(ctx, m) == true
    if not m.readable then
        clearAuras(ctx, m)
    end
end

function Grp.ScanAll(ctx)
    for i = 1, ctx.count do
        scan(ctx, ctx.roster[i])
    end
end

function Grp.ScanUnit(ctx, unit)
    for i = 1, ctx.count do
        local m = ctx.roster[i]
        if m.unit == unit or m.token == unit then
            scan(ctx, m)
            return true
        end
    end
    return false
end

function Grp.Roster(ctx)
    local read = ctx.read
    local units, subs = ctx.units, ctx.subs
    local count = #ctx.kinds > 0 and read.members(units, subs) or 0
    ctx.count = count
    ctx.n, ctx.open, ctx.classCount = 0, 0, 0
    local roster, list, pool = ctx.roster, ctx.list, ctx.pool
    for i = 1, count do
        local m = pool[i]
        if not m then
            m = { src = {}, from = {}, slotKind = {}, slotState = {} }
            pool[i] = m
        end
        roster[i], list[i] = m, m
        local unit = units[i]
        m.token, m.me = unit, read.isMe(unit) == true
        if m.me then
            unit = "player"
        end
        m.unit, m.place, m.sub = unit, i, subs[i] or 1
        m.guid, m.name, m.fullName = read.guid(unit), read.unitName(unit), read.fullName(unit)
        m.id = m.guid or m.fullName or unit
        local class = read.class(unit)
        m.class = IS_CLASS[class or false] and class or "UNKNOWN"
        m.level, m.role = read.level(unit), read.role(unit)
        m.state, m.near, m.pvp, m.late = "unknown", false, false, false
        m.kind, m.spell, m.by, m.choice, m.skip = nil, nil, nil, nil, nil
        scan(ctx, m)
    end
    for i = #list, count + 1, -1 do
        roster[i], list[i] = nil, nil
    end
end

function Grp.Find(ctx, id)
    if id == nil then
        return nil
    end
    for i = 1, ctx.count do
        if ctx.roster[i].id == id then
            return ctx.roster[i]
        end
    end
end

function Grp.Pin(ctx, id)
    ctx.pin = id
end

function Grp.Fail(ctx, id)
    if id ~= nil then
        ctx.defer[id] = ctx.read.now() + Grp.DEFER
    end
end

function Grp.SamePlayer(ctx, rec)
    local guid = rec and rec.guid
    return guid ~= nil and ctx.read.guid(rec.unit) == guid
end

-- Choice -------------------------------------------------------------------------------------------------------------------------

function Grp.CanChoose(ctx)
    return ctx.choose and #ctx.kinds > 0
end

-- The choice after `key` (nil: automatic) among the learned blessings; nil is automatic again.
local function nextKey(ctx, key, dir)
    local kinds = ctx.kinds
    local n = #kinds
    local at = key and ctx.kindOf[key] or 0
    dir = dir and dir < 0 and -1 or 1
    for _ = 1, n + 1 do
        at = at + dir
        if at > n then
            at = 0
        elseif at < 0 then
            at = n
        end
        if at == 0 then
            return nil
        end
        if kinds[at].best then
            return kinds[at].key
        end
    end
    return nil
end

function Grp.CycleUnit(ctx, member, dir)
    if not Grp.CanChoose(ctx) or not member or not member.fullName then
        return false
    end
    local _, units = stores()
    local row = units[member.fullName]
    return setUnit(member, nextKey(ctx, row and row[1], dir))
end

function Grp.CycleClass(ctx, class, dir)
    if not Grp.CanChoose(ctx) then
        return false
    end
    return Grp.SetClass(class, nextKey(ctx, Grp.ClassChoice(class), dir))
end

-- What each member gets ------------------------------------------------------------------------------------------------------------

local function learnedKind(ctx, key)
    local k = key and ctx.kindOf[key]
    return k and ctx.kinds[k].best and k or nil
end

local function orderOf(m)
    local orders = ns.BuffData.blessingOrder or {}
    if m.role == "TANK" and orders.TANK then
        return orders.TANK
    end
    if m.role == "HEALER" and orders.HEALER then
        return orders.HEALER
    end
    return orders[m.class]
end

local PRESENT = { me = "mine", other = "other", unknown = "other" }

-- The blessing of a member: index of the kind (nil: none) and state. An own choice wins; the automatic is content with any
-- blessing from me and otherwise takes the first of its order that no other paladin has given.
local function resolveBlessing(ctx, m, chosen)
    local src = m.src
    if chosen then
        if not m.readable then
            return chosen, "unknown"
        end
        return chosen, src[chosen] and PRESENT[src[chosen]] or "missing"
    end
    local order = orderOf(m)
    local first, free
    for i = 1, order and #order or 0 do
        local k = learnedKind(ctx, order[i])
        if k then
            first = first or k
            if not free and not src[k] then
                free = k
            end
        end
    end
    if not m.readable then
        return first, "unknown"
    end
    local unsure = false
    for k = 1, #ctx.kinds do
        if src[k] == "me" then
            return k, "mine"
        end
        unsure = unsure or src[k] == "unknown"
    end
    -- a blessing without a readable caster may be mine: replacing it would be a guess
    if unsure then
        return free or first, "unknown"
    end
    if free then
        return free, "missing"
    end
    return first, first and "other" or "none"
end

local function resolve(ctx, m, slots, classes, units)
    m.choice = nil
    local shown
    for s = 1, slots do
        local k, state
        if ctx.choose then
            local row = m.fullName and units[m.fullName]
            local chosen = learnedKind(ctx, row and row[1])
            if chosen then
                m.choice = "unit"
            else
                chosen = learnedKind(ctx, classes[m.class])
                m.choice = chosen and "class" or nil
            end
            k, state = resolveBlessing(ctx, m, chosen)
        else
            k = s
            state = not m.readable and "unknown" or m.src[k] and PRESENT[m.src[k]] or "missing"
        end
        if state == "missing" and ctx.sent[m.id] == ctx.kinds[k].key then
            state = "mine" -- just cast, the aura is on its way
        end
        if state == "missing" and m.near and not m.me
            and ctx.read.spellInRange(spellFor(ctx.kinds[k], m.level), m.unit) == false then
            m.near = false
        end
        if not m.near and (state == "missing" or state == "unknown") then
            state = "unreachable"
        end
        m.slotKind[s], m.slotState[s] = k or false, state
        if state == "missing" then
            shown = shown or s
        end
    end
    if not shown then
        shown = 1
        for s = slots, 1, -1 do
            if m.slotState[s] == "unreachable" or m.slotState[s] == "unknown" then
                shown = s
            end
        end
    end
    local k = m.slotKind[shown]
    m.state = m.slotState[shown]
    m.kind = k and ctx.kinds[k].key or nil
    m.spell = k and spellFor(ctx.kinds[k], m.level) or nil
    m.by = m.state == "other" and m.from[k] or nil
end

-- Orders -----------------------------------------------------------------------------------------------------------------------------

-- Myself, tanks, the rest; within that the subgroup and the place.
local function sortKey(ctx, m)
    if ctx.pin ~= nil and m.id == ctx.pin then
        return -1
    end
    return (m.me and 0 or m.role == "TANK" and 1 or 2) * 1000 + m.sub * 50 + m.place
end

local function sortList(ctx)
    local list = ctx.list
    for i = 2, ctx.count do
        local m = list[i]
        local at = i
        while at > 1 and list[at - 1].sort > m.sort do
            list[at] = list[at - 1]
            at = at - 1
        end
        list[at] = m
    end
end

local function needs(m, s)
    return m.slotState[s] == "missing" and not m.skip
end

-- May the greater blessing `k` go to `class`: it reaches everybody of the class. Not when it would replace a blessing from me that
-- is right, or bring somebody another one than the automatic plans for them (it would then be content with the wrong one). An own
-- choice that is still open does not count: it is cast afterwards.
local function classAllows(ctx, class, k)
    for i = 1, ctx.count do
        local m = ctx.roster[i]
        if m.class == class then
            if m.skip then
                return false
            end
            local other, state = m.slotKind[1], m.slotState[1]
            if other and other ~= k and (state == "mine" or not m.choice and (state == "missing" or state == "unreachable")) then
                return false
            end
        end
    end
    return true
end

local function classKind(ctx, class)
    local best, most
    for k = 1, #ctx.kinds do
        local need = ctx.tally[k][class] or 0
        if need >= Grp.GROUP_MIN and (not most or need > most) and ctx.kinds[k].group and classAllows(ctx, class, k) then
            best, most = k, need
        end
    end
    return best or false
end

local function push(ctx, m, k, greater, covers)
    local n = ctx.n + 1
    ctx.n = n
    local order = ctx.spare[n]
    if not order then
        order = {}
        ctx.spare[n] = order
    end
    ctx.orders[n] = order
    local kind = ctx.kinds[k]
    order.member, order.unit, order.guid, order.kind = m, m.unit, m.guid, kind.key
    order.greater, order.covers = greater, covers
    order.spell = greater and kind.group or spellFor(kind, m.level)
    order.reagent = greater and kind.reagent or nil
end

-- The area a group version reaches: the class of a paladin's target, otherwise the whole group or raid (WoW Forever: the prayers,
-- the gifts and Arcane Brilliance reach all raid members, SpellEffect target 56 in 1.60.1.71542, not only the subgroup).
local function areaOf(ctx, m)
    return ctx.choose and m.class or "ALL"
end

function Grp.Sent(ctx, id, key, greater)
    local m = ctx.kindOf[key or false] and Grp.Find(ctx, id)
    if not m then
        return
    end
    local till, area = ctx.read.now() + Grp.WAIT, areaOf(ctx, m)
    for i = 1, ctx.count do
        local other = ctx.roster[i]
        if other == m or greater and other.near and areaOf(ctx, other) == area then
            ctx.sent[other.id], ctx.sentAt[other.id] = key, till
        end
    end
end

local function firstNeeding(ctx, s, k, area)
    for pass = 1, 2 do
        for i = 1, ctx.count do
            local m = ctx.list[i]
            if m.late == (pass == 2) and needs(m, s) and m.slotKind[s] == k and areaOf(ctx, m) == area then
                return m
            end
        end
    end
end

-- The order for member `m`: one group version for its area where enough need it, otherwise the single one. A greater blessing
-- stands before the single ones of its class, so it never covers an exception that was just cast.
local function enqueue(ctx, m, s, greaterOn, flagged)
    local k, area = m.slotKind[s], areaOf(ctx, m)
    local g
    if ctx.choose then
        g = ctx.area[area] or nil
    elseif greaterOn and not flagged and ctx.kinds[k].group and ctx.tally[k][area] >= Grp.GROUP_MIN then
        g = k
    end
    if g and not ctx.done[g][area] then
        ctx.done[g][area] = true
        push(ctx, firstNeeding(ctx, s, g, area), g, true, ctx.tally[g][area])
    end
    if g ~= k then
        push(ctx, m, k, false, 1)
    end
end

local function classRows(ctx, classes)
    ctx.classCount = 0
    for c = 1, #CLASSES do
        local class = CLASSES[c]
        local count, target, any = 0, nil, nil
        local k = ctx.choose and learnedKind(ctx, classes[class]) or nil
        local chosen = k ~= nil
        for i = 1, ctx.count do
            local m = ctx.roster[i]
            if m.class == class then
                count = count + 1
                any = any or m
                if not k and m.choice ~= "unit" then
                    k = ctx.kindOf[m.kind or false]
                end
                if m.near and not target then
                    target = m
                end
            end
        end
        if count > 0 then
            local n = ctx.classCount + 1
            ctx.classCount = n
            local row = ctx.rows[class]
            if not row then
                row = { class = class }
                ctx.rows[class] = row
            end
            ctx.classes[n] = row
            k = k or ctx.kindOf[any.kind or false]
            local kind = k and ctx.kinds[k]
            row.count, row.choice, row.kind = count, chosen, kind and kind.key or nil
            row.spell, row.reagent = target and kind and kind.group or nil, kind and kind.reagent or nil
            row.unit, row.guid = target and target.unit or nil, target and target.guid or nil
        end
    end
    for i = #ctx.classes, ctx.classCount + 1, -1 do
        ctx.classes[i] = nil
    end
end

function Grp.Run(ctx, cfg)
    local read = ctx.read
    ctx.n, ctx.open, ctx.nextWake = 0, 0, nil
    for i = #ctx.orders, 1, -1 do
        ctx.orders[i] = nil
    end
    ctx.locked = read.aurasLocked()
    local kinds = ctx.kinds
    if ctx.locked or ctx.count == 0 or #kinds == 0 then
        return 0
    end
    local now = read.now()
    local mePvp = read.pvp("player") == true
    for k = 1, #kinds do
        local kind = kinds[k]
        kind.count = kind.reagent and read.itemCount(kind.reagent) or 0
        kind.group = kind.count > 0 and kind.greater or nil
        reset(ctx.tally[k], 0)
        reset(ctx.done[k], false)
    end
    reset(ctx.area, false)
    for id, at in pairs(ctx.defer) do
        if at <= now then
            ctx.defer[id] = nil
        elseif not ctx.nextWake or at < ctx.nextWake then
            ctx.nextWake = at
        end
    end
    for id, at in pairs(ctx.sentAt) do
        if at <= now then
            ctx.sent[id], ctx.sentAt[id] = nil, nil
        elseif not ctx.nextWake or at < ctx.nextWake then
            ctx.nextWake = at
        end
    end
    local slots = ctx.choose and 1 or #kinds
    local classes, units
    if ctx.choose then
        classes, units = stores()
    end
    local flagged = false
    for i = 1, ctx.count do
        local m = ctx.roster[i]
        m.near = read.near(m.unit, m.me) == true
        m.pvp = read.pvp(m.unit) == true
        -- buffing a flagged player would flag me too
        m.skip = m.pvp and not mePvp and not m.me and "pvp" or nil
        flagged = flagged or m.skip ~= nil
        m.late = ctx.defer[m.id] ~= nil and m.id ~= ctx.pin
        m.sort = sortKey(ctx, m)
        resolve(ctx, m, slots, classes, units)
        for s = 1, slots do
            if needs(m, s) then
                ctx.open = ctx.open + 1
                local tally, area = ctx.tally[m.slotKind[s]], areaOf(ctx, m)
                tally[area] = (tally[area] or 0) + 1
            end
        end
    end
    sortList(ctx)
    classRows(ctx, classes)
    local greaterOn = not cfg or cfg.greater ~= false
    if ctx.choose and greaterOn then
        for i = 1, ctx.classCount do
            local class = ctx.classes[i].class
            if class ~= "UNKNOWN" then
                ctx.area[class] = classKind(ctx, class)
            end
        end
    end
    -- everybody with the first buff, then the next one; members that were put back come after all of it
    for pass = 1, ctx.open > 0 and 2 or 0 do
        for s = 1, slots do
            for i = 1, ctx.count do
                local m = ctx.list[i]
                if m.late == (pass == 2) and needs(m, s) then
                    enqueue(ctx, m, s, greaterOn, flagged)
                end
            end
        end
    end
    return ctx.n
end

function Grp.Refresh(ctx, cfg)
    Grp.Roster(ctx)
    return Grp.Run(ctx, cfg)
end

-- The client ---------------------------------------------------------------------------------------------------------------------------
-- What the group needs beyond Ev.Client. An unreadable answer is nil ("unknown").

local Client = setmetatable({}, { __index = Ev.Client })
Grp.Client = Client
local ask = Ev.Client.ask

local function text(value)
    return type(value) == "string" and value ~= "" and value or nil
end

-- The members with their subgroup, the player included; returns their number, 0 without a group.
function Client.members(units, subs)
    local n = 0
    if ask(_G.IsInRaid) == true then
        for i = 1, math.min(tonumber((ask(_G.GetNumGroupMembers))) or 0, 40) do
            local unit = RM.RAID_UNITS[i]
            if ask(_G.UnitExists, unit) == true then
                n = n + 1
                units[n], subs[n] = unit, 1
                if type(_G.GetRaidRosterInfo) == "function" then
                    local ok, _, _, sub = pcall(_G.GetRaidRosterInfo, i)
                    if ok and not secret(sub) and type(sub) == "number" then
                        subs[n] = sub
                    end
                end
            end
        end
    elseif ask(_G.IsInGroup) == true then
        n = 1
        units[1], subs[1] = "player", 1
        for i = 1, 4 do
            local unit = RM.PARTY_UNITS[i]
            if ask(_G.UnitExists, unit) == true then
                n = n + 1
                units[n], subs[n] = unit, 1
            end
        end
    end
    return n
end

function Client.inRaid()
    return ask(_G.IsInRaid) == true
end

function Client.isMe(unit)
    return unit == "player" or ask(_G.UnitIsUnit, unit, "player") == true
end

function Client.guid(unit)
    return text((ask(_G.UnitGUID, unit)))
end

function Client.unitName(unit)
    return text((ask(_G.UnitName, unit)))
end

-- "Name-Realm", also for the own realm.
function Client.fullName(unit)
    local name, realm = ask(_G.UnitName, unit)
    realm = text(realm) or text((ask(_G.GetNormalizedRealmName)))
    return text(name) and realm and name .. "-" .. realm or nil
end

function Client.class(unit)
    local _, class = ask(_G.UnitClass, unit)
    return text(class)
end

function Client.level(unit)
    return tonumber((ask(_G.UnitLevel, unit)))
end

function Client.role(unit)
    if ns.Holders and ns.Holders.IsTank(unit) then
        return "TANK"
    end
    return text((ask(_G.UnitGroupRolesAssigned, unit)))
end

function Client.pvp(unit)
    return ask(_G.UnitIsPVP, unit)
end

-- Can the member be buffed now, as far as distance and life go. Too far away to be seen, the list of auras is empty, not unreadable.
function Client.near(unit, me)
    if me then
        return ask(_G.UnitIsDeadOrGhost, "player") ~= true
    end
    return Client.reachable(unit) and ask(_G.UnitIsVisible, unit) ~= false
end

-- nil: the client gives no answer for this spell and unit.
function Client.spellInRange(spell, unit)
    local api = _G.C_Spell
    if not spell or type(api) ~= "table" then
        return nil
    end
    return (ask(api.IsSpellInRange, spell, unit))
end

-- The level a rank is learned at.
function Client.spellLevel(spell)
    local api = _G.C_Spell
    local level = type(api) == "table" and tonumber((ask(api.GetSpellLevelLearned, spell))) or nil
    return level and level > 0 and floor(level) or nil
end

function Client.itemCount(item)
    local api = _G.C_Item
    return type(api) == "table" and tonumber((ask(api.GetItemCount, item))) or 0
end

local function readAura(aura)
    return aura.spellId, aura.name, aura.sourceUnit
end

-- Hands the buffs of a member to Grp.AddAura; false when one of them cannot be read.
function Client.unitAuras(ctx, m)
    local api = _G.C_UnitAuras
    if type(api) ~= "table" or type(api.GetUnitAuras) ~= "function" then
        return false
    end
    local ok, list = pcall(api.GetUnitAuras, m.unit, "HELPFUL")
    if not ok or secret(list) or type(list) ~= "table" then
        return false
    end
    for i = 1, #list do
        local aura = list[i]
        if secret(aura) or type(aura) ~= "table" then
            return false
        end
        local got, spell, name, source = pcall(readAura, aura)
        if not got or secret(spell) or secret(name) then
            return false
        end
        Grp.AddAura(ctx, m, spell, name, not secret(source) and text(source) or nil)
    end
    return true
end
