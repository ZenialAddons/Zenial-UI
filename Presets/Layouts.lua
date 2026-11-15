local ADDON, ns = ...

-- Layout presets, part 3: positions from the options of LayoutRules.lua, lazy building and registration.
-- Keys are "<style>:<situation>:<ROLE>". Nothing is built at load: Presets.Ensure builds one key on first need
-- (Layout.presets answers unknown keys through Ensure, so a layout's base is built when it is first read).

local Presets, Layout = ns.Presets, ns.Layout

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max

local HUD_HALF = 664   -- half the HUD canvas at the narrowest supported screen (16:10, size step 4)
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

-- The items at the screen edge (micro menu, bag bar) are placed from the screen's right edge, so how close they come
-- to the items around the centre depends on the width of the root in between the extremes, and the HUD aspect moves
-- the items at the HUD's edge: they are searched at every root shape (four screen shapes at the four size steps, with
-- every HUD aspect: the items at the HUD's edge move with it).
local CORNER_SPACES = {}
for _, shape in ipairs({ { 1920, 1080, { "full" } }, { 1920, 1200, { "16:9", "full" } },
    { 3440, 1440, { "16:9", "21:9", "full" } }, { 5120, 1440, { "16:9", "21:9", "full" } } }) do
    for step = 1, 4 do
        for _, aspect in ipairs(shape[3]) do
            CORNER_SPACES[#CORNER_SPACES + 1] = { shape[1], shape[2], step, aspect }
        end
    end
end

local function obstacles(L, o, shapes)
    local spaces = {}
    for i, s in ipairs(shapes or SPACES) do
        local W, H, CW = Presets.Space(s[1], s[2], s[4] or "16:9", s[3])
        local list = {}
        for id, e in pairs(L) do
            if not e.hidden and Presets.HasModule(Presets.ITEMS[id][1]) then
                -- the raid frames change their size with the bracket (the small brackets are the tallest): all three count
                for bracket = id == "raid" and 1 or 3, 3 do
                    local w, h = Presets.Size(id, o.role, bracket)
                    local l, b, r, t = Presets.Rect(e, w, h, W, H, CW)
                    list[#list + 1] = { l - GAP, b - GAP, r + GAP, t + GAP }
                end
                local w, h = Presets.Size(id, o.role, 3)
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
-- the entry (and records its rectangle) or nil.
local function findSpot(spaces, o, id, edge, y0, rise, anywhere)
    local w0, h0 = Presets.Size(id)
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
-- nearest to the right edge, at the largest scale from `hi` down to `lo` (tenths) for which one exists within `rise` units
-- above the bottom (not below `y0`) and `xmax` units from the right edge. Free means inside the screen, clear of the reserved area, the minimap and
-- every visible item at the extreme root shapes. The candidates are the corner and the edges of what is already there.
-- Returns the entry (and records its rectangle) or nil.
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

local function byStart(a, b)
    return a[1] < b[1]
end

-- Everything an item at the right edge has to keep clear of, in the distance from the right edge: { from, to, bottom, top }
-- for every root shape; also the narrowest root (an item must stay on the screen in all of them). Items placed later
-- are added with corner.add.
local function newCorner(spaces, o)
    local rects, seen, narrowest = {}, {}, math.huge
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
    return { rects = rects, narrowest = narrowest, add = add }
end

-- The smallest distance from the right edge, from `xmin` on and not beyond `xmax`, at which an item of width `w` and
-- height `h` with its bottom at `y` clears every rectangle; nil when there is none.
local function nearestFree(rects, y, w, h, xmin, xmax)
    local band = {}
    for i = 1, #rects do
        local r = rects[i]
        if r[3] < y + h and y < r[4] then
            band[#band + 1] = r
        end
    end
    table.sort(band, byStart)
    local x = xmin
    for i = 1, #band do
        local r = band[i]
        if r[1] - w >= x then
            break
        end
        if r[2] > x then
            x = ceil(r[2])
        end
    end
    if x <= xmax then
        return x
    end
end

local function findCorner(corner, id, y0, rise, xmax, hi, lo)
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
            local x = nearestFree(rects, y, w, h, 8, min(xmax, narrowest - w))
            if x then
                corner.add(x - GAP, x + w + GAP, y - GAP, y + h + GAP)
                return { point = "BOTTOMRIGHT", anchor = "screen", x = -x, y = y, scale = scale }
            end
        end
    end
end

-- Builds the item table of one option set.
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
    local healerRaid = o.situation == "raid" and o.role == "HEALER"
    local tactical = o.castMode == "tactical"
    local noPet = flag(not o.petShow)

    -- data bars and action bars
    bottom("xpbar", 0, 0, { w = o.dbW })
    bottom("repbar", 0, 10, { w = o.dbW })
    bottom("petxpbar", 0, 20, { hidden = flag(not o.petXp) })
    for i = 1, 3 do
        local x, y = 0, 28 + (i - 1) * 38
        if healerRaid and i <= 2 then
            x, y = i == 1 and -240 or 240, 28
        end
        bottom("actionbar" .. i, x, y, { hidden = flag(i > o.bars or (healerRaid and i == 3)) })
    end
    -- the right-edge bars: at 0.8 (381 high) and 90 below the vertical centre their top stays under the minimap
    -- rectangle (300 high) even at the smallest root (831 high) and their bottom clear of the target of target
    local side = { hidden = flag(not o.sideBars), scale = 0.8 }
    put("actionbar4", "RIGHT", "screen", -12, -90, side)
    put("actionbar5", "RIGHT", "screen", -52, -90, side)

    -- rows of the central block: bars, castbars, frames
    local barTop = healerRaid and 64 or 28 + (o.bars - 1) * 38 + 36
    local castH = max(22, o.tch)
    local castY = barTop + 4
    local fy = castY + castH + 2
    local px, tx
    local partyW = Presets.Size("party", o.role) * o.partyScale
    if healerRaid then
        local half = Presets.Size("raid", o.role, 3) * o.raidScale / 2
        fy = 70 + max(22, o.tch) + 2 -- the castbars sit between the action bars and the frames: nothing may hang below a frame's auras
        px, tx = -(half + 8 + o.pw / 2), half + 8 + o.tw / 2
    elseif o.partyMode == "centre" then
        px, tx = -(160 + partyW + 10 + o.pw / 2), 160 + o.tw / 2
    else
        px, tx = -(o.half + o.pw / 2), o.half + o.tw / 2
    end

    local fl = px - o.pw / 2 -- left edge of the player frame: the pet and focus stack starts here
    local topY = 0
    if o.classic then
        -- player, target and target of target at the top left, the party below
        put("player", "TOPLEFT", "hud", 16, -16, { w = o.pw, h = o.ph })
        put("target", "TOPLEFT", "hud", 16 + o.pw + 8, -16, { w = o.tw, h = o.th })
        put("targettarget", "TOPLEFT", "hud", 16 + o.pw + o.tw + 16, -16, { w = o.totW, h = o.totH,
            hidden = flag(not o.totShow) })
        put("castbar_target", "TOPLEFT", "hud", 16 + o.pw + 8, -(16 + o.th + 4), { w = o.tw, h = 16 })
        put("pet", "TOPLEFT", "hud", 16, -(16 + o.ph + 4), { hidden = noPet })
        put("castbar_pet", "TOPLEFT", "hud", 16, -(16 + o.ph + 4 + 30), { hidden = noPet })
        topY = 16 + o.ph + 4 + 28 + 14
    else
        put("player", "BOTTOM", "hud", px, fy, { w = o.pw, h = o.ph })
        put("target", "BOTTOM", "hud", tx, fy, { w = o.tw, h = o.th })
        put("targettarget", "BOTTOM", "hud", tx + o.tw / 2 + 8 + o.totW / 2, fy, { w = o.totW, h = o.totH,
            hidden = flag(not o.totShow) })
        if healerRaid then
            bottom("castbar_player", px, 66, { w = o.pw })
            bottom("castbar_target", tx, 66, { w = o.tw, h = o.tch })
        elseif tactical then
            local half = o.partyMode == "centre" and 150 or o.half
            bottom("castbar_target", 0, castY, { w = min(o.tcw, 2 * half), h = o.tch })
            bottom("castbar_player", px, castY, { w = min(o.pw, 260) })
        else
            bottom("castbar_player", 0, castY, { w = o.castW })
            bottom("castbar_target", tx, castY, { w = o.tw, h = o.tch })
        end
    end

    -- class bar, procs and cooldown groups
    local colX, colY = 0, fy
    if healerRaid then
        colX, colY = px, 142
    elseif o.classic then
        bottom("castbar_player", 0, castY, { w = 260 })
        colY = castY + 24
    end
    bottom("classbar", colX, colY)
    local procY = colY + 62
    local procScale = 0.85
    if not healerRaid then
        procScale = min(1, snap((TOP_LIMIT - procY) / 44))
    end
    bottom("procs", colX, procY, { scale = scaled(procScale) })
    local cs = o.cdScale
    local cdTop = procY + 44 * procScale + 4
    local cd1x, cd1y, cd2x, cd2y = -(246 + 158 * cs), 28, 246 + 158 * cs, 28
    local cdHidden = flag(not o.cdShow)
    if healerRaid then
        cs = min(cs, 0.75)
        local raidHalf = Presets.Size("raid", o.role, 3) * o.raidScale / 2
        cd1x, cd1y, cd2x, cd2y = -(raidHalf + 10 + 158 * cs), cdTop, raidHalf + 10 + 158 * cs,
            fy + o.th + Presets.AuraReserve("target") + 2 -- above the aura rows of the target
        cdHidden = flag(o.noMiddle)
    elseif o.cdMode == "player" and not o.classic then
        cs = max(0.5, min(cs, snap((HUD_HALF - (-fl) - 8) / 316)))
        cd1x, cd1y = fl - 8 - 158 * cs, fy
    end
    bottom("cooldowns1", cd1x, cd1y, { scale = scaled(cs), hidden = cdHidden })
    bottom("cooldowns2", cd2x, cd2y, { scale = scaled(cs), hidden = cdHidden })

    -- pet and focus above the player frame (left of the reserved column) or at the top; the focus target stands
    -- beside the focus frame, narrower where the party frames stand in the centre
    local totW = o.partyMode == "centre" and 96 or Presets.Size("focustarget")
    if o.classic then
        local reserve = max(select(2, Presets.Size("party", o.role)) * o.partyScale,
            select(2, Presets.Size("raid", o.role, 1)) * o.raidScale)
        local y = topY + reserve + 12 + Presets.AuraReserve("focus") -- the aura rows of the focus take the room above
        put("focus", "TOPLEFT", "hud", 16, -y, { w = o.focusW, h = o.focusH })
        put("castbar_focus", "TOPLEFT", "hud", 16, -(y + o.focusH + 2), { w = o.focusW })
        put("focustarget", "TOPLEFT", "hud", 16 + o.focusW + 8, -y, { w = totW, hidden = flag(not o.focusTargetShow) })
    else
        local y = fy + o.ph + 4
        if healerRaid and not cdHidden then
            y = cdTop + 76 * cs + 4
        elseif healerRaid then
            y = cdTop
        end
        -- the cast bar of a frame hangs directly below it: pet bar (10 high) and 2 apart, then the pet
        bottom("castbar_pet", fl + 60, y, { hidden = noPet })
        bottom("pet", fl + 60, y + 12, { hidden = noPet })
        y = y + 12 + 28 + 4
        if o.focusTop then
            local fyTop = Presets.AuraReserve("focus") + 8 -- room for the aura rows above the frame
            local fxTop = 190
            if not o.raidHide and o.raidMode == "left" then
                -- beside the raid frames (the widest bracket), at the top
                fxTop = max(fxTop, 16 + Presets.Size("raid", o.role, 3) * o.raidScale + 8)
            end
            put("focus", "TOPLEFT", "hud", fxTop, -fyTop, { w = o.focusW, h = o.focusH })
            put("castbar_focus", "TOPLEFT", "hud", fxTop, -(fyTop + o.focusH + 2), { w = o.focusW })
            put("focustarget", "TOPLEFT", "hud", fxTop + o.focusW + 8, -fyTop, { w = totW, hidden = flag(not o.focusTargetShow) })
        else
            -- left of the reserved column, and left of the party frames when they stand beside it
            -- the focus target beside the frame (when shown) belongs to the cluster: it stays clear of the reserved
            -- column (150) or of the party frames as well
            local limit = o.partyMode == "centre" and -(160 + partyW + 10) or -156
            local besides = o.focusTargetShow and 8 + totW or 0
            -- the whole cluster stays inside the narrowest HUD: the frame gives way when it would not
            local fw = min(o.focusW, limit + EDGE - besides)
            local fx = min(fl + fw / 2, limit - fw / 2 - besides)
            -- the focus cast bar directly below the frame, the focus target beside it (right, or left when the
            -- focus stands at the right); the aura rows of the focus take the room above the frame
            bottom("castbar_focus", fx, y, { w = fw })
            y = y + 16 + 2
            bottom("focus", fx, y, { w = fw, h = o.focusH })
            local side = fx > 0 and -1 or 1
            bottom("focustarget", fx + side * (fw / 2 + 8 + totW / 2), y, { w = totW,
                hidden = flag(not o.focusTargetShow) })
        end
    end

    -- group frames: the party at the left of the HUD (below the raid when both show), healers near the centre
    local top = 16
    if o.classic then
        top = topY
    elseif not o.raidHide and not o.partyHide then
        top = 24 + select(2, Presets.Size("raid", o.role, 1)) * o.raidScale
    end
    if o.partyMode == "centre" then
        bottom("party", -(160 + partyW / 2), castY, { scale = scaled(o.partyScale), hidden = flag(o.partyHide) })
    else
        put("party", "TOPLEFT", "hud", o.classic and 16 or o.partyX, -top, { scale = scaled(o.partyScale),
            hidden = flag(o.partyHide) })
    end
    if o.raidMode == "centre" then
        put("raid", "BOTTOM", "hud", 0, 70, { scale = scaled(o.raidScale), hidden = flag(o.raidHide) })
    else
        put("raid", "TOPLEFT", "screen", 16, -16, { scale = scaled(o.raidScale), hidden = flag(o.raidHide) })
    end

    -- boss frames and the player's aura displays
    -- above the aura rows of the target, which reach beside the boss frames at the narrowest HUD
    local bossY = 240
    if not o.classic then
        bossY = max(bossY, fy + o.th + Presets.AuraReserve("target") + 4)
    end
    if healerRaid and not cdHidden then
        bossY = max(bossY, cd2y + 76 * cs + 4) -- the second cooldown group stands in the same corner
    end
    put("boss", "BOTTOMRIGHT", "hud", -100, bossY, { scale = scaled(o.bossScale) })
    put("buffs", "TOPRIGHT", "screen", o.buffsX, o.buffsY)
    put("debuffs", "TOPRIGHT", "screen", o.buffsX, o.debuffsY)

    -- stance bar and pet bar left of the main bars (the bars of the healer raid stand side by side: 478 to the left)
    local spaces = obstacles(L, o)
    local edge = (healerRaid and -478 or -238) - 8
    local stance, top = findSpot(spaces, o, "stancebar", edge, 28, 100)
    if not stance then
        stance, top = findSpot(spaces, o, "stancebar", edge, 28, 400)
    end
    if not stance then
        stance, top = findSpot(spaces, o, "stancebar", edge, 28, 400, true)
    end
    if stance then
        L.stancebar = stance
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
    -- the totem bar above them (a shaman's; the layout holds its place for every class)
    L.totembar = findSpot(spaces, o, "totembar", edge, (top or 28) + GAP, 50)
        or findSpot(spaces, o, "totembar", edge, (top or 28) + GAP, 400)
        or findSpot(spaces, o, "totembar", edge, (top or 28) + GAP, 400, true)
    -- micro menu and bag bar in the bottom right corner of the screen, the bag bar above the menu or left of it
    local corner = newCorner(obstacles(L, o, CORNER_SPACES), o)
    L.micromenu = findCorner(corner, "micromenu", 0, 400, 4 * EDGE, 10, 8)
        or findCorner(corner, "micromenu", 0, 400, 4 * EDGE, 7, 5)
        or findCorner(corner, "micromenu", 0, 1000, 4 * EDGE, 10, 5)
    local menuY = L.micromenu and L.micromenu.y or 0
    L.bagbar = findCorner(corner, "bagbar", menuY, 400, 480, 10, 8) or findCorner(corner, "bagbar", menuY, 400, 480, 7, 5)
        or findCorner(corner, "bagbar", menuY, 400, 4 * EDGE, 10, 5)
        or findCorner(corner, "bagbar", 0, 1000, 4 * EDGE, 10, 5)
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

function Presets.Parse(key)
    if type(key) ~= "string" then
        return nil
    end
    local style, situation, role = string.match(key, "^(%a+):(%a+):(%u+)$")
    if style and Presets.isStyle[style] and Presets.isSituation[situation] and Presets.isRole[role] then
        return style, situation, role
    end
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

-- Generates the table of a key without registering it; nil for an invalid key.
function Presets.Generate(key)
    local style, situation, role = Presets.Parse(key)
    if not style then
        return nil
    end
    return finish(place(Presets.Options(style, situation, role)))
end

-- The table of a key for reading (checks, previews): the registered one, else a generated copy that is not
-- registered, so looking at a preset does not add it to the layout system.
function Presets.Get(key)
    return rawget(Layout.presets, key) or Presets.Generate(key)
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
    Presets.built[key] = true
    Presets.builtCount = Presets.builtCount + 1
    return tbl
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

ns.E.On("ZUI_PROFILE_CHANGED", function()
    Presets.EnsureProfile()
end, "presets")
