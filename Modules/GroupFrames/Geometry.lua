local ADDON, ns = ...

local GF = ns.GroupFrames

local floor, ceil = math.floor, math.ceil
local type = type

-- The arrangement of the group frames, as pure arithmetic. The secure header places its buttons by the attributes
-- this file derives (SecureGroupHeaders.lua, configureChildren); the preview frames and the size of the layout holder
-- use the same numbers, so the three agree. Nothing here touches a frame.

local PER_COLUMN = 5
local MAX_COLUMNS = 8

-- member direction -> dx, dy (sign), axis of the stack, the header's `point`
local MEMBER = {
    DOWN = { 0, -1, "vertical", "TOP" }, UP = { 0, 1, "vertical", "BOTTOM" },
    RIGHT = { 1, 0, "horizontal", "LEFT" }, LEFT = { -1, 0, "horizontal", "RIGHT" },
}
-- group direction -> dx, dy, the header's `columnAnchorPoint`
local GROUP = {
    RIGHT = { 1, 0, "LEFT" }, LEFT = { -1, 0, "RIGHT" }, DOWN = { 0, -1, "TOP" }, UP = { 0, 1, "BOTTOM" },
}

GF.CAPACITY = { small = 10, medium = 25, large = 40 }
GF.MAX_GROUPS = MAX_COLUMNS
GF.BRACKETS = { "small", "medium", "large" }

-- The direction of the members along the stack: vertical stacks grow DOWN or UP, horizontal ones RIGHT or LEFT.
-- A value for the other axis falls back to the default of the axis.
function GF.MemberGrowth(orientation, growth)
    if orientation == "horizontal" then
        return growth == "LEFT" and "LEFT" or "RIGHT"
    end
    return growth == "UP" and "UP" or "DOWN"
end

-- The direction in which groups are added (the raid; a party has one column): across the stack.
function GF.GroupGrowth(orientation, growth)
    if orientation == "horizontal" then
        return growth == "UP" and "UP" or "DOWN"
    end
    return growth == "LEFT" and "LEFT" or "RIGHT"
end

-- Up to 10 members, up to 25, more.
function GF.Bracket(count)
    if type(count) ~= "number" or count <= 10 then
        return "small"
    elseif count <= 25 then
        return "medium"
    end
    return "large"
end

-- The size of one frame of this kind at this bracket.
function GF.FrameSize(kind, gs, bracket)
    if kind == "raid" then
        local size = gs.sizes[bracket] or gs.sizes.small
        return size.width, size.height
    end
    return gs.width, gs.height
end

-- How the raid is arranged: "groups" (one header per raid group, one column or row each) or "flow" (one header in
-- blocks of five). Sorting by role or class mixes the groups, so it always means "flow".
function GF.RaidMode(gs)
    if gs.sort ~= "group" or gs.layoutMode == "flow" then
        return "flow"
    end
    return "groups"
end

-- The frame that shows the target of a party member (settings: memberTarget): its size and its distance to the member,
-- or nil when it is off or the kind is not the party. Beside the member (vertical stack) it is `width` wide and as high
-- as the member; below it (horizontal stack) it is as wide as the member and half as high.
GF.MEMBER_TARGET_MIN, GF.MEMBER_TARGET_MAX, GF.MEMBER_TARGET_WIDTH = 40, 160, 70

function GF.MemberTargetSize(kind, gs, vertical, w, h, spacing)
    local mt = kind == "party" and gs.memberTarget
    if type(mt) ~= "table" or mt.enabled ~= true then
        return nil
    end
    local gap = spacing > 2 and spacing or 2
    if vertical then
        local tw = type(mt.width) == "number" and mt.width or GF.MEMBER_TARGET_WIDTH
        tw = tw < GF.MEMBER_TARGET_MIN and GF.MEMBER_TARGET_MIN or (tw > GF.MEMBER_TARGET_MAX and GF.MEMBER_TARGET_MAX or tw)
        return tw, h, gap
    end
    return w, h >= 2 and floor(h / 2) or 1, gap
end

