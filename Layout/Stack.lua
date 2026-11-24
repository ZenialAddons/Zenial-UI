local ADDON, ns = ...

local C, E, DB = ns.C, ns.E, ns.DB
local Layout, Avoid = ns.Layout, ns.Avoid

-- Smart layout: minimap, quest tracker and damage meter as one column. The column only replaces the place of its
-- members while it is on, and with matchWidth the scale of the minimap and the tracker (they are as wide as the column);
-- the size and scale the layout stores stay what they are and nothing is stored in a layout. The damage meter is as wide
-- as the column through its own fit (Modules/Skins/DamageMeter.lua asks Stack.WidthOf); its holder then has that width,
-- so that the right edges line up. On the right the column steps aside for action bars (Avoid.shift), finds a fallback
-- when there is no room (the tracker lower, the damage meter beside the tracker, the damage meter where the layout puts it)
-- and takes buffs and debuffs with it when they meet it. With smart.members.bars the right-hand bars 4 and 5 are a lane of
-- the column: the minimap spans tracker, gap and bars in the corner, the other members stand in the left lane and the
-- bars right of them, flush with the edge, their top flush with the lane (phase 8). When that does not fit, the bars are
-- obstacles as before.
local Stack = {}
ns.Stack = Stack

DB.RegisterDefaults("smart", {
    enabled = false,
    side = "right", -- "right" | "free"; any other stored value counts as "right"
    density = "standard", -- "compact" | "standard" | "custom"
    width = 260, -- column width with density "custom" (200 to 340)
    gap = 4, -- used with density "custom"
    matchWidth = true, -- minimap and tracker take the column width
    opacity = 100, -- opacity of the panels in percent
    avoidBars = true, -- keep clear of the action bars
    meterBottom = false, -- the damage meter at the bottom end of the column (E11)
    members = { minimap = true, tracker = true, damagemeter = true, bars = false },
})
-- `*` is exactly one segment, so the members need a pattern of their own
DB.Adjust.Deny("smart.*")
DB.Adjust.Deny("smart.members.*")

Stack.ORDER = { "minimap", "tracker", "damagemeter" }
local ORDER = Stack.ORDER
local IN_ORDER = {}
for i = 1, #ORDER do
    IN_ORDER[ORDER[i]] = true
end

