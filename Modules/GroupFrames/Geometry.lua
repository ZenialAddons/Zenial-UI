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
-- The width beside a member follows the width of the member: 47 percent, rounded down (150 gives 70).
function GF.MemberTargetSize(kind, gs, vertical, w, h, spacing)
    local mt = kind == "party" and gs.memberTarget
    if type(mt) ~= "table" or mt.enabled ~= true then
        return nil
    end
    local gap = spacing > 2 and spacing or 2
    if vertical then
        return floor(w * 47 / 100), h, gap
    end
    return w, h >= 2 and floor(h / 2) or 1, gap
end

-- The cast bar under each party member (settings: memberCast): its height and its distance to the member, or nil
-- when it is off or the kind is not the party. The members move apart by both, so the bar never covers the next one.
-- The height follows the height of the member: 18 percent, rounded, at least 4 (44 gives 8).
GF.MEMBER_CAST_MIN, GF.MEMBER_CAST_GAP = 4, 2

function GF.MemberCastSize(kind, gs, memberHeight)
    local mc = kind == "party" and gs.memberCast
    if type(mc) ~= "table" or mc.enabled ~= true then
        return nil
    end
    local h = floor(memberHeight * 18 / 100 + 0.5)
    return h < GF.MEMBER_CAST_MIN and GF.MEMBER_CAST_MIN or h, GF.MEMBER_CAST_GAP
end

-- The size of the aura icons follows the height of the member: the dispellable debuff 42 percent, the debuffs 32, the own
-- effects 28, rounded (44 gives 18, 14 and 12).
local AURA_PERCENT = { dispel = 42, debuffs = 32, ownBuffs = 28 }

function GF.AuraSize(frame, which)
    local h = frame.zuiH
    if type(h) ~= "number" then
        h = 40
    end
    return floor(h * AURA_PERCENT[which] / 100 + 0.5)
end

-- The action buttons beside each member (settings: actions). One row of slots: first the fixed ones, then the context ones
-- (dispel, revive), then the missing buffs. The row always reserves room for every slot that is set up, not only for those
-- that show right now, so nothing moves when a button appears or goes away. Limits of the settings:
GF.ACTIONS_LIMITS = { size = { 12, 40 }, gap = { 0, 8 }, fixed = { 0, 8 }, missing = { 0, 3 }, context = { 0, 2 } }
GF.ACTION_SIDES = { "auto", "left", "right", "top", "bottom" }
local SIDE = { left = true, right = true, top = true, bottom = true }

local function whole(v, limits, default)
    if type(v) ~= "number" or v ~= v or v == 1 / 0 or v == -1 / 0 then
        v = default
    end
    v = floor(v + 0.5)
    return v < limits[1] and limits[1] or (v > limits[2] and limits[2] or v)
end

-- The pixel helper of the design layer, when there is one (the arithmetic itself needs none).
local function snap(v)
    local pixel = ns.Pixel
    if pixel and type(pixel.snap) == "function" then
        return pixel.snap(v)
    end
    return v
end

-- The side of the member the row sits on. "auto": beside the member (right) for a stacked party, below it for a party in a
-- row and for every raid (the raid frames are narrow, a row beside them would widen every column).
function GF.ActionsSide(kind, side, vertical)
    if SIDE[side] then
        return side
    end
    return (kind == "party" and vertical) and "right" or "bottom"
end

-- The clean settings of the row as `out` (a table the caller keeps), or nil when it is off, when no slot is set up, or for
-- the party while it takes the raid style (the raid frames show it then, and the raid settings apply: the party header is
-- hidden). Numbers are clamped and whole, whatever the database holds.
function GF.ActionsConfig(kind, gs, out)
    local a = gs.actions
    if type(a) ~= "table" or a.enabled ~= true or (kind == "party" and gs.useRaidStyle == true) then
        return nil
    end
    local lim = GF.ACTIONS_LIMITS
    local fixed = whole(a.fixedSlots, lim.fixed, 4)
    local context = (a.dispel ~= false or a.revive ~= false) and whole(a.contextSlots, lim.context, 2) or 0
    local missing = a.missing ~= false and whole(a.missingSlots, lim.missing, 2) or 0
    if fixed + context + missing == 0 then
        return nil
    end
    out = out or {}
    out.size = snap(whole(a.size, lim.size, 22))
    out.gap = snap(whole(a.gap, lim.gap, 3))
    out.fixed, out.context, out.missing = fixed, context, missing
    out.side = a.side
    return out
end