-- The cast bar under each party member (settings: memberCast): its height and its distance to the member, or nil
-- when it is off or the kind is not the party. The members move apart by both, so the bar never covers the next one.
GF.MEMBER_CAST_MIN, GF.MEMBER_CAST_MAX, GF.MEMBER_CAST_HEIGHT, GF.MEMBER_CAST_GAP = 4, 16, 8, 2

function GF.MemberCastSize(kind, gs)
    local mc = kind == "party" and gs.memberCast
    if type(mc) ~= "table" or mc.enabled ~= true then
        return nil
    end
    local h = type(mc.height) == "number" and mc.height or GF.MEMBER_CAST_HEIGHT
    h = h < GF.MEMBER_CAST_MIN and GF.MEMBER_CAST_MIN or (h > GF.MEMBER_CAST_MAX and GF.MEMBER_CAST_MAX or h)
    return h, GF.MEMBER_CAST_GAP
end

-- Fills `out` (a table the caller keeps; nothing is allocated when it is reused) with the arrangement:
--   w, h              frame size
--   capacity, perColumn, columns   (columns: the room of the holder; with "groups" and hideEmptyGroups off all eight)
--   mode             raid only: "groups" or "flow" (GF.RaidMode)
--   holderW, holderH  the room the holder reserves: every frame of the bracket (and the member targets, party only)
--   targetW, targetH, targetGap   party only, with memberTarget on: the target frame and its distance to the member (else nil)
--   castH, castGap, castExtra     party only, with memberCast on: the cast bar, its distance to the member and both together
--                    (else nil). The bar sits below the member, above it when the members grow upwards. Stacked
--                    members move apart by castExtra; side by side the holder grows by it (the target frame follows below).
--   corner            the corner of the holder the frames grow away from
--   mdx, mdy, gdx, gdy  sign of the member and group direction; mstep, gstep: distance of two members / groups
--   attrs for the header: point, xOffset, yOffset, columnAnchorPoint (raid), columnSpacing, unitsPerColumn, maxColumns
function GF.Spec(kind, gs, bracket, out)
    out = out or {}
    local orientation = gs.orientation == "horizontal" and "horizontal" or "vertical"
    local member = MEMBER[GF.MemberGrowth(orientation, gs.growth)]
    local group = GROUP[GF.GroupGrowth(orientation, kind == "raid" and gs.groupGrowth or nil)]
    local w, h = GF.FrameSize(kind, gs, bracket)
    local spacing = gs.spacing
    local capacity
    if kind == "raid" then
        capacity = GF.CAPACITY[bracket] or GF.CAPACITY.small
    else
        capacity = gs.showPlayer and 5 or 4
    end
    local perColumn = capacity < PER_COLUMN and capacity or PER_COLUMN
    local columns = ceil(capacity / PER_COLUMN)
    local mode = kind == "raid" and GF.RaidMode(gs) or nil
    if mode == "groups" and gs.hideEmptyGroups == false then
        columns = MAX_COLUMNS
    end

    out.kind, out.bracket, out.orientation, out.mode = kind, bracket, orientation, mode
    out.w, out.h, out.spacing = w, h, spacing
    out.capacity, out.perColumn, out.columns = capacity, perColumn, columns
    local vertical = member[3] == "vertical"
    out.castH, out.castGap = GF.MemberCastSize(kind, gs)
    local cast = out.castH and out.castH + out.castGap or 0
    out.castExtra = out.castH and cast or nil
    out.mstep = (vertical and h + cast or w) + spacing
    out.gstep = (vertical and w or h) + spacing
    if vertical then
        out.holderW = columns * w + (columns - 1) * spacing
        out.holderH = perColumn * (h + cast) + (perColumn - 1) * spacing
    else
        out.holderW = perColumn * w + (perColumn - 1) * spacing
        out.holderH = columns * h + (columns - 1) * spacing + cast
    end
    out.targetW, out.targetH, out.targetGap = GF.MemberTargetSize(kind, gs, vertical, w, h, spacing)
    if out.targetW then
        if vertical then
            out.holderW = out.holderW + out.targetGap + out.targetW
        else
            out.holderH = out.holderH + out.targetGap + out.targetH
        end
    end
    out.mdx, out.mdy, out.gdx, out.gdy = member[1], member[2], group[1], group[2]
    local hx = vertical and group[1] or member[1]
    local vy = vertical and member[2] or group[2]
    out.corner = (vy < 0 and "TOP" or "BOTTOM") .. (hx > 0 and "LEFT" or "RIGHT")

    out.point = member[4]
    out.xOffset, out.yOffset = member[1] * spacing, member[2] * (spacing + cast)
    out.columnSpacing = spacing
    if kind == "raid" then
        out.columnAnchorPoint = group[3]
        out.unitsPerColumn, out.maxColumns = PER_COLUMN, MAX_COLUMNS
    else
        out.columnAnchorPoint, out.unitsPerColumn, out.maxColumns = nil, nil, nil
    end
    return out
