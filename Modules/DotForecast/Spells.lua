local ADDON, ns = ...

local C, Dots = ns.C, ns.Dots

local type, pairs, tonumber = type, pairs, tonumber
local floor, ceil = math.floor, math.ceil
local find, gmatch, sub = string.find, string.gmatch, string.sub

-- One record per spell id: from the generated data tables, or (spells the data does not know) from the description text
-- (SpellText.lua). Info adds what only the client knows (names) and applies the name flags of the text path.
local Spells = Dots.Spells
local STATS = Dots.stats
local TICK_EPSILON = 0.01

-- Weight of tick i: a ramping DoT (Curse of Agony) deals half in the first third, normal in the second, one and a half in the last.
-- The weights are scaled so that all ticks of a run sum to exactly `ticks`, also when 3 does not divide the tick count.
local weightScale = {}

local function scaleFor(ticks)
    local sum = 0
    for i = 1, ticks do
        sum = sum + ceil(i * 3 / ticks) * 0.5
    end
    local scale = ticks / sum
    weightScale[ticks] = scale
    return scale
end

function Spells.Weight(ramp, i, ticks)
    if not ramp then
        return 1
    end
    return ceil(i * 3 / ticks) * 0.5 * (weightScale[ticks] or scaleFor(ticks))
end

-- What a dot still deals after `now`: ticks at start + i * interval, each later than now and not after the end.
function Spells.Remaining(d, now)
    local start, interval, ticks = d.start, d.interval, d.ticks
    local limit = d.expires + TICK_EPSILON
    local last = ticks
    while last > 0 and start + last * interval > limit do
        last = last - 1
    end
    local first = floor((now - start) / interval) + 1
    if first < 1 then
        first = 1
    end
    while first > 1 and start + (first - 1) * interval > now do
        first = first - 1
    end
    while first <= last and start + first * interval <= now do
        first = first + 1
    end
    if first > last then
        return 0
    end
    if not d.ramp then
        return (last - first + 1) * d.tick
    end
    local sum = 0
    for i = first, last do
        sum = sum + Spells.Weight(true, i, ticks)
    end
    return sum * d.tick
end

-- The forecast of one entry (Tracker.lua): total, kill value, parts and schools from the remaining damage of its dots, written into
-- the entry. A dot without a learned ratio counts UNLEARNED for the kill value. Returns whether anything changed and how many dots
-- are still unconfirmed.
local UNLEARNED = 0.8

local function round(v)
    return floor(v + 0.5)
end

function Spells.Forecast(e, now, factor)
    local parts, schools, dots = e.parts, e.schools, e.dots
    local n = e.n
    local sum, killSum, unconfirmed = 0, 0, 0
    local touched = false
    for i = 1, n do
        local d = dots[i]
        local r = Spells.Remaining(d, now)
        sum = sum + r
        if now >= d.confirmAt then
            killSum = killSum + (d.unlearned and UNLEARNED * r or r)
        else
            unconfirmed = unconfirmed + 1
        end
        if i <= 3 then
            local v = round(sum)
            if parts[i] ~= v then
                parts[i], touched = v, true
            end
        end
        if i <= 4 and schools[i] ~= d.school then
            schools[i], touched = d.school, true
        end
    end
    for i = n + 1, 4 do
        if parts[i] ~= 0 or schools[i] ~= 0 then
            parts[i], schools[i], touched = 0, 0, true
        end
    end
    if n >= 4 then
        local v = round(sum)
        if parts[4] ~= v then
            parts[4], touched = v, true
        end
    end
    local nParts = n < 4 and n or 4
    if e.nParts ~= nParts then
        e.nParts, touched = nParts, true
    end
    local total, kill = round(sum), round(killSum * factor)
    if e.total ~= total or e.kill ~= kill then
        e.total, e.kill, touched = total, kill, true
    end
    if touched then
        e.ver = e.ver + 1
    end
    return touched, unconfirmed
end

-- Client knowledge ------------------------------------------------------------------------------------------------------------

-- Keyed by the spell id of rank 1; the name is resolved once and every rank of that name gets the entry.
local SPECIAL = {
    [980] = { ramp = true, interval = 2 },
    [5570] = { interval = 2 },
    [1079] = { interval = 2, finisher = true },
    [1943] = { interval = 2, finisher = true },
    [14914] = { interval = 2 },
    [133] = { interval = 2, projectile = true },
    [15407] = { interval = 1, channel = true },
    [689] = { interval = 1, channel = true, school = 32 },
    [1120] = { interval = 3, channel = true },
    [18265] = { school = 32 },
    [1978] = { projectile = true },
    [11366] = { projectile = true },
}
local IGNORE = { 16914, 10, 2120, 5143, 5740, 1949, 1510, 26573, 13813, 13795, 19386, 5138, 755 }

