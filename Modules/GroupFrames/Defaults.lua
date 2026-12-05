local ADDON, ns = ...

local DB = ns.DB

-- Defaults of the group frames module (modules.groupframes.party and .raid). Sizes are root units (the root is 1080
-- high). The database drops unknown keys and checks the types, so every key a setting can have is listed here.
-- The raid has no width and height of its own: the size comes from the bracket of the group size (raid.sizes).
local GF = {}
ns.GroupFrames = GF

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

local function kind(over)
    return merge({
        enabled = true,
        visibility = "always",
        spacing = 3,
        orientation = "vertical", growth = "DOWN",
        healthColor = "class", healthSingle = { 0.26, 0.55, 0.78 },
        text = "name",
        power = { mode = "healers", height = 3 },
        range = { enabled = true, alpha = 0.45 },
        role = true, leader = true, raidTarget = true, threat = true, targetHighlight = true,
        -- where the role icon, the raid marker and the debuff row sit: topleft, topright, bottomleft, bottomright; the
        -- raid marker also "top" (on the top edge)
        rolePosition = "topleft", raidTargetPosition = "top",
        readyCheck = true, resurrect = true, summon = true,
        dispel = { enabled = true, size = 18 },
        debuffs = { enabled = true, max = 3, size = 14, position = "bottomleft" },
        ownBuffs = { enabled = true, max = 3, size = 12 },
        healPrediction = true, lowHealth = true,
        -- a small icon for each buff the player can cast and the member lacks (Elements/MissingBuffs.lua)
        missingBuffs = false,
        -- one row of action buttons beside each member (Geometry.lua, ActionSpells.lua); off by default. side: auto, left,
        -- right, top or bottom. The row reserves room for every slot that is set up: fixedSlots (0..8), contextSlots
        -- (0..2, for dispel and revive) and missingSlots (0..3, for missing buffs), whatever is shown at the moment.
        actions = {
            enabled = false, size = 22, gap = 3, side = "auto",
            fixedSlots = 4, missingSlots = 2, contextSlots = 2,
            dispel = true, revive = true, missing = true, hideDuplicateMissingIcons = true,
        },
    }, over or {})
end

GF.defaults = {
    party = kind({
        width = 150, height = 44,
        showPlayer = true, showSolo = false, useRaidStyle = false,
        -- the target of each member in a small frame beside (vertical) or below (horizontal) them; width 40..160
        memberTarget = { enabled = false, width = 70 },
        -- a thin cast bar under each member showing what they cast; height 4..16
        memberCast = { enabled = false, height = 8 },
    }),
    raid = kind({
        sort = "group", groupGrowth = "RIGHT",
        -- "groups": one secure header per raid group, so every group has its own column; "flow": one header in
        -- blocks of five (always used when the raid is sorted by role or class). hideEmptyGroups: groups without
        -- members take no room.
        layoutMode = "groups", hideEmptyGroups = true,
        sizes = {
            small = { width = 84, height = 40 },
            medium = { width = 76, height = 36 },
            large = { width = 66, height = 30 },
        },
        power = { height = 2 },
        dispel = { size = 16 },
        debuffs = { size = 11 },
        ownBuffs = { enabled = false, size = 11 },
        lowHealth = false,
        actions = { size = 16, gap = 2, fixedSlots = 2, missingSlots = 1, contextSlots = 1 },
    }),
}

-- Where the holders start: the left edge, below the focus frames of the unit frames module (root units from the
-- top). The party sits on the HUD, the raid on the screen edge below it.
GF.place = {
    party = { point = "TOPLEFT", anchor = "hud", x = 16, y = -400 },
    raid = { point = "TOPLEFT", anchor = "screen", x = 16, y = -650 },
}

GF.KINDS = { "party", "raid" }

-- Shared options of the click bindings (the bindings themselves are the open map modules.groupframes.clicks, see
-- Clicks.lua). unitFrames: the same bindings on the single unit frames (player, target, focus, pet ...).
GF.defaults.clickcast = { enabled = true, unitFrames = false }

-- The leader tools bar (LeaderTools.lua). expanded is state, not an option: the bar writes it when the marker rows open or close.
GF.defaults.leadertools = { enabled = true, visibility = "always", expanded = false }

DB.RegisterDefaults("modules.groupframes", copy(GF.defaults))
