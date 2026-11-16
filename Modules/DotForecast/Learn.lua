local ADDON, ns = ...

local C, E, DB, Dots = ns.C, ns.E, ns.DB, ns.Dots

local type, pairs = type, pairs
local floor, min, max, abs = math.floor, math.min, math.max, math.abs
local call, plain = C.call, C.plain

-- Learns what a tick really deals from the damage meter after a fight (DOT-FORECAST.md, "Lernen"). Per character:
--   DB.Char().dots = { v = 2, q = running number, s = { [key] = { m = mean ratio, d = mean deviation, n = samples, at = number } } }
-- The ratio is what the meter showed divided by what the data tables (tick plus coefficient times the power of the player) predicted,
-- so it needs no power scaling. A version 1 store (absolute ticks) is discarded.
-- key = spell id * 100 + combo points * 2 + (1 against players). At most MAX_RECORDS records; the oldest `at` goes first.
-- During a fight the tracker keeps a tally per key; the meter is read once the fight is over.
local Learn = {}
Dots.Learn = Learn

local STATS = Dots.stats
local Spells = Dots.Spells

local MAX_RECORDS, MAX_SAMPLES = 40, 50
local MIN_WEIGHT = 3
local RATIO_MIN, RATIO_MAX = 0.5, 3
local MAX_TRIES, FIRST_TRY, RETRY = 8, 1.0, 0.75
local KEY_COLLECT = "dots.collect"
local TICK_EPSILON = 0.01

-- Store ---------------------------------------------------------------------------------------------------------------

local store