local byName
local cache, empty, emptyAt = {}, {}, {}
local GetTime = GetTime
local MAX_EMPTY = 3

local function buildNames()
    byName = {}
    local getName = type(C_Spell) == "table" and C_Spell.GetSpellName
    if type(getName) ~= "function" then
        return
    end
    for id, spec in pairs(SPECIAL) do
        local name = C.call(getName, id)
        if type(name) == "string" and name ~= "" then
            byName[name] = spec
        end
    end
    for i = 1, #IGNORE do
        local name = C.call(getName, IGNORE[i])
        if type(name) == "string" and name ~= "" then
            byName[name] = byName[name] or { ignore = true }
        end
    end
end


local function plainNumber(v)
    v = C.plain(v)
    return type(v) == "number" and v or nil
end

-- Counts an empty description answer of a spell; SENT and SUCCEEDED ask within the same moment, so one answer per second counts.
-- True when it was the last one the spell gets.
local function noteEmpty(id)
    STATS.descEmpty = STATS.descEmpty + 1
    local now = GetTime()
    if not emptyAt[id] or now - emptyAt[id] >= 1 then
        emptyAt[id] = now
        empty[id] = (empty[id] or 0) + 1
    end
    return (empty[id] or 0) >= MAX_EMPTY
end

-- From the generated data (SpellData.lua) -------------------------------------------------------------------------------------

local MAX_COMBO = 5
local FIELDS = { "tick", "cp", "level", "baseLevel", "maxLevel", "period", "duration", "durCp", "maxDur", "school", "coef", "ap",
    "dBase", "dLevel", "dCoef" }