local GAPS = { compact = 2, standard = 4 }
local WIDTHS = { compact = 220, standard = 260 }
local MIN_WIDTH, MAX_WIDTH = 200, 340
-- the members whose scale the column sets (the damage meter's width comes from its own fit)
local SIZED = { minimap = true, tracker = true }
local KEY_REFRESH = "zui_stack"

-- buffs and debuffs are no members: they only step aside when they meet the column (E3)
local COMPANIONS = { "buffs", "debuffs" }
local IS_COMPANION = { buffs = true, debuffs = true }
-- the right-hand bars of the lane, bar 4 at the edge (phase 8)
Stack.BARS = { "actionbar4", "actionbar5" }
local BARS = Stack.BARS
local IS_BAR = { actionbar4 = true, actionbar5 = true }
local APPLY = { "minimap", "tracker", "damagemeter", "buffs", "debuffs", "actionbar4", "actionbar5" }
local MIN_TRACKER = 120 -- the lowest the tracker is made, in units of its holder
local SHIFT_SHARE = 0.5 -- the column steps aside by at most this share of its width, else there is no room
local EPS = 1e-6
-- Blizzard's right-hand bars, read while the action bar module does not run
local BLIZZARD_BARS = { "MultiBarRight", "MultiBarLeft" }
local KEY_BLIZZARD = "stack.blizzard"

local plan = { states = {}, shift = 0, fallback = "none", lane = false }
local pool = {} -- id -> state table, reused
local list, peers = {}, {}
local computing = false -- Layout.Rect asks for the state of an item while the plan is being made

function Stack.Cfg()
    return DB.profile and DB.profile.smart
end

function Stack.Enabled()
    local cfg = Stack.Cfg()
    return type(cfg) == "table" and cfg.enabled == true
end

function Stack.Gap()
    local cfg = Stack.Cfg()
    if cfg and cfg.density == "custom" and type(cfg.gap) == "number" then
        return cfg.gap
    end
    return GAPS[cfg and cfg.density] or GAPS.standard
end

-- The width of the column.
function Stack.Width()
    local cfg = Stack.Cfg()
    if cfg and cfg.density == "custom" and type(cfg.width) == "number" then
        return math.max(MIN_WIDTH, math.min(MAX_WIDTH, cfg.width))
    end
    return WIDTHS[cfg and cfg.density] or WIDTHS.standard
end

function Stack.MatchWidth()
    local cfg = Stack.Cfg()
    return type(cfg) == "table" and cfg.matchWidth == true
end

-- True while the column is on and `id` is chosen for it (setting, layout item, not hidden in the layout), whether or not
-- the element is there right now.
function Stack.Chosen(id)
    if not IN_ORDER[id] or not Stack.Enabled() then
        return false
    end
    local members = Stack.Cfg().members
    return type(members) == "table" and members[id] == true and Layout.Item(id) ~= nil and not Layout.IsHidden(id)
end

function Stack.IsMember(id)
    if not Stack.Chosen(id) then
        return false
    end
    local _, _, present = Layout.Extent(id)
    return present ~= false
end

-- The width the column gives the damage meter, or nil: the meter is chosen and matchWidth is on. Deliberately independent
-- of whether the meter is there and of its place in the column (also the first member of a "free" column), so the width
-- never flips with the visibility of the meter or of the quest tracker.
function Stack.WidthOf(id)
    if id == "damagemeter" and Stack.Chosen(id) and Stack.MatchWidth() then
        return Stack.Width()
    end
    return nil
end

local function wipe(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

local function collect()
    wipe(list)
    for i = 1, #ORDER do
        if Stack.IsMember(ORDER[i]) then
            list[#list + 1] = ORDER[i]
        end
    end
    return list
end

-- Fills the reused state of `id` with the size and scale the layout gives it (with matchWidth the scale of a sized member
-- is the one that makes it as wide as the column, or as `target`); returns the state and the height it occupies on the
-- screen (the measured height when the element reported one, times the scale).
local function fill(id, env, target)
    local state = pool[id]
    if not state then
        state = {}
        pool[id] = state
    end
    local point, anchor, x, y, w, h, scale = Layout.Get(id)
    local _
    local item = Layout.Item(id)
    _, _, _, _, _, _, state.w, state.h, state.scale = Layout.Resolve(item, point, anchor, x, y, w, h, scale, env)
    if SIZED[id] and item.scalable and state.w > 0 and Stack.MatchWidth() then
        state.scale = math.max(0.5, math.min(2, (target or Stack.Width()) / state.w))
    end
    local _, extentH = Layout.Extent(id)
    local high = extentH or state.h
    -- A report is cut at the height of the holder (Systems.lua): one that reaches the holder that is applied says nothing
    -- about the content. The height of the layout counts then, so that a holder made lower by the column does not make
    -- the next plan believe there is room (the plan would swing with every report).
    if extentH and item.appliedH and extentH >= item.appliedH - 0.05 and state.h > extentH then
        high = state.h
    end
    return state, high * state.scale
end

-- Obstacles ---------------------------------------------------------------------------------------------------------------

local obstacles, obstacleN, obstaclePool = {}, 0, {}
local upper = {} -- the obstacles that do not stand in the lower half of the screen (meterBottom)
local cfgKeys = {}
local blizzard = {} -- name -> { shown, l, b, r, t, hooked }: the last read rectangle of one of Blizzard's bars

local function addObstacle(l, b, r, t)
    obstacleN = obstacleN + 1
    local o = obstaclePool[obstacleN]
    if not o then
        o = {}
        obstaclePool[obstacleN] = o
    end
    o.l, o.b, o.r, o.t = l, b, r, t
    obstacles[obstacleN] = o
end

-- The settings table of an action bar item ("actionbar4" is bar4, the others keep their id).
local function barCfg(id)
    local modules = DB.profile and DB.profile.modules
    local db = modules and modules.actionbars
    if type(db) ~= "table" then
        return nil
    end
    local key = cfgKeys[id]
    if not key then
        key = string.match(id, "^actionbar(%d+)$")
        key = key and ("bar" .. key) or id
        cfgKeys[id] = key
    end
    return db[key]
end

local function plain(v)
    return type(v) == "number" and not C.secret(v)
end

-- The setting under smart.members that holds `id`: "bars" for the bars of the lane, the id for the other members, nil
-- for anything else.
function Stack.MemberKey(id)
    if IS_BAR[id] then
        return "bars"
    end
    return IN_ORDER[id] and id or nil
end

-- True while the bars are chosen for the column: on, position "right", smart.members.bars.
function Stack.BarsChosen()
    local cfg = Stack.Cfg()
    return Stack.Enabled() and cfg.side ~= "free" and type(cfg.members) == "table" and cfg.members.bars == true
end

-- True while bar `id` belongs to the lane: the bars are chosen, the bar is a layout item, switched on, not hidden in the
-- layout and its visibility is not "hidden". Whether it finds room is the plan's matter (plan.lane).
function Stack.IsBarMember(id)
    if not IS_BAR[id] or not Stack.BarsChosen() or Layout.Item(id) == nil or Layout.IsHidden(id) then
        return false
    end
    local c = barCfg(id)
    return c ~= nil and c.enabled == true and c.visibility ~= "hidden"
end

-- Reads the rectangle of one of Blizzard's bars in root units. Guarded: the caller runs it out of combat only.
local function measureBar(frame, c)
    c.shown = false
    if type(frame) ~= "table" or type(frame.IsShown) ~= "function" or frame:IsShown() ~= true then
        return
    end
    local l, b, r, t, s = frame:GetLeft(), frame:GetBottom(), frame:GetRight(), frame:GetTop(), frame:GetEffectiveScale()
    local root = ns.Root:GetEffectiveScale()
    if plain(l) and plain(b) and plain(r) and plain(t) and plain(s) and plain(root) and s > 0 and root > 0 then
        local k = s / root
        c.l, c.b, c.r, c.t, c.shown = l * k, b * k, r * k, t * k, true
    end
end

-- A bar that shows, hides or changes its size moves the column; the hook only plans a pass.
local function onBarChange()
    if Stack.Enabled() then
        Stack.Refresh()
    end
end

local function hookBar(frame, c)
    c.hooked = true
    if type(frame) == "table" and type(frame.HookScript) == "function" then
        frame:HookScript("OnShow", onBarChange)
        frame:HookScript("OnHide", onBarChange)
        frame:HookScript("OnSizeChanged", onBarChange)
    end
end

-- Blizzard's right-hand bars count as obstacles while the action bar module does not run (then they are Blizzard's own).
-- Read out of combat only; in combat the last read value counts.
local function readBlizzard()
    if ns.Modules and ns.Modules.IsActive("actionbars") then
        return
    end
    local combat = C.inCombat()
    for i = 1, #BLIZZARD_BARS do
        local name = BLIZZARD_BARS[i]
        local c = blizzard[name]
        if not c then
            c = { shown = false, l = 0, b = 0, r = 0, t = 0, hooked = false }
            blizzard[name] = c
        end
        if not combat then
            local frame = _G[name]
            if type(frame) == "table" then
                if not c.hooked then
                    C.guard(KEY_BLIZZARD, hookBar, frame, c)
                end
                C.guard(KEY_BLIZZARD, measureBar, frame, c)
            else
                c.shown = false
            end
        end
        if c.shown then
            addObstacle(c.l, c.b, c.r, c.t)
        end
    end
end

-- the bars of the lane (phase 8): count, width with the gaps between them, the height of the tallest, the members above
-- the lane (the minimap); per bar its id, state and width
local lane = { n = 0, w = 0, h = 0, head = 0 }
local laneIds, laneSts, laneEws, inLane = {}, {}, {}, {}

-- The rectangles the column keeps clear of: enabled bars of the group actionbars, not hidden in the layout, with another
-- visibility than "hidden" (the ones that show only in combat or on mouseover count as occupied), except the bars of the
-- lane.
local function collectObstacles(env, ov)
    obstacleN = 0
    if Stack.Cfg().avoidBars ~= false then
        local items = Layout.Items()
        for i = 1, #items do
            local item = items[i]
            local spec = item.spec
            if spec and spec.group == "actionbars" and not (lane.n > 0 and inLane[item.id]) then
                local c = barCfg(item.id)
                if c and c.enabled == true and c.visibility ~= "hidden" and not Layout.IsHidden(item.id) then
                    local l, b, ew, eh = Layout.Rect(item.id, env, ov, true)
                    addObstacle(l, b, l + ew, b + eh)
                end
            end
        end
        readBlizzard()
    end
    for i = #obstacles, obstacleN + 1, -1 do
        obstacles[i] = nil
    end
end

-- The column --------------------------------------------------------------------------------------------------------------

local sts, occ, ews, minOcc = {}, {}, {}, {} -- per member of the column: state, occupied height, width, lowest height
local caps = {}
local colRect = { l = 0, b = 0, r = 0, t = 0 }
local box = { l = 0, b = 0, r = 0, t = 0 } -- what the column occupies (companions keep clear of it)
local boxList = { box }
local meterRect = { l = 0, b = 0, r = 0, t = 0 }

-- Width of the first n members and their height, the tracker (index t) at most `cap` high. With the lane: the members
-- above it, then the higher of the left lane and the bars.
local function columnSize(n, t, cap, gap)
    local width, height = 0, 0
    local laneW, laneH, inLeft = 0, 0, 0
    for i = 1, n do
        local o = occ[i]
        if i == t and cap and cap < o then
            o = cap
        end
        if lane.n > 0 and i > lane.head then
            if ews[i] > laneW then
                laneW = ews[i]
            end
            laneH = laneH + o + (inLeft > 0 and gap or 0)
            inLeft = inLeft + 1
        else
            if ews[i] > width then
                width = ews[i]
            end
            height = height + o + (i > 1 and gap or 0)
        end
    end
    if lane.n > 0 then
        local w = (laneW > 0 and laneW + gap or 0) + lane.w
        if w > width then
            width = w
        end
        height = height + (height > 0 and gap or 0) + math.max(laneH, lane.h)
    end
    return width, height
end

-- The offset from the right edge of the column of member i: the left lane stands left of the bars.
local function insetOf(i, gap)
    if lane.n > 0 and i > lane.head then
        return lane.w + gap
    end
    return 0
end

-- The drop of the top of the lane from the top of the column: under the members above it.
local function laneDrop(gap)
    local drop = 0
    for i = 1, lane.head do
        drop = drop + occ[i] + gap
    end
    return drop
end

-- The bars of the lane at the shift `dx`, their top `top` under the top of the screen; bar 4 at the edge.
local function placeBars(env, dx, top, gap)
    local offset = 0
    for k = 1, lane.n do
        local state = laneSts[k]
        state.anchor, state.point, state.x, state.y = "screen", "TOPRIGHT", -(dx + offset), -top
        plan.states[laneIds[k]] = state
        offset = offset + laneEws[k] + gap
    end
    if env.W - dx - lane.w < box.l then
        box.l = env.W - dx - lane.w
    end
    if env.H - top - lane.h < box.b then
        box.b = env.H - top - lane.h
    end
end

-- The shift away from the right edge with which the first n members keep clear of the obstacles and stay on the screen,
-- or nil when there is no such place.
local function tryColumn(env, n, t, cap, gap)
    local width, height = columnSize(n, t, cap, gap)
    if height > env.H + EPS then
        return nil
    end
    colRect.l, colRect.r, colRect.t, colRect.b = env.W - width, env.W, env.H, env.H - height
    return Avoid.shift(colRect, obstacles, gap, math.min(colRect.l, width * SHIFT_SHARE))
end

local function addCap(o, lowest, count, reduce)
    local c = o - reduce
    if reduce > 0 and c >= lowest and c < o then
        count = count + 1
        caps[count] = c
    end
    return count
end

-- With the first n members: the tracker (index t) made lower, as little as possible, until the column fits. Returns the
-- shift and the height the tracker occupies, or nil.
local function shrinkTracker(env, n, t, gap)
    local o, lowest = occ[t], minOcc[t]
    if o <= lowest + EPS then
        return nil
    end
    local _, height = columnSize(n, t, nil, gap)
    local bottom = env.H - height
    -- the heights at which the column stands on the screen, or clear above one of the obstacles
    local count = addCap(o, lowest, 0, -bottom)
    for k = 1, obstacleN do
        count = addCap(o, lowest, count, obstacles[k].t + gap - bottom)
    end
    count = count + 1
    caps[count] = lowest
    for i = 2, count do -- the highest first
        local v, j = caps[i], i - 1
        while j >= 1 and caps[j] < v do
            caps[j + 1] = caps[j]
            j = j - 1
        end
        caps[j + 1] = v
    end
    for k = 1, count do
        local dx = tryColumn(env, n, t, caps[k], gap)
        if dx then
            return dx, caps[k]
        end
    end
    return nil
end

-- The height of a holder that holds `h` root units on whole pixels, never above it.
local function holderHeight(env, h)
    local snapped = env.snap(h)
    return snapped > h and snapped - env.pixel or snapped
end

-- The tracker grows with its content (the damage meter and the rest of the column stand under what it occupies): the room
-- the client lays its modules out in is what is left of the screen under the other members, never less than the height of
-- the layout (which is the lowest it gets). The occupied height stays the measured one (fill). Only once the tracker has
-- reported what it occupies: before that the layout height counts.
local function growTracker(env, state, n, t, gap)
    local _, extentH = Layout.Extent("tracker")
    if not extentH then
        return
    end
    local _, height = columnSize(n, t, nil, gap)
    local wanted = holderHeight(env, (occ[t] + env.H - height) / state.scale)
    if wanted <= state.h then
        return
    end
    -- Content that fills the room must fit beside the obstacles too: where it would not, the tracker is made lower (what
    -- shrinkTracker picks), and the room stops there. Otherwise the client lays out more than fits, the plan cuts the
    -- holder, the content is cut, the next plan grows it again: a pass every frame.
    local own = occ[t]
    occ[t] = wanted * state.scale
    if tryColumn(env, n, t, nil, gap) == nil then
        local dx, cap = shrinkTracker(env, n, t, gap)
        if dx and cap then
            wanted = math.min(wanted, holderHeight(env, cap / state.scale))
        end
    end
    occ[t] = own
    if wanted > state.h then
        state.h = wanted
    end
end

-- Puts the first n members under each other at the shift `dx`, the tracker (index t) `cap` high at most. Returns the
-- drop of the top of the tracker from the top of the screen.
local function commit(ids, env, n, t, cap, dx, gap)
    local drop, trackerDrop = 0, 0
    box.l, box.r, box.t, box.b = env.W - dx, env.W - dx, env.H, env.H
    for i = 1, n do
        local state, o = sts[i], occ[i]
        local inset = insetOf(i, gap)
        state.anchor, state.point, state.x, state.y = "screen", "TOPRIGHT", -dx - inset, -drop
        if i == t then
            trackerDrop = drop
            if cap and cap < o then
                o = cap
                state.h = holderHeight(env, cap / state.scale)
            end
        end
        plan.states[ids[i]] = state
        if env.W - dx - inset - ews[i] < box.l then
            box.l = env.W - dx - inset - ews[i]
        end
        drop = drop + o + gap
        box.b = env.H - drop + gap
    end
    if lane.n > 0 then
        placeBars(env, dx, laneDrop(gap), gap)
    end
    plan.shift = dx
    return trackerDrop
end

-- The damage meter (index n + 1) beside the tracker: its right edge a gap left of the tracker, its top flush with it. False
-- when that place is not on the screen or meets an obstacle.
local function placeBeside(ids, env, n, t, dx, trackerDrop, gap)
    local m = n + 1
    local right = env.W - dx - ews[t] - gap
    local top = env.H - trackerDrop
    meterRect.l, meterRect.r, meterRect.t, meterRect.b = right - ews[m], right, top, top - occ[m]
    if meterRect.l < -EPS or meterRect.b < -EPS or Avoid.shift(meterRect, obstacles, gap, 0) ~= 0 then
        return false
    end
    local state = sts[m]
    state.anchor, state.point, state.x, state.y = "screen", "TOPRIGHT", right - env.W, -trackerDrop
    plan.states[ids[m]] = state
    if meterRect.l < box.l then
        box.l = meterRect.l
    end
    if meterRect.b < box.b then
        box.b = meterRect.b
    end
    return true
end

-- With smart.meterBottom: the damage meter (the last of n) stands on the highest obstacle of the column area at the
-- bottom of the screen (else on the edge of it), the tracker (index t) reaches from the minimap down to a gap above the
-- meter. False when that does not fit (the tracker would be lower than its minimum).
local function placeBottom(ids, env, n, t, gap)
    local W, H = env.W, env.H
    local width = columnSize(n, nil, nil, gap)
    local maxShift = math.min(W - width, width * SHIFT_SHARE)
    local dx, bottom, settled = 0, 0, false
    -- with the lane the meter stands in the left lane only; the bars hang from under the minimap
    local laneInset = lane.n > 0 and lane.w + gap or 0
    local barsBottom = lane.n > 0 and H - laneDrop(gap) - lane.h or H
    for _ = 1, 4 do
        local l, r = W - dx - width, W - dx - laneInset
        bottom = 0
        local count = 0
        for k = 1, obstacleN do
            local o = obstacles[k]
            if o.t <= H / 2 then
                if o.r > l and o.l < r and o.t + gap > bottom then
                    bottom = o.t + gap
                end
            else
                count = count + 1
                upper[count] = o
            end
        end
        for i = #upper, count + 1, -1 do
            upper[i] = nil
        end
        colRect.l, colRect.r, colRect.t, colRect.b = W - width, W, H, math.min(bottom, barsBottom)
        local nextDx = Avoid.shift(colRect, upper, gap, maxShift)
        if nextDx == nil then
            return false
        end
        if math.abs(nextDx - dx) < EPS then
            settled = true
            break
        end
        dx = nextDx
    end
    if not settled then
        return false
    end
    if lane.n > 0 then -- the bars keep clear of what stands under them
        if barsBottom < -EPS then
            return false
        end
        local l, r = W - dx - lane.w, W - dx
        for k = 1, obstacleN do
            local o = obstacles[k]
            if o.r > l and o.l < r and o.b < barsBottom and o.t + gap > barsBottom + EPS then
                return false
            end
        end
    end
    local meterTop = bottom + occ[n]
    local above = 0 -- what stands above the tracker, or above the meter without a tracker
    for i = 1, (t or n) - 1 do
        above = above + occ[i] + gap
    end
    local fill = H - above - meterTop - gap
    if t then
        if fill < minOcc[t] - EPS then
            return false
        end
    elseif H - above < meterTop - EPS then
        return false
    end
    local drop = 0
    box.l, box.r, box.t, box.b = W - dx - width, W - dx, H, bottom
    for i = 1, n - 1 do
        local state = sts[i]
        state.anchor, state.point, state.x, state.y = "screen", "TOPRIGHT", -dx - insetOf(i, gap), -drop
        if i == t then
            state.h = holderHeight(env, fill / state.scale)
            drop = drop + fill + gap
        else
            drop = drop + occ[i] + gap
        end
        plan.states[ids[i]] = state
    end
    local state = sts[n]
    state.anchor, state.point, state.x, state.y = "screen", "TOPRIGHT", -dx - insetOf(n, gap), meterTop - H
    plan.states[ids[n]] = state
    if lane.n > 0 then
        placeBars(env, dx, laneDrop(gap), gap)
    end
    plan.shift = dx
    return true
end

-- Buffs and debuffs that meet the column step aside by the same Avoid.shift (E3).
local function placeCompanions(env, ov, gap)
    for i = 1, #COMPANIONS do
        local id = COMPANIONS[i]
        if Layout.Item(id) and not Layout.IsHidden(id) then
            local l, b, ew, eh, x, y, w, h, scale, point = Layout.Rect(id, env, ov, true)
            colRect.l, colRect.b, colRect.r, colRect.t = l, b, l + ew, b + eh
            if Avoid.intersects(colRect, box) then
                local dx = Avoid.shift(colRect, boxList, gap, l)
                if dx and dx > 0 then
                    local state = pool[id]
                    if not state then
                        state = { companion = true }
                        pool[id] = state
                    end
                    local _, anchor = Layout.Get(id)
                    state.anchor, state.point, state.x, state.y = anchor, point, x - dx, y
                    state.w, state.h, state.scale = w, h, scale
                    plan.states[id] = state
                end
            end
        end
    end
end

-- The shift (and the height of the tracker) with which the first n members find room, or nil.
local function placeRest(env, n, t, gap)
    local dx = tryColumn(env, n, t, nil, gap)
    if dx == nil and t then
        return shrinkTracker(env, n, t, gap)
    end
    return dx
end

-- The bars of the lane for this pass (lane.n = 0 when the bars are not chosen or none is there).
local function setLane(env, gap)
    lane.n, lane.w, lane.h = 0, 0, 0
    wipe(inLane)
    if not Stack.BarsChosen() then
        return
    end
    for k = 1, #BARS do
        local id = BARS[k]
        if Stack.IsBarMember(id) then
            local state, occupied = fill(id, env)
            lane.n = lane.n + 1
            laneIds[lane.n], laneSts[lane.n], laneEws[lane.n] = id, state, state.w * state.scale
            lane.w = lane.w + laneEws[lane.n] + (lane.n > 1 and gap or 0)
            if occupied > lane.h then
                lane.h = occupied
            end
            inLane[id] = true
        end
    end
end

-- Places the members (and with the lane the bars). With the lane only the whole column counts (also with a lower
-- tracker); false then means: no room, the caller tries again without the lane.
local function arrange(ids, env, ov, gap)
    local n = #ids
    local withLane = lane.n > 0
    lane.head = (withLane and ids[1] == "minimap") and 1 or 0
    local t
    for i = 1, n do
        local target = (withLane and i <= lane.head) and (Stack.Width() + gap + lane.w) or nil
        local state, occupied = fill(ids[i], env, target)
        sts[i], occ[i], ews[i] = state, occupied, state.w * state.scale
        if ids[i] == "tracker" then
            t = i
            local _, lowest = Layout.ClampSize(Layout.Item("tracker"), state.w, 0)
            minOcc[i] = math.max(MIN_TRACKER, lowest or 0) * state.scale
        end
    end
    collectObstacles(env, ov)
    if t then
        growTracker(env, sts[t], n, t, gap)
    end
    local meter = n > 1 and ids[n] == "damagemeter"
    if meter and Stack.Cfg().meterBottom == true and placeBottom(ids, env, n, t, gap) then
        placeCompanions(env, ov, gap)
        return true
    end
    local dx = tryColumn(env, n, t, nil, gap)
    local cap
    if dx == nil and t then
        dx, cap = shrinkTracker(env, n, t, gap)
        if dx then
            plan.fallback = "shrink"
        end
    end
    if dx then
        commit(ids, env, n, t, cap, dx, gap)
        placeCompanions(env, ov, gap)
        return true
    end
    if withLane then
        return false
    end
    -- no room for the whole column: the damage meter goes beside the tracker, or stays where the layout puts it
    plan.fallback = "manual"
    if meter then
        local rest = n - 1
        local restT = t and t <= rest and t or nil
        dx, cap = placeRest(env, rest, restT, gap)
        if dx then
            local trackerDrop = commit(ids, env, rest, restT, cap, dx, gap)
            if restT and placeBeside(ids, env, rest, restT, dx, trackerDrop, gap) then
                plan.fallback = "beside"
            else
                -- the meter stays at its place in the layout: the rest keeps clear of that place too
                local l, b, ew, eh = Layout.Rect(ids[n], env, ov, true)
                addObstacle(l, b, l + ew, b + eh)
                wipe(plan.states)
                plan.shift = 0
                dx, cap = placeRest(env, rest, restT, gap)
                if dx then
                    commit(ids, env, rest, restT, cap, dx, gap)
                end
            end
            placeCompanions(env, ov, gap)
        end
    end
    return true
end

local function buildRight(ids, env, ov, gap)
    if #ids == 0 then
        return
    end
    setLane(env, gap)
    if lane.n > 0 then
        if arrange(ids, env, ov, gap) then
            plan.lane = true
            return
        end
        -- no room with the lane: the bars are obstacles as before
        lane.n = 0
        wipe(inLane)
        wipe(plan.states)
        plan.shift, plan.fallback = 0, "none"
    end
    arrange(ids, env, ov, gap)
end

local function build(env, ov)
    wipe(plan.states)
    plan.shift, plan.fallback, plan.lane = 0, "none", false
    lane.n = 0
    wipe(inLane)
    if not Stack.Enabled() then
        return
    end
    local ids, gap = collect(), Stack.Gap()
    if Stack.Cfg().side == "free" then
        local first = ids[1]
        if not first then
            return
        end
        local l, b, ew, eh, _, _, _, _, scale = Layout.Rect(first, env, ov, true)
        local right = l + ew / 2 > env.W / 2
        local _, extentH = Layout.Extent(first)
        local top = extentH and (b + eh - extentH * scale) or b -- the others hang below what the first one occupies
        for i = 2, #ids do
            local state, occupied = fill(ids[i], env)
            state.anchor = "screen"
            state.point = right and "TOPRIGHT" or "TOPLEFT"
            state.x = right and (l + ew - env.W) or l
            state.y = top - gap - env.H
            top = top - gap - occupied
            plan.states[ids[i]] = state
        end
        return
    end
    buildRight(ids, env, ov, gap)
end

-- { states = { [id] = { point, anchor, x, y, w, h, scale } }, shift, fallback }; the table is reused. A member
-- without a state stays where the layout puts it. fallback: "none", "shrink" (the tracker made lower), "beside" (the
-- damage meter beside the tracker) or "manual" (the damage meter where the layout puts it; when even the rest has no
-- room, no member has a state).
function Stack.Plan(env, ov)
    computing = true
    local ok, err = pcall(build, env or Layout.Env(), ov)
    computing = false
    if not ok then
        error(err, 0)
    end
    return plan
end

-- The state the column gives item `id`, or nil: not a member, switched off, the first member of a free column, or a
-- plan being made right now.
function Stack.StateOf(id, env, ov)
    if computing or not (IN_ORDER[id] or IS_COMPANION[id] or IS_BAR[id]) or not Stack.Enabled() then
        return nil
    end
    return Stack.Plan(env, ov).states[id]
end

-- True while the column sets the scale of item `id`: a sized member (minimap, tracker) with matchWidth that has a state of
-- the column (not the first member of a free column).
function Stack.Sizes(id)
    if not SIZED[id] or not Stack.IsMember(id) or not Stack.MatchWidth() then
        return false
    end
    local item = Layout.Item(id)
    if not item or not item.scalable then
        return false
    end
    -- only while the plan gives it a state (not the first member of a free column, not when nothing found room)
    return Stack.StateOf(id, Layout.Env()) ~= nil
end

-- The members of the column other than `id` (a reused table). Also for an element that just left the column (hidden,
-- gone): the others close up. Empty for an id the column never takes.
function Stack.Peers(id)
    wipe(peers)
    if (IN_ORDER[id] or IS_BAR[id]) and Stack.Enabled() then
        local ids = collect()
        for i = 1, #ids do
            if ids[i] ~= id then
                peers[#peers + 1] = ids[i]
            end
        end
        -- the bars of the lane move with the column, and a bar that leaves it lets the others close up
        if Stack.BarsChosen() or IS_BAR[id] then
            for i = 1, #BARS do
                if BARS[i] ~= id and Stack.IsBarMember(BARS[i]) then
                    peers[#peers + 1] = BARS[i]
                end
            end
        end
    end
    return peers
end

local function applyAll()
    Layout.ApplyItems(APPLY)
end

-- Triggers of the same frame make one pass; in combat it waits for the end of it.
local function afterFrame()
    E.AfterCombat(KEY_REFRESH, applyAll)
end

function Stack.Refresh()
    E.NextFrame(KEY_REFRESH, afterFrame)
end

function Stack.Detach(id)
    local key = Stack.MemberKey(id)
    if key then
        return DB.Set("smart.members." .. key, false)
    end
    return false
end

function Stack.Adopt(id)
    local key = Stack.MemberKey(id)
    if key then
        return DB.Set("smart.members." .. key, true)
    end
    return false
end

-- The settings of the column and of the action bars (the obstacles) move the column; so does an edit of the layout (a bar
-- hidden or moved), where the column only runs when it is on.
E.On("ZUI_SETTING_CHANGED", function(_, path)
    path = path or ""
    if path == "smart" or string.sub(path, 1, 6) == "smart." then
        Stack.Refresh()
    elseif (path == "modules.actionbars" or string.sub(path, 1, 19) == "modules.actionbars.") and Stack.Enabled() then
        Stack.Refresh()
    end
end, "stack")

E.On("ZUI_LAYOUT_CHANGED", function()
    if Stack.Enabled() then
        Stack.Refresh()
    end
end, "stack")