local function finite(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function trim(records, keep)
    while true do
        local count, oldest, oldestAt = 0, nil, nil
        for key, rec in pairs(records) do
            count = count + 1
            if key ~= keep and (oldestAt == nil or rec.at < oldestAt) then
                oldest, oldestAt = key, rec.at
            end
        end
        if count <= MAX_RECORDS or oldest == nil then
            return
        end
        records[oldest] = nil
    end
end

-- A stored table that is wrong in any way loses the wrong parts only.
local function clean(raw)
    local out = { v = 2, q = 0, s = {} }
    if type(raw) == "table" and raw.v == 2 and type(raw.s) == "table" then
        for key, rec in pairs(raw.s) do
            if finite(key) and key >= 1 and key == floor(key) and type(rec) == "table" and finite(rec.m) and rec.m > 0
                and finite(rec.d) and rec.d >= 0 and finite(rec.n) and rec.n >= 1
                and finite(rec.at) then
                out.s[key] = { m = rec.m, d = rec.d, n = min(MAX_SAMPLES, floor(rec.n)), at = rec.at }
                out.q = max(out.q, rec.at)
            end
        end
        trim(out.s)
    end
    return out
end

local function records()
    local char = DB.Char()
    if store == nil or char.dots ~= store then
        store = clean(char.dots)
        char.dots = store
    end
    return store
end

function Learn.Forget()
    local s = records()
    for key in pairs(s.s) do
        s.s[key] = nil
    end
end

-- Power -------------------------------------------------------------------------------------------------------------------

local SCHOOLS = { 1, 2, 4, 8, 16, 32, 64 }
local SCHOOL_INDEX = { [2] = 2, [4] = 3, [8] = 4, [16] = 5, [32] = 6, [64] = 7 }
local power, crit = {}, {}

local function number(v)
    v = plain(v)
    if type(v) == "number" and v == v then
        return v
    end
end

-- Out of combat only (the module decides): the values may be secret while fighting, and only plain numbers are kept.
function Learn.RefreshPower()
    for i = 1, #SCHOOLS do
        local school = SCHOOLS[i]
        if school == 1 then
            local base, pos, neg = call(UnitAttackPower, "player")
            base, pos, neg = number(base), number(pos), number(neg)
            if base and pos and neg then
                power[1] = base + pos + neg
            end
            crit[1] = 0
        else
            local index = SCHOOL_INDEX[school]
            local bonus = number(call(GetSpellBonusDamage, index))
            if bonus then
                power[school] = bonus
            end
            local chance = number(call(GetSpellCritChance, index))
            if chance then
                crit[school] = chance / 100
            end
        end
    end
end

-- The strongest component of a school mask (Frostfire is Frost and Fire).
local function maskValue(map, school)
    if map[school] ~= nil then
        return map[school]
    end
    local best
    for i = 1, #SCHOOLS do
        local bit = SCHOOLS[i]
        if floor(school / bit) % 2 == 1 and map[bit] ~= nil and (not best or map[bit] > best) then
            best = map[bit]
        end
    end
    return best
end

function Learn.Power(school)
    return maskValue(power, school)
end

function Learn.Crit(school)
    return maskValue(crit, school) or 0
end

-- What the data tables predict for one tick: the base plus the coefficient times the power of the player (spell power of the
-- school, attack power for apCoef). Unknown power counts as 0, a spell read from text has no coefficient.
function Learn.Expect(base, coef, apCoef, school, scale)
    local value = base
    -- the class modifiers that calibrated the base may scale the power part as well: the cautious way is to scale it down only
    local factor = min(1, scale or 1)
    if coef and coef > 0 and school ~= 1 then
        value = value + coef * (Learn.Power(school) or 0) * factor
    end
    if apCoef and apCoef > 0 then
        value = value + apCoef * (power[1] or 0) * factor
    end
    return value
end

-- Whether the key has a learned ratio already.
function Learn.Known(key)
    return records().s[key] ~= nil
end

-- The tick the forecast uses: the expected tick times the learned factor, from the cautious ratio (mean minus deviation, at least
-- 0.5), blended in over the first three samples.
function Learn.Tick(key, expected)
    local rec = records().s[key]
    if not rec then
        return expected
    end
    local cautious = max(0.5, rec.m - rec.d)
    return expected * (1 + (cautious - 1) * min(1, rec.n / 3))
end

-- Session tally --------------------------------------------------------------------------------------------------------

local tally, nKeys = {}, 0
local tallyPool = {}
local spellKeys, spellDirty = {}, {}

local function wipeSession()
    for key, t in pairs(tally) do
        tallyPool[#tallyPool + 1] = t
        tally[key] = nil
    end
    for id in pairs(spellKeys) do
        spellKeys[id] = nil
    end
    for id in pairs(spellDirty) do
        spellDirty[id] = nil
    end
    nKeys = 0
end

function Learn.StartSession()
    Learn.Cancel()
    wipeSession()
end

local function enter(key, spell, school, baseTick, direct)
    local t = tally[key]
    if not t then
        local n = #tallyPool
        t = tallyPool[n]
        if t then
            tallyPool[n] = nil
        else
            t = {}
        end
        t.spell, t.school, t.casts, t.weight, t.baseTick = spell, school, 0, 0, baseTick
        t.direct, t.dirty = direct, false
        tally[key] = t
        nKeys = nKeys + 1
        spellKeys[spell] = (spellKeys[spell] or 0) + 1
    end
    t.casts = t.casts + 1
end

function Learn.Landed(key, info, expectedTick, expectedDirect)
    if C.fighting() then
        enter(key, info.id, info.school, expectedTick, expectedDirect or 0)
    end
end

-- A dot that was cast before the fight started and has not ticked yet joins the tally like a landed cast.
function Learn.Adopt(d)
    enter(d.key, d.spell, d.school, d.baseTick, d.direct)
end

function Learn.NotLanded(key)
    local t = tally[key]
    if t then
        t.casts = t.casts - 1
    end
end

function Learn.Dirty(spellID)
    spellDirty[spellID] = true
end

-- The dot ended or is closed for accounting at endTime: the weight of its ticks up to then goes into the tally, once.
function Learn.Closed(d, endTime, certain)
    local count, weight = d.accounted, 0
    local limit = d.expires + TICK_EPSILON
    while count < d.ticks do
        local i = count + 1
        local at = d.start + i * d.interval
        if at > endTime + 1e-6 or at > limit then
            break
        end
        weight = weight + Spells.Weight(d.ramp, i, d.ticks)
        count = i
    end
    d.accounted = count
    local t = tally[d.key]
    if t and not d.channel then
        t.weight = t.weight + weight
        if not certain then
            t.dirty = true
        end
    end
end

-- Damage meter ----------------------------------------------------------------------------------------------------------

local totals = {}

local function openTable(t)
    if type(t) ~= "table" or C.secret(t) then
        return false
    end
    return type(canaccesstable) ~= "function" or canaccesstable(t) ~= false
end

-- Fills `totals` (spell id -> amount). Returns "ok", "secret" or "missing".
local function readMeter()
    local api = C_DamageMeter
    if type(api) ~= "table" or type(api.GetCombatSessionSourceFromType) ~= "function" or type(Enum) ~= "table"
        or type(Enum.DamageMeterSessionType) ~= "table" or type(Enum.DamageMeterType) ~= "table" then
        return "missing"
    end
    if type(api.IsDamageMeterAvailable) == "function" then
        local available = call(api.IsDamageMeterAvailable)
        if C.secret(available) then
            return "secret"
        end
        if available ~= true then
            return "missing"
        end
    end
    local guid = call(UnitGUID, "player")
    if C.secret(guid) then
        return "secret"
    end
    if guid == nil then
        return "missing"
    end
    local data = call(api.GetCombatSessionSourceFromType, Enum.DamageMeterSessionType.Current,
        Enum.DamageMeterType.DamageDone, guid)
    if C.secret(data) then
        return "secret"
    end
    if data == nil then
        return "missing"
    end
    if not openTable(data) then
        return "secret"
    end
    local spells = data.combatSpells
    if C.secret(spells) then
        return "secret"
    end
    if spells == nil then
        return "missing"
    end
    if not openTable(spells) then
        return "secret"
    end
    for id in pairs(totals) do
        totals[id] = nil
    end
    for i = 1, #spells do
        local row = spells[i]
        if not openTable(row) then
            return "secret"
        end
        local id, amount = row.spellID, row.totalAmount
        if C.secret(id) or C.secret(amount) then
            return "secret"
        end
        if type(id) == "number" and type(amount) == "number" then
            totals[id] = (totals[id] or 0) + amount
        end
    end
    return "ok"
end

local function record(key, sample)
    local s = records()
    s.q = s.q + 1
    local rec = s.s[key]
    if not rec then
        s.s[key] = { m = sample, d = 0, n = 1, at = s.q }
    else
        rec.d = 0.7 * rec.d + 0.3 * abs(sample - rec.m)
        rec.m = 0.7 * rec.m + 0.3 * sample
        rec.n = min(MAX_SAMPLES, rec.n + 1)
        rec.at = s.q
    end
    trim(s.s, key)
    STATS.samples = STATS.samples + 1
end

local function learnFromMeter()
    for key, t in pairs(tally) do
        local total = totals[t.spell]
        if not t.dirty and not spellDirty[t.spell] and t.weight >= MIN_WEIGHT and spellKeys[t.spell] == 1
            and t.casts > 0 and total then
            local expected = t.casts * t.direct * (1 + Learn.Crit(t.school) * 0.5) + t.weight * t.baseTick
            if expected > 0 then
                local ratio = total / expected
                if ratio < RATIO_MIN or ratio > RATIO_MAX then
                    STATS.rejected = STATS.rejected + 1
                else
                    local sample = ratio
                    if t.direct > 0 then
                        sample = sample * 0.95
                    end
                    record(key, sample)
                end
            end
        end
    end
end

-- One reading of the meter after a fight. Returns true when nothing more is to be tried.
function Learn.Collect()
    STATS.meterTries = STATS.meterTries + 1
    local result = readMeter()
    if result == "secret" then
        STATS.meterSecret = STATS.meterSecret + 1
        return false
    end
    if result == "missing" then
        STATS.meterMissing = STATS.meterMissing + 1
        return true
    end
    STATS.meterOk = STATS.meterOk + 1
    learnFromMeter()
    wipeSession()
    return true
end

local tries = 0

local function step()
    tries = tries + 1
    if C.fighting() then
        E.Cancel(KEY_COLLECT)
        return
    end
    if Learn.Collect() or tries >= MAX_TRIES then
        E.Cancel(KEY_COLLECT)
    elseif tries == 1 then
        E.Every(KEY_COLLECT, RETRY, step)
    end
end

-- The fight is over: first reading after a second, then every 0.75 s, at most eight times.
function Learn.Schedule()
    E.Cancel(KEY_COLLECT)
    tries = 0
    if nKeys > 0 then
        E.Every(KEY_COLLECT, FIRST_TRY, step)
    end
end

function Learn.Cancel()
    E.Cancel(KEY_COLLECT)
end

function Learn.Stats()
    local count = 0
    for _ in pairs(records().s) do
        count = count + 1
    end
    local casts = 0
    for _, t in pairs(tally) do
        casts = casts + t.casts
    end
    return { records = count, keys = nKeys, tries = tries, casts = casts }
end

-- Combat starts (after StartSession): a dot of the opening cast has no tick behind it and joins the tally of the new
-- session; an older one cannot be counted from its first tick and makes its spell dirty.
local function markRunning(d, now)
    if not d.channel and d.accounted == 0 and now < d.start + d.interval then
        Learn.Adopt(d)
    else
        Learn.Dirty(d.spell)
    end
end

function Learn.MarkRunning(now)
    Dots.Tracker.EachDot(markRunning, now)
end

-- Combat ends: the ticks due so far are counted, the rest of the running dots is left to the next session.
local function closeRunning(d, now)
    Learn.Closed(d, now, true)
end

function Learn.CloseRunning(now)
    Dots.Tracker.EachDot(closeRunning, now)
end
