local ADDON, ns = ...

-- Layout presets, part 2: the rules. Every preset is generated from ONE shared core arrangement (player and target
-- beside the character, cast bar and class bar below it, action bars at the bottom, ...). A style changes sizes and
-- which optional items show, a role changes only what the role needs (frame sizes, the group frame place of the
-- healer) and a situation only what the situation needs (which group frames show). Layouts.lua turns the final
-- options into positions.

local Presets = ns.Presets

local function copy(t)
    local out = {}
    for k, v in pairs(t) do
        out[k] = type(v) == "table" and copy(v) or v
    end
    return out
end

-- The core: the inner edge of player and target is this far from the centre line, the frames stand this far below
-- the middle of the screen (their vertical centre, root units) and the player's reserved area (Catalog.lua RESERVE)
-- is exactly 150 units to each side.
Presets.CORE_HALF = 150
Presets.CORE_DROP = 160

-- Options of the neutral arrangement (ZENIAL Modern, damage dealer, solo).
local BASE = {
    bars = 3,            -- stacked action bars at the bottom centre (the rest is hidden)
    barScale = 1,        -- scale of the pet bar and the stance bar (they stand left of the main bars)
    sideBars = true,     -- bars 4 and 5 at the right screen edge (the tracker column and the damage meter stand left of them)
    half = Presets.CORE_HALF, -- inner edge of player and target from the centre line (the same in every style)
    pw = 240, ph = 52, tw = 240, th = 52,
    totW = 120, totH = 28, totShow = true,
    focusW = 180, focusH = 40, focusTargetShow = true, focusTop = false,
    castW = 240,         -- player castbar width in the column between the frames
    tch = 16, fch = 16,  -- target and focus castbar height (they hang under their frames)
    petShow = true, petXp = true,
    dbW = 960,           -- experience and reputation bars
    cdScale = 1, cdShow = true,
    procMax = 1,
    partyScale = 1, raidScale = 1,
    partyMode = "column", -- party frames: column (left of the HUD, vertically centred) | row (centred above the bars, healers)
    raidMode = "left",   -- raid frames: left (top left) | centre (above the bars, healers)
    partyHide = false, raidHide = true,
    partyX = 16,         -- distance of the party column from the HUD edge
    classic = false,     -- player and target at the top left (like the original interface)
    buffsX = -Presets.MINIMAP_W, buffsY = -24, debuffsY = -92, -- left of the minimap, buffs on top (60 high), debuffs below
    noMiddle = false,    -- nothing between a third and two thirds of the height (minimal)
}

local STYLE = {
    modern = {},
    minimal = { bars = 2, sideBars = false, pw = 200, ph = 44, tw = 200, th = 44, totShow = false,
        focusTargetShow = false, focusTop = true, focusW = 160, focusH = 36, castW = 160, petXp = false,
        dbW = 600, cdScale = 0.8, barScale = 0.85, partyScale = 0.85, raidScale = 0.75,
        noMiddle = true },
    tactical = { tw = 270, th = 60, focusW = 240, focusH = 52, castW = 240, tch = 26, fch = 22, partyScale = 0.95 },
    raid = { bars = 2, pw = 200, ph = 44, tw = 200, th = 44, totW = 100, totH = 24, castW = 160,
        dbW = 800, cdScale = 0.75, partyScale = 0.85, raidScale = 1, focusW = 160, focusH = 36 },
    classic = { classic = true, pw = 232, tw = 232, totW = 110 },
}

-- Role deltas. The group frames get the sizes of the role style (Catalog.lua).
local ROLE = {
    TANK = function(o)
        o.pw, o.ph = 280, 60
        if o.noMiddle or o.style == "raid" then
            o.pw, o.ph = 240, 56
        end
        o.totShow, o.totW, o.totH = true, 130, 32
        o.partyScale = math.min(o.partyScale, 0.95)
    end,
    HEALER = function(o)
        -- the party frames stand in a row above the action bars: two bars, so the cast bar and the class bar still
        -- fit between the row and the reserved area at the smallest screen
        o.partyMode = "row"
        o.partyScale = 1
        o.bars = math.min(o.bars, 2)
        local compact = o.pw <= 200 -- minimal and raid already use small frames
        o.pw, o.ph, o.tw, o.th = 200, 44, 200, 44
        if compact then
            o.pw, o.ph, o.tw, o.th = 180, 40, 180, 40
        end
        if o.style == "tactical" then
            o.tw, o.th = 220, 50
        end
        o.castW = 200
    end,
    DAMAGER = function(o)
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
    end,
    pvp = function(o)
        o.raidHide, o.partyHide = false, false
        o.classic = false
        if o.role ~= "HEALER" then
            o.partyScale = o.partyScale * 0.85
        end
        o.raidScale = math.min(o.raidScale, 0.8)
        -- the enemy castbars get more weight, the frames and their places stay
        o.tch, o.fch = o.tch + 6, o.fch + 6
    end,
}

-- Version 2 (a density given): the three constructions of the interfaces in common use, and the density. The deltas come
-- after the style, the role and the situation. Version 1 (no density) is untouched.
--   modern   high: the class bar hangs under the player frame (follow), the cast bar stands at 29 % of the height
--   minimal  low: the frames stand further out (centres at 17 % of the width)
--   tactical column: frames at 32 % / 16.5 %, then class bar, cast bar and cooldown groups centred below the character
--   raid     high, small: the class bar hangs under the player frame
-- Density: compact one middle bar, standard two, extended as many as the style has (at most the style's number); the
-- bars at the right edge and the cooldown group 2 only at extended. Everything planned above the bars closes up.
local STYLE2 = {
    modern = { classUnder = true, castFixed = true },
    minimal = { cx = 326 },
    tactical = { column = true, cx = 308, drop = 194, cdScale = 0.8 },
    raid = { classUnder = true },
    classic = {},
}

local function density2(o, density)
    o.density, o.v2 = density, true
    for k, v in pairs(STYLE2[o.style]) do
        o[k] = v
    end
    if o.column then
        o.bars = math.min(o.bars, 2) -- the column leaves room for two middle bars at most
    end
    if density == "compact" then
        o.bars = 1
    elseif density == "standard" then
        o.bars = math.min(o.bars, 2)
    end
    o.sideBars = o.sideBars and density == "extended"
    o.cd2 = density == "extended"
end

function Presets.Options(style, situation, role, density)
    local o = copy(BASE)
    for k, v in pairs(STYLE[style]) do
        o[k] = v
    end
    o.style, o.situation, o.role = style, situation, role
    ROLE[role](o)
    SITUATION[situation](o)
    o.tw, o.th = math.floor(o.tw + 0.5), math.floor(o.th + 0.5)
    o.pw, o.ph = math.floor(o.pw + 0.5), math.floor(o.ph + 0.5)
    if density then
        density2(o, density)
        -- the class bar under the player frame is not for the raid healer (the cast bar stands there)
        if o.situation == "raid" and o.role == "HEALER" then
            o.classUnder = nil
        end
    end
    return o
end

Presets.KEEPS_PARTY = KEEPS_PARTY