end

-- Offset of the frame in row `row` (0-based, along the members) of the column `slot` (0-based, along the groups) from
-- the holder corner, as the header places it. Returns x, y.
function GF.SlotOffset(spec, slot, row)
    local m, g = row * spec.mstep, slot * spec.gstep
    return spec.mdx * m + spec.gdx * g, spec.mdy * m + spec.gdy * g
end

-- Offset of frame number `index` (1-based) of the single flowing header from the holder corner. Returns x, y.
function GF.Offset(spec, index)
    local i = index - 1
    local column = floor(i / spec.perColumn)
    return GF.SlotOffset(spec, column, i - column * spec.perColumn)
end

-- Where the header of a raid group sits: the offset of its column from the holder corner.
function GF.GroupOffset(spec, slot)
    return GF.SlotOffset(spec, slot, 0)
end

-- The column of every raid group (0-based, slot[1..8]). `populated[g]` says which groups have members. With
-- `hide` the populated groups close up in group order and the empty ones follow after them (so a member who joins
-- later, also in combat, appears in a free column and never on top of another group); without it every group has
-- the column of its number. Fills and returns `out`.
function GF.GroupSlots(populated, hide, out)
    out = out or {}
    if hide == false then
        for g = 1, MAX_COLUMNS do
            out[g] = g - 1
        end
        return out
    end
    local n = 0
    for g = 1, MAX_COLUMNS do
        if populated[g] then
            out[g] = n
            n = n + 1
        end
    end
    for g = 1, MAX_COLUMNS do
        if not populated[g] then
            out[g] = n
            n = n + 1
        end
    end
    return out
end

-- Sorting of the raid header: attributes for `raid.sort`.
GF.CLASS_ORDER = "WARRIOR,PALADIN,PRIEST,SHAMAN,DRUID,ROGUE,MAGE,WARLOCK,HUNTER"
GF.ROLE_ORDER = "TANK,HEALER,DAMAGER,NONE"
GF.GROUP_ORDER = "1,2,3,4,5,6,7,8"

-- groupBy, groupingOrder, sortMethod
function GF.SortAttributes(sort)
    if sort == "role" then
        return "ASSIGNEDROLE", GF.ROLE_ORDER, "NAME"
    elseif sort == "class" then
        return "CLASS", GF.CLASS_ORDER, "NAME"
    end
    return "GROUP", GF.GROUP_ORDER, "INDEX"
end

-- The visibility driver string of a header (macro conditionals evaluated by the client; the order decides, so a raid
-- never counts as a party). In combat the client's [group] conditions keep the group of the moment the fight began, so a
-- group joined mid-fight would read as solo: unit existence follows the roster at once (raid1 exists exactly in a raid,
-- party1 in a group with another member); [group] stays OR'd in for a group without another member.
local IN_RAID, IN_GROUP = "[@raid1,exists]", "[@raid1,exists][@party1,exists][group]"

function GF.Driver(kind, party)
    local solo = party.showSolo and "show" or "hide"
    if kind == "party" then
        if party.useRaidStyle then
            return "hide"
        end
        return IN_RAID .. " hide; [@party1,exists][group] show; " .. solo
    end
    if party.useRaidStyle then
        return IN_GROUP .. " show; " .. solo
    end
    return IN_RAID .. " show; hide"
end
