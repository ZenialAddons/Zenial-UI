local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the DoT forecast (modules.dots) and the namespace of the service (ns.Dots). `enabled` comes from
-- Modules.New. The database checks types only, so the enumerations and the size range are validated where they are read.
local Dots = {}
ns.Dots = Dots

local MODES = { total = true, split = true, kill = true }
local CAUTIONS = { careful = true, normal = true }
local KILL_MIN, KILL_MAX = 10, 32

DB.RegisterDefaults("modules.dots", {
    target = true, focus = true, plates = true, mode = "total", skull = true, highlight = true, number = false,
    plateNumber = "right", -- where the number stands on nameplates: right | inside | above
    color = { 1, 1, 1, 0.55 }, killSize = 16, caution = "careful",
    refresh = false, -- marks the action button of a dot whose renewal no longer wastes time
})

-- Counters for the probe (numbers only). Declared here because every file of the service counts into them.
Dots.stats = {
    sent = 0, sentTarget = 0, applied = 0, noTarget = 0, guidPlain = 0, guidSecret = 0, tokenBound = 0,
    parsed = 0, parseFail = 0, descEmpty = 0, combat = 0, combatActionSecret = 0, combatSchoolSecret = 0,
    avoided = 0, meterTries = 0, meterOk = 0, meterSecret = 0, meterMissing = 0, samples = 0, rejected = 0,
    fromData = 0, fromText = 0, calOk = 0, calNone = 0,
    widgetCreated = 0, widgetFailed = 0,
}

local function config()
    local profile = DB.profile
    local modules = profile and profile.modules
    return modules and modules.dots or nil
end

function Dots.Mode()
    local cfg = config()
    return cfg and MODES[cfg.mode] and cfg.mode or "total"
end

function Dots.Caution()
    local cfg = config()
    return cfg and CAUTIONS[cfg.caution] and cfg.caution or "careful"
end

function Dots.KillSize()
    local cfg = config()
    local size = cfg and cfg.killSize
    if type(size) ~= "number" or size ~= size then
        return 16
    end
    return math.max(KILL_MIN, math.min(KILL_MAX, size))
end

-- The detached entry of the settings preview: samples = { { amount =, school = }, ... }. Not registered anywhere.
function Dots.Sample(samples)
    local e = { total = 0, kill = 0, parts = { 0, 0, 0, 0 }, schools = { 0, 0, 0, 0 }, nParts = 0, n = 0, ver = 1,
        isPlayer = false }
    local n, sum = #samples, 0
    for i = 1, n do
        local s = samples[i]
        sum = sum + (type(s.amount) == "number" and s.amount or 0)
        if i <= 3 then
            e.parts[i] = math.floor(sum + 0.5)
        end
        if i <= 4 then
            e.schools[i] = s.school or 0
        end
    end
    if n >= 4 then
        e.parts[4] = math.floor(sum + 0.5)
    end
    e.n, e.nParts = n, n < 4 and n or 4
    e.total = math.floor(sum + 0.5)
    e.kill = math.floor(sum * (Dots.Caution() == "careful" and 0.9 or 1) + 0.5)
    return e
end
-- DOT-FORECAST.md 4.2 calls the same function Preview.
Dots.Preview = Dots.Sample

-- The row of a finisher for `cp` combo points: the highest existing row up to cp, none that low: the lowest row.
function Dots.FinisherRow(byCP, cp)
    local best, lowest
    for k in pairs(byCP) do
        if k <= cp and (not best or k > best) then
            best = k
        end
        if not lowest or k < lowest then
            lowest = k
        end
    end
    return best or lowest
end
