local ADDON, ns = ...

local NP = ns.NP

local type, pairs, ipairs, tostring = type, pairs, ipairs, tostring
local max = math.max
local sort, remove = table.sort, table.remove

-- Layout engine of the nameplate designs, pure Lua: it works on tables only (no frames, no settings, no client globals), so
-- it can run on any plate size, in tests and in the settings preview, and a compiled plan can be shared between plates.
--   NP.Layout.Compile(design, env)    validate a design, fill the kind defaults, put the widgets in resolve order
--   NP.Layout.Arrange(plan, metrics)  rects of every widget and the boxes (hit, stack, visual) for one plate size
-- Coordinates: plate-local, origin at the bottom-left corner of the plate, y upwards; a rect is { x, y, w, h }.
local Layout = {}
NP.Layout = Layout

local MAX_WIDGETS = 64
local MAX_ID = 40
local LIMIT = 2000
local ZONES = { "above", "below", "left", "right" }
local BOXES = { "hit", "stack", "visual" }
local SIDES = { "l", "r", "t", "b" }
local POINT = {
    TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true,
    BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
}
local ALIGN = { start = true, center = true, ["end"] = true }
local BOUND = { xy = true, x = true, y = true }
-- Share of the width / height at which each anchor point sits (y counts upwards).
local FX = { LEFT = 0, TOPLEFT = 0, BOTTOMLEFT = 0, TOP = 0.5, CENTER = 0.5, BOTTOM = 0.5, RIGHT = 1, TOPRIGHT = 1, BOTTOMRIGHT = 1 }
local FY = { BOTTOM = 0, BOTTOMLEFT = 0, BOTTOMRIGHT = 0, LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5, TOP = 1, TOPLEFT = 1, TOPRIGHT = 1 }

