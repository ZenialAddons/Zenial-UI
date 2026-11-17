local ADDON, ns = ...

-- Pure geometry of the layout editor. Everything is root units with the origin at the bottom left of the root;
-- nothing here reads a frame. `env` is { W, H, CW, snap, pixel }: root size, canvas width, the physical-pixel
-- snapper and the length of one physical pixel.
local Editor = ns.Editor or {}
ns.Editor = Editor
local Geo = { THRESHOLD = 6, SCALE_STEP = 0.05, SCALE_MIN = 0.5, SCALE_MAX = 2, MAX_GRID_LINES = 300, MIN_SIZE = 8 }
Editor.Geo = Geo

local FX, FY = ns.Layout.FX, ns.Layout.FY
local floor, abs, min, max = math.floor, math.abs, math.min, math.max

-- Current environment from the pixel module; the table is reused.
Geo.env = ns.Layout.Env

-- Left edge and width of an anchor frame ("hud" is the canvas, "screen" the root).
function Geo.frame(anchor, env)
    if anchor == "screen" then
        return 0, env.W
    end
    return (env.W - env.CW) / 2, env.CW
end

-- Size limits of an item exactly as Layout.Apply applies them.
Geo.clampSize = ns.Layout.ClampSize

function Geo.clampScale(item, scale)
    if not item.scalable then
        return 1
    end
    return min(Geo.SCALE_MAX, max(Geo.SCALE_MIN, scale))
end

-- Next scale one wheel step up (direction > 0) or down, rounded to hundredths so no drift builds up.
function Geo.stepScale(scale, direction)
    local step = direction > 0 and Geo.SCALE_STEP or -Geo.SCALE_STEP
    local value = floor((scale + step) * 100 + 0.5) / 100
    return min(Geo.SCALE_MAX, max(Geo.SCALE_MIN, value))
end

-- Where Layout.Apply puts an item: left, bottom, effective width and height (size times scale), the applied
-- offsets x and y, and the applied size and scale. `st` holds point, anchor, x, y, w, h, scale. With `ref` (the
-- rectangle { l, b, ew, eh } of the item it follows) and st.follow, the item sits at that link instead of at x, y.
function Geo.resolve(item, st, env, ref)
    if ref then
        return ns.Layout.Resolve(item, st.point, st.anchor, st.x, st.y, st.w, st.h, st.scale, env, st.follow, ref.l, ref.b,
            ref.ew, ref.eh)
    end
    return ns.Layout.Resolve(item, st.point, st.anchor, st.x, st.y, st.w, st.h, st.scale, env)
end

-- Offsets (root units) that put a rectangle at left/bottom with the given anchor point.
function Geo.offsets(point, anchor, l, b, ew, eh, env)
    local left, width = Geo.frame(anchor, env)
    local fx, fy = FX[point], FY[point]
    return l + fx * ew - (left + fx * width), b + fy * eh - fy * env.H
end

-- The points that attach a rectangle to the one next to it, from where it lies: below it, its top at the other's
-- bottom; above it, the reverse; left of it, its right edge at the other's left edge; right of it, the reverse. Along
-- the other axis the nearest pair of equal edges (left, centre, right or bottom, centre, top) is taken, the centre on
-- a tie. Returns the point on the rectangle and the point on the other one.
function Geo.linkPoints(l, b, ew, eh, rl, rb, rew, reh)
    local function nearest(own, ref, ownSize, refSize)
        local best, bestDistance = 0.5, nil
        for _, f in ipairs({ 0.5, 0, 1 }) do
            local d = abs(own + f * ownSize - (ref + f * refSize))
            if not bestDistance or d < bestDistance - 1e-9 then
                best, bestDistance = f, d
            end
        end
        return best
    end
    local ex = (l + ew / 2 - rl - rew / 2) / ((ew + rew) / 2)
    local ey = (b + eh / 2 - rb - reh / 2) / ((eh + reh) / 2)
    if abs(ey) >= abs(ex) then
        local f = nearest(l, rl, ew, rew)
        local side = f == 0 and "LEFT" or (f == 1 and "RIGHT" or "")
        if ey < 0 then
            return "TOP" .. side, "BOTTOM" .. side
        end
        return "BOTTOM" .. side, "TOP" .. side
    end
    local f = nearest(b, rb, eh, reh)
    local side = f == 0 and "BOTTOM" or (f == 1 and "TOP" or "")
    if ex < 0 then
        return side .. "RIGHT", side .. "LEFT"
    end
    return side .. "LEFT", side .. "RIGHT"
end

