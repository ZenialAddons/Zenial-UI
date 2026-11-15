local ADDON, ns = ...

-- Layout presets, part 4: the validity checker. Presets.Check(key, width, height, hudAspect, sizeStep) takes the
-- physical resolution (the root shape only depends on the aspect ratio and the size step) and returns ok, problems.

local Presets = ns.Presets

local EPS = 0.01
local EXEMPT_MIDDLE = { party = true, raid = true, boss = true } -- group and boss frames may use the middle (minimal)

local function inside(l, b, r, t, W, H, left, right)
    return l >= left - EPS and r <= right + EPS and b >= -EPS and t <= H + EPS
end

local function overlap(a, b)
    return a[1] < b[3] - EPS and b[1] < a[3] - EPS and a[2] < b[4] - EPS and b[2] < a[4] - EPS
end

-- Rectangles of every visible item; `bracket` picks the size of the raid holder.
local function rects(preset, role, bracket, W, H, CW)
    local out = {}
    for _, id in ipairs(Presets.ORDER) do
        local e = preset[id]
        if e and not e.hidden then
            local w, h = Presets.Size(id, role, bracket)
            local l, b, r, t = Presets.Rect(e, w, h, W, H, CW)
            out[#out + 1] = { l, b, r, t, id = id, entry = e }
        end
    end
    return out
end

local function checkOne(style, list, W, H, CW, problems, tag)
    local hudL, hudR = (W - CW) / 2, (W + CW) / 2
    local rl, rr = W / 2 - Presets.RESERVE.w / 2, W / 2 + Presets.RESERVE.w / 2
    local rb = H / 2 + Presets.RESERVE.lift - Presets.RESERVE.h / 2
    local rt = rb + Presets.RESERVE.h
    local reserve = { rl, rb, rr, rt }
    -- the minimap (not a layout item): top right of the screen
    local minimap = { W - Presets.MINIMAP.w, H - Presets.MINIMAP.h, W, H }
    for i = 1, #list do
        local a = list[i]
        if not inside(a[1], a[2], a[3], a[4], W, H, 0, W) then
            problems[#problems + 1] = "outside:" .. a.id .. tag
        end
        if a.entry.anchor ~= "screen" and not inside(a[1], a[2], a[3], a[4], W, H, hudL, hudR) then
            problems[#problems + 1] = "hud:" .. a.id .. tag
        end
        if overlap(a, reserve) then
            problems[#problems + 1] = "reserve:" .. a.id .. tag
        end
        if overlap(a, minimap) then
            problems[#problems + 1] = "minimap:" .. a.id .. tag
        end
        if style == "minimal" and not EXEMPT_MIDDLE[a.id] and a[2] < 2 * H / 3 - EPS and a[4] > H / 3 + EPS then
            problems[#problems + 1] = "middle:" .. a.id .. tag
        end
        for j = i + 1, #list do
            if overlap(a, list[j]) then
                problems[#problems + 1] = "overlap:" .. a.id .. "/" .. list[j].id .. tag
            end
        end
    end
end

-- Checks a preset key. `preset` may be given instead of the registered table (tests with a broken preset).
function Presets.Check(key, width, height, hudAspect, sizeStep, preset)
    local style, _, role = Presets.Parse(key)
    if not style then
        return false, { "key:" .. tostring(key) }
    end
    preset = preset or Presets.Get(key)
    local problems = {}
    local W, H, CW = Presets.Space(width, height, hudAspect, sizeStep)
    local hasRaid = preset.raid ~= nil and not preset.raid.hidden
    for bracket = 1, hasRaid and Presets.BRACKETS or 1 do
        checkOne(style, rects(preset, role, bracket, W, H, CW), W, H, CW, problems, hasRaid and ("@" .. bracket) or "")
    end
    return #problems == 0, problems
end

-- The largest size step (1 to 4) up to `wanted` for which the key is valid at this screen and HUD aspect; nil when
-- not even step 1 works.
function Presets.FitStep(key, width, height, hudAspect, wanted)
    for step = wanted or 2, 1, -1 do
        if Presets.Check(key, width, height, hudAspect, step) then
            return step
        end
    end
end

-- Rectangles (left, bottom, right, top) of the visible items of a key in a unit square 0..1 of the root, for the
-- schematic preview of the wizard: { { id, x, y, w, h } } with y from the top; then the aspect ratio of the root and
-- the left and right edge of the HUD canvas (0..1).
function Presets.Schematic(key, width, height, hudAspect, sizeStep)
    local _, _, role = Presets.Parse(key)
    local preset = Presets.Get(key)
    local out = {}
    local W, H, CW = Presets.Space(width, height, hudAspect, sizeStep)
    if not preset then
        return out, W / H, 0, 1
    end
    for _, r in ipairs(rects(preset, role, 3, W, H, CW)) do
        out[#out + 1] = { id = r.id, x = r[1] / W, y = 1 - r[4] / H, w = (r[3] - r[1]) / W, h = (r[4] - r[2]) / H }
    end
    return out, W / H, (W - CW) / 2 / W, (W + CW) / 2 / W
end
