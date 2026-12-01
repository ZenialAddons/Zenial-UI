local ADDON, ns = ...

local KS = ns.KS

-- The rules of the streak without any game state: steps, count, text of a step, size of a step.
local STEP_MIN, STEP_MAX, STEP_COUNT = 2, 99, 5 -- five steps: the announcer has five lines
local WINDOW_MIN, WINDOW_MAX = 2, 30
local DEFAULT_STEPS = { 2, 3, 4, 5, 8 }

local function copy(list)
    local out = {}
    for i = 1, #list do
        out[i] = list[i]
    end
    return out
end

-- Whole numbers from 2 to 99, ascending, no duplicates, at most 5 (the lowest). Nothing valid left: nil.
local function clean(values)
    local out, seen = {}, {}
    for i = 1, #values do
        local n = values[i]
        if type(n) == "number" and n == n and n >= STEP_MIN and n <= STEP_MAX and n == math.floor(n) and not seen[n] then
            seen[n] = true
            out[#out + 1] = n
        end
    end
    table.sort(out)
    while #out > STEP_COUNT do
        out[#out] = nil
    end
    if #out == 0 then
        return nil
    end
    return out
end

-- Numbers separated by comma, semicolon or space. Nil when something typed is no number from 2 to 99 or nothing is left.
function KS.ParseSteps(text)
    if type(text) ~= "string" then
        return nil
    end
    local values = {}
    for token in string.gmatch(text, "[^,;%s]+") do
        local n = string.match(token, "^%d+$") and tonumber(token) or nil
        if not n or n < STEP_MIN or n > STEP_MAX then
            return nil
        end
        values[#values + 1] = n
    end
    return clean(values)
end

-- The steps of a saved text; an invalid text gives the default steps.
function KS.Steps(text)
    return KS.ParseSteps(text) or copy(DEFAULT_STEPS)
end

function KS.StepsText(steps)
    local parts = {}
    for i = 1, #steps do
        parts[i] = tostring(steps[i])
    end
    return table.concat(parts, ", ")
end

function KS.Window(value)
    if type(value) ~= "number" or value ~= value then
        return KS.defaults.window
    end
    return math.max(WINDOW_MIN, math.min(WINDOW_MAX, value))
end

-- Number of steps reached at this kill count (0 below the first step).
function KS.Tier(count, steps)
    local tier = 0
    for i = 1, #steps do
        if steps[i] <= count then
            tier = tier + 1
        end
    end
    return tier
end

-- One more kill: a kill within `window` seconds of the previous one continues the streak, every kill starts the window anew.
-- Returns count and tier.
function KS.Step(state, now, window, steps)
    local last = state.last
    if type(last) == "number" and now >= last and now - last <= window then
        state.count = (state.count or 0) + 1
    else
        state.count = 1
    end
    state.last = now
    return state.count, KS.Tier(state.count, steps)
end

-- The text of a step: the list is in step order, a longer streak keeps the last line.
function KS.TextFor(list, tier)
    if #list == 0 or type(tier) ~= "number" or tier < 1 then
        return nil
    end
    return list[math.min(math.floor(tier), #list)]
end

-- Each step is 12 % larger than the one before, up to 60 % (as in ZENIAL Crit).
function KS.SizeFactor(tier)
    return 1 + math.min(0.6, 0.12 * (math.max(tier, 1) - 1))
end

function KS.IsPlayerGUID(guid)
    return type(guid) == "string" and string.sub(guid, 1, 7) == "Player-"
end