-- An offset on the physical pixel grid.
function Geo.snapOffset(env, v)
    return env.round(v)
end

-- The anchor point whose third of the anchor frame holds the centre of the rectangle.
function Geo.nearestPoint(anchor, l, b, ew, eh, env)
    local left, width = Geo.frame(anchor, env)
    local cx = (l + ew / 2 - left) / width
    local cy = (b + eh / 2) / env.H
    local column = cx < 1 / 3 and "LEFT" or (cx > 2 / 3 and "RIGHT" or "")
    local row = cy > 2 / 3 and "TOP" or (cy < 1 / 3 and "BOTTOM" or "")
    if row == "" and column == "" then
        return "CENTER"
    end
    return row .. column
end

-- Keeps a rectangle inside the root when it fits.
function Geo.clampRect(l, b, ew, eh, env)
    if l > env.W - ew then
        l = env.W - ew
    end
    if l < 0 then
        l = 0
    end
    if b > env.H - eh then
        b = env.H - eh
    end
    if b < 0 then
        b = 0
    end
    return l, b
end

-- Snapping --------------------------------------------------------------------------------------------------------

local function add(list, value)
    for i = 1, #list do
        if abs(list[i] - value) < 1e-6 then
            return
        end
    end
    list[#list + 1] = value
end

-- Lines the moving item snaps to: the canvas and the screen (edges and centre) and the edges and centres of
-- the given rectangles { l, b, r, t }. Returns the x lines and the y lines.
function Geo.targets(env, rects)
    local tx, ty = {}, {}
    local left, width = Geo.frame("hud", env)
    add(tx, 0)
    add(tx, env.W / 2)
    add(tx, env.W)
    add(tx, left)
    add(tx, left + width)
    add(ty, 0)
    add(ty, env.H / 2)
    add(ty, env.H)
    if rects then
        for i = 1, #rects do
            local r = rects[i]
            add(tx, r.l)
            add(tx, (r.l + r.r) / 2)
            add(tx, r.r)
            add(ty, r.b)
            add(ty, (r.b + r.t) / 2)
            add(ty, r.t)
        end
    end
    return tx, ty
end

-- Snaps candidate positions (edges and centre of the moving item on one axis) to the target lines and, when
-- `grid` is a spacing, to the grid. The nearest candidate/line pair within `threshold` wins; a grid line only
-- wins against an item or canvas line by being strictly nearer. Returns the shift to apply (0 without a hit)
-- and the list of line positions that now match (nil without a hit).
function Geo.snapAxis(cands, targets, grid, threshold)
    threshold = threshold or Geo.THRESHOLD
    local bestShift, bestAbs, bestIsGrid
    for i = 1, #cands do
        local c = cands[i]
        for j = 1, #targets do
            local d = targets[j] - c
            local a = abs(d)
            if a <= threshold and (not bestAbs or a < bestAbs - 1e-9) then
                bestShift, bestAbs, bestIsGrid = d, a, false
            end
        end
        if grid and grid > 0 then
            local d = floor(c / grid + 0.5) * grid - c
            local a = abs(d)
            if a <= threshold and (not bestAbs or a < bestAbs - 1e-9) then
                bestShift, bestAbs, bestIsGrid = d, a, true
            end
        end
    end
    if not bestShift then
        return 0, nil
    end
    local guides = {}
    for i = 1, #cands do
        local c = cands[i] + bestShift
        if bestIsGrid then
            if abs(c / grid - floor(c / grid + 0.5)) * grid < 1e-6 then
                add(guides, c)
            end
        else
            for j = 1, #targets do
                if abs(targets[j] - c) < 1e-6 then
                    add(guides, targets[j])
                end
            end
        end
    end
    return bestShift, guides
end

-- Snaps a moving rectangle on both axes. Returns the shifts and the guide lists (x lines, y lines).
function Geo.snapRect(l, b, ew, eh, tx, ty, grid, threshold)
    local dx, gx = Geo.snapAxis({ l, l + ew / 2, l + ew }, tx, grid, threshold)
    local dy, gy = Geo.snapAxis({ b, b + eh / 2, b + eh }, ty, grid, threshold)
    return dx, dy, gx, gy
end

-- Grid ---------------------------------------------------------------------------------------------------------------

-- Smallest multiple n of the spacing so that the grid has at most `maxLines` lines in total.
function Geo.gridStride(env, spacing, maxLines)
    maxLines = maxLines or Geo.MAX_GRID_LINES
    local n = 1
    while floor(env.W / (spacing * n)) + floor(env.H / (spacing * n)) > maxLines do
        n = n + 1
    end
    return n
end
