local ADDON, ns = ...

-- Layout presets, part 1: names, the item catalogue and the geometry helpers. The presets themselves are generated in
-- Layouts.lua, checked in Check.lua, applied in Apply.lua. Coordinates are root units (1080 high at size step 2).

local Presets = { built = {}, builtCount = 0 }
ns.Presets = Presets

Presets.STYLES = { "modern", "minimal", "tactical", "raid", "classic" }
Presets.SITUATIONS = { "solo", "party", "raid", "pvp" }
Presets.ROLES = { "TANK", "HEALER", "DAMAGER" }

local function set(list)
    local out = {}
    for _, v in ipairs(list) do
        out[v] = true
    end
    return out
end
Presets.isStyle, Presets.isSituation, Presets.isRole = set(Presets.STYLES), set(Presets.SITUATIONS), set(Presets.ROLES)

-- The shared template (#47): ONE layout for every situation and role, key "<style>:all[:<density>]"; a role variant
-- "<style>:all:<ROLE>[:<density>]" (an exception of one role) differs from it only where the role needs another place.
-- "all" is no entry of SITUATIONS (the wizard and the apply step walk that list per situation). The situations a layout
-- is seen in (Situation.Base maps the dungeon to the party; the templates of version 1 and 2 have no dungeon of their own)
-- and what of the group frames shows in each: the party place and the raid place are reserved together and never show
-- at the same time, so they may lie on each other.
Presets.SHARED = "all"
Presets.VIEW_SITUATIONS = { "solo", "party", "dungeon", "raid", "pvp" }
Presets.GROUPS_SHOWN = {
    solo = {}, party = { party = true }, dungeon = { party = true }, raid = { raid = true }, pvp = { party = true, raid = true },
}
-- The role that stands for every role in the sizes of the group frames: the largest of the three role styles.
Presets.ANY_ROLE = "ANY"

-- Version 2 of the templates: a fourth key part, the density (how many action bars and cooldown groups the template
-- plans room for). Version 1 keys have three parts and keep their places.
Presets.DENSITY_KEYS = { "compact", "standard", "extended" }
Presets.isDensity = set(Presets.DENSITY_KEYS)

-- Same factors as Design/Pixel.lua (general.sizeStep 1..4); the root is 1080 / factor units high.
Presets.SIZE_FACTOR = { 0.85, 1.0, 1.15, 1.3 }

-- The area around the character that stays free: 300 x 340 root units, centred 30 units above the screen centre.
Presets.RESERVE = { w = 300, h = 340, lift = 30 }

-- The minimap is a layout item (Modules/Minimap/Module.lua) that the presets put in the top right corner, and they
-- keep this rectangle free for it: top right of the screen, 280 root units wide and 300 high. The width is also the
-- distance the player's buff and debuff displays keep from the right edge (Blizzard puts the buffs left of the
-- minimap).
Presets.MINIMAP_W, Presets.MINIMAP_H = 280, 300
Presets.MINIMAP = { w = Presets.MINIMAP_W, h = Presets.MINIMAP_H }