-- Widens the cell of one member by the action row and replaces the numbers that depend on the cell. The cell is the member
-- with everything that belongs to it: cast bar, target frame and the row, each on its side. The row sits outside of the
-- cast bar and the target frame of its side (they never overlap) and is aligned with the near edge of the member (the edge
-- of the corner the frames grow away from). Sides next to the corner move the member inwards (insetX, insetY, signed
-- offsets from the corner: SlotOffset adds them); the others only make the cell larger.
local function applyActions(out, a, kind)
    local vertical = out.orientation == "vertical"
    local w, h, spacing, size, gap = out.w, out.h, out.spacing, a.size, a.gap
    local total = a.fixed + a.context + a.missing
    local rowW = total * size + (total - 1) * gap
    local side = GF.ActionsSide(kind, a.side, vertical)
    local nearLeft = out.corner == "TOPLEFT" or out.corner == "BOTTOMLEFT"
    local nearTop = out.corner == "TOPLEFT" or out.corner == "TOPRIGHT"
    -- what already sits beside the member on each side (party: the target frame, the cast bar)
    local mL, mR, mT, mB = 0, 0, 0, 0
    local cast = out.castExtra or 0
    if vertical then
        mR = out.targetW and out.targetGap + out.targetW or 0
        if out.mdy > 0 then
            mT = cast
        else
            mB = cast
        end
    else
        mB = cast + (out.targetW and out.targetGap + out.targetH or 0)
    end
    local eL, eR, eT, eB = mL, mR, mT, mB
    local offset
    if side == "right" then
        offset = mR + gap
        eR = offset + rowW
        if size > h then -- the row is taller than the member: the cell grows away from the corner
            if nearTop then eB = eB > size - h and eB or size - h else eT = eT > size - h and eT or size - h end
        end
    elseif side == "left" then
        offset = mL + gap
        eL = offset + rowW
        if size > h then
            if nearTop then eB = eB > size - h and eB or size - h else eT = eT > size - h and eT or size - h end
        end
    elseif side == "bottom" then
        offset = mB + gap
        eB = offset + size
        if rowW > w then
            if nearLeft then eR = eR > rowW - w and eR or rowW - w else eL = eL > rowW - w and eL or rowW - w end
        end
    else
        offset = mT + gap
        eT = offset + size
        if rowW > w then
            if nearLeft then eR = eR > rowW - w and eR or rowW - w else eL = eL > rowW - w and eL or rowW - w end
        end
    end
    local cellW, cellH = eL + w + eR, eT + h + eB
    local insetX, insetY = nearLeft and eL or eR, nearTop and eT or eB
    out.insetX = nearLeft and insetX or -insetX
    out.insetY = nearTop and -insetY or insetY
    out.cellW, out.cellH = cellW, cellH
    local columns, perColumn = out.columns, out.perColumn
    if vertical then
        out.mstep, out.gstep = cellH + spacing, cellW + spacing
        out.holderW = columns * cellW + (columns - 1) * spacing
        out.holderH = perColumn * cellH + (perColumn - 1) * spacing
        out.xOffset, out.yOffset = out.mdx * spacing, out.mdy * (spacing + cellH - h)
        out.columnSpacing = spacing + cellW - w
    else
        out.mstep, out.gstep = cellW + spacing, cellH + spacing
        out.holderW = perColumn * cellW + (perColumn - 1) * spacing
        out.holderH = columns * cellH + (columns - 1) * spacing
        out.xOffset, out.yOffset = out.mdx * (spacing + cellW - w), out.mdy * spacing
        out.columnSpacing = spacing + cellH - h
    end
    -- the row: size, side and the anchor of its frame on the member (point of the row on relPoint of the member, x, y)
    local row = out.strip or {}
    out.strip = row
    row.side, row.w, row.h, row.size, row.gap = side, rowW, size, size, gap
    row.fixed, row.context, row.missing, row.total = a.fixed, a.context, a.missing, total
    if side == "right" then
        row.point, row.relPoint = nearTop and "TOPLEFT" or "BOTTOMLEFT", nearTop and "TOPRIGHT" or "BOTTOMRIGHT"
        row.x, row.y = offset, 0
    elseif side == "left" then
        row.point, row.relPoint = nearTop and "TOPRIGHT" or "BOTTOMRIGHT", nearTop and "TOPLEFT" or "BOTTOMLEFT"
        row.x, row.y = -offset, 0
    elseif side == "bottom" then
        row.point, row.relPoint = nearLeft and "TOPLEFT" or "TOPRIGHT", nearLeft and "BOTTOMLEFT" or "BOTTOMRIGHT"
        row.x, row.y = 0, -offset
    else
        row.point, row.relPoint = nearLeft and "BOTTOMLEFT" or "BOTTOMRIGHT", nearLeft and "TOPLEFT" or "TOPRIGHT"
        row.x, row.y = 0, offset
    end
end

-- The offset of slot `i` (1-based, in the order fixed, context, missing) from the left edge of the row. Returns x.
function GF.ActionSlotOffset(row, i)
    return (i - 1) * (row.size + row.gap)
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
--   strip, insetX, insetY, cellW, cellH   only with actions on (else nil): the action row (side, w, h, size, gap, fixed, context,
--                    missing, total and its anchor point, relPoint, x, y on the member), the signed offset of the members from the
--                    corner, and the cell of one member. The room is reserved for every slot that is set up.
--   attrs for the header: point, xOffset, yOffset, columnAnchorPoint (raid), columnSpacing, unitsPerColumn, maxColumns
function GF.Spec(kind, gs, bracket, out)
    out = out or {}
    -- the orientation follows the growth direction: down or up is a column, right or left a row
    local orientation = (gs.growth == "RIGHT" or gs.growth == "LEFT") and "horizontal" or "vertical"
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
    out.castH, out.castGap = GF.MemberCastSize(kind, gs, h)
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
    out.strip, out.insetX, out.insetY, out.cellW, out.cellH = nil, nil, nil, nil, nil
    local actions = GF.ActionsConfig(kind, gs, out.actionsConfig)
    if actions then
        out.actionsConfig = actions
        applyActions(out, actions, kind)
    end
    return out
end

-- Offset of the frame in row `row` (0-based, along the members) of the column `slot` (0-based, along the groups) from
-- the holder corner, as the header places it. Returns x, y.
function GF.SlotOffset(spec, slot, row)
    local m, g = row * spec.mstep, slot * spec.gstep
    return spec.mdx * m + spec.gdx * g + (spec.insetX or 0), spec.mdy * m + spec.gdy * g + (spec.insetY or 0)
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
