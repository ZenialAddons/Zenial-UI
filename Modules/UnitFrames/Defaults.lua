local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the unit frames module (modules.unitframes.<unit>). Sizes are root units (the root is 1080 high).
-- Every key a setting can have is listed here: the database drops unknown keys and checks the types.

local UF = ns.UF

local function copy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = copy(v)
    end
    return out
end

local function merge(base, over)
    for k, v in pairs(over) do
        if type(v) == "table" and type(base[k]) == "table" and #v == 0 then
            merge(base[k], v)
        else
            base[k] = copy(v)
        end
    end
    return base
end

local function unit(over)
    return merge({
        enabled = true,
        width = 240, height = 52, powerHeight = 10,
        health = { color = "class", staticAccent = true, staticColor = { 0.95, 0.74, 0.26 }, text = "current-percent" },
        power = { enabled = true, text = "current" },
        name = { enabled = true, color = "white" },
        level = true,
        portrait = "theme",
        threat = false,
        raidTarget = true,
        role = false,
        -- the PvP flag is on by default: whether a unit is flagged matters before attacking or helping it
        status = { combat = false, resting = false, leader = false, assist = false, state = true, pvp = true },
        healPrediction = false,
        lowHealth = { enabled = false, threshold = 0.35 },
        mirror = false,
    }, over or {})
end

local function compact(over)
    return unit(merge({
        width = 120, height = 28, powerHeight = 4,
        health = { text = "percent" },
        power = { enabled = false, text = "none" },
        level = false,
        raidTarget = true,
        status = { state = false, pvp = false },
    }, over or {}))
end

UF.defaults = {
    player = unit({
        threat = true, role = true,
        status = { combat = true, resting = true, leader = true, assist = true },
        healPrediction = true,
        lowHealth = { enabled = true },
        power = { fiveSecond = false },
    }),
    target = unit({
        mirror = true, threat = true, healPrediction = true, threatText = false,
        status = { leader = true, assist = true },
        combo = { enabled = true, style = "segments", height = 5, position = "inside" },
    }),
    targettarget = compact({ mirror = true }),
    pet = compact({ powerHeight = 4, power = { enabled = true, text = "none" }, name = { color = "white" } }),
    focus = unit({
        width = 180, height = 40, powerHeight = 8,
        health = { text = "percent" }, power = { text = "none" }, healPrediction = true, threatText = false,
    }),
    focustarget = compact({}),
    boss = unit({
        width = 200, height = 40, powerHeight = 8, mirror = true,
        health = { color = "reaction", text = "percent" }, power = { text = "none" }, raidTarget = true,
        name = { color = "white" },
    }),
}

-- When the frame shows (ns.Visibility): everything but the boss frames.
for _, name in ipairs({ "player", "target", "targettarget", "pet", "focus", "focustarget" }) do
    UF.defaults[name].visibility = "always"
end

DB.RegisterDefaults("modules.unitframes", copy(UF.defaults))
-- Elite, rare and boss units are marked on the frames of target, focus, their targets and the bosses (one switch).
DB.RegisterDefaults("modules.unitframes.highlightElite", true)