-- Which layout item belongs to which module (the preset omits the items of a module that does not exist), the
-- default size, and whether the layout may change the size (w/h overrides reach the module through onSize).
-- Sizes are the largest the item takes with the defaults: a cooldown group with 16 spells in two rows, the boss
-- holder with five bosses, the class bar with all three components, the aura displays full, the pet bar and the
-- stance bar with ten buttons of 32 units, 4 apart (AB.SPECIAL.<bar>.max, the defaults of modules.actionbars), the micro
-- menu with 14 buttons of 32 by 40 that overlap by 5, the bag bar with six bags and the key ring (45 and 33 wide, 2 apart)
-- and the line of money and ammunition above them, the totem bar as Blizzard sizes it (MultiCastActionBarFrame.xml).
local ITEMS = {
    player = { "unitframes", 240, 52, true }, target = { "unitframes", 240, 52, true },
    targettarget = { "unitframes", 120, 28, true }, pet = { "unitframes", 120, 28, true },
    focus = { "unitframes", 180, 40, true }, focustarget = { "unitframes", 120, 28, true },
    boss = { "unitframes", 200, 216, false },
    party = { "groupframes" }, raid = { "groupframes" },
    actionbar1 = { "actionbars", 476, 36 }, actionbar2 = { "actionbars", 476, 36 },
    actionbar3 = { "actionbars", 476, 36 }, actionbar4 = { "actionbars", 36, 476 },
    actionbar5 = { "actionbars", 36, 476 },
    petbar = { "actionbars", 356, 32 }, stancebar = { "actionbars", 356, 32 },
    micromenu = { "actionbars", 383, 40 }, bagbar = { "actionbars", 315, 61 }, totembar = { "actionbars", 230, 38 },
    castbar_player = { "castbars", 260, 22, true }, castbar_target = { "castbars", 240, 16, true },
    castbar_focus = { "castbars", 180, 16, true }, castbar_pet = { "castbars", 120, 10, true },
    buffs = { "auras", 334, 92 }, debuffs = { "auras", 330, 76 }, -- the buffs with both rows and the time under the icons
    classbar = { "classbar", 180, 60 },
    cooldowns1 = { "cooldowns", 316, 76 }, cooldowns2 = { "cooldowns", 316, 76 }, procs = { "cooldowns", 194, 44 },
    xpbar = { "databars", 960, 8, true }, repbar = { "databars", 960, 8, true },
    petxpbar = { "databars", 320, 6, true },
    -- The right edge (Blizzard's systems and the tooltip place). The sizes are the room the preset keeps free: the
    -- minimap with its cluster, the quest tracker (its real height is Blizzard's and grows with the quests: only this
    -- much is guaranteed to be free, which is what fits above the target of target at the smallest screen) and the
    -- damage meter (scaled down where it does not fit). The tooltip item only gives the size of the fixed tooltip place
    -- (Modules/Tooltip/Anchor.lua); it is not placed by the presets.
    minimap = { "minimap", 280, 300 }, tracker = { "skins", 260, 140 }, damagemeter = { "skins", 300, 150 },
    tooltip = { "tooltip", 240, 100 },
}
Presets.ITEMS = ITEMS

-- The layout's own limits for resizable items (the modules' minSize and maxSize).
local LIMITS = { unitframes = { 80, 20, 480, 120 }, castbars = { 80, 6, 600, 60 }, databars = { 80, 3, 3840, 60 } }
Presets.LIMITS = LIMITS

-- Drawing order and the "must not overlap" set (everything of the brief; tooltip and bars 6 to 8 are not placed).
Presets.ORDER = { "xpbar", "repbar", "petxpbar", "actionbar1", "actionbar2", "actionbar3", "actionbar4", "actionbar5",
    "petbar", "stancebar", "micromenu", "bagbar", "totembar",
    "castbar_player", "castbar_target", "castbar_focus", "castbar_pet", "player", "target", "targettarget", "pet",
    "focus", "focustarget", "boss", "party", "raid", "classbar", "procs", "cooldowns1", "cooldowns2", "buffs",
    "debuffs", "minimap", "tracker", "damagemeter" }

-- Fallback group frame sizes of the role styles (the source is GroupFrames/Roles.lua): party { w, h }, raid by bracket small, medium, large.
local GROUP = {
    HEALER = { party = { 170, 52 }, raid = { { 92, 46 }, { 84, 42 }, { 72, 34 } } },
    TANK = { party = { 150, 42 }, raid = { { 82, 38 }, { 74, 34 }, { 64, 28 } } },
    DAMAGER = { party = { 140, 38 }, raid = { { 78, 36 }, { 70, 32 }, { 62, 26 } } },
}
local COLUMNS = { 2, 5, 8 } -- groups of five in the brackets 10, 25 and 40 players
local SPACING = 3
Presets.BRACKETS = 3

