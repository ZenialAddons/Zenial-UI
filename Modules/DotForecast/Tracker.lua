local ADDON, ns = ...

local C, Dots = ns.C, ns.Dots

local type, pairs, next = type, pairs, next
local floor = math.floor
local GetTime = GetTime
local UnitExists, UnitIsDeadOrGhost, UnitGUID, UnitTokenFromGUID = UnitExists, UnitIsDeadOrGhost, UnitGUID, UnitTokenFromGUID
local UnitIsUnit = UnitIsUnit
local plain, call = C.plain, C.call

-- The own DoTs per enemy (DOT-FORECAST.md 4 and 5): entries and dots from a pool, the remembered target of a cast, the window
-- for avoided casts, the binding of units to entries and the forecast of what the dots still deal.
local Tracker = {}
Dots.Tracker = Tracker

local STATS = Dots.stats
local Spells = Dots.Spells

local CONFIRM, CONFIRM_PROJECTILE = 0.5, 1.6    -- seconds after the cast in which a miss can still take the dot back
local CHANNEL_WINDOW = 0.5
local MAX_DOTS = 16

local BINDABLE = { target = true, focus = true }

local byGuid, byToken = {}, {}
local list, nList = {}, 0
local entryPool, dotPool = {}, {}
local lastNow, lastSeq = 0, 0
local factor = 0.9
local notify
local channelEntry, channelDot
local lastUnconfirmed = 0
local nBound, nPending, needOn, bindHook = 0, 0, false, nil

local function round(v)
    return floor(v + 0.5)
end

local function touch()
    if notify then
        notify()
    end
end

-- Units and entries ----------------------------------------------------------------------------------------------

function Dots.Guid(unit)
    local guid = plain(call(UnitGUID, unit))
    if type(guid) == "string" then
        return guid
    end
end

function Dots.For(unit, guid)
    if nList == 0 or type(unit) ~= "string" then
        return nil
    end
    local entry = byToken[unit]
    if entry then
        return entry
    end
    if guid == nil then -- false means "known unreadable": no lookup
        guid = Dots.Guid(unit)
    end
    if guid then
        entry = byGuid[guid]
        if entry then
            return entry
        end
    end
    if unit == "target" or unit == "focus" then
        local resolve = Dots.ResolvePlate
        local token = resolve and resolve(unit)
        if token then
            return byToken[token]
        end
    end
    return nil
end

function Dots.Now()
    return lastNow
end

function Tracker.Count()
    return nList
end

-- The running entries and their number, in no fixed order (entry.seq is the order in which they were made). Read only.
function Tracker.Entries()
    return list, nList
end

function Tracker.SetNotify(fn)
    notify = fn
end

function Tracker.RefreshSettings()
    factor = Dots.Caution() == "careful" and 0.9 or 1
end

local function newEntry()
    return { guid = nil, tokens = {}, nTokens = 0, dots = {}, n = 0, total = 0, kill = 0, parts = { 0, 0, 0, 0 },
        schools = { 0, 0, 0, 0 }, nParts = 0, ver = 0, isPlayer = false, idx = 0 }
end

local function acquireEntry()
    local e = table.remove(entryPool) or newEntry()
    e.guid, e.nTokens, e.n, e.total, e.kill, e.nParts, e.isPlayer = nil, 0, 0, 0, 0, 0, false
    for i = 1, 4 do
        e.parts[i], e.schools[i] = 0, 0
    end
    e.name, e.surname = nil, nil
    lastSeq = lastSeq + 1
    e.seq = lastSeq
    e.ver = e.ver + 1
    nList = nList + 1
    list[nList] = e
    e.idx = nList
    return e
end

local function acquireDot()
    local d = table.remove(dotPool) or {}
    d.spell, d.key, d.school, d.start, d.interval, d.ticks, d.expires, d.tick = 0, 0, 1, 0, 1, 1, 0, 0
    d.ramp, d.channel, d.confirmAt, d.prev, d.accounted, d.baseTick, d.direct, d.name = false, false, 0, nil, 0, 0, 0, nil
    d.unlearned = false
    return d
end

