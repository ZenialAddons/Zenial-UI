local ADDON, ns = ...

-- Layout presets, part 3: positions from the options of LayoutRules.lua, lazy building and registration.
-- Keys are "<style>:<situation>:<ROLE>" (version 1) or "<style>:<situation>:<ROLE>:<density>" (version 2), and the shared
-- template "<style>:all[:<ROLE>][:<density>]" (#47; without a role the neutral one). Nothing is built at load: Presets.Ensure builds one key on first need
-- (Layout.presets answers unknown keys through Ensure, so a layout's base is built when it is first read).

local Presets, Layout = ns.Presets, ns.Layout

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max

local TOP_LIMIT = 270  -- the central column ends below the reserved area at the smallest root (831 high)

local function snap(v)
    return floor(v * 20) / 20
end

local function flag(v)
    if v then
        return true
    end
end

local function scaled(v)
    if v ~= 1 then
        return v
    end
end

-- Pet bar and stance bar: bars of their own (ten buttons at most) that stand left of the main action bars, the stance
-- bar first, the pet bar above it. The spot is searched among the items already placed (everything else keeps its
-- place): the first free one from the preferred corner upwards, at the style's bar scale and, when it does not fit,
-- smaller. Free means inside the narrowest HUD, outside the reserved area and clear of every visible item at the
-- extreme root shapes; in the minimal style also outside the middle third.
local SPACES = { { 1920, 1200, 4 }, { 1920, 1200, 1 }, { 3840, 2160, 2 } }
local EDGE, GAP = 660, 4 -- limit of the HUD half (the narrowest is 664) and the clearance to other items

-- The items at the screen edge (bag bar, micro menu, damage meter) are placed from the screen's right edge, so how close
-- they come to the items around the centre depends on the root: its width (the screen's aspect ratio and the size step)
-- and the HUD aspect, which moves the items at the HUD's edge. So these three items are placed for ONE screen, the one
-- in use (o.screen = { width, height, sizeStep, hudAspect }), and again when it changes (Presets.Refresh); everything
-- else is the same on every screen.

-- The room the rows below the target take (as Presets.Check counts it: under the cast bar of the target when it stands
-- directly under the frame), left, bottom, right, top; nil without rows below.
local function belowRect(L, o, W, H, CW)
    local e = L.target
    local depth = Presets.TargetBelow and Presets.TargetBelow() or 0
    if not e or e.hidden or depth <= 0 then
        return nil
    end
    local w, h = Presets.Size("target")
    local l, b, r = Presets.Rect(e, w, h, W, H, CW)
    local top = b
    local cast = L.castbar_target
    if cast and not cast.hidden then
        local cw, ch = Presets.Size("castbar_target")
        local cl, cb, cr, ct = Presets.Rect(cast, cw, ch, W, H, CW)
        if ct <= b + 0.01 and cl < r and l < cr then
            top = min(b, cb)
        end
    end
    return l, top - depth * (e.scale or 1), r, top
end

local function obstacles(L, o, shapes, below)
    local spaces = {}
    for i, s in ipairs(shapes or SPACES) do
        local W, H, CW = Presets.Space(s[1], s[2], s[4] or "16:9", s[3])
        local list = {}
        if below then
            local l, b, r, t = belowRect(L, o, W, H, CW)
            if l then
                list[#list + 1] = { l - GAP, b - GAP, r + GAP, t + GAP }
            end
        end
        for id, e in pairs(L) do
            if not e.hidden and not e.standby and Presets.HasModule(Presets.ITEMS[id][1]) then
                -- the raid frames change their size with the bracket (the small brackets are the tallest): all three count
                for bracket = id == "raid" and 1 or 3, 3 do
                    local w, h = Presets.Size(id, o.sizeRole, bracket, o.partyMode)
                    local l, b, r, t = Presets.Rect(e, w, h, W, H, CW)
                    list[#list + 1] = { l - GAP, b - GAP, r + GAP, t + GAP }
                end
                local w, h = Presets.Size(id, o.sizeRole, 3, o.partyMode)
                local l, b, r, t = Presets.Rect(e, w, h, W, H, CW)
                local reserve = Presets.AuraReserve(id)
                if reserve then -- the aura rows of target and focus above the frame
                    list[#list + 1] = { l - GAP, t, r + GAP, t + reserve * (e.scale or 1) + GAP }
                end
            end
        end
        spaces[i] = { W = W, H = H, hudL = (W - CW) / 2 + 4, hudR = (W + CW) / 2 - 4, list = list }
    end
    return spaces
end

local function freeSpot(spaces, o, w, h, cx, y)
    for _, sp in ipairs(spaces) do
        local l = sp.W / 2 + cx - w / 2
        local r, t = l + w, y + h
        if l < sp.hudL or r > sp.hudR or math.abs(cx) + w / 2 > EDGE then
            return false
        end
        local rl, rb = sp.W / 2 - Presets.RESERVE.w / 2, sp.H / 2 + Presets.RESERVE.lift - Presets.RESERVE.h / 2
        if l < rl + Presets.RESERVE.w and r > rl and y < rb + Presets.RESERVE.h and t > rb then
            return false
        end
        if o.noMiddle and y < 2 * sp.H / 3 and t > sp.H / 3 then
            return false
        end
        for _, a in ipairs(sp.list) do
            if l < a[3] and a[1] < r and y < a[4] and a[2] < t then
                return false
            end
        end
    end
    return true
end

-- Right edge `edge` (root units from the centre), lowest y from `y0` up to `y0 + rise`, then further left; returns
-- the entry (and records its rectangle) or nil. `minH`: the spot is at least this high (an item that shares it).
local function findSpot(spaces, o, id, edge, y0, rise, anywhere, minH)
    local w0, h0 = Presets.Size(id)
    h0 = max(h0, minH or 0)
    for step = floor(o.barScale * 20 + 0.5), 10, -1 do
        local scale = step / 20
        local w, h = w0 * scale, h0 * scale
        for y = y0, y0 + rise, 2 do
            for k = 0, 4 * EDGE / 12 do
                local d = (k % 2 == 1 and k + 1 or -k) * 6 -- 0, 12, -12, 24, ...: left of the edge first
                local cx = floor(edge - d - w / 2 + 0.5)
                if (anywhere or d >= -36) and freeSpot(spaces, o, w, h, cx, y) then
                    for _, sp in ipairs(spaces) do
                        local l = sp.W / 2 + cx - w / 2
                        sp.list[#sp.list + 1] = { l - GAP, y - GAP, l + w + GAP, y + h + GAP }
                    end
                    return { point = "BOTTOM", anchor = "hud", x = cx, y = y, scale = scale }, y + h
                end
            end
        end
    end
end

-- Micro menu and bag bar: bars of Blizzard's own buttons in the bottom right corner of the screen (anchor "screen", point
-- BOTTOMRIGHT, so the place does not depend on the HUD). The first free spot from the corner: the lowest, then the one
-- nearest to the right edge (not nearer than `xmin`, 8 by default), at the largest scale from `hi` down to `lo` (tenths) for
-- which one exists within `rise` units above the bottom (not below `y0`) and `xmax` units from the right edge. Free means
-- inside the screen, clear of the reserved area, the minimap and every visible item on the screen in use.
-- The candidates are the corner and the edges of what is already there. Returns the entry (and records its rectangle) or nil.
local function sortedUnique(list)
    table.sort(list)
    local out, last = {}, nil
    for _, v in ipairs(list) do
        if v ~= last then
            out[#out + 1] = v
            last = v
        end
    end
    return out
end

-- Everything an item at the right edge has to keep clear of, in the distance from the right edge: { from, to, bottom, top }
-- for every root shape; also the narrowest root (an item must stay on the screen in all of them). Items placed later
-- are added with corner.add.
local function newCorner(spaces, o)
    local rects, seen, narrowest, lowest = {}, {}, math.huge, math.huge
    local reserve, minimap = Presets.RESERVE, Presets.MINIMAP
    -- rounded outwards to whole units; equal rectangles of different shapes count once
    local function add(from, to, bottom, top)
        from, to, bottom, top = floor(from), ceil(to), floor(bottom), ceil(top)
        local key = from .. "," .. to .. "," .. bottom .. "," .. top
        if not seen[key] then
            seen[key] = true
            rects[#rects + 1] = { from, to, bottom, top }
        end
    end
    for _, sp in ipairs(spaces) do
        narrowest = min(narrowest, sp.W)
        lowest = min(lowest, sp.H)
        for _, a in ipairs(sp.list) do
            add(sp.W - a[3], sp.W - a[1], a[2], a[4])
        end
        local left = sp.W / 2 - reserve.w / 2
        local bottom = sp.H / 2 + reserve.lift - reserve.h / 2
        add(sp.W - left - reserve.w, sp.W - left, bottom, bottom + reserve.h)
        add(-1e9, minimap.w, sp.H - minimap.h, sp.H)
        if o.noMiddle then
            add(-1e9, 1e9, sp.H / 3, 2 * sp.H / 3)
        end
    end
    return { rects = rects, narrowest = narrowest, add = add, lowest = lowest }
end

-- The smallest distance from the right edge, from `xmin` on and not beyond `xmax`, at which an item of width `w` and
-- height `h` with its bottom at `y` clears every rectangle; nil when there is none. The rectangles are whole numbers, so
-- the answer is one too; the search is Avoid.shift of the smart column (an item at the distance x is the rectangle from
-- -x - w to -x).
local band, probe = {}, { l = 0, b = 0, r = 0, t = 0 }

local function nearestFree(rects, y, w, h, xmin, xmax)
    local n = 0
    for i = 1, #rects do
        local r = rects[i]
        if r[3] < y + h and y < r[4] then
            n = n + 1
            local o = band[n]
            if not o then
                o = {}
                band[n] = o
            end
            o.l, o.r, o.b, o.t = -r[2], -r[1], r[3], r[4]
        end
    end
    for i = #band, n + 1, -1 do
        band[i] = nil
    end
    probe.l, probe.r, probe.b, probe.t = -xmin - w, -xmin, y, y + h
    local dx = ns.Avoid.shift(probe, band, 0, xmax - xmin)
    if dx then
        return xmin + dx
    end
end

local function findCorner(corner, id, y0, rise, xmax, hi, lo, xmin)
    local w0, h0 = Presets.Size(id)
    local rects, narrowest = corner.rects, corner.narrowest
    local ys = { y0 }
    for _, r in ipairs(rects) do
        if r[4] > y0 and r[4] <= rise then
            ys[#ys + 1] = r[4]
        end
    end
    ys = sortedUnique(ys)
    for _, y in ipairs(ys) do
        for step = hi, lo, -1 do
            local scale = step / 10
            local w, h = w0 * scale, h0 * scale
            local x = y + h <= corner.lowest and nearestFree(rects, y, w, h, xmin or 8, min(xmax, narrowest - w))
            if x then
                corner.add(x - GAP, x + w + GAP, y - GAP, y + h + GAP)
                return { point = "BOTTOMRIGHT", anchor = "screen", x = x == 0 and 0 or -x, y = y, scale = scale }
            end
        end
    end
end

-- Builds the item table of one option set.
--
-- The core (every style, role and situation): player left and target right of the centre line, their inner edges
-- CORE_HALF from it, their vertical centre CORE_DROP below the middle of the screen (anchored to the middle, so it is
-- the same share of the height at every size step); target of target outside the target; the player's cast bar in the
-- column between the frames and the class bar and the procs above it, below the reserved area; focus and pet beside
-- the player on the outside; target and focus cast bars under their frames; action bars at the bottom centre.
-- Only the situation and the role move something: the party frames (left centre, healers: a row above the bars) and
-- the raid frames (top left, healers: above the bars, where the frames and the column items give way upwards).
local HALF_MIN = 1080 / 1.3 / 2 -- half the height of the smallest root (size step 4)

-- The search for stance bar, totem bar and pet bar is the expensive part of a build and depends only on the items placed
-- before it (on the three fixed root shapes, not on the screen in use): its answers are kept by those inputs, so building
-- a key again for another screen (Presets.Refresh, the previews, the checks) does not search again. At most
-- SPOT_MEMO_MAX answers are kept; then the memo starts afresh.
local SPOT_MEMO_MAX = 400
local spotMemo, spotMemoN = {}, 0

local function copyEntry(e)
    if not e then
        return nil
    end
    local out = {}
    for k, v in pairs(e) do
        out[k] = v
    end
    return out
end

local function spotKey(L, o, edge)
    local ids = {}
    for id in pairs(L) do
        ids[#ids + 1] = id
    end
    table.sort(ids)
    local parts = { o.sizeRole, tostring(o.partyMode), tostring(o.noMiddle), o.barScale, edge,
        Presets.AuraReserve("target") or 0, Presets.AuraReserve("focus") or 0 }
    local pw, ph = Presets.Size("party", o.sizeRole, nil, o.partyMode)
    parts[#parts + 1] = pw .. "x" .. ph
    for bracket = 1, Presets.BRACKETS do
        local rw, rh = Presets.Size("raid", o.sizeRole, bracket)
        parts[#parts + 1] = rw .. "x" .. rh
    end
    for _, id in ipairs(ids) do
        local e = L[id]
        if Presets.HasModule(Presets.ITEMS[id][1]) then
            parts[#parts + 1] = id .. ":" .. e.point .. ":" .. e.anchor .. ":" .. e.x .. ":" .. e.y .. ":" .. tostring(e.w) .. ":"
                .. tostring(e.h) .. ":" .. tostring(e.scale) .. ":" .. tostring(e.hidden) .. ":" .. tostring(e.standby)
        end
    end
    return table.concat(parts, "|")
end

-- Forgets the answers of the search (tests that replace sizes or modules).
function Presets.ForgetSpots()
    spotMemo, spotMemoN = {}, 0
end

-- True when item `id` (entry `e`) meets one of the items `others` of L (the minimap: its rectangle) on the screen of the
-- options (o.screen). The repairs of #63 move an item only where it really collides there.
local function onTop(e, id, others, L, o)
    local W, H, CW = Presets.Space(o.screen[1], o.screen[2], o.screen[4], o.screen[3])
    local w, h = Presets.Size(id, o.sizeRole, 3, o.partyMode)
    local l, b, r, t = Presets.Rect(e, w, h, W, H, CW)
    for _, other in ipairs(others) do
        local ol, ob, or_, ot
        if other == "minimap" then
            ol, ob, or_, ot = W - Presets.MINIMAP.w, H - Presets.MINIMAP.h, W, H
        elseif L[other] and not L[other].hidden and not L[other].standby then
            local ow, oh = Presets.Size(other, o.sizeRole, 3, o.partyMode)
            ol, ob, or_, ot = Presets.Rect(L[other], ow, oh, W, H, CW)
        end
        if ol and l < or_ - 0.01 and ol < r - 0.01 and b < ot - 0.01 and ob < t - 0.01 then
            return true
        end
    end
    return false
end

local function place(o)
    local L = {}
    local function put(id, point, anchor, x, y, extra)
        local e = { point = point, anchor = anchor, x = floor(x + 0.5), y = floor(y + 0.5) }
        if extra then
            for k, v in pairs(extra) do
                e[k] = v
            end
        end
        L[id] = e
        return e
    end
    local function bottom(id, x, y, extra)
        return put(id, "BOTTOM", "hud", x, y, extra)
    end
    -- the raid frames of the healer centred above the bars: the raid template of the healer and the healer variant of the
    -- shared template (there the party row stands in the same place)
    local healerRaid = o.raidMode == "centre"
    -- what hangs under the player frame (class bar, the player cast bar of the raid healer) keeps the room of the outer edge of
    -- every family's frame art (Presets.UNDER_GAP, #60, R4); the templates of version 1 keep their places (4 to the class bar, 2
    -- to the cast bar).
    local newer = o.v2 or o.shared
    local classGap = newer and Presets.UNDER_GAP or 4
    local playerCastGap = newer and Presets.UNDER_GAP or 2
    -- R4: a hostile target's or focus's cast bar grows upwards out of its rectangle: in the newer templates the bars of target
    -- and focus keep Presets.CastGap to their frames; version 1 keeps its places (2 under the frames, the classic target 4)
    local tch = o.tch -- the height of the target cast bar (lower only where the room runs out, R4)
    local function castGap(h, unit)
        return newer and Presets.CastGap(h, unit, o.role) or 2
    end
    local targetGap, focusGap = castGap(tch, "target"), castGap(o.fch, "focus")
    local classicGap = newer and Presets.CastGap(16, "target", o.role) or 4 -- (the classic target cast bar is 16 high)
    local low = o.noMiddle -- minimal: frames stand on the bottom rows (the middle third stays free)
    local noPet = flag(not o.petShow)

    -- Item with its bottom edge at `yb`: relative to the middle of the screen, or from the bottom in the low mode.
    local function at(id, cx, yb, extra)
        local item = Presets.ITEMS[id]
        local h = (extra and extra.h or item[3]) * (extra and extra.scale or 1)
        if low then
            return put(id, "BOTTOM", "hud", cx, yb, extra)
        end
        return put(id, "CENTER", "hud", cx, yb + h / 2, extra)
    end

    -- data bars and action bars
    bottom("xpbar", 0, 0, { w = o.dbW })
    bottom("repbar", 0, 10, { w = o.dbW })
    bottom("petxpbar", 0, 20, { hidden = flag(not o.petXp) })
    for i = 1, 3 do
        local x, y = 0, 28 + (i - 1) * 38
        if healerRaid and i <= 2 then
            x, y = i == 1 and -240 or 240, 28
            if o.v2 and o.bars == 1 then
                x = 0 -- one bar of the raid healer stands in the middle
            end
        end
        bottom("actionbar" .. i, x, y, { hidden = flag(i > o.bars or (healerRaid and i == 3)) })
    end
    -- the right-edge bars: at 0.8 (381 high) and 90 below the vertical centre their top stays under the minimap
    -- rectangle (300 high) even at the smallest root (831 high) and their bottom clear of the target of target
    local side = { hidden = flag(not o.sideBars), scale = 0.8 }
    put("actionbar4", "RIGHT", "screen", -12, -90, side)
    put("actionbar5", "RIGHT", "screen", -52, -90, side)

    -- the party frames of a healer stand in a row directly above the bars and push the column up by their height
    local partyW, partyH = Presets.Size("party", o.sizeRole, nil, o.partyMode)
    partyW, partyH = partyW * o.partyScale, partyH * o.partyScale
    local row = o.partyMode == "row"
    local barTop = healerRaid and 64 or 28 + (o.bars - 1) * 38 + 36
    local castY = barTop + 4
    local rowY = castY -- the party row of the healers
    if row and not o.partyHide and not healerRaid then
        if o.v2 and o.cdShow and not healerRaid then
            -- the wide row clears the cooldown groups beside the first bar (one bar is lower than they are)
            rowY = max(rowY, 28 + Presets.ITEMS.cooldowns1[3] * o.cdScale + 2)
        end
        castY = rowY + partyH + 4
    end
    local castH = max(22, o.tch)

    -- the raid holder of the healers: above the bars, centred; the widest brackets set the height the frames clear
    local raidHalf, raidTop = 0, 0
    if healerRaid then
        for bracket = 1, Presets.BRACKETS do
            local w, h = Presets.Size("raid", o.sizeRole, bracket)
            raidTop = max(raidTop, bracket > 1 and 70 + h * o.raidScale or 0)
            raidHalf = max(raidHalf, w * o.raidScale / 2)
        end
    end

    -- the frames' bottom edge `fb` (relative to the middle, in the low mode from the bottom) and the inner edge
    local half, fb = o.half, -((o.drop or Presets.CORE_DROP) + 26)
    if low then
        fb = castY + castH + 2
        if healerRaid then
            fb = 70 + 22 + playerCastGap
            half = raidHalf + 8 -- beside the raid frames
        end
    elseif healerRaid then
        -- room for the cast bars under the frames (the player's 22 with its gap, R4): they move up
        fb = max(fb, raidTop + 4 + max(castH + 2, 22 + playerCastGap) - HALF_MIN)
    end
    -- rows of the target below its cast bar (a setting; 0 at the defaults): the target frame, its bar and the target of the
    -- target stand that much higher, so the rows fit in the space under the frames that the layout keeps free
    local below = (not o.classic and Presets.TargetBelow and Presets.TargetBelow()) or 0
    local lift = below
    if newer and low and not healerRaid then
        -- R4: the target cast bar keeps its gap to the frame and stands no lower than the player cast bar: the target side
        -- rises by what the gap takes beyond the row of the player cast bar (the player and the pet stay)
        lift = lift + max(0, tch + targetGap - castH - 2)
    end
    if newer and row and not o.partyHide and not healerRaid and not low and not o.classic then
        -- R4: the party row of the healer lies under the target cast bar (and the rows below it): where its gap would put it
        -- on the row, the target side rises instead (on the smallest root, whose middle lies lowest)
        lift = lift + max(0, ceil(rowY + partyH + 0.5 - HALF_MIN - (fb - targetGap - tch))) -- (0.5: the places are rounded)
    end
    if low and not healerRaid and below > 0 then
        -- #63: in the low mode the middle third stays free; where the higher target reaches into it on this screen, it
        -- rises only so far that its top stays below the third and the rows below still clear what stands under them
        -- (the bars, the party row: their top is castY - 4; the rows may touch it), else everything stays as it was
        local _, rootH = Presets.Space(o.screen[1], o.screen[2], o.screen[4], o.screen[3])
        local most = floor(rootH / 3 - fb - o.th - 0.01)
        if lift > most then
            lift = max(most, tch - castH + below - 6 + targetGap)
            -- R4: where the gap of the cast bar takes the last units, the bar is lower (down to the standard 16): its gap
            -- shrinks with it
            while newer and lift > most and tch > 16 do
                tch = tch - 2 -- (even: the centred bar stays on whole units)
                targetGap = castGap(tch, "target")
                lift = max(most, tch - castH + below - 6 + targetGap)
            end
        end
    end
    local px, tx = -(half + o.pw / 2), half + o.tw / 2
    local fhalf = half -- inner edge of the focus column
    if o.cx and not (low and healerRaid) then
        -- version 2: player and target stand with their centres this far from the middle line
        px, tx = -o.cx, o.cx
        half = o.cx - o.pw / 2
        fhalf = min(half, Presets.CORE_HALF)
    end
    if newer and healerRaid and not low then
        -- R4: where the raid frames of the healer reach under the target cast bar (and the rows below it) and its gap would put
        -- it on them, the target side rises instead; the bar may stand on the top edge of the highest bracket that reaches under
        -- it (on the smallest root), as the rows below the target may touch the bars, so it rises no more than it must (at 16:10
        -- its aura rows reach the quest tracker otherwise)
        local under = nil
        for bracket = 2, Presets.BRACKETS do
            local w, h = Presets.Size("raid", o.sizeRole, bracket)
            if w * o.raidScale / 2 > tx - o.tw / 2 then
                under = max(under or 0, 70 + h * o.raidScale)
            end
        end
        if under then
            local base = lift
            local function need()
                return max(0, ceil(under + 0.5 - HALF_MIN - (fb - targetGap - tch))) -- (0.5: the places are rounded)
            end
            lift = base + need()
            -- where the target with its rows above then reaches the quest tracker under the minimap on this screen (16:10 at
            -- size step 4), its cast bar is lower (down to the standard 16): the bar and its gap take less room
            local W, H, CW = Presets.Space(o.screen[1], o.screen[2], o.screen[4], o.screen[3])
            local trW, trH = Presets.Size("tracker")
            local trL = W - (o.sideBars and 81 + 8 or 0) - trW -- (the tracker column: sideW below)
            local trB = H - Presets.MINIMAP_H - 4 - trH
            local function reaches()
                return (W - CW) / 2 + CW / 2 + tx + o.tw / 2 > trL
                    and H / 2 + floor(fb + lift + o.th / 2 + 0.5) + o.th / 2 + Presets.AuraRooms("target") > trB + 0.01
            end
            while reaches() and tch > 16 do
                tch = tch - 2 -- (even: the centred bar stays on whole units)
                targetGap = castGap(tch, "target")
                lift = base + need()
            end
        end
    end
    local fl = px - o.pw / 2 -- left edge of the player frame
    local topY, raidY = 0, 0

    if o.classic then
        -- player, target and target of target at the top left, the party below
        put("player", "TOPLEFT", "hud", 16, -16, { w = o.pw, h = o.ph })
        put("target", "TOPLEFT", "hud", 16 + o.pw + 8, -16, { w = o.tw, h = o.th })
        put("targettarget", "TOPLEFT", "hud", 16 + o.pw + o.tw + 16, -16, { w = o.totW, h = o.totH,
            hidden = flag(not o.totShow) })
        put("castbar_target", "TOPLEFT", "hud", 16 + o.pw + 8, -(16 + o.th + classicGap), { w = o.tw, h = 16 })
        put("pet", "TOPLEFT", "hud", 16, -(16 + o.ph + 4), { hidden = noPet })
        put("castbar_pet", "TOPLEFT", "hud", 16, -(16 + o.ph + 4 + 30), { hidden = noPet })
        topY = 16 + o.ph + 4 + 28 + 14
        raidY = topY
        if o.raidMode == "classic" then
            -- the raid frames of the shared classic template reach under the target: they start below its cast bar and the
            -- room of both aura rows (the classic target does not rise for rows below)
            raidY = max(topY, 16 + o.th + classicGap + 16 + Presets.AuraReserve("target") + GAP)
        end
        bottom("castbar_player", 0, castY, { w = 260 })
    else
        at("player", px, fb, { w = o.pw, h = o.ph })
        at("target", tx, fb + lift, { w = o.tw, h = o.th })
        at("targettarget", tx + o.tw / 2 + 8 + o.totW / 2, fb + lift, { w = o.totW, h = o.totH, hidden = flag(not o.totShow) })
        at("castbar_target", tx, fb + lift - targetGap - tch, { w = o.tw, h = tch })
        if healerRaid then
            at("castbar_player", px, fb - playerCastGap - 22, { w = o.pw })
        elseif not (o.castFixed or o.column) then
            bottom("castbar_player", 0, castY, { w = o.castW })
        end -- (version 2 modern and tactical: the cast bar is placed with the column below)
    end

    -- class bar, procs and cooldown groups
    local colX, colY = 0, castY + 24
    local ly = fb + o.ph + 4 -- the next free row above the player frame (the left stack: class bar, focus)
    if healerRaid then
        -- no room in the column: the class bar and the procs stand above the player frame
        colX = px
    end
    local procY, procScale = colY + 62, 0.85
    local cs = o.cdScale
    local cd1Done, cd2Done = false, false
    local underClass = 0 -- room the class bar takes under the player frame (the pet frame stands below it)
    if healerRaid then
        at("classbar", colX, ly)
        ly = ly + 62
        at("procs", colX, ly, { scale = scaled(procScale) })
        ly = ly + 44 * procScale + 4
    elseif o.column then
        -- version 2, tactical: a column around the middle. Class bar and cast bar are anchored to the middle of the screen (like
        -- the frames), the hint row stands on the bars. The hint row shrinks where the column would reach into the area around
        -- the character at the smallest root (the healer's party row takes room).
        local procsH = Presets.ITEMS.procs[3]
        local reserveRel = Presets.RESERVE.lift - Presets.RESERVE.h / 2
        local castB, classB
        for _, s in ipairs({ 0.85, 0.7, 0.5 }) do
            procScale = s
            castB = max(-238, castY + procsH * s + 4 - HALF_MIN)
            classB = max(-203, castB + Presets.ITEMS.castbar_player[3] + 4)
            if classB + Presets.ITEMS.classbar[3] <= reserveRel then
                break
            end
        end
        at("classbar", 0, classB)
        at("castbar_player", 0, castB, { w = o.castW })
        bottom("procs", 0, castY, { scale = scaled(procScale) })
        -- the cooldown groups in two rows below the cast bar, when they fit between the hint row and the cast bar on this
        -- screen (its height decides: the column is anchored to the middle, the rows to the bottom)
        local _, rootH = Presets.Space(o.screen[1], o.screen[2], o.screen[4], o.screen[3])
        local cdH = Presets.ITEMS.cooldowns1[3] * cs
        local floorY = castY + procsH * procScale + 4
        local cd2b = max(0.17 * 1080 - cdH / 2, floorY)
        local cd1b = max(0.23 * 1080 - cdH / 2, o.cd2 and (cd2b + cdH + 4) or floorY)
        if flag(o.cdShow) and cd1b + cdH + 4 <= rootH / 2 + castB then
            bottom("cooldowns1", 0, cd1b, { scale = scaled(cs) })
            cd1Done = true
            if o.cd2 then
                bottom("cooldowns2", 0, cd2b, { scale = scaled(cs) })
                cd2Done = true
            end
        end
    elseif o.classUnder then
        -- version 2, high: the class bar hangs under the player frame (left aligned, 4 below) and follows it
        local cbW, cbH = Presets.Size("classbar")
        at("classbar", fl + cbW / 2, fb - classGap - cbH, { follow = { id = "player", fp = "TOPLEFT", lp = "BOTTOMLEFT", x = 0, y = -classGap } })
        underClass = cbH + classGap
        if o.castFixed then
            -- the hint row stands on the bars, the cast bar fixed at 29 % of the height (pushed up where the row of the
            -- healer's party frames would reach it at the smallest root)
            procY = castY
            procScale = max(0.5, min(1, snap((TOP_LIMIT - procY) / 44)))
            bottom("procs", colX, procY, { scale = scaled(procScale) })
            at("castbar_player", 0, max(-238, procY + 44 * procScale + 4 - HALF_MIN), { w = o.castW })
        else
            procY = colY
            procScale = max(0.5, min(1, snap((TOP_LIMIT - procY) / 44)))
            bottom("procs", colX, procY, { scale = scaled(procScale) })
        end
    else
        bottom("classbar", colX, colY)
        procScale = max(0.5, min(1, snap((TOP_LIMIT - procY) / 44)))
        bottom("procs", colX, procY, { scale = scaled(procScale) })
    end
    local cd1x, cd1y, cd2x, cd2y = -(246 + 158 * cs), 28, 246 + 158 * cs, 28
    local cdHidden = flag(not o.cdShow)
    if healerRaid then
        cs = min(cs, 0.75)
        -- beside the raid frames, right above the two bars
        cd1x, cd1y, cd2x, cd2y = -(raidHalf + 10 + 158 * cs), 70, raidHalf + 10 + 158 * cs, 70
        cdHidden = flag(o.noMiddle)
    end
    if not cd1Done then
        bottom("cooldowns1", cd1x, cd1y, { scale = scaled(cs), hidden = cdHidden })
    end
    if not cd2Done then
        bottom("cooldowns2", cd2x, cd2y, { scale = scaled(cs), hidden = cdHidden or flag(o.v2 and not o.cd2) })
    end

    -- pet below the player frame (a cast bar of the player under it pushes it down), the focus above it on the
    -- outside: the focus target beside the focus frame, further out
    local ftW = 96
    if o.classic then
        local reserve = max(select(2, Presets.Size("party", o.sizeRole, nil, o.partyMode)) * o.partyScale,
            raidY - topY + select(2, Presets.Size("raid", o.sizeRole, 1)) * o.raidScale)
        local y = topY + reserve + 12 + Presets.AuraReserve("focus") -- the aura rows of the focus take the room above
        put("focus", "TOPLEFT", "hud", 16, -y, { w = o.focusW, h = o.focusH })
        put("castbar_focus", "TOPLEFT", "hud", 16, -(y + o.focusH + focusGap), { w = o.focusW, h = o.fch })
        put("focustarget", "TOPLEFT", "hud", 16 + o.focusW + 8, -y, { w = ftW, hidden = flag(not o.focusTargetShow) })
    else
        -- the healer variant of the shared template keeps the pet (the raid template hides it): the raid frames take the
        -- room below and above the player frame, so the pet stands beside it on the outside
        local beside = healerRaid and o.shared
        if low and not beside then
            -- the pet bar and its cast bar above the frame (the middle of the screen stays free)
            at("castbar_pet", fl + 60, fb + o.ph + 4, { hidden = noPet })
            at("pet", fl + 60, fb + o.ph + 4 + 12, { hidden = noPet })
        else
            local top = fb - 4 - (healerRaid and 24 or 0)
            if beside or underClass > 0 or (o.column and not healerRaid) then
                -- the class bar hangs under the player frame (or the column stands below it): the pet frame stands beside the frame
                at("pet", fl - 8 - 60, fb, { hidden = noPet })
                at("castbar_pet", fl - 8 - 60, fb - 2 - 10, { hidden = noPet })
            else
                at("pet", fl + 60, top - 28, { hidden = noPet })
                at("castbar_pet", fl + 60, top - 28 - 2 - 10, { hidden = noPet })
            end
        end
        if o.focusTop then
            local fyTop = Presets.AuraReserve("focus") + 8 -- room for the aura rows above the frame
            local fxTop = 190
            if not o.raidHide and o.raidMode == "left" then
                -- beside the raid frames (the widest bracket), at the top
                fxTop = max(fxTop, 16 + Presets.Size("raid", o.sizeRole, 3) * o.raidScale + 8)
            end
            put("focus", "TOPLEFT", "hud", fxTop, -fyTop, { w = o.focusW, h = o.focusH })
            put("castbar_focus", "TOPLEFT", "hud", fxTop, -(fyTop + o.focusH + focusGap), { w = o.focusW, h = o.fch })
            put("focustarget", "TOPLEFT", "hud", fxTop + o.focusW + 8, -fyTop, { w = ftW,
                hidden = flag(not o.focusTargetShow) })
        else
            local fx = -(fhalf + o.focusW / 2) -- right edge on the inner edge of the player frame
            -- the focus stands the same in every situation: the room of the highest cast bar (pvp) is always kept
            ly = ly + Presets.FOCUS_CAST_MAX + castGap(Presets.FOCUS_CAST_MAX, "focus")
            at("castbar_focus", fx, ly - focusGap - o.fch, { w = o.focusW, h = o.fch })
            at("focus", fx, ly, { w = o.focusW, h = o.focusH })
            at("focustarget", -(fhalf + o.focusW + 8 + ftW / 2), ly, { w = ftW, hidden = flag(not o.focusTargetShow) })
        end
    end

    -- group frames: the party at the left of the HUD, vertically centred (healers: a row above the bars); the raid
    -- at the top left (healers: centred above the bars). Their places are never hidden: the frames' own drivers show them
    -- only in a group or raid, also when one is joined in a fight, where the layout switch waits for its end. Where the
    -- situation keeps no room for them (partyHide, raidHide) the place is on standby: the other items do not avoid it.
    local partyX = { scale = scaled(o.partyScale), standby = flag(o.partyHide) }
    if row and healerRaid and not o.partyHide then
        -- the healer variant of the shared template: the party row stands in the place of the raid frames (they never
        -- show together), as wide as the room between the cooldown groups beside the raid frames (in the low mode: between
        -- player and target, which stand beside the raid frames)
        local room = 2 * (raidHalf + (low and 8 or 10)) - 2 * GAP
        local rowW = Presets.Size("party", o.sizeRole, nil, "row")
        partyX.scale = scaled(min(o.partyScale, floor(room / rowW * 20) / 20))
        bottom("party", 0, 70, partyX)
    elseif row then
        bottom("party", 0, rowY, partyX)
    elseif o.classic then
        put("party", "TOPLEFT", "hud", 16, -topY, partyX)
    else
        -- the shared template keeps room for the party of every role (the healer's are the largest): where that column
        -- would reach the focus and its target at the narrowest HUD (half 664), it stands higher, its bottom above the
        -- focus and its aura rows
        local partyY = 0
        if o.shared and not o.focusTop then
            local reach = -(fhalf + o.focusW + (o.focusTargetShow and (8 + ftW) or 0))
            if -664 + o.partyX + partyW + GAP > reach then
                partyY = max(0, ceil(ly + o.focusH + Presets.AuraReserve("focus") + GAP + partyH / 2))
            end
        end
        put("party", "LEFT", "hud", o.partyX, partyY, partyX)
    end
    local raidX = { scale = scaled(o.raidScale), standby = flag(o.raidHide) }
    if o.raidMode == "centre" then
        put("raid", "BOTTOM", "hud", 0, 70, raidX)
    elseif o.raidMode == "classic" then
        -- the shared classic template: below player and target, on the place of the party
        put("raid", "TOPLEFT", "hud", 16, -raidY, raidX)
    else
        put("raid", "TOPLEFT", "screen", 16, -16, raidX)
    end

    -- boss frames at the right edge: above the aura rows of the target (they reach beside the boss frames at the
    -- narrowest HUD), small enough to stay under the minimap rectangle at the smallest root
    -- the right-hand bars (81 units from the edge) make room: the tracker column and the boss frames stand left of them
    local sideW = o.sideBars and 81 + 8 or 0
    -- the boss frames stay below the minimap, or (left of the minimap's column) below the buff and debuff rows
    local bossTop = sideW > 0 and (Presets.ITEMS.debuffs[3] - o.debuffsY + 4) or Presets.MINIMAP_H
    -- left of the quest tracker column (260 wide, at the screen edge), so the boss frames stay readable. Like the
    -- player frames they are anchored to the middle of the screen (the bottom of the frames moves with it).
    -- and clear of the reserved area beside the character at the narrowest HUD (half 664, the area 150 and 4 more)
    local wide = max(0.5, min(1, snap((664 - (sideW + 268) - Presets.RESERVE.w / 2 - 4) / 200)))
    put("buffs", "TOPRIGHT", "screen", o.buffsX, o.buffsY)
    put("debuffs", "TOPRIGHT", "screen", o.buffsX, o.debuffsY)
    -- the boss frames stand above the room of both aura rows (the worst case), plus the room of rows below the frame. #63:
    -- where that leaves them on the minimap or on the buff rows on this screen, they stand above the rows the settings
    -- really put above the frame instead (both rows below: right above the frame); else everything stays as it was
    local function bossOn(above)
        if low then
            local bossY = max(240, fb + lift + o.th + above + 4)
            local bossScale = max(0.5, min(1, snap((HALF_MIN * 2 - bossTop - bossY) / 216), wide))
            return put("boss", "BOTTOMRIGHT", "hud", -(sideW + 268), bossY, { scale = scaled(bossScale) })
        end
        local rel = fb + lift + o.th + above + 4
        local bossScale = max(0.5, min(1, snap((HALF_MIN - bossTop - rel) / 216), wide))
        return put("boss", "RIGHT", "hud", -(sideW + 268), rel + 216 * bossScale / 2, { scale = scaled(bossScale) })
    end
    if o.classic then
        put("boss", "BOTTOMRIGHT", "hud", -(sideW + 268), 240, { scale = scaled(wide) })
    else
        local worst = Presets.AuraReserve("target")
        local boss = bossOn(worst)
        local above = Presets.AuraRooms("target")
        if above < worst and below > 0 and onTop(boss, "boss", { "minimap", "buffs", "debuffs" }, L, o) then
            bossOn(above)
        end
    end
    -- The right edge, from the top: minimap, the quest tracker below it (the boss frames stand left of its column),
    -- the micro menu and the bag bar at the bottom right, the fixed tooltip place and the damage meter above them.
    put("minimap", "TOPRIGHT", "screen", 0, 0)
    -- the tracker column stands left of the right-hand bars (two bars, 81 units from the edge), below the minimap
    put("tracker", "TOPRIGHT", "screen", -sideW, -(Presets.MINIMAP_H + 4))

    -- stance bar and pet bar left of the main bars (the bars of the healer raid stand side by side: 478 to the left).
    -- The totem bar takes the place of the stance bar, at its left end: a shaman has no stance bar and no other class
    -- has a totem bar, so the two never show together (Presets.Check knows the pair). The spot is as high as the higher
    -- of the two, so the pet bar stands above both.
    local edge = (healerRaid and not (o.v2 and o.bars == 1) and -478 or -238) - 8
    local memoKey = spotKey(L, o, edge)
    local memo = spotMemo[memoKey]
    if memo then
        L.stancebar, L.totembar, L.petbar = copyEntry(memo[1]), copyEntry(memo[2]), copyEntry(memo[3])
    else
    local spaces = obstacles(L, o)
    local stanceW = Presets.Size("stancebar")
    local totemW, totemH = Presets.Size("totembar")
    local stance, top = findSpot(spaces, o, "stancebar", edge, 28, 100, false, totemH)
    if not stance then
        stance, top = findSpot(spaces, o, "stancebar", edge, 28, 400, false, totemH)
    end
    if not stance then
        stance, top = findSpot(spaces, o, "stancebar", edge, 28, 400, true, totemH)
    end
    if stance then
        L.stancebar = stance
        L.totembar = { point = "BOTTOM", anchor = "hud", x = floor(stance.x - (stanceW - totemW) * stance.scale / 2 + 0.5),
            y = stance.y, scale = stance.scale }
        local pet, petTop = findSpot(spaces, o, "petbar", edge, top + GAP, 50)
        if not pet then
            pet, petTop = findSpot(spaces, o, "petbar", edge, top + GAP, 400)
        end
        if not pet then
            pet, petTop = findSpot(spaces, o, "petbar", edge, top + GAP, 400, true)
        end
        L.petbar = pet
        top = petTop or top
    end
    -- without a place for the stance bar the totem bar is searched on its own
    L.totembar = L.totembar or findSpot(spaces, o, "totembar", edge, 28 + GAP, 50)
        or findSpot(spaces, o, "totembar", edge, 28 + GAP, 400)
        or findSpot(spaces, o, "totembar", edge, 28 + GAP, 400, true)
    if spotMemoN >= SPOT_MEMO_MAX then
        spotMemo, spotMemoN = {}, 0
    end
    spotMemo[memoKey] = { copyEntry(L.stancebar), copyEntry(L.totembar), copyEntry(L.petbar) }
    spotMemoN = spotMemoN + 1
    end
    -- The bag bar in the very bottom right corner of the screen and the micro menu directly above it, both at the screen
    -- edge. Where the items around the centre reach into the corner on this screen: the first free spots from the
    -- corner, the micro menu first and the bag bar above it or left of it.
    local shapes = { o.screen }
    local below = false -- #63: the rows below the target count as an obstacle (only where they would collide)
    local function cornerStack()
        local c = newCorner(obstacles(L, o, shapes, below), o)
        local bag = findCorner(c, "bagbar", 0, 0, 0, 10, 8, 0)
        if bag then
            local _, h = Presets.Size("bagbar")
            local y = bag.y + h * bag.scale + GAP
            local menu = findCorner(c, "micromenu", y, y, 0, 10, 8, 0)
            if menu then
                return bag, menu
            end
        end
    end
    local function corners()
    L.bagbar, L.micromenu = cornerStack()
    if not L.bagbar then
        local corner = newCorner(obstacles(L, o, shapes, below), o)
        L.micromenu = findCorner(corner, "micromenu", 0, 400, 4 * EDGE, 10, 8)
            or findCorner(corner, "micromenu", 0, 400, 4 * EDGE, 7, 5)
            or findCorner(corner, "micromenu", 0, 1000, 4 * EDGE, 10, 5)
        local menuY = L.micromenu and L.micromenu.y or 0
        L.bagbar = findCorner(corner, "bagbar", menuY, 400, 480, 10, 8) or findCorner(corner, "bagbar", menuY, 400, 480, 7, 5)
            or findCorner(corner, "bagbar", menuY, 400, 4 * EDGE, 10, 5)
            or findCorner(corner, "bagbar", 0, 1000, 4 * EDGE, 10, 5)
    end
    -- the damage meter above them, at the bottom right: the first free spot (the largest scale from 1 down to 0.5 that
    -- fits), in the column at the screen edge (beside the right-hand bars) before anywhere else. The tooltip place
    -- (Modules/Tooltip/Anchor.lua, the fixed position of the tooltip, 240 x 100 at 16 / 120) stays free where there is
    -- room for that; the tooltip only shows while it is pointed at, so at the tightest screens the meter may lie under it.
    local function top(e, id)
        local _, h = Presets.Size(id)
        return e and (e.y + h * (e.scale or 1) + GAP) or 0
    end
    local meterY = max(top(L.micromenu, "micromenu"), top(L.bagbar, "bagbar"))
    local column = (o.sideBars and 81 + 8 or 0) + 8
    local function meter(withTooltip, xmax, rise)
        local c = newCorner(obstacles(L, o, shapes, below), o)
        if withTooltip then
            local t = Presets.ITEMS.tooltip
            c.add(16 - GAP, 16 + t[2] + GAP, 120 - GAP, 120 + t[3] + GAP)
        end
        return findCorner(c, "damagemeter", meterY, rise, xmax, 10, 5, 0)
            or (xmax > column and findCorner(c, "damagemeter", 0, rise, xmax, 10, 5))
    end
    L.damagemeter = meter(true, column, 400) or meter(false, column, 400) or meter(true, 4 * EDGE, 1000)
        or meter(false, 4 * EDGE, 1000)
    end
    corners()
    -- #63: the corner was planned without the rows below the target (they hang under its cast bar); where an item of the
    -- corner lies on them on this screen, the corner is planned again with them as an obstacle
    local W, H, CW = Presets.Space(o.screen[1], o.screen[2], o.screen[4], o.screen[3])
    local rl, rb, rr, rt = belowRect(L, o, W, H, CW)
    if rl then
        for _, id in ipairs({ "bagbar", "micromenu", "damagemeter" }) do
            local e = L[id]
            if e and not below then
                local w, h = Presets.Size(id)
                local l, b, r, t = Presets.Rect(e, w, h, W, H, CW)
                if l < rr - 0.01 and rl < r - 0.01 and b < rt - 0.01 and rb < t - 0.01 then
                    below = true
                end
            end
        end
        if below then
            corners()
        end
    end
    return L
end

-- Drops what equals the item default, what the item cannot take and the items of modules that do not exist.
local function finish(L)
    for id, e in pairs(L) do
        local item = Presets.ITEMS[id]
        if not Presets.HasModule(item[1]) then
            L[id] = nil
        else
            if not item[4] then
                e.w, e.h = nil, nil
            else
                local w, h = Presets.Size(id)
                if e.w == w then
                    e.w = nil
                end
                if e.h == h then
                    e.h = nil
                end
                local lim = Presets.LIMITS[item[1]]
                if e.w then
                    e.w = min(lim[3], max(lim[1], e.w))
                end
                if e.h then
                    e.h = min(lim[4], max(lim[2], e.h))
                end
            end
            if e.scale == 1 then
                e.scale = nil
            end
        end
    end
    return L
end

-- Returns style, situation, role, density. The shared template (situation "all") has no role (nil) unless it is a role
-- variant, and a density like version 2 or none like version 1.
function Presets.Parse(key)
    if type(key) ~= "string" then
        return nil
    end
    local style, situation, role = string.match(key, "^(%a+):(%a+):(%u+)$")
    if style and Presets.isStyle[style] and Presets.isSituation[situation] and Presets.isRole[role] then
        return style, situation, role
    end
    -- version 2: a fourth part, the density
    local density
    style, situation, role, density = string.match(key, "^(%a+):(%a+):(%u+):(%a+)$")
    if style and Presets.isStyle[style] and Presets.isSituation[situation] and Presets.isRole[role] and Presets.isDensity[density] then
        return style, situation, role, density
    end
    -- the shared template: "<style>:all", "<style>:all:<density>", "<style>:all:<ROLE>", "<style>:all:<ROLE>:<density>"
    local rest
    style, rest = string.match(key, "^(%a+):all(.*)$")
    if not (style and Presets.isStyle[style]) then
        return nil
    end
    if rest == "" then
        return style, Presets.SHARED
    end
    role, density = string.match(rest, "^:(%u+):(%l+)$")
    if not role then
        role = string.match(rest, "^:(%u+)$")
        density = role and nil or string.match(rest, "^:(%l+)$")
    end
    if role and not Presets.isRole[role] or density and not Presets.isDensity[density] or not (role or density) then
        return nil
    end
    return style, Presets.SHARED, role, density
end

-- The key of a template: version 1 without a density, version 2 with one; the shared template ("all") without a role
-- is the neutral one.
function Presets.Key(style, situation, role, density)
    return style .. ":" .. situation .. (role and (":" .. role) or "") .. (density and (":" .. density) or "")
end

-- True for a key of the shared template (with or without a role).
function Presets.IsShared(key)
    local style, situation = Presets.Parse(key)
    return style ~= nil and situation == Presets.SHARED
end

-- The keys of the shared template for one density (nil: without, like version 1): the five neutral ones, with `roles`
-- also the role variants (style by style: neutral, TANK, HEALER, DAMAGER).
function Presets.SharedKeys(density, roles)
    local keys = {}
    for _, style in ipairs(Presets.STYLES) do
        keys[#keys + 1] = Presets.Key(style, Presets.SHARED, nil, density)
        if roles then
            for _, role in ipairs(Presets.ROLES) do
                keys[#keys + 1] = Presets.Key(style, Presets.SHARED, role, density)
            end
        end
    end
    return keys
end

-- The 60 keys: style, situation, role.
function Presets.Keys()
    local keys = {}
    for _, style in ipairs(Presets.STYLES) do
        for _, situation in ipairs(Presets.SITUATIONS) do
            for _, role in ipairs(Presets.ROLES) do
                keys[#keys + 1] = style .. ":" .. situation .. ":" .. role
            end
        end
    end
    return keys
end

-- The growth of the party frames a template plans: "RIGHT" for a row (the healer templates and the healer variant of the
-- shared one), else "DOWN" (a column). Applying a template sets it (Apply.lua writes it per role).
function Presets.PartyGrowth(key)
    local style, situation, role, density = Presets.Parse(key)
    if not style then
        return nil
    end
    return Presets.Options(style, situation, role, density).partyMode == "row" and "RIGHT" or "DOWN"
end

local DIFF_FIELDS = { "point", "anchor", "x", "y", "w", "h", "scale", "hidden", "follow", "standby" }

local function sameValue(a, b)
    if type(a) == "table" and type(b) == "table" then
        for k, v in pairs(a) do
            if b[k] ~= v then
                return false
            end
        end
        for k in pairs(b) do
            if a[k] == nil then
                return false
            end
        end
        return true
    end
    return a == b
end

-- What the role variant of a shared template changes against the neutral one (#47: an exception "on the basis of the
-- adjusted default" is a copy of the default with only these items set anew). `key`: a shared key with or without a
-- role ("modern:all:standard", "modern:all:HEALER:standard": the role is taken from `role` or from the key); the screen
-- as for Presets.Get (default: the one in use). Returns nil for a key that is not shared or without a role, else
-- { variant = <key of the variant>, base = <neutral key>, ids = { id, ... } (sorted),
--   items = { [id] = { entry = <the variant's full entry, a copy; nil when the variant has no entry>, changed = { field,
--   ... } } }, settings = { { path, value }, ... } (settings the variant needs other than the neutral one: the party
--   growth) }. The neutral template keeps room for the group frames of every role, a role variant only for its own: so even
--   the DAMAGER variant may differ in a few places (the focus above a narrower party column, for one).
function Presets.RoleDiff(key, role, width, height, hudAspect, sizeStep)
    local style, situation, keyRole, density = Presets.Parse(key)
    role = role or keyRole
    if situation ~= Presets.SHARED or not Presets.isRole[role] then
        return nil
    end
    local baseKey = Presets.Key(style, situation, nil, density)
    local variant = Presets.Key(style, situation, role, density)
    local a = Presets.Get(baseKey, width, height, hudAspect, sizeStep) or {}
    local b = Presets.Get(variant, width, height, hudAspect, sizeStep) or {}
    local out = { variant = variant, base = baseKey, ids = {}, items = {}, settings = {} }
    local seen = {}
    for _, t in ipairs({ a, b }) do
        for id in pairs(t) do
            if not seen[id] then
                seen[id] = true
                local ea, eb = a[id] or {}, b[id] or {}
                local changed = {}
                for _, f in ipairs(DIFF_FIELDS) do
                    if not sameValue(ea[f], eb[f]) then
                        changed[#changed + 1] = f
                    end
                end
                if #changed > 0 then
                    out.ids[#out.ids + 1] = id
                    local entry
                    if b[id] then
                        entry = {}
                        for k, v in pairs(b[id]) do
                            entry[k] = type(v) == "table" and copyEntry(v) or v
                        end
                    end
                    out.items[id] = { entry = entry, changed = changed }
                end
            end
        end
    end
    table.sort(out.ids)
    local growth = Presets.PartyGrowth(variant)
    if growth ~= Presets.PartyGrowth(baseKey) then
        out.settings[#out.settings + 1] = { "modules.groupframes.party.growth", growth }
    end
    return out
end

-- The screen in use: { physical width, physical height, size step (general.sizeStep), HUD aspect (general.hudAspect) },
-- the arguments of Presets.Space; and a text that names it.
local function screenInUse()
    local state = ns.Pixel and ns.Pixel.state or {}
    local profile = ns.DB and ns.DB.profile
    local general = profile and profile.general or {}
    local step, aspect = general.sizeStep, general.hudAspect
    if type(step) ~= "number" or not Presets.SIZE_FACTOR[step] then
        step = 2
    end
    if aspect ~= "21:9" and aspect ~= "full" then
        aspect = "16:9"
    end
    return { state.physicalW or 1920, state.physicalH or 1080, step, aspect }
end

local function screenOf(width, height, hudAspect, sizeStep)
    if type(width) ~= "number" or type(height) ~= "number" then
        return screenInUse()
    end
    return { width, height, Presets.SIZE_FACTOR[sizeStep] and sizeStep or 2, hudAspect or "16:9" }
end

-- (a build also depends on the room the settings give the rows below the target: another room, another build)
local function screenName(screen)
    local lift = Presets.TargetBelow and Presets.TargetBelow() or 0
    return screen[1] .. "x" .. screen[2] .. ":" .. screen[3] .. ":" .. screen[4] .. (lift > 0 and (":r" .. lift) or "")
end

-- Generates the table of a key for a screen (default: the one in use) without registering it; nil for an invalid key.
function Presets.Generate(key, width, height, hudAspect, sizeStep)
    local style, situation, role, density = Presets.Parse(key)
    if not style then
        return nil
    end
    local o = Presets.Options(style, situation, role, density)
    o.screen = screenOf(width, height, hudAspect, sizeStep)
    return finish(place(o))
end

-- The table of a key for reading (checks, previews) on a screen (default: the one in use): the registered one when it
-- was built for that screen, else a generated copy that is not registered, so looking at a preset does not add it to
-- the layout system.
function Presets.Get(key, width, height, hudAspect, sizeStep)
    local screen = screenOf(width, height, hudAspect, sizeStep)
    local registered = rawget(Layout.presets, key)
    if registered and (Presets.built[key] == nil or Presets.built[key] == screenName(screen)) then
        return registered
    end
    return Presets.Generate(key, screen[1], screen[2], screen[4], screen[3])
end

-- Builds and registers one key on first need.
function Presets.Ensure(key)
    local existing = rawget(Layout.presets, key)
    if existing then
        return existing
    end
    local tbl = Presets.Generate(key)
    if not tbl then
        return nil
    end
    Layout.RegisterPreset(key, tbl)
    Presets.built[key] = screenName(screenInUse())
    Presets.builtCount = Presets.builtCount + 1
    return tbl
end

-- The screen changed (resolution, size step, HUD aspect): the built keys are generated again for it (the items in the
-- corner of the screen depend on it). True when a key was rebuilt.
function Presets.Refresh()
    local name, changed = screenName(screenInUse()), false
    for key, builtFor in pairs(Presets.built) do
        if builtFor ~= name then
            local tbl = Presets.Generate(key)
            if tbl then
                Layout.RegisterPreset(key, tbl)
                Presets.built[key] = name
                changed = true
            end
        end
    end
    return changed
end

-- Builds the bases of the layouts of the active profile (only those that are preset keys).
function Presets.EnsureProfile()
    local layouts = ns.DB.profile and ns.DB.profile.layouts
    if not layouts then
        return 0
    end
    local n = 0
    for _, layout in pairs(layouts) do
        if Presets.Parse(layout.base) and Presets.Ensure(layout.base) then
            n = n + 1
        end
    end
    return n
end

-- Forgets every built key (tests, or after a module appeared) and removes them from the layout system.
function Presets.Reset()
    Presets.ForgetSpots()
    for key in pairs(Presets.built) do
        rawset(Layout.presets, key, nil)
        Presets.built[key] = nil
    end
    Presets.builtCount = 0
end

-- Unknown keys of Layout.presets are answered by Ensure, so the first reader of a base builds it.
setmetatable(Layout.presets, { __index = function(_, key)
    if type(key) == "string" then
        return Presets.Ensure(key)
    end
end })

-- The base "default" (the fallback layout that always exists) is the solo arrangement of the active style for the
-- damage dealer, so "Default" and "Solo" look the same. The group frames come from the party and raid arrangement
-- instead (the solo one hides them, and the fallback must show them in a group); every item without an entry (items
-- that are not in the catalogue) keeps its own default. Read on demand: the style can change at any time.
local GROUP_ITEMS = { party = "party", raid = "raid" }

local function defaultKey(situation)
    local theme = ns.Theme
    local style = theme and theme.preset
    return (Presets.isStyle[style] and style or "modern") .. ":" .. situation .. ":DAMAGER"
end

rawset(Layout.presets, "default", setmetatable({}, { __index = function(_, id)
    -- before the setup is done the Blizzard interface is active and the items keep their registration defaults
    if not (ns.DB.Char and ns.DB.Char().setupDone == true) then
        return nil
    end
    local preset = Layout.presets[defaultKey(GROUP_ITEMS[id] or "solo")]
    return preset and preset[id]
end }))

ns.E.On("ZUI_PROFILE_CHANGED", function()
    local changed = Presets.Refresh()
    Presets.EnsureProfile()
    if changed then
        -- (a profile with other rows below the target gives other tables: the layout system applies them)
        Layout.Apply()
    end
end, "presets")

-- The rows of the target and the room they need are settings: the built keys follow them (the frame of the target stands
-- higher for rows below its cast bar); the layout system applies the new tables.
ns.E.On("ZUI_SETTING_CHANGED", function(_, path)
    if type(path) == "string" and (string.find(path, "^modules%.auras%.target") or path == "modules.auras.pvpEmphasis"
        or path == "modules.unitframes.target.width") then
        -- the frame of the target is protected: out of combat only, else after it
        ns.E.AfterCombat("zui_presets_rows", function()
            if Presets.Refresh() then
                Layout.Apply()
            end
        end)
    end
end, "presets_auras")

-- The layout system follows the scale as well and may have applied the old tables already: it applies again.
ns.E.On("ZUI_SCALE_CHANGED", function()
    if Presets.Refresh() then
        Layout.Apply()
    end
end, "presets")
