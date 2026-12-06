local ADDON, ns = ...

-- Layout presets, part 4: the validity checker. Presets.Check(key, width, height, hudAspect, sizeStep) takes the
-- physical resolution (the root shape only depends on the aspect ratio and the size step) and returns ok, problems.

local Presets = ns.Presets

local EPS = 0.01
-- group and boss frames and Blizzard's own systems may use the middle (minimal)
local EXEMPT_MIDDLE = { party = true, raid = true, boss = true, minimap = true, tracker = true, damagemeter = true, tooltip = true }

-- A shaman has no stance bar and no other class has a totem bar: the two share one place (Layouts.lua).
local SHARED = { stancebar = "totembar", totembar = "stancebar" }

local function inside(l, b, r, t, W, H, left, right)
    return l >= left - EPS and r <= right + EPS and b >= -EPS and t <= H + EPS
end

local function overlap(a, b)
    return a[1] < b[3] - EPS and b[1] < a[3] - EPS and a[2] < b[4] - EPS and b[2] < a[4] - EPS
end

-- The attached aura rows of target and focus are no layout items, yet they take room on the frame: a rectangle as wide
-- as the frame and as high as its rows (debuff row and buff row, the row heights from the auras module; a gap of 4 to the
-- frame and between the rows). The rows of the focus hang above. The two rows of the target hang above or below its
-- frame as the settings say (Presets.AuraRooms); the worst case (both above) is Presets.AuraReserve, which the layout
-- builder keeps clear. Rows below hang under the cast bar of the target (which stays directly under the frame). The
-- fallback is the same numbers for a build without the auras module.
local AURA_GAP = 4
local AURA_ROWS = { target = { 28, 18 }, focus = { 28, 28 } }

function Presets.AuraReserve(id)
    local h1, h2
    if ns.Auras and ns.Auras.AttachedRows then
        h1, h2 = ns.Auras.AttachedRows(id)
    end
    if not h1 then
        local f = AURA_ROWS[id]
        h1, h2 = f and f[1], f and f[2]
    end
    if h1 then
        return h1 + h2 + 2 * AURA_GAP
    end
end

local function edgeGap()
    return ns.Auras and ns.Auras.EdgeGap and ns.Auras.EdgeGap() or AURA_GAP
end

local function rowGap()
    return ns.Auras and ns.Auras.RowGap and ns.Auras.RowGap() or AURA_GAP
end

-- The room of the aura rows of one unit as the settings say: above and below the frame (root units at scale 1), the
-- rows of the target with all their lines. The part below counts from the edge of the frame; the cast bar of the target
-- stands in it, so the rows below start under the bar (see `rects`).
function Presets.AuraRooms(id)
    if id == "target" and ns.Auras and ns.Auras.TargetReserve then
        return ns.Auras.TargetReserve()
    end
    return Presets.AuraReserve(id) or 0, 0
end

-- The room the rows below the target frame need under its cast bar (the bar stays directly under the frame; the rows hang
-- under it with a gap), root units at scale 1; 0 without rows below. The layouts stand the target frame, its cast bar and
-- the target of the target that much higher (Layouts.lua), so the rows below fit where the presets keep the space under
-- the frames free; with the defaults (both rows above) it is 0 and nothing moves.
function Presets.TargetBelow()
    local _, below = Presets.AuraRooms("target")
    if below <= 0 then
        return 0
    end
    return below - edgeGap() + rowGap()
end

