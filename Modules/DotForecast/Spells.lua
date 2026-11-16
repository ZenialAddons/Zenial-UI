local ADDON, ns = ...

local C, Dots = ns.C, ns.Dots

local type, tonumber, pairs = type, tonumber, pairs
local find, gsub, gmatch, sub = string.find, string.gsub, string.gmatch, string.sub
local floor, ceil, abs = math.floor, math.ceil, math.abs

-- Reads spell descriptions (English and German) into a damage-over-time record and keeps one record per spell id.
-- Parse is pure: text in, record out. Info adds what only the client knows (names, flags, the ignore list).
local Spells = {}
Dots.Spells = Spells

local MAX_TICKS = 40
local TICK_EPSILON = 0.01
local TICK_TOLERANCE = 0.01
local STATS = Dots.stats

local SCHOOL_WORDS = {
    shadow = 32, fire = 4, nature = 8, arcane = 64, frost = 16, holy = 2, frostfire = 20,
    schatten = 32, feuer = 4, natur = 8, arkan = 64, heilig = 2,
}
-- scanned over a whole text when the amount names no school (earliest hit wins)
local SCHOOL_SCAN = { "shadow", "fire", "nature", "arcane", "frost", "holy", "schatten", "feuer", "natur", "arkan", "heilig" }

-- Text that names several targets, an area, a trap, a weapon coating or a heal is never a single-target DoT.
local REJECT = {
    "enemies", "all targets", "nearby", " area", "%f[%a]trap", "coats a weapon", "^%s*heal",
    "within %d+ yards?", "totem", "an ally", "^%s*summons",
    "allen? feinde", "feinden", "allen? gegner", "gegnern", "allen? ziele", "bereich", "gebiet", "umkreis",
    "%f[%a]falle", "^%s*heilt", "%d+ metern?", "verbündet",
}

-- Phrases per language. Only ASCII letters are lowered, so a German umlaut that starts a sentence has its own pattern.
local LANGS = {
    {
        range = "(%d+%.?%d*)%s+to%s+(%d+%.?%d*)%s+(%a-)%s*damage",
        single = "(%d+%.?%d*)%s+(%a-)%s*damage",
        health = { "(%d+%.?%d*)%s+health" },
        over = { "over%s+(%d+%.?%d*)%s*sec" },
        every = "every%s+(%d+%.?%d*)%s*sec",
        lasts = { "lasts%s+(%d+%.?%d*)%s*sec", "for%s+(%d+%.?%d*)%s*sec" },
        drain = { "from the target", "from the enemy" },
        label = "^%s*(%d+)%s+[%a%-]*points?%s*:%s*(.-)%s*$",
    },
    {
        range = "(%d+%.?%d*)%s+bis%s+(%d+%.?%d*)%s+([%a\128-\255]-)schaden",
        single = "(%d+%.?%d*)%s+([%a\128-\255]-)schaden",
        health = { "(%d+%.?%d*)%s+gesundheit", "(%d+%.?%d*)%s+leben" },
        over = { "im verlauf von%s+(%d+%.?%d*)%s*sek", "über%s+(%d+%.?%d*)%s*sek", "Über%s+(%d+%.?%d*)%s*sek",
            "innerhalb von%s+(%d+%.?%d*)%s*sek" },
        every = "alle%s+(%d+%.?%d*)%s*sek",
        lasts = { "hält%s+(%d+%.?%d*)%s*sek", "(%d+%.?%d*)%s*sek%s+lang" },
        drain = { "entzieht", "vom ziel", "dem ziel" },
        label = "^%s*(%d+)%s+[%a%-]*punkte?%s*:%s*(.-)%s*$",
    },
}

-- Normalising ---------------------------------------------------------------------------------------------------------------

-- string.lower follows the locale and may change the bytes of a UTF-8 letter; only A to Z are lowered here.
local LOWER = {}
for code = 65, 90 do
    LOWER[string.char(code)] = string.char(code + 32)
end

local function normalize(text)
    text = gsub(text, "|c%x%x%x%x%x%x%x%x", "")
    text = gsub(text, "|r", "")
    text = gsub(text, "[A-Z]", LOWER)
    -- thousands separators: 1,236 and 1.236 are 1236 (a 1 to 3 digit group, then exactly three digits)
    repeat
        local n
        text, n = gsub(text, "%f[%d](%d%d?%d?)[,.](%d%d%d)%f[%D]", "%1%2")
    until n == 0
    text = gsub(text, "(%d),(%d)", "%1.%2")
    text = gsub(text, "sek%.", "sek")
    return text
end

-- "822 Punkt(e) Schaden" is 822 damage; kept apart so the finisher lines ("1 Punkt: ...") can be read first
local function flatten(text)
    text = gsub(text, "(%d)%s+punkt%(e%)", "%1")
    text = gsub(text, "(%d)%s+punkte%f[%A]", "%1")
    text = gsub(text, "(%d)%s+punkt%f[%A]", "%1")
    return text
end