local function freeDot(d)
    if d == channelDot then
        channelEntry, channelDot = nil, nil
    end
    local prev = d.prev
    d.prev = nil
    if prev then
        freeDot(prev)
    end
    dotPool[#dotPool + 1] = d
end

local function closeDot(d, endTime, certain)
    Dots.Learn.Closed(d, endTime, certain)
end

local function removeDotAt(e, i)
    local dots, n = e.dots, e.n
    for j = i, n - 1 do
        dots[j] = dots[j + 1]
    end
    dots[n] = nil
    e.n = n - 1
end

-- The events that unbind tokens are needed while a token is bound or a cast without readable guid waits for its success.
local function refreshNeed()
    local need = nBound > 0 or nPending > 0
    if need ~= needOn then
        needOn = need
        if bindHook then
            bindHook(need)
        end
    end
end

-- Number of pending casts without readable guid (Cast.lua).
function Tracker.SetPending(n)
    nPending = n
    refreshNeed()
end

local function setToken(token, e)
    if byToken[token] == nil then
        nBound = nBound + 1
    end
    byToken[token] = e
    refreshNeed()
end

local function clearToken(token)
    if byToken[token] ~= nil then
        byToken[token] = nil
        nBound = nBound - 1
        refreshNeed()
    end
end

-- The module registers the events that unbind tokens only while some entry is bound to one: hook(true) / hook(false).
function Tracker.SetBindHook(fn)
    bindHook = fn
end

local function releaseEntry(e, now, certain)
    local dots = e.dots
    for i = e.n, 1, -1 do
        local d = dots[i]
        closeDot(d, now, certain)
        dots[i] = nil
        freeDot(d)
    end
    e.n = 0
    if e.guid then
        byGuid[e.guid] = nil
        e.guid = nil
    end
    for token in pairs(e.tokens) do
        clearToken(token)
        e.tokens[token] = nil
    end
    e.nTokens = 0
    local idx, last = e.idx, list[nList]
    list[idx] = last
    last.idx = idx
    list[nList] = nil
    nList = nList - 1
    entryPool[#entryPool + 1] = e
    touch()
end

local function bind(e, token)
    local old = byToken[token]
    if old == e then
        return
    end
    setToken(token, e)
    e.tokens[token] = true
    e.nTokens = e.nTokens + 1
    if old then
        old.tokens[token] = nil
        old.nTokens = old.nTokens - 1
        if not old.guid and old.nTokens == 0 then
            releaseEntry(old, lastNow, false)
        end
    end
    STATS.tokenBound = STATS.tokenBound + 1
end

-- A unit token stops meaning the unit it meant (target change, plate reused or removed).
function Tracker.Unbind(token)
    if next(byToken) == nil then
        return
    end
    local e = byToken[token]
    if not e then
        return
    end
    clearToken(token)
    e.tokens[token] = nil
    e.nTokens = e.nTokens - 1
    if not e.guid and e.nTokens == 0 then
        releaseEntry(e, GetTime(), false)
    end
    touch()
end

local function bindable(token)
    return token and BINDABLE[token] == true
end

-- The guid of the cast target is readable now, but an entry was made before by token only (the guid was unreadable then): the
-- entry still bound to the token of the cast target is the same unit and takes the guid.
local function adoptGuid(slot)
    local e = bindable(slot.unit) and byToken[slot.unit] or nil
    if not e and slot.plate then
        e = byToken[slot.plate]
    end
    if e and not e.guid then
        e.guid = slot.guid
        byGuid[slot.guid] = e
        return e
    end
    return nil
end

-- The guid is unreadable now, but an entry with a guid exists for the very unit of the cast target (readable before): found over
-- the token the guid gives; the cast token is bound to it then.
local function entryByIdentity(slot)
    if nList == 0 or not (bindable(slot.unit) or slot.plate) or type(UnitTokenFromGUID) ~= "function"
        or type(UnitIsUnit) ~= "function" then
        return nil
    end
    for i = 1, nList do
        local e = list[i]
        if e.guid then
            local token = plain(call(UnitTokenFromGUID, e.guid))
            if type(token) == "string" and token ~= "" then
                local mine = bindable(slot.unit) and plain(call(UnitIsUnit, token, slot.unit)) == true
                local onPlate = not mine and slot.plate and plain(call(UnitIsUnit, token, slot.plate)) == true
                if mine or onPlate then
                    if bindable(slot.unit) then
                        bind(e, slot.unit)
                    end
                    if slot.plate then
                        bind(e, slot.plate)
                    end
                    return e
                end
            end
        end
    end
    return nil
end

local function lookup(slot)
    if slot.guid then
        return byGuid[slot.guid] or adoptGuid(slot)
    end
    local e = bindable(slot.unit) and byToken[slot.unit] or nil
    if not e and slot.plate then
        e = byToken[slot.plate]
    end
    return e or entryByIdentity(slot)
end

-- The entry of a cast target; made when missing. nil when the target cannot be told apart from others later.
local function entryFor(slot)
    local e = lookup(slot)
    if e then
        if not e.guid then
            if bindable(slot.unit) then
                bind(e, slot.unit)
            end
            if slot.plate then
                bind(e, slot.plate)
            end
        end
        return e
    end
    if not slot.guid and not bindable(slot.unit) and not slot.plate then
        return nil
    end
    e = acquireEntry()
    e.isPlayer = slot.isPlayer
    e.name, e.surname = slot.name, slot.surname
    if slot.guid then
        e.guid = slot.guid
        byGuid[slot.guid] = e
    else
        if bindable(slot.unit) then
            bind(e, slot.unit)
        end
        if slot.plate then
            bind(e, slot.plate)
        end
    end
    touch()
    return e
end

-- Forecast -------------------------------------------------------------------------------------------------------------

-- Spells.Remaining is the pure forecast of one dot.
Tracker.Remaining = Spells.Remaining

local function recompute(e, now)
    local touched, unconfirmed = Spells.Forecast(e, now, factor)
    lastUnconfirmed = unconfirmed
    return touched
end

-- Entries from outside the tick (settings changed): every kill value is made again.
function Tracker.Recompute(now)
    now = now or GetTime()
    local any = false
    for i = 1, nList do
        if recompute(list[i], now) then
            any = true
        end
    end
    if any then
        touch()
    end
    return any
end

-- Taking a dot back --------------------------------------------------------------------------------------------------

local function avoidDot(e, i, now)
    local d = e.dots[i]
    local prev = d.prev
    d.prev = nil
    Dots.Learn.NotLanded(d.key)
    if prev and now < prev.expires then
        prev.prev = nil
        e.dots[i] = prev
    else
        if prev then
            closeDot(prev, prev.expires, true)
            freeDot(prev)
        end
        removeDotAt(e, i)
    end
    freeDot(d)
    if e.n == 0 then
        releaseEntry(e, now, true)
    else
        recompute(e, now)
        touch()
    end
end

-- Cast.lua takes the dot at index i of an entry back after an avoided cast.
Tracker.Revert = avoidDot

-- Dots from the cast side (Cast.lua) ------------------------------------------------------------------------------------

local function insertDot(e, d)
    local dots = e.dots
    for i = 1, e.n do
        local old = dots[i]
        if old.spell == d.spell or (d.name ~= nil and old.name == d.name) then
            if old.prev then
                freeDot(old.prev)
                old.prev = nil
            end
            closeDot(old, d.start, true)
            d.prev = old
            dots[i] = d
            return
        end
    end
    if e.n >= MAX_DOTS then
        local oldest = dots[1]
        closeDot(oldest, d.start, false)
        removeDotAt(e, 1)
        freeDot(oldest)
    end
    e.n = e.n + 1
    dots[e.n] = d
end

-- A cast succeeded: the dot of `info` on the target remembered in `slot` (see Cast.lua for the slot).
function Tracker.Apply(info, slot, now)
    local e = entryFor(slot)
    if not e then
        STATS.noTarget = STATS.noTarget + 1
        Dots.Learn.Dirty(info.id)
        return
    end
    local source, cp = info, slot.cp
    if info.finisher then
        cp = Dots.FinisherRow(info.byCP, cp)
        source = info.byCP[cp]
    end
    local d = acquireDot()
    local key = info.id * 100 + (info.finisher and cp * 2 or 0) + (slot.isPlayer and 1 or 0)
    d.spell, d.key, d.school, d.start, d.interval, d.ticks = info.id, key, info.school, now, info.interval, source.ticks
    local Learn = Dots.Learn
    -- a description that already contains the power of the player needs no coefficient
    local coef, apCoef, directCoef = info.coef, info.apCoef, info.directCoef
    if info.powerIncluded then
        coef, apCoef, directCoef = 0, 0, 0
    end
    local expected = Learn.Expect(source.tick, coef, apCoef, info.school, info.scale)
    d.expires, d.ramp, d.baseTick = now + source.duration, info.ramp, expected
    d.direct = info.direct and Learn.Expect(info.direct, directCoef, 0, info.school, info.scale) or 0
    d.name = info.name
    d.tick = Learn.Tick(key, expected)
    d.unlearned = not Learn.Known(key)
    d.confirmAt = now + (info.projectile and CONFIRM_PROJECTILE or CONFIRM)
    insertDot(e, d)
    Learn.Landed(key, info, expected, d.direct)
    STATS.applied = STATS.applied + 1
    lastNow = now
    recompute(e, now)
    Dots.Cast.Watch(slot)
    touch()
end

-- A channel began: its dot runs from `start` to `expires` (times of the client) and counts for the kill mark at once.
function Tracker.ApplyChannel(info, slot, start, expires, now)
    local e = entryFor(slot)
    if not e then
        STATS.noTarget = STATS.noTarget + 1
        Dots.Learn.Dirty(info.id)
        return
    end
    local d = acquireDot()
    d.spell, d.key, d.school, d.start, d.interval = info.id, info.id * 100, info.school, start, info.interval
    d.expires, d.ticks = expires, floor((expires - start) / info.interval + 0.5)
    if d.ticks < 1 then
        d.ticks = 1
    end
    local tick = Dots.Learn.Expect(info.tick, not info.powerIncluded and info.coef or 0, not info.powerIncluded and info.apCoef or 0,
        info.school, info.scale)
    d.tick, d.baseTick, d.ramp, d.channel, d.confirmAt = tick, tick, info.ramp, true, start
    d.direct, d.name = 0, info.name
    insertDot(e, d)
    channelEntry, channelDot = e, d
    STATS.applied = STATS.applied + 1
    lastNow = now
    recompute(e, now)
    touch()
end

function Tracker.UpdateChannel(expires, now)
    local d, e = channelDot, channelEntry
    if not d then
        return
    end
    d.expires = expires
    d.ticks = floor((expires - d.start) / d.interval + 0.5)
    if d.ticks < 1 then
        d.ticks = 1
    end
    if recompute(e, now) then
        touch()
    end
end

function Tracker.StopChannel(now)
    local d, e = channelDot, channelEntry
    if not d then
        return
    end
    channelEntry, channelDot = nil, nil
    for i = 1, e.n do
        if e.dots[i] == d then
            closeDot(d, now, true)
            removeDotAt(e, i)
            freeDot(d)
            break
        end
    end
    if e.n == 0 then
        releaseEntry(e, now, true)
    else
        recompute(e, now)
        touch()
    end
end

-- A spell that turns out to be channelled is no DoT: the dot made a moment ago goes again (avoidDot takes the cast back).
function Tracker.DropRecent(slot, spellID, now)
    local e = lookup(slot)
    if not e then
        return
    end
    for i = 1, e.n do
        local d = e.dots[i]
        if d.spell == spellID and not d.channel and now - d.start <= CHANNEL_WINDOW then
            avoidDot(e, i, now)
            return
        end
    end
end

-- Pass, reset ---------------------------------------------------------------------------------------------------------

local function observed(e)
    for token in pairs(e.tokens) do
        if plain(UnitExists(token)) == true then
            return token
        end
    end
    if e.guid then
        local token = plain(call(UnitTokenFromGUID, e.guid))
        if type(token) == "string" then
            return token
        end
    end
    return nil
end

-- A unit token through which the enemy of an entry can be read right now, or nil.
Tracker.Token = observed

-- Called by the module ticker. Returns whether a forecast changed and whether entries remain.
function Tracker.Pass(now)
    lastNow = now
    local changed, unconfirmed = false, 0
    local i = 1
    while i <= nList do
        local e = list[i]
        local token = observed(e)
        if token and plain(UnitIsDeadOrGhost(token)) == true then
            releaseEntry(e, now, true)
            changed = true
        else
            local dots = e.dots
            local j, dropped = 1, false
            while j <= e.n do
                local d = dots[j]
                if now >= d.expires then
                    closeDot(d, d.expires, token ~= nil)
                    removeDotAt(e, j)
                    freeDot(d)
                    dropped = true
                else
                    j = j + 1
                end
            end
            if e.n == 0 then
                releaseEntry(e, now, true)
                changed = true
            else
                if recompute(e, now) or dropped then
                    changed = true
                end
                unconfirmed = unconfirmed + lastUnconfirmed
                i = i + 1
            end
        end
    end
    if unconfirmed == 0 then
        Dots.Cast.Unwatch()
    end
    return changed, nList > 0
end

-- fn(dot, arg) for every dot of every entry (combat start and end accounting of the learning).
function Tracker.EachDot(fn, arg)
    for i = 1, nList do
        local e = list[i]
        for j = 1, e.n do
            fn(e.dots[j], arg)
        end
    end
end

function Tracker.Reset()
    local now = GetTime()
    while nList > 0 do
        releaseEntry(list[nList], now, false)
    end
    channelEntry, channelDot = nil, nil
    Dots.Cast.Reset()
    touch()
end