-- The line of one spell, decoded when the id is asked for first. Returns a table of numbers and flags, or nil.
-- The long string of the data starts without a line break, so the records are searched in a copy with one in front.
local searchRaw, searchText
local function record(id)
    local rec = Dots.Data.rec
    if searchRaw ~= rec then
        searchRaw, searchText = rec, "\n" .. rec
    end
    rec = searchText
    local _, e = find(rec, "\n" .. id .. ":", 1, true)
    if not e then
        return nil
    end
    local line = sub(rec, e + 1, (find(rec, "\n", e + 1, true) or #rec + 1) - 1) .. ","
    local r, n = {}, 0
    for field in gmatch(line, "([^,]*),") do
        n = n + 1
        if n <= #FIELDS then
            r[FIELDS[n]] = tonumber(field) or 0
        else
            r.flags = field
        end
    end
    return r
end

-- Value per level up to the cap of the record ("max level 0": no cap), for the level of the player.
local function levelPart(perLevel, r)
    if perLevel == 0 then
        return 0
    end
    local level = plainNumber(UnitLevel and UnitLevel("player")) or r.baseLevel
    if r.maxLevel > 0 and level > r.maxLevel then
        level = r.maxLevel
    end
    return perLevel * (level > r.baseLevel and level - r.baseLevel or 0)
end

local function fromData(id, name)
    local r = record(id)
    if not r or r.period <= 0 then
        return false
    end
    local flags = r.flags or ""
    local tick = r.tick + levelPart(r.level, r)
    local info = { id = id, name = name, source = "data", interval = r.period, duration = r.duration, school = r.school,
        coef = r.coef, apCoef = r.ap, direct = r.dBase > 0 and r.dBase + levelPart(r.dLevel, r) or nil,
        directCoef = r.dCoef, channel = find(flags, "c", 1, true) ~= nil, projectile = find(flags, "p", 1, true) ~= nil,
        ramp = find(flags, "r", 1, true) ~= nil, finisher = r.cp > 0 or r.durCp > 0,
        powerIncluded = find(flags, "w", 1, true) ~= nil, scale = 1, calibrated = false }
    if info.finisher then
        info.byCP = {}
        for cp = 1, MAX_COMBO do
            local duration = r.durCp > 0 and r.duration + r.durCp * cp or r.duration
            if r.maxDur > 0 and duration > r.maxDur then
                duration = r.maxDur
            end
            local ticks = floor(duration / r.period + 0.5)
            local rowTick = tick + r.cp * cp
            info.byCP[cp] = { tick = rowTick, duration = duration, ticks = ticks, total = rowTick * ticks }
        end
        local one = info.byCP[1]
        info.tick, info.duration, info.ticks, info.total = one.tick, one.duration, one.ticks, one.total
    else
        info.tick, info.ticks = tick, floor(r.duration / r.period + 0.5)
        info.total = info.tick * info.ticks
    end
    if info.ticks < 1 then
        return false
    end
    return info
end

-- The description of a spell of the data is read for its digits only (SpellScale.lua). While it is not loaded the raw record is
-- used and not kept; after a few empty answers it is kept as it is until Wipe or SPELL_TEXT_UPDATE.
local function calibrate(id, info)
    local text = type(C_Spell) == "table" and C.call(C_Spell.GetSpellDescription, id) or nil
    if type(text) ~= "string" or C.secret(text) or text == "" then
        if noteEmpty(id) then
            STATS.fromData = STATS.fromData + 1
            cache[id] = info
        elseif type(C_Spell) == "table" and type(C_Spell.RequestLoadSpellData) == "function" then
            C.call(C_Spell.RequestLoadSpellData, id)
        end
        return info
    end
    local duration = Spells.TextDuration(text, info)
    if duration then
        info.duration, info.ticks = duration, floor(duration / info.interval + 0.5)
        info.total = info.tick * info.ticks
    end
    local s, sd = Spells.Scale(text, info)
    if s then
        STATS.calOk = STATS.calOk + 1
        info.scale, info.calibrated = s, true
        info.tick, info.total = info.tick * s, info.total * s
        if info.direct then
            -- the number of the text itself when it agrees with the periodic factor; the end of a range ("425 to 541") does not
            info.direct = info.direct * ((sd and math.abs(sd - s) <= 0.05 * s) and sd or s)
        end
        if info.byCP then
            for cp = 1, #info.byCP do
                local row = info.byCP[cp]
                row.tick, row.total = row.tick * s, row.total * s
            end
        end
    else
        STATS.calNone = STATS.calNone + 1
        local hook = Spells.reject -- the probe keeps the texts that gave no factor
        if hook then
            hook(text)
        end
    end
    STATS.fromData = STATS.fromData + 1
    cache[id] = info
    return info
end

local function resolve(id)
    if type(id) ~= "number" then
        return false
    end
    local data = Dots.Data
    if data and id <= data.maxId then
        local name = type(C_Spell) == "table" and C_Spell.GetSpellName and C.call(C_Spell.GetSpellName, id) or nil
        local info = fromData(id, type(name) == "string" and name or nil)
        if not info then
            cache[id] = false -- a spell the data knows without a record is no DoT: its description is never read
            return false
        end
        return calibrate(id, info)
    end
    if type(C_Spell) ~= "table" or type(C_Spell.GetSpellDescription) ~= "function" then
        return false
    end
    if not byName then
        buildNames()
    end
    local name = C.call(C_Spell.GetSpellName, id)
    local spec = type(name) == "string" and byName[name] or nil
    if spec and spec.ignore then
        cache[id] = false
        return false
    end
    local text = C.call(C_Spell.GetSpellDescription, id)
    if type(text) ~= "string" or C.secret(text) or text == "" then
        if noteEmpty(id) then
            cache[id] = false -- a description that stays empty (auto shot and the like) is given up until Wipe
        end
        if type(C_Spell.RequestLoadSpellData) == "function" then
            C.call(C_Spell.RequestLoadSpellData, id)
        end
        return nil
    end
    local info = Spells.Parse(text, spec and spec.interval or nil)
    if not info then
        STATS.parseFail = STATS.parseFail + 1
        cache[id] = false
        local hook = Spells.reject -- set by the probe while it is on: it keeps texts that could not be read
        if hook then
            hook(text)
        end
        return false
    end
    STATS.parsed = STATS.parsed + 1
    STATS.fromText = STATS.fromText + 1
    info.source, info.coef, info.apCoef, info.directCoef = "text", 0, 0, 0
    info.id = id
    info.name = type(name) == "string" and name or nil
    info.ramp = spec and spec.ramp == true or false
    info.channel = spec and spec.channel == true or false
    info.projectile = spec and spec.projectile == true or false
    info.finisher = spec and spec.finisher == true and info.byCP ~= nil or false
    if spec and spec.school then
        info.school = spec.school
    end
    cache[id] = info
    return info
end

-- The record of a spell: a table, false (not a DoT, remembered) or nil (description not loaded yet, not remembered).
-- A cached id is one table lookup; the caller passes a plain number.
function Spells.Info(id)
    local info = cache[id]
    if info ~= nil then
        return info
    end
    return resolve(id)
end

-- The text of a spell arrived late (SPELL_TEXT_UPDATE): its empty answers and a negative entry are forgotten.
function Spells.Forget(id)
    empty[id], emptyAt[id] = nil, nil
    local info = cache[id]
    -- a record kept as it was because its description never came (calibrate): it is made again now
    if info == false or (type(info) == "table" and info.source == "data" and info.calibrated == false) then
        cache[id] = nil
    end
end

function Spells.Wipe()
    for id in pairs(cache) do
        cache[id] = nil
    end
    for id in pairs(empty) do
        empty[id] = nil
        emptyAt[id] = nil
    end
    byName = nil
end