-- Rectangles of every visible item; `bracket` picks the size of the raid holder. The aura reserves of target and
-- focus follow the items. A group frame place on standby (shown only in a group joined in a fight, until the layout of
-- that group takes over) is left out.
local function rects(preset, role, bracket, W, H, CW)
    local out = {}
    for _, id in ipairs(Presets.ORDER) do
        local e = preset[id]
        if e and not e.hidden and not e.standby then
            local w, h = Presets.Size(id, role, bracket)
            local l, b, r, t = Presets.Rect(e, w, h, W, H, CW)
            out[#out + 1] = { l, b, r, t, id = id, entry = e }
            local above, below = Presets.AuraRooms(id)
            if above > 0 then
                out[#out + 1] = { l, t, r, t + above * (e.scale or 1), id = id .. "_auras", entry = e, owner = id }
            end
            if below > 0 then
                local scale = e.scale or 1
                local top, depth = b, below
                if id == "target" then
                    -- the cast bar stays directly under the frame: the rows hang under it (a gap of 4 to the bar instead of
                    -- the one to the frame), as Auras.CastRoom does for a bar in its default place
                    local cast = preset.castbar_target
                    if cast and not cast.hidden and not cast.standby then
                        local cw, ch = Presets.Size("castbar_target", role, bracket)
                        local cl, cb, cr, ct = Presets.Rect(cast, cw, ch, W, H, CW)
                        if ct <= b + EPS and cl < r and l < cr then
                            top, depth = math.min(b, cb), Presets.TargetBelow()
                        end
                    end
                end
                out[#out + 1] = { l, top - depth * scale, r, top, id = id .. "_aurasbelow", entry = e, owner = id }
            end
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
    local items, auras = {}, {}
    for i = 1, #list do
        if list[i].owner then
            auras[#auras + 1] = list[i]
        else
            items[#items + 1] = list[i]
        end
    end
    -- an aura reserve stays clear of every other item and reserve, not of the frame it belongs to
    for i = 1, #auras do
        local a = auras[i]
        for j = 1, #items do
            if items[j].id ~= a.owner and overlap(a, items[j]) then
                problems[#problems + 1] = "overlap:" .. a.id .. "/" .. items[j].id .. tag
            end
        end
        for j = i + 1, #auras do
            if overlap(a, auras[j]) then
                problems[#problems + 1] = "overlap:" .. a.id .. "/" .. auras[j].id .. tag
            end
        end
    end
    list = items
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
        if a.id ~= "minimap" and overlap(a, minimap) then
            problems[#problems + 1] = "minimap:" .. a.id .. tag
        end
        if style == "minimal" and not EXEMPT_MIDDLE[a.id] and a[2] < 2 * H / 3 - EPS and a[4] > H / 3 + EPS then
            problems[#problems + 1] = "middle:" .. a.id .. tag
        end
        for j = i + 1, #list do
            if overlap(a, list[j]) and SHARED[a.id] ~= list[j].id then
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
    preset = preset or Presets.Get(key, width, height, hudAspect, sizeStep)
    local problems = {}
    local W, H, CW = Presets.Space(width, height, hudAspect, sizeStep)
    local hasRaid = preset.raid ~= nil and not preset.raid.hidden and not preset.raid.standby
    for bracket = 1, hasRaid and Presets.BRACKETS or 1 do
        checkOne(style, rects(preset, role, bracket, W, H, CW), W, H, CW, problems, hasRaid and ("@" .. bracket) or "")
    end
    return #problems == 0, problems
end

-- Rectangles (left, bottom, right, top) of the visible items of a key in a unit square 0..1 of the root, for the
-- schematic preview of the wizard: { { id, x, y, w, h } } with y from the top; then the aspect ratio of the root and
-- the left and right edge of the HUD canvas (0..1).
function Presets.Schematic(key, width, height, hudAspect, sizeStep)
    local _, _, role = Presets.Parse(key)
    local preset = Presets.Get(key, width, height, hudAspect, sizeStep)
    local out = {}
    local W, H, CW = Presets.Space(width, height, hudAspect, sizeStep)
    if not preset then
        return out, W / H, 0, 1
    end
    for _, r in ipairs(rects(preset, role, 3, W, H, CW)) do
        if not r.owner then
            out[#out + 1] = { id = r.id, x = r[1] / W, y = 1 - r[4] / H, w = (r[3] - r[1]) / W, h = (r[4] - r[2]) / H }
        end
    end
    return out, W / H, (W - CW) / 2 / W, (W + CW) / 2 / W
end