local function finite(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function copy(v)
    if type(v) ~= "table" then
        return v
    end
    local out = {}
    for key, value in pairs(v) do
        out[key] = copy(value)
    end
    return out
end

local function validId(id)
    return #id >= 1 and #id <= MAX_ID and id:match("^[%w_]+$") ~= nil
end

-- The id of a design: the form of a widget id, or a template id `tpl.<name>` (Templates.lua). A stored design can never carry a dot
-- (the design book refuses it), so the plan cache keys of stored designs and templates cannot collide.
local function validDesignId(id)
    return validId(id) or (#id <= MAX_ID and id:match("^tpl%.%w+$") ~= nil)
end

-- ------------------------------------------------------------------------------------------------------------------ compile

-- Check one instance and return its compiled copy. Problems go to `err(code, field)`; the copy is only used when there are none.
local function compileInst(inst, id, spec, kind, ids, err, registry)
    local defaults = spec.defaults or {}
    local c = { id = id, kind = kind }

    -- plain switches and numbers: a wrong type is a shape error, a number out of range is a range error
    local function flag(field)
        local v = inst[field]
        if v == nil then
            return true
        elseif type(v) ~= "boolean" then
            err("shape", field)
            return true
        end
        return v
    end
    local function number(field, lo, hi, fallback)
        local v = inst[field]
        if v == nil then
            return fallback
        elseif type(v) ~= "number" then
            err("shape", field)
        elseif not finite(v) or (lo and v < lo) or (hi and v > hi) then
            err("range", field)
        else
            return v
        end
        return fallback
    end

    c.enabled = flag("enabled")
    c.visible = flag("visible")
    c.width = number("width", 0, 1000, defaults.width)
    c.height = number("height", 0, 1000, defaults.height)
    c.layer = number("layer", 0, 30, defaults.layer or 0)
    if c.layer % 1 ~= 0 then
        err("range", "layer")
        c.layer = 0
    end
    c.priority = number("priority", nil, nil, 0)
    c.sized = inst.sized == true -- the size is the player's (a kind with Upgrade turns the size of older designs into one)

    -- placement: an instance table replaces the kind's wholesale
    local pl = inst.placement
    if pl == nil then
        pl = defaults.placement or { mode = "fixed" }
    end
    local placement = { mode = "fixed" }
    if type(pl) ~= "table" then
        err("shape", "placement")
    else
        local mode = pl.mode == nil and "fixed" or pl.mode
        if mode ~= "fixed" and mode ~= "zone" then
            err("shape", "placement.mode")
        elseif mode == "zone" then
            placement.mode = "zone"
            local zone = pl.zone
            if zone ~= "above" and zone ~= "below" and zone ~= "left" and zone ~= "right" then
                err("zone", "placement.zone")
            end
            placement.zone = zone
            for _, field in ipairs({ "gap", "offset" }) do
                local v = pl[field]
                if v == nil then
                    v = 0
                elseif type(v) ~= "number" then
                    err("shape", "placement." .. field)
                    v = 0
                elseif not finite(v) or v < -LIMIT or v > LIMIT then
                    err("range", "placement." .. field)
                    v = 0
                end
                placement[field] = v
            end
            local align = pl.align == nil and "start" or pl.align
            if not ALIGN[align] then
                err("zone", "placement.align")
                align = "start"
            end
            placement.align = align
        end
    end
    c.placement = placement

    if placement.mode == "fixed" then
        c.point = inst.point == nil and "BOTTOMLEFT" or inst.point
        if not POINT[c.point] then
            err("point", "point")
        end
        c.relativePoint = inst.relativePoint == nil and "TOPLEFT" or inst.relativePoint
        if not POINT[c.relativePoint] then
            err("point", "relativePoint")
        end
        c.relativeTo = inst.relativeTo == nil and "plate" or inst.relativeTo
        if type(c.relativeTo) ~= "string" then
            err("shape", "relativeTo")
        elseif c.relativeTo == id then
            err("self", "relativeTo")
        elseif c.relativeTo ~= "plate" and not ids[c.relativeTo] then
            err("target", "relativeTo")
        end
        c.x = number("x", -LIMIT, LIMIT, 0)
        c.y = number("y", -LIMIT, LIMIT, 0)
    end

    -- bounds: an instance table replaces the kind's wholesale; nil and false both mean "does not count"
    local bounds = inst.bounds
    if bounds == nil then
        bounds = defaults.bounds or { visual = "xy", stack = "xy" }
    end
    c.bounds = {}
    if type(bounds) ~= "table" then
        err("shape", "bounds")
    else
        for _, box in ipairs(BOXES) do
            local v = bounds[box]
            if v and BOUND[v] then
                c.bounds[box] = v
            elseif v then
                err("shape", "bounds." .. box)
            end
        end
    end

    -- reserve: missing sides are 0
    local reserve = inst.reserve
    c.reserve = {}
    if reserve ~= nil and type(reserve) ~= "table" then
        err("shape", "reserve")
    elseif reserve ~= nil then
        for _, box in ipairs(BOXES) do
            local r = reserve[box]
            if r ~= nil and type(r) ~= "table" then
                err("shape", "reserve." .. box)
            elseif r ~= nil then
                local filled, bad, shaped = {}, false, false
                for _, side in ipairs(SIDES) do
                    local v = r[side]
                    if v == nil then
                        v = 0
                    elseif type(v) ~= "number" then
                        shaped = true
                        v = 0
                    elseif not finite(v) or v < 0 or v > LIMIT then
                        bad = true
                        v = 0
                    end
                    filled[side] = v
                end
                if shaped then
                    err("shape", "reserve." .. box)
                end
                if bad then
                    err("range", "reserve." .. box)
                end
                c.reserve[box] = filled
            end
        end
    end

    -- options: the kind's defaults first, then the instance's, then the schema fills the rest
    local options = inst.options
    if options ~= nil and type(options) ~= "table" then
        err("shape", "options")
        options = nil
    elseif options ~= nil then
        local _, problems = registry.CheckOptions(kind, options)
        for _, problem in ipairs(problems) do
            err("options", "options." .. tostring(problem.field))
        end
    end
    local merged = copy(defaults.options or {})
    for key, value in pairs(options or {}) do
        merged[key] = value
    end
    c.options = registry.Normalize(kind, merged)
    -- a kind that retired an option turns what an older version stored into the new fields (the compiled copy only: nothing is written back)
    if spec.Upgrade then
        spec.Upgrade(c, inst, merged)
    end
    return c
end

function Layout.Compile(design, env)
    local registry = (env and env.registry) or NP.Widgets
    local errors = {}
    local function add(code, widget, field)
        errors[#errors + 1] = { code = code, widget = widget, field = field }
    end
    if type(design) ~= "table" then
        add("shape")
        return nil, errors
    end

    -- design header; id and revision are optional, but must be sound when present
    local planId = ""
    if design.id ~= nil then
        if type(design.id) ~= "string" then
            add("shape", nil, "id")
        elseif not validDesignId(design.id) then
            add("id", nil, "id")
        else
            planId = design.id
        end
    end
    local revision = 1
    if design.revision ~= nil then
        if type(design.revision) ~= "number" then
            add("shape", nil, "revision")
        elseif not finite(design.revision) or design.revision < 1 or design.revision % 1 ~= 0 then
            add("range", nil, "revision")
        else
            revision = design.revision
        end
    end
    local starts = { above = 0, below = 0, left = 0, right = 0 }
    if design.zones ~= nil and type(design.zones) ~= "table" then
        add("shape", nil, "zones")
    elseif design.zones ~= nil then
        for _, name in ipairs(ZONES) do
            local z = design.zones[name]
            if z ~= nil and type(z) ~= "table" then
                add("shape", nil, "zones." .. name)
            elseif z ~= nil and z.start ~= nil then
                if type(z.start) ~= "number" then
                    add("shape", nil, "zones." .. name .. ".start")
                elseif not finite(z.start) or z.start < 0 or z.start > LIMIT then
                    add("range", nil, "zones." .. name .. ".start")
                else
                    starts[name] = z.start
                end
            end
        end
    end
    local list = design.widgets
    if type(list) ~= "table" then
        add("shape", nil, "widgets")
        return nil, errors
    end
    -- the list must be a clean sequence 1..n: a hole or a stray key would drop widgets silently or break the later passes
    local n, top, clean = 0, 0, true
    for key in pairs(list) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
            clean = false
        else
            n = n + 1
            if key > top then
                top = key
            end
        end
    end
    if not clean or n ~= top then
        add("shape", nil, "widgets")
        return nil, errors
    end
    if #list > MAX_WIDGETS then
        add("count", nil, "widgets")
    end

    -- first pass: which ids exist (the first holder of an id keeps it), so any widget may name any other
    local ids, idProblem = {}, {}
    for i, inst in ipairs(list) do
        if type(inst) == "table" then
            local id = inst.id
            if type(id) ~= "string" then
                idProblem[i] = "shape"
            elseif id == "plate" or not validId(id) or ids[id] then
                idProblem[i] = "id"
            else
                ids[id] = i
            end
        end
    end

    -- second pass: every widget in list order
    local compiled, perKind = {}, {}
    for i, inst in ipairs(list) do
        if type(inst) ~= "table" then
            add("shape", nil, "widgets[" .. i .. "]")
        elseif idProblem[i] then
            add(idProblem[i], type(inst.id) == "string" and inst.id or nil, "id")
        else
            local id = inst.id
            local kind = inst.kind
            local spec = type(kind) == "string" and registry.Get(kind) or nil
            if type(kind) ~= "string" then
                add("shape", id, "kind")
            elseif not spec then
                add("kind", id, "kind")
            else
                perKind[kind] = (perKind[kind] or 0) + 1
                if perKind[kind] > (spec.max or 1) then
                    add("count", id, "kind")
                end
                compiled[i] = compileInst(inst, id, spec, kind, ids, function(code, field)
                    add(code, id, field)
                end, registry)
            end
        end
    end

    -- third pass: anchor loops. A fixed widget has one outgoing edge, so a loop is simple; walk the chains in list order
    -- and report each loop once, named after its first member in list order.
    local state = {}
    for i = 1, #list do
        local c = compiled[i]
        if c and c.placement.mode == "fixed" and not state[i] then
            local path, at = {}, i
            while at and not state[at] do
                state[at] = 1
                path[#path + 1] = at
                local node = compiled[at]
                local nextAt = nil
                if node and node.placement.mode == "fixed" and node.relativeTo ~= "plate" and node.relativeTo ~= node.id then
                    nextAt = ids[node.relativeTo]
                end
                at = nextAt
            end
            if at and state[at] == 1 then
                local first, inLoop = nil, false
                for _, p in ipairs(path) do
                    if p == at then
                        inLoop = true
                    end
                    if inLoop and (first == nil or p < first) then
                        first = p
                    end
                end
                add("cycle", compiled[first].id, "relativeTo")
            end
            for _, p in ipairs(path) do
                state[p] = 2
            end
        end
    end

    if #errors > 0 then
        return nil, errors
    end

    -- resolve order: zone widgets per zone by priority then position, then fixed widgets target-first
    local widgets, byId, zones, placed, position = {}, {}, { above = {}, below = {}, left = {}, right = {} }, {}, {}
    for i = 1, #list do
        byId[compiled[i].id] = compiled[i]
        position[compiled[i]] = i
    end
    for _, name in ipairs(ZONES) do
        local group = zones[name]
        for i = 1, #list do
            local p = compiled[i].placement
            if p.mode == "zone" and p.zone == name then
                group[#group + 1] = compiled[i]
            end
        end
        sort(group, function(a, b)
            if a.priority ~= b.priority then
                return a.priority < b.priority
            end
            return position[a] < position[b]
        end)
        for _, c in ipairs(group) do
            widgets[#widgets + 1] = c
            placed[c.id] = true
        end
    end
    local pending = {}
    for i = 1, #list do
        if compiled[i].placement.mode == "fixed" then
            pending[#pending + 1] = compiled[i]
        end
    end
    while #pending > 0 do
        local pick = 1
        for index, c in ipairs(pending) do
            if c.relativeTo == "plate" or placed[c.relativeTo] then
                pick = index
                break
            end
        end
        local c = remove(pending, pick)
        widgets[#widgets + 1] = c
        placed[c.id] = true
    end

    return { id = planId, revision = revision, widgets = widgets, byId = byId, zones = zones, starts = starts }
end

-- ------------------------------------------------------------------------------------------------------------------ arrange

-- The target arrows of the bar (the section "target" of `health`, Widgets/Effects.lua): as large as the bar is high plus 4 (10 to 20),
-- 3 pixels beside it. The pixel unit is the one of the addon (ns.Pixel), read when it is asked.
local ARROW_GAP = 3

function Layout.ArrowSize(h)
    local size = h + 4
    if size < 10 then
        return 10
    elseif size > 20 then
        return 20
    end
    return size
end

local function arrowRoom(h)
    local Pixel = ns.Pixel
    return Layout.ArrowSize(h) + (Pixel and Pixel.px(ARROW_GAP) or ARROW_GAP)
end

-- The room the arrows of the bar take on the left and on the right (0 where none stands).
local function arrowsOf(base, H)
    local o = base and base.options
    local side = o and o.target == true and o.targetArrows
    if not side or side == "none" then
        return 0, 0
    end
    local room = arrowRoom(H)
    return (side == "left" or side == "both") and room or 0, (side == "right" or side == "both") and room or 0
end

function Layout.Arrange(plan, metrics)
    local W, H = metrics.w or 0, metrics.h or 0
    local sizes, off, snap = metrics.sizes or {}, metrics.off or {}, metrics.snap
    local rects = {}
    local plate = { x = 0, y = 0, w = W, h = H }
    -- (metrics.liftAbove: the second line of a name that stands at a fixed place above the bar)
    local cursor = { above = plan.starts.above + (metrics.liftAbove or 0), below = plan.starts.below, left = plan.starts.left,
        right = plan.starts.right }

    -- the base `health` instance (the one NP.SetBase takes the size from: the first one, when it is shown) always fills the base
    -- surface, whatever its placement says; metrics.w / h already are the clamped base size. It never moves a zone cursor.
    local base
    for _, inst in ipairs(plan.widgets) do
        if inst.kind == "health" then
            if inst.enabled and inst.visible then
                base = inst
            end
            break
        end
    end
    -- the zones beside the bar start behind its target arrows
    -- (and behind the body a style puts round the bar: metrics.roomRight, see the end of this function)
    local arrowL, arrowR = arrowsOf(base, H)
    local roomL, roomR = metrics.roomLeft or 0, metrics.roomRight or 0
    cursor.left, cursor.right = cursor.left + roomL + arrowL, cursor.right + roomR + arrowR

    for _, inst in ipairs(plan.widgets) do
        local size = sizes[inst.id]
        local w = (size and size.w) or inst.width or 0
        local h = (size and size.h) or inst.height or 0
        local shown = inst.enabled and inst.visible and not off[inst.id]
        local x, y
        local pl = inst.placement
        if inst == base then
            x, y, w, h = 0, 0, W, H
            if snap then
                x, y, w, h = snap(x), snap(y), snap(w), snap(h)
            end
        elseif pl.mode == "zone" then
            local zone = pl.zone
            local gap = shown and pl.gap or 0
            local c = cursor[zone]
            -- main axis: a widget that is not shown sits at the cursor with no extent and no gap
            if zone == "above" then
                if not shown then h = 0 end
                y = H + c + gap
            elseif zone == "below" then
                if not shown then h = 0 end
                y = -(c + gap) - h
            elseif zone == "right" then
                if not shown then w = 0 end
                x = W + c + gap
            else
                if not shown then w = 0 end
                x = -(c + gap) - w
            end
            -- cross axis
            if zone == "above" or zone == "below" then
                x = (pl.align == "center" and (W - w) / 2) or (pl.align == "end" and (W - w)) or 0
                x = x + pl.offset
            else
                y = (pl.align == "center" and (H - h) / 2) or (pl.align == "end" and (H - h)) or 0
                y = y + pl.offset
            end
            if snap then
                x, y, w, h = snap(x), snap(y), snap(w), snap(h)
            end
            if shown then
                if zone == "above" then
                    cursor.above = y + h - H
                elseif zone == "below" then
                    cursor.below = -y
                elseif zone == "right" then
                    cursor.right = x + w - W
                else
                    cursor.left = -x
                end
            end
        else
            local target = inst.relativeTo == "plate" and plate or rects[inst.relativeTo]
            local ax = target.x + FX[inst.relativePoint] * target.w + inst.x
            local ay = target.y + FY[inst.relativePoint] * target.h + inst.y
            x = ax - FX[inst.point] * w
            y = ay - FY[inst.point] * h
            if snap then
                x, y, w, h = snap(x), snap(y), snap(w), snap(h)
            end
        end
        rects[inst.id] = { x = x, y = y, w = w, h = h, shown = shown and true or false }
    end

    -- the room behind the last part of the right row (the number of the DoT forecast): metrics.tailRight wide, no gap; tailX is its
    -- left edge counted from the left edge of the bar, and only the visible box grows by it
    local tail = metrics.tailRight or 0
    metrics.tailX = W + cursor.right

    local boxes = {}
    for _, box in ipairs(BOXES) do
        boxes[box] = { l = 0, r = 0, t = 0, b = 0 }
    end
    if tail > 0 and boxes.visual then
        boxes.visual.r = max(boxes.visual.r, cursor.right + tail)
    end
    -- the arrows (and what the zone start keeps free before them) count in the visible box
    if arrowL > 0 or roomL > 0 then
        boxes.visual.l = max(boxes.visual.l, plan.starts.left + roomL + arrowL)
    end
    if arrowR > 0 or roomR > 0 then
        boxes.visual.r = max(boxes.visual.r, plan.starts.right + roomR + arrowR)
    end
    for _, inst in ipairs(plan.widgets) do
        local rect = rects[inst.id]
        if rect.shown then
            local l, r, t, b = -rect.x, rect.x + rect.w - W, rect.y + rect.h - H, -rect.y
            for _, box in ipairs(BOXES) do
                local target, mode = boxes[box], inst.bounds[box]
                if mode == "xy" or mode == "x" then
                    target.l, target.r = max(target.l, l), max(target.r, r)
                end
                if mode == "xy" or mode == "y" then
                    target.t, target.b = max(target.t, t), max(target.b, b)
                end
                local reserve = inst.reserve[box]
                if reserve then
                    for _, side in ipairs(SIDES) do
                        target[side] = max(target[side], reserve[side])
                    end
                end
            end
        end
    end
    -- the body of a style (PlateStyle.lua) follows the rects above the bar and takes room right of it: when that room is another one
    -- than this pass used, the layout runs once more with it (the rects above the bar do not depend on it)
    if not metrics.rooming and NP.PlateStyle then
        local room, left = NP.PlateStyle.Room(plan, base, rects, W, H, metrics.detail)
        if room ~= roomR or left ~= roomL then
            metrics.roomRight, metrics.roomLeft, metrics.rooming = room > 0 and room or nil, left > 0 and left or nil, true
            rects, boxes = Layout.Arrange(plan, metrics)
            metrics.rooming = nil
        end
    end
    return rects, boxes
end

-- ------------------------------------------------------------------------------------------------------------------ anchor

-- Point pair per zone and alignment: the point of the widget and the point of the plate it hangs on.
local ZONE_ANCHOR = {
    above = { start = { "BOTTOMLEFT", "TOPLEFT" }, center = { "BOTTOM", "TOP" }, ["end"] = { "BOTTOMRIGHT", "TOPRIGHT" } },
    below = { start = { "TOPLEFT", "BOTTOMLEFT" }, center = { "TOP", "BOTTOM" }, ["end"] = { "TOPRIGHT", "BOTTOMRIGHT" } },
    left = { start = { "BOTTOMRIGHT", "BOTTOMLEFT" }, center = { "RIGHT", "LEFT" }, ["end"] = { "TOPRIGHT", "TOPLEFT" } },
    right = { start = { "BOTTOMLEFT", "BOTTOMRIGHT" }, center = { "LEFT", "RIGHT" }, ["end"] = { "TOPLEFT", "TOPRIGHT" } },
}

-- The SetPoint arguments (point, relativePoint, x, y) that put a compiled instance at its rect, always relative to the plate,
-- so every design is placed by the same rule. No table is allocated.
function Layout.Anchor(inst, rect, metrics)
    local point, relativePoint
    local pl = inst.placement
    if pl.mode == "zone" then
        local pair = ZONE_ANCHOR[pl.zone][pl.align]
        point, relativePoint = pair[1], pair[2]
    elseif inst.relativeTo == "plate" then
        point, relativePoint = inst.point, inst.relativePoint
    else
        point, relativePoint = inst.point, "BOTTOMLEFT"
    end
    local x = rect.x + FX[point] * rect.w - FX[relativePoint] * (metrics.w or 0)
    local y = rect.y + FY[point] * rect.h - FY[relativePoint] * (metrics.h or 0)
    return point, relativePoint, x, y
end
