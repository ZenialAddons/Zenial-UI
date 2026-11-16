local ADDON, ns = ...

local Dots = ns.Dots

local type, tonumber = type, tonumber
local find, gsub, sub = string.find, string.gsub, string.sub
local abs, log, max, floor = math.abs, math.log, math.max, math.floor

-- Calibrates the values of the data tables with the digits of the description, in any language: the client applies class and
-- specialisation modifiers on top of the plain effect values, and the tooltip shows the result. The reader looks at numbers only,
-- never at words. Pure: text and record in, a factor (or nil) out.
local Spells = Dots.Spells

local LOW, HIGH = 0.3, 3          -- a factor outside this range is no calibration
local EXACT = 0.02               -- a total that fits another duration must fit it this closely
local PAIR_TOLERANCE = 0.15       -- direct and periodic part must give the same factor
local ROW_TOLERANCE = 0.10        -- the same for the first and the last row of a finisher
local SEPARATORS = { ",", ".", "'", " ", "\194\160", "\226\128\175" }

-- The numbers of a text in reading order ([0-9], not %d: with some locales a UTF-8 continuation byte such as the second byte of a
-- Cyrillic letter counts as a digit). A separator between a group of 1 to 3 digits and exactly three more digits is a
-- thousands separator; otherwise a comma or point between digits is a decimal point. A number followed by % is no amount.
local function numbers(text)
    text = gsub(text, "|c%x%x%x%x%x%x%x%x", "")
    text = gsub(text, "|r", "")
    local out, n, init = {}, 0, 1
    while true do
        local s, e = find(text, "[0-9]+", init)
        if not s then
            break
        end
        local digits, pos = sub(text, s, e), e + 1
        local last = #digits -- length of the group before the separator: 1 to 3 digits
        while last <= 3 do
            local grouped
            for i = 1, #SEPARATORS do
                local sep = SEPARATORS[i]
                if sub(text, pos, pos + #sep - 1) == sep then
                    local a, b = find(text, "^[0-9][0-9][0-9]", pos + #sep)
                    if a and not find(text, "^[0-9]", b + 1) then
                        digits, pos, grouped, last = digits .. sub(text, a, b), b + 1, true, 3
                        break
                    end
                end
            end
            if not grouped then
                break
            end
        end
        local value
        local a, b = find(text, "^[,.][0-9]+", pos)
        if a then
            value = tonumber(digits .. "." .. sub(text, a + 1, b))
            pos = b + 1
        else
            value = tonumber(digits)
        end
        local percent = sub(text, pos, pos) == "%" or sub(text, pos, pos + 2) == "\239\188\133"
        if value and not percent then
            n = n + 1
            out[n] = value
        end
        init = pos
    end
    return out, n
end

local function near(a, b)
    return abs(a - b) < 1e-6
end

local function inRange(r)
    return r >= LOW and r <= HIGH
end

-- The pair of numbers (a, b) of one factor: a / first and b / second in range and within the tolerance of each other. The
-- smallest difference wins. Returns the mean of the two factors.
local function pair(nums, n, first, second, tolerance, useSecond)
    local best, bestDiff, bestFirst
    for i = 1, n do
        local r1 = nums[i] / first
        if inRange(r1) then
            for j = 1, n do
                if j ~= i then
                    local r2 = nums[j] / second
                    local diff = abs(r1 - r2) / max(r1, r2)
                    if inRange(r2) and diff <= tolerance and (not bestDiff or diff < bestDiff) then
                        best, bestDiff, bestFirst = useSecond and r2 or (r1 + r2) / 2, diff, r1
                    end
                end
            end
        end
    end
    return best, bestFirst
end

-- One factor from the numbers whose ratio to `base` is in range; `skip` values (duration, interval) do not count unless they are the base.
local function single(nums, n, base, skip)
    local found, count = {}, 0
    for i = 1, n do
        local v = nums[i]
        local r = v / base
        local skipped = false
        for k = 1, #skip do
            if near(v, skip[k]) and not near(v, base) then
                skipped = true
            end
        end
        if inRange(r) and not skipped then
            local dup = false
            for k = 1, count do
                if near(found[k], r) then
                    dup = true
                end
            end
            if not dup then
                count = count + 1
                found[count] = r
            end
        end
    end
    if count == 0 then
        return nil, false
    end
    if count == 1 then
        return found[1], true
    end
    table.sort(found, function(x, y) return abs(log(x)) < abs(log(y)) end)
    local d1, d2 = abs(log(found[1])), abs(log(found[2]))
    if d2 >= 1.5 * d1 then
        return found[1], true
    end
    return nil, true
end

-- rec: total (tick times ticks at the level of the player), tick, direct (0 or nil: none), duration, interval, byCP (rows with
-- total, for a finisher). Returns the factor between the tooltip and the record, or nil; with a direct part a second factor for it.
function Spells.Scale(text, rec)
    if type(text) ~= "string" or text == "" or type(rec) ~= "table" then
        return nil
    end
    local nums, n = numbers(text)
    if n == 0 then
        return nil
    end
    local rows = rec.byCP
    if rows and rows[1] and rows[5] and rows[1].total > 0 and rows[5].total > 0 then
        return pair(nums, n, rows[1].total, rows[5].total, ROW_TOLERANCE, false)
    end
    local total, direct = rec.total or 0, rec.direct or 0
    if total <= 0 then
        return nil
    end
    local skip = { rec.duration or -1, rec.interval or -1 }
    if direct > 0 then
        local s, d = pair(nums, n, direct, total, PAIR_TOLERANCE, true)
        if s then
            return s, d
        end
    end
    local s, any = single(nums, n, total, skip)
    if s or any then
        return s
    end
    if rec.tick and rec.tick > 0 then
        return (single(nums, n, rec.tick, skip))
    end
    return nil
end

-- The duration of the tooltip when it is not the one of the record (the Forever Serpent Sting: 12 s in the data, 15 s in the
-- text). Only taken when the duration of the record does not stand in the text, the other one is a whole number of ticks and
-- the text holds exactly the total of that many ticks. A finisher has its durations in the rows and is left alone.
function Spells.TextDuration(text, rec)
    if type(text) ~= "string" or text == "" or type(rec) ~= "table" or rec.byCP then
        return nil
    end
    local duration, interval, tick = rec.duration, rec.interval, rec.tick
    if not (duration and interval and tick) or duration <= 0 or interval <= 0 or tick <= 0 then
        return nil
    end
    local nums, n = numbers(text)
    for i = 1, n do
        if near(nums[i], duration) then
            return nil
        end
    end
    local found
    for i = 1, n do
        local v = nums[i]
        local ticks = v / interval
        if v >= 0.5 * duration and v <= 2 * duration and ticks >= 1 and near(ticks, floor(ticks + 0.5)) then
            local total = tick * ticks
            for j = 1, n do
                if j ~= i and abs(nums[j] / total - 1) <= EXACT then
                    if found and not near(found, v) then
                        return nil
                    end
                    found = v
                end
            end
        end
    end
    return found
end