local function rejected(text)
    for i = 1, #REJECT do
        if find(text, REJECT[i]) then
            return true
        end
    end
    -- German weapon poisons
    return find(text, "waffe") ~= nil and find(text, "gift") ~= nil
end

-- Sentences: ends at . ! ? ; except a dot between two digits (a decimal point).
local function sentences(text)
    local out, n, from = {}, 0, 1
    local len = #text
    for i = 1, len do
        local ch = sub(text, i, i)
        if ch == "." or ch == "!" or ch == "?" or ch == ";" then
            local decimal = ch == "." and find(sub(text, i - 1, i - 1), "%d") and find(sub(text, i + 1, i + 1), "%d")
            if not decimal then
                n = n + 1
                out[n] = { from, i }
                from = i + 1
            end
        end
    end
    if from <= len then
        n = n + 1
        out[n] = { from, len }
    end
    return out
end

-- Tokens ---------------------------------------------------------------------------------------------------------------------

local function schoolOfWord(word)
    return word and SCHOOL_WORDS[word] or nil
end

local function byPos(a, b)
    return a.pos < b.pos
end

-- Damage amounts of a text in reading order: { pos =, value =, school = (of the word, or nil), range = bool }. A range
-- "A to B" counts once, with its mean; health amounts come back apart.
local function scan(text, lang)
    local list, n, ranges = {}, 0, {}
    local init = 1
    while true do
        local s, e, a, b, word = find(text, lang.range, init)
        if not s then
            break
        end
        n = n + 1
        list[n] = { pos = s, value = (tonumber(a) + tonumber(b)) / 2, school = schoolOfWord(word), range = true }
        ranges[#ranges + 1] = { s, e }
        init = e + 1
    end
    init = 1
    while true do
        local s, e, a, word = find(text, lang.single, init)
        if not s then
            break
        end
        local inside = false
        for i = 1, #ranges do
            if s >= ranges[i][1] and s <= ranges[i][2] then
                inside = true
            end
        end
        if not inside and tonumber(a) then
            n = n + 1
            list[n] = { pos = s, value = tonumber(a), school = schoolOfWord(word), range = false }
        end
        init = e + 1
    end
    table.sort(list, byPos)
    local health = {}
    for i = 1, #lang.health do
        init = 1
        while true do
            local s, e, a = find(text, lang.health[i], init)
            if not s then
                break
            end
            health[#health + 1] = { pos = s, value = tonumber(a), school = nil, range = false, health = true }
            init = e + 1
        end
    end
    return list, health
end

-- The first hit of any pattern inside [from, to]: value, start, end.
local function phrase(text, patterns, from, to)
    local bestV, bestS, bestE
    for i = 1, #patterns do
        local s, e, v = find(text, patterns[i], from)
        if s and s <= to and (not bestS or s < bestS) then
            bestV, bestS, bestE = tonumber(v), s, e
        end
    end
    return bestV, bestS, bestE
end

local function textSchool(text)
    local bestAt, bestSchool
    for i = 1, #SCHOOL_SCAN do
        local word = SCHOOL_SCAN[i]
        local s = find(text, word, 1, true)
        if s and (not bestAt or s < bestAt) then
            bestAt, bestSchool = s, SCHOOL_WORDS[word]
        end
    end
    return bestSchool or 1
end

-- Ticks --------------------------------------------------------------------------------------------------------------------

local function ticksFor(duration, interval)
    local t = duration / interval
    local n = floor(t + 0.5)
    if n >= 1 and n <= MAX_TICKS and abs(t - n) < TICK_TOLERANCE then
        return n
    end
end

-- The interval of a set of durations: the stated one if it divides all of them, else the caller's default or 3, then 2, then 1.
local function chooseInterval(durations, count, stated, default)
    local function fits(interval)
        for i = 1, count do
            if not ticksFor(durations[i], interval) then
                return false
            end
        end
        return true
    end
    if stated and stated > 0 and fits(stated) then
        return stated, true
    end
    local first = default or 3
    if fits(first) then
        return first, false
    end
    for _, interval in ipairs({ 2, 1 }) do
        if interval ~= first and fits(interval) then
            return interval, false
        end
    end
end

local DURATIONS = {}

local function finish(total, duration, stated, default, school, direct)
    if not total or not duration or total <= 0 or duration <= 0 then
        return nil
    end
    DURATIONS[1] = duration
    local interval, isStated = chooseInterval(DURATIONS, 1, stated, default)
    if not interval then
        return nil
    end
    local ticks = ticksFor(duration, interval)
    local tick = total / ticks
    if tick < 1 then
        return nil
    end
    return { total = total, duration = duration, interval = interval, ticks = ticks, tick = tick, school = school,
        direct = direct, stated = isStated or nil }
end

-- Finisher lines "1 point : 159 damage over 8 secs" --------------------------------------------------------------------

local function finisher(text, lang, default)
    local byCP, found, count = {}, false, 0
    local durations = {}
    for line in gmatch(text, "[^\r\n]+") do
        local cp, rest = line:match(lang.label)
        if cp then
            rest = flatten(rest)
            local dmg = scan(rest, lang)
            local duration = phrase(rest, lang.over, 1, #rest)
            if dmg[1] and duration and duration > 0 then
                cp = tonumber(cp)
                byCP[cp] = { total = dmg[1].value, duration = duration }
                found, count = true, count + 1
            end
        end
    end
    if not found or not byCP[1] then
        return nil
    end
    local n = 0
    for _, entry in pairs(byCP) do
        n = n + 1
        durations[n] = entry.duration
    end
    local interval, stated = chooseInterval(durations, n, nil, default)
    if not interval then
        return nil
    end
    for _, entry in pairs(byCP) do
        entry.ticks = ticksFor(entry.duration, interval)
        entry.tick = entry.total / entry.ticks
        if entry.tick < 1 then
            return nil
        end
    end
    local one = byCP[1]
    return { total = one.total, duration = one.duration, interval = interval, ticks = one.ticks, tick = one.tick,
        school = textSchool(text), byCP = byCP, stated = stated or nil }
end

-- Generic reading -------------------------------------------------------------------------------------------------------

local function isDrain(text, lang)
    for i = 1, #lang.drain do
        if find(text, lang.drain[i], 1, true) then
            return true
        end
    end
    return false
end

-- Rule A: an amount and a duration phrase in one sentence ("N damage over D sec"); the last such sentence wins.
local function amountOverDuration(text, list, spans, lang, default)
    local best
    for si = 1, #spans do
        local s, e = spans[si][1], spans[si][2]
        local duration, ps, pe = phrase(text, lang.over, s, e)
        if duration and pe <= e then
            local after, before
            for i = 1, #list do
                local pos = list[i].pos
                if pos >= s and pos <= e then
                    if pos > pe then
                        after = after or i
                    elseif pos < ps then
                        before = i
                    end
                end
            end
            local idx = after or before
            if idx then
                best = { idx = idx, duration = duration, from = s, to = e }
            end
        end
    end
    if not best then
        return nil
    end
    local token = list[best.idx]
    local direct = best.idx > 1 and list[best.idx - 1].value or nil
    local stated = phrase(text, { lang.every }, best.from, best.to) or phrase(text, { lang.every }, 1, #text)
    local school = token.school or textSchool(text)
    return finish(token.value, best.duration, stated, default, school, direct)
end

-- Rule B: an amount per interval and a lasting phrase ("N damage every X sec. Lasts D sec").
local function amountPerInterval(text, list, health, spans, lang, default)
    local lasts = phrase(text, lang.lasts, 1, #text)
    if not lasts then
        return nil
    end
    for si = 1, #spans do
        local s, e = spans[si][1], spans[si][2]
        local every, ps, pe = phrase(text, { lang.every }, s, e)
        if every and every > 0 and pe <= e then
            local before, after
            for pass = 1, 2 do
                local source = pass == 1 and list or health
                for i = 1, #source do
                    local tk = source[i]
                    if tk.pos >= s and tk.pos <= e and (not tk.health or isDrain(text, lang)) then
                        if tk.pos < ps then
                            if not before or tk.pos > before.pos then
                                before = tk
                            end
                        elseif tk.pos > pe and (not after or tk.pos < after.pos) then
                            after = tk
                        end
                    end
                end
            end
            local token = before or after
            if token then
                local total = token.value * lasts / every
                return finish(total, lasts, every, default, token.school or textSchool(text), nil)
            end
        end
    end
    return nil
end

local function generic(text, lang, default)
    local list, health = scan(text, lang)
    if #list == 0 and #health == 0 then
        return nil
    end
    local spans = sentences(text)
    return amountOverDuration(text, list, spans, lang, default)
        or amountPerInterval(text, list, health, spans, lang, default)
end

-- Reads a description. `default` is the interval to try first when the text states none. Returns
-- { total, duration, interval, ticks, tick, school, direct, byCP, stated } or nil.
function Spells.Parse(text, default)
    if type(text) ~= "string" or text == "" then
        return nil
    end
    local raw = normalize(text)
    if rejected(raw) then
        return nil
    end
    local flat = gsub(flatten(raw), "[\r\n]+", ". ")
    for i = 1, #LANGS do
        local info = finisher(raw, LANGS[i], default) or generic(flat, LANGS[i], default)
        if info then
            return info
        end
    end
    return nil
end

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


local function resolve(id)
    if type(id) ~= "number" or type(C_Spell) ~= "table" or type(C_Spell.GetSpellDescription) ~= "function" then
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
        STATS.descEmpty = STATS.descEmpty + 1
        -- a description that stays empty (auto shot and the like) is given up after a few casts, until Wipe
        -- SENT and SUCCEEDED ask within the same moment: one answer per second counts
        local now = GetTime()
        if not emptyAt[id] or now - emptyAt[id] >= 1 then
            emptyAt[id] = now
            local count = (empty[id] or 0) + 1
            empty[id] = count
            if count >= MAX_EMPTY then
                cache[id] = false
            end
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
        return false
    end
    STATS.parsed = STATS.parsed + 1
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
    if cache[id] == false then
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
