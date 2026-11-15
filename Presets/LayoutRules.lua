local ADDON, ns = ...

-- Layout presets, part 2: the rules. A preset is generated from a base arrangement per style (the option table
-- below), a delta per role and a delta per situation. The deltas change numbers (sizes, gaps, which element sits
-- where), not colours; Layouts.lua turns the final options into positions.

local Presets = ns.Presets

local function copy(t)
    local out = {}
    for k, v in pairs(t) do
        out[k] = type(v) == "table" and copy(v) or v
    end
    return out
end

-- Options of the neutral arrangement (ZENIAL Modern, damage dealer, solo).
local BASE = {
    bars = 3,            -- stacked action bars at the bottom centre (the rest is hidden)
    barScale = 1,        -- scale of the pet bar and the stance bar (they stand left of the main bars)
    sideBars = true,     -- bars 4 and 5 at the right screen edge
    half = 110,          -- half the width of the central column between player and target
    pw = 240, ph = 52, tw = 240, th = 52,
    totW = 120, totH = 28, totShow = true,
    focusW = 180, focusH = 40, focusTargetShow = true, focusTop = false,
    castW = 180,         -- player castbar width in the column
    tcw = 240, tch = 16, -- target castbar
    castMode = "column", -- "column": player castbar in the column; "tactical": target castbar large and central
    petShow = true, petXp = true,
    dbW = 960,           -- experience and reputation bars
    cdScale = 1, cdMode = "bars", cdShow = true,
    procMax = 1,
    partyScale = 1, raidScale = 1,
    partyMode = "left",  -- where the party frames sit: left | centre (healers, near the character)
    raidMode = "left",   -- where the raid frames sit: left | centre
    partyHide = false, raidHide = true,
    partyX = 16,         -- distance of the left party column from the HUD edge
    classic = false,     -- player and target at the top left
    buffsX = -Presets.MINIMAP_W, buffsY = -24, debuffsY = -92, -- left of the minimap, buffs on top (60 high), debuffs below
    bossScale = 1,
    noMiddle = false,    -- nothing between a third and two thirds of the height (minimal)
}

local STYLE = {
    modern = {},
    minimal = { bars = 2, sideBars = false, half = 100, pw = 200, ph = 44, tw = 200, th = 44, totShow = false,
        focusTargetShow = false, focusTop = true, focusW = 160, focusH = 36, castW = 160, tcw = 200, petXp = false,
        dbW = 600, cdScale = 0.8, barScale = 0.85, partyScale = 0.85, raidScale = 0.75,
        noMiddle = true },
    tactical = { half = 150, tw = 270, th = 60, focusW = 240, focusH = 52, castW = 240, tcw = 300, tch = 26,
        castMode = "tactical", partyX = 150, partyScale = 0.95 },
    raid = { bars = 2, half = 100, pw = 200, ph = 44, tw = 200, th = 44, totW = 100, totH = 24, castW = 160,
        tcw = 200, dbW = 800, cdScale = 0.75, partyScale = 0.85, raidScale = 1, focusW = 160, focusH = 36 },
    classic = { classic = true, half = 110, pw = 232, tw = 232, totW = 110 },
}

-- Role deltas. The group frames get the sizes of the role style (Catalog.lua).
local ROLE = {
    TANK = function(o)
        o.pw, o.ph = 280, 60
        if o.style ~= "tactical" then
            o.half = 100 -- the procs (97 wide to each side) stay clear of the aura rows above the target frame
        end
        if o.noMiddle or o.style == "raid" then
            o.pw, o.ph = 240, 56
        end
        o.totShow, o.totW, o.totH = true, 130, 32
        o.cdMode = "player"
        o.cdScale = math.min(o.cdScale, 0.75)
        o.partyScale = math.min(o.partyScale, 0.95)
    end,
    HEALER = function(o)
        o.partyMode = "centre"
        o.partyScale = o.noMiddle and 0.85 or 1.1
        local compact = o.pw <= 200 -- minimal and raid already use small frames
        o.pw, o.ph, o.tw, o.th = 200, 44, 200, 44
        if compact then
            o.pw, o.ph, o.tw, o.th = 180, 40, 180, 40
        end
        if o.style == "tactical" then
            o.tw, o.th = 220, 50
        end
        o.castW = 200
        o.half = 150
        o.tcw = o.tw
    end,
    DAMAGER = function(o)
        o.half = math.max(o.half, 125)
        o.castW = math.min(2 * o.half - 10, o.castMode == "column" and 240 or o.castW)
        o.procMax = 1
    end,
}

-- Situation deltas, applied after the role.
local KEEPS_PARTY = {} -- styles that keep the party frames in a raid arrangement (none at the moment)

local SITUATION = {
    solo = function(o)
        o.partyHide, o.raidHide = true, true
    end,
    party = function(o)
        o.raidHide = true
    end,
    raid = function(o)
        o.raidHide = false
        o.raidMode = o.role == "HEALER" and "centre" or "left"
        o.partyHide = not KEEPS_PARTY[o.style]
        o.classic = false -- the top left belongs to the raid frames
        o.petShow = false
        if o.role == "HEALER" then
            o.raidScale = math.min(o.raidScale, 0.8)
        end
        if o.role ~= "HEALER" then
            o.pw, o.ph, o.tw, o.th = o.pw * 0.9, o.ph * 0.9, o.tw * 0.9, o.th * 0.9
            o.bars = math.min(o.bars, 2)
        end
    end,
    pvp = function(o)
        o.raidHide, o.partyHide = false, false
        o.classic = false
        o.partyScale = o.partyScale * 0.85
        o.raidScale = math.min(o.raidScale, 0.8)
        o.tw, o.th = o.tw + 16, o.th + 6
        o.tcw, o.tch = math.max(o.tcw, 280), o.tch + 2
        o.focusW, o.focusH = o.focusW + 20, o.focusH + 6
    end,
}

function Presets.Options(style, situation, role)
    local o = copy(BASE)
    for k, v in pairs(STYLE[style]) do
        o[k] = v
    end
    o.style, o.situation, o.role = style, situation, role
    ROLE[role](o)
    SITUATION[situation](o)
    o.tw, o.th = math.floor(o.tw + 0.5), math.floor(o.th + 0.5)
    o.pw, o.ph = math.floor(o.pw + 0.5), math.floor(o.ph + 0.5)
    return o
end

Presets.KEEPS_PARTY = KEEPS_PARTY