-- The sizes come from the group frames module (GroupFrames/Roles.lua) when it is loaded; GROUP is the fallback.
-- ANY_ROLE: the largest width and height of the three role styles (the shared template keeps room for every role).
local anySizes = { party = { 0, 0 }, raid = { { 0, 0 }, { 0, 0 }, { 0, 0 } } }

local function roleSizes(role)
    local GF = ns.GroupFrames
    local sizes = GF and GF.RoleSizes and (GF.RoleSizes(role) or GF.RoleSizes("DAMAGER"))
    return sizes or GROUP[role] or GROUP.DAMAGER
end

function Presets.GroupSizes(role)
    if role ~= Presets.ANY_ROLE then
        return roleSizes(role)
    end
    local party, raid = anySizes.party, anySizes.raid
    party[1], party[2] = 0, 0
    for b = 1, 3 do
        raid[b][1], raid[b][2] = 0, 0
    end
    for _, r in ipairs(Presets.ROLES) do
        local s = roleSizes(r)
        party[1], party[2] = math.max(party[1], s.party[1]), math.max(party[2], s.party[2])
        for b = 1, 3 do
            raid[b][1], raid[b][2] = math.max(raid[b][1], s.raid[b][1]), math.max(raid[b][2], s.raid[b][2])
        end
    end
    return anySizes
end

-- Unscaled holder size of an item: party and raid depend on the role style (and the raid on the bracket 1..3).
-- `partyMode` "row" | "column" says how the template arranges the party (LayoutRules.lua); without it the healer has the
-- row, as the templates of version 1 and 2 plan it (Apply sets the growth direction).
function Presets.Size(id, role, bracket, partyMode)
    if id == "party" then
        local p = Presets.GroupSizes(role).party
        if partyMode == "row" or (partyMode == nil and role == "HEALER") then
            return 5 * p[1] + 4 * SPACING, p[2]
        end
        return p[1], 5 * p[2] + 4 * SPACING
    elseif id == "raid" then
        local r = Presets.GroupSizes(role).raid[bracket or 3]
        local n = COLUMNS[bracket or 3]
        return n * r[1] + (n - 1) * SPACING, 5 * r[2] + 4 * SPACING
    end
    local item = ITEMS[id]
    return item[2], item[3]
end

-- True when the module of the item exists. Replaceable for tests.
function Presets.HasModule(moduleId)
    return ns.Modules ~= nil and ns.Modules.Get(moduleId) ~= nil
end

-- Geometry -----------------------------------------------------------------------------------------------------------

-- The root and the HUD canvas for a physical resolution, a HUD aspect and a size step (Design/Pixel.lua).
function Presets.Space(width, height, hudAspect, sizeStep)
    local factor = Presets.SIZE_FACTOR[sizeStep or 2] or 1
    local W = width * 1080 / (height * factor)
    local H = 1080 / factor
    local CW = W
    if hudAspect == "21:9" then
        CW = math.min(W, H * 21 / 9)
    elseif hudAspect ~= "full" then
        CW = math.min(W, H * 16 / 9)
    end
    return W, H, CW
end

-- Left, bottom, right, top of a placed item in root units. `entry` is the preset entry; `w`, `h` the unscaled size.
function Presets.Rect(entry, w, h, W, H, CW)
    local FX, FY = ns.Layout.FX, ns.Layout.FY
    local scale = entry.scale or 1
    local ew, eh = (entry.w or w) * scale, (entry.h or h) * scale
    local left, width = 0, W
    if entry.anchor ~= "screen" then
        left, width = (W - CW) / 2, CW
    end
    local x0 = left + FX[entry.point] * width + entry.x
    local y0 = FY[entry.point] * H + entry.y
    local l, b = x0 - FX[entry.point] * ew, y0 - FY[entry.point] * eh
    return l, b, l + ew, b + eh
end
