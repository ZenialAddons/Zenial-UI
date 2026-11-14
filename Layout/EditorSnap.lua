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

local shared = {}

-- Current environment from the pixel module; the table is reused.
function Geo.env()
    local Pixel = ns.Pixel
    shared.W, shared.H = Pixel.Size()
    shared.CW = Pixel.state.canvasWidth
    shared.snap = Pixel.snap
    shared.round = Pixel.round
    shared.pixel = Pixel.px(1)
    return shared
end

-- Left edge and width of an anchor frame ("hud" is the canvas, "screen" the root).
function Geo.frame(anchor, env)
    if anchor == "screen" then
        return 0, env.W
    end
    return (env.W - env.CW) / 2, env.CW
end

-- Size limits of an item exactly as Layout.Apply applies them.
function Geo.clampSize(item, w, h)
    if item.minW and w < item.minW then
        w = item.minW
    end
    if item.maxW and w > item.maxW then
        w = item.maxW
    end
    if item.minH and h < item.minH then
        h = item.minH
    end
    if item.maxH and h > item.maxH then
        h = item.maxH
    end
    return w, h
end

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
-- offsets x and y, and the applied size and scale. `st` holds point, anchor, x, y, w, h, scale.
function Geo.resolve(item, st, env)
    local point = FX[st.point] ~= nil and st.point or item.point
    local w, h = Geo.clampSize(item, st.w, st.h)
    local scale = Geo.clampScale(item, st.scale)
    local snap = env.snap
    w, h = snap(w), snap(h)
    local ew, eh = w * scale, h * scale
    local left, width = Geo.frame(st.anchor, env)
    local fx, fy = FX[point], FY[point]
    local W, H = env.W, env.H
    local refX = left + fx * width
    local hiX = W - ew - refX + fx * ew
    local loX = fx * ew - refX
    local refY = fy * H
    local hiY = H - eh - refY + fy * eh
    local loY = fy * eh - refY
    local x, y = st.x, st.y
    if x > hiX then
        x = hiX
    end
    if x < loX then
        x = loX
    end
    if y > hiY then
        y = hiY
    end
    if y < loY then
        y = loY
    end
    x, y = env.round(x), env.round(y)
    local pixel = env.pixel
    local eps = pixel * 0.01
    if hiX >= loX then
        if x > hiX + eps then
            x = x - pixel
        elseif x < loX - eps then
            x = x + pixel
        end
    end
    if hiY >= loY then
        if y > hiY + eps then
            y = y - pixel
        elseif y < loY - eps then
            y = y + pixel
        end
    end
    return refX + x - fx * ew, refY + y - fy * eh, ew, eh, x, y, w, h, scale, point
end

-- Offsets (root units) that put a rectangle at left/bottom with the given anchor point.
function Geo.offsets(point, anchor, l, b, ew, eh, env)
    local left, width = Geo.frame(anchor, env)
    local fx, fy = FX[point], FY[point]
    return l + fx * ew - (left + fx * width), b + fy * eh - fy * env.H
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
