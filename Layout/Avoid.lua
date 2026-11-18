local ADDON, ns = ...

-- Pure rectangle helpers for the smart layout. A rectangle is { l, b, r, t } in root units, origin bottom left.
local Avoid = {}
ns.Avoid = Avoid

local EPS = 1e-6

-- True only for a real overlap: rectangles that merely share an edge do not intersect.
function Avoid.intersects(a, b)
    return a.l < b.r - EPS and b.l < a.r - EPS and a.b < b.t - EPS and b.b < a.t - EPS
end

-- Whether `rect`, moved left by dx, keeps `gap` to the obstacle (obstacles outside its vertical band do not count).
local function clear(rect, o, dx, gap)
    if o.b >= rect.t - EPS or o.t <= rect.b + EPS then
        return true
    end
    return rect.r - dx <= o.l - gap + EPS or rect.l - dx >= o.r + gap - EPS
end

-- The smallest dx >= 0 by which `rect` has to move away from the right screen edge (to the left) so that it
-- keeps `gap` to every obstacle in its vertical band, nil when that needs more than `maxShift`.
function Avoid.shift(rect, obstacles, gap, maxShift)
    local best
    local n = #obstacles
    -- the only places worth trying: no shift, or the right edge `gap` left of an obstacle
    for i = 0, n do
        local dx = 0
        if i > 0 then
            dx = rect.r - obstacles[i].l + gap
        end
        if dx >= 0 and dx <= maxShift + EPS and (best == nil or dx < best) then
            local ok = true
            for j = 1, n do
                if not clear(rect, obstacles[j], dx, gap) then
                    ok = false
                    break
                end
            end
            if ok then
                best = dx
            end
        end
    end
    return best
end
