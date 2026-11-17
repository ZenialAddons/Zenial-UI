local ADDON, ns = ...

local L, NP = ns.L, ns.NP

local type = type

-- Ready-made designs of the nameplates: each one is a complete set of the settings that shape the plate (the blocks, their
-- places, sizes and switches), so a design always gives the same plate whatever was set before. Not touched: scale, threat,
-- class colours, stacking, the friendly units, which debuffs and buffs show, the crowd control icon (switch and size), the
-- target arrows, the dimming, the emphasis of enemy casts and everything of the DoT forecast.
--   NP.DESIGNS          the list { key, title, desc } in the order of the picker
--   NP.ApplyDesign(key) writes the design (the plates are restyled once)
--   NP.DesignOf()       the key of the design whose values are all set right now, else nil ("own")
--   NP.DesignValues(key) the list { path, value } of a design

-- The paths a design sets, in a fixed order. The values of "plain" are the defaults of the module.
local PATHS = {
    "width", "height", "showName", "name.position", "name.size", "name.color", "name.shorten", "showLevel", "levelPosition",
    "healthText", "healthTextPosition", "castbar.enabled", "castbar.height", "castbar.position", "castbar.icon",
    "castbar.showName", "castbar.showTime", "castbar.targetName", "auras.size", "auras.max", "auras.buffSize",
    "auras.position", "auras.showTime", "auras.crowdPosition", "raidTarget", "raidTargetPosition", "raidTargetSize",
    "questMark", "highlightElite", "target.outline", "target.scale", "hoverHighlight",
}

local function default(path)
    local node = NP.defaults
    for key in path:gmatch("[^.]+") do
        node = node[key]
    end
    return node
end

-- What a design changes against "plain".
local CHANGES = {
    plain = {},
    compact = { width = 100, height = 8, ["name.size"] = "small", healthText = "none", ["castbar.height"] = 8,
        ["castbar.icon"] = "left", ["auras.size"] = 14, ["auras.max"] = 3, questMark = false },
    numbers = { width = 150, height = 16, showLevel = true, healthText = "both",
        healthTextPosition = "right", ["castbar.showName"] = true, ["castbar.showTime"] = true, ["auras.size"] = 20,
        ["auras.showTime"] = true, ["target.scale"] = 1.15, hoverHighlight = true },
    bare = { showName = false, showLevel = false, healthText = "none", ["castbar.enabled"] = false, raidTarget = false,
        questMark = false, highlightElite = false, ["target.outline"] = true },
}

NP.DESIGNS = {
    { key = "plain", title = L("Schlicht", "Plain"),
        desc = L("Name über dem Balken, Prozent im Balken.", "Name above the bar, percent in the bar.") },
    { key = "compact", title = L("Kompakt", "Compact"),
        desc = L("Schmaler Balken, kleiner Name, kein Lebenstext.", "Narrow bar, small name, no health text.") },
    { key = "numbers", title = L("Mit Zahlen", "With numbers"),
        desc = L("Leben als Zahl und Prozent, Stufe, Restzeiten.", "Health as number and percent, level, times left.") },
    { key = "bare", title = L("Leer", "Bare"),
        desc = L("Nur der Lebensbalken, zum Selbstbauen.", "Only the health bar, to build on.") },
}

function NP.DesignValues(key)
    local changes = CHANGES[key]
    if not changes then
        return nil
    end
    local out = {}
    for i = 1, #PATHS do
        local path = PATHS[i]
        local value = changes[path]
        if value == nil then
            value = default(path)
        end
        out[i] = { path, value }
    end
    return out
end

-- Writes the design. Every setting is written on its own, the plates restyle once at the end.
function NP.ApplyDesign(key)
    local values = NP.DesignValues(key)
    if not values or not NP.M then
        return false
    end
    NP.batching = true
    for i = 1, #values do
        ns.DB.Set("modules.nameplates." .. values[i][1], values[i][2])
    end
    NP.batching = false
    NP.M:OnSettings()
    return true
end

local function same(a, b)
    if type(a) == "number" and type(b) == "number" then
        return math.abs(a - b) < 1e-6
    end
    return a == b
end

function NP.DesignOf()
    for d = 1, #NP.DESIGNS do
        local key = NP.DESIGNS[d].key
        local values = NP.DesignValues(key)
        local all = true
        for i = 1, #values do
            if not same(ns.DB.Get("modules.nameplates." .. values[i][1]), values[i][2]) then
                all = false
                break
            end
        end
        if all then
            return key
        end
    end
    return nil
end
