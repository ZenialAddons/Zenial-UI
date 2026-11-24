local ADDON, ns = ...

local NP = ns.NP

local type, pairs, ipairs, tostring = type, pairs, ipairs, tostring
local floor, min, max, abs = math.floor, math.min, math.max, math.abs
local huge = math.huge
local insert, remove = table.insert, table.remove

-- The draft of ONE design for the visual designer: a private copy with editing operations, checks, undo / redo and the geometry a
-- canvas needs. Pure: no frame, no event, no client call, no write to the profile (the player saves with NP.PutDesign). Nothing here
-- changes a table that was given in or handed out: every operation builds a NEW design (unchanged parts are shared, a changed part is
-- a new table) and pushes one history step; a refused operation changes nothing and pushes nothing.
--   local draft = NP.Draft.Open(design [, { clock = fn, limit = 100 }])    nil, "design" when it is no design
--   draft.design        the current design (plain tables, read only: never change it, the operations replace it)
--   draft:Design()      a copy of the current design (what NP.PutDesign takes); draft:Dirty()
--   draft:Plan()        the compiled plan of the current design, or nil, errors
--   draft:Check()       ok, problems                       problems = { { key, part, field } ... }
--   draft:Arrange(metrics)   rects, boxes | nil, errors    pure Compile + Arrange; metrics = { w, h, sizes, off } (all optional)
--   draft:SetMetrics(sizes, off)   what the plate measured (aura rows) and which parts are off on this plate; drops the cached rects
-- Operations return ok, problem (Add and Duplicate: id | nil, problem); the last argument of every one is an optional coalescing key:
--   Move Resize ResizeBase Shift Nudge SetAnchor ToZone ToFixed SetZoneField SetEnabled SetVisible SetOption ResetPart Add Remove Duplicate Rename
--   SetZoneStart; history: Undo Redo CanUndo CanRedo Count ClearHistory.
--   draft:Checkpoint()  token    the current design AND the whole history state (undo list, redo list, the merge state of the last
--                                step) as a token; the token shares no table with the draft, later operations cannot change it
--   draft:Restore(token)  ok     puts design and history back exactly as the token holds them (a later Undo / Redo / merge behaves as
--                                it did then); false and no change for a token that is none or comes from another draft
--   draft:Groups()   the parts by place: { { key = bar | above | below | left | right | free, ids = { id ... } } ... }
-- Coordinates are plate units, origin at the bottom-left of the base surface (the `health` part), y upwards: what Arrange returns.
-- Problems: the keys of the layout engine's errors (shape range id kind count zone point self target cycle options) and part (no such
-- part), value (not allowed), unknown (no such setting), base (the health bar is the base surface), content (size follows content),
-- single (the part exists once, or the kind is at its maximum), align (no such alignment), placement (not in a zone), broken (the design does not compile now), name, design, large, invalid.
local Draft = {}
NP.Draft = Draft

local MAX_WIDGETS = 64
local LIMIT = 2000 -- fixed offsets, gaps, offsets and zone starts of the engine
local SIZE_LIMIT = 1000
local MIN_BASE_W, MIN_BASE_H = 20, 2 -- NP.SetBase
local COALESCE_SECONDS = 1
local HISTORY_LIMIT = 100
local ZONES = { above = true, below = true, left = true, right = true }
local ALIGNS = { start = true, center = true, ["end"] = true }
local TEXT_KINDS = { name = true, level = true, healthText = true } -- the frame applies the width only
local CONTENT_KINDS = { auras = true } -- the size comes from measuring the rows

-- Share of the width / height at which each anchor point sits (y counts upwards): the engine's, y upward.
local FX = { LEFT = 0, TOPLEFT = 0, BOTTOMLEFT = 0, TOP = 0.5, CENTER = 0.5, BOTTOM = 0.5, RIGHT = 1, TOPRIGHT = 1, BOTTOMRIGHT = 1 }
local FY = { BOTTOM = 0, BOTTOMLEFT = 0, BOTTOMRIGHT = 0, LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5, TOP = 1, TOPLEFT = 1, TOPRIGHT = 1 }
Draft.POINTS = { "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" }
Draft.ZONES = { "above", "below", "left", "right" }
Draft.ALIGNS = { "start", "center", "end" }
Draft.TEXT_KINDS, Draft.CONTENT_KINDS = TEXT_KINDS, CONTENT_KINDS

local function finite(v)
    return type(v) == "number" and v == v and v ~= huge and v ~= -huge
end

local function round3(v)
    return floor(v * 1000 + 0.5) / 1000
end

local function clamp(v, lo, hi)
    return v < lo and lo or (v > hi and hi or v)
end

local function copy(v)
    return NP.DeepCopy(v)
end

local function equal(a, b)
    return NP.DeepEqual(a, b)
end

-- ------------------------------------------------------------------------------------------------------------------ geometry

-- The offset (x, y) of a fixed placement that puts `rect` where it is, for the part's `point` on the target's `relativePoint`.
-- rect and target are { x, y, w, h } in plate units; the formula is the engine's, solved for x and y.
function Draft.OffsetOf(rect, target, point, relativePoint)
    return rect.x + FX[point] * rect.w - (target.x + FX[relativePoint] * target.w),
        rect.y + FY[point] * rect.h - (target.y + FY[relativePoint] * target.h)
end

-- The rect a fixed placement gives (the engine's formula).
function Draft.RectOf(target, point, relativePoint, x, y, w, h)
    local ax = target.x + FX[relativePoint] * target.w + x
    local ay = target.y + FY[relativePoint] * target.h + y
    return { x = ax - FX[point] * w, y = ay - FY[point] * h, w = w, h = h }
end

-- Share of the width and height at which an anchor point sits (nil for a name that is no point).
function Draft.Share(point)
    return FX[point], FY[point]
end

-- Which of the nine points of `target` is nearest to the centre of `rect` (the same thirds the HUD editor uses; the nearest anchor
-- of a part that was dragged somewhere).
function Draft.NearestPoint(rect, target)
    local Geo = ns.Editor and ns.Editor.Geo
    if not Geo then
        return "BOTTOMLEFT"
    end
    local env = { W = target.w, H = target.h, CW = target.w }
    return Geo.nearestPoint("screen", rect.x - target.x, rect.y - target.y, rect.w, rect.h, env)
end

-- Lines a moving part snaps to: the edges and the centre of the base surface (0, W/2, W and 0, H/2, H) and the edges and centres of
-- the shown parts. `rects` = the rects of the draft (id -> { x, y, w, h, shown }), `except` = the moving part (or nil).
local function lines(rects, except, base)
    local Geo = ns.Editor and ns.Editor.Geo
    if not Geo then
        return nil
    end
    local list = {}
    for id, r in pairs(rects) do
        if id ~= except and r.shown and r.w > 0 and r.h > 0 then
            list[#list + 1] = { id = id, l = r.x, b = r.y, r = r.x + r.w, t = r.y + r.h }
        end
    end
    table.sort(list, function(a, b)
        return a.id < b.id
    end)
    local env = { W = base.w, H = base.h, CW = base.w }
    local tx, ty = Geo.targets(env, list)
    return tx, ty, Geo
end

local function baseOfRects(rects, opts)
    if opts and opts.base then
        return opts.base
    end
    local r = rects.health
    return { w = r and r.w or 120, h = r and r.h or 12 }
end

-- Snaps a moving rect against the base surface and the other shown parts. `opts` = { threshold = plate units (default 6), grid =
-- spacing | nil, base = { w, h } (default: the health part) }.
-- Returns dx, dy (what to add to rect.x, rect.y; 0 without a hit) and the lists of x and y lines that now coincide (nil without a hit).
function Draft.Snap(rects, except, rect, opts)
    opts = opts or {}
    local tx, ty, Geo = lines(rects, except, baseOfRects(rects, opts))
    if not tx then
        return 0, 0, nil, nil
    end
    return Geo.snapRect(rect.x, rect.y, rect.w, rect.h, tx, ty, opts.grid, opts.threshold)
end

-- Snaps the top and right edge of a rect that is being resized (the bottom left corner stays). Returns w, h (snapped) and the guide
-- lists like Draft.Snap.
function Draft.SnapSize(rects, except, rect, opts)
    opts = opts or {}
    local tx, ty, Geo = lines(rects, except, baseOfRects(rects, opts))
    if not tx then
        return rect.w, rect.h, nil, nil
    end
    local dx, gx = Geo.snapAxis({ rect.x + rect.w }, tx, opts.grid, opts.threshold)
    local dy, gy = Geo.snapAxis({ rect.y + rect.h }, ty, opts.grid, opts.threshold)
    return max(0, rect.w + dx), max(0, rect.h + dy), gx, gy
end

-- ------------------------------------------------------------------------------------------------------------------ sparse parts

local function kindDefault(spec)
    local d = spec and spec.defaults or {}
    return d
end

-- A placement as the engine reads it, for comparing: nil when it is no table.
local function normalPlacement(pl)
    if type(pl) ~= "table" then
        return nil
    end
    if pl.mode == "zone" then
        return { mode = "zone", zone = pl.zone, gap = pl.gap or 0, offset = pl.offset or 0, align = pl.align or "start" }
    end
    return { mode = "fixed" }
end

local function normalBounds(b)
    local out = {}
    for _, box in ipairs({ "hit", "stack", "visual" }) do
        if type(b) == "table" and b[box] then
            out[box] = b[box]
        end
    end
    return out
end

-- A complete zone placement without the fields that only repeat the engine's defaults (gap 0, offset 0, align start).
local function zonePlacement(zone, gap, offset, align)
    local pl = { mode = "zone", zone = zone }
    if gap ~= 0 then
        pl.gap = gap
    end
    if offset ~= 0 then
        pl.offset = offset
    end
    if align ~= "start" then
        pl.align = align
    end
    return pl
end

-- The part without any field that equals what the engine takes by itself (the kind's default or the engine's default). The result
-- holds the same part as the input; only the way it is written is shorter. Fields of the other placement mode are dropped.
local function sparse(inst)
    local spec = NP.Widgets.Get(inst.kind)
    local d = kindDefault(spec)
    local out = {}
    for key, value in pairs(inst) do
        out[key] = value
    end
    if out.enabled == true then
        out.enabled = nil
    end
    if out.visible == true then
        out.visible = nil
    end
    if out.width ~= nil and out.width == d.width then
        out.width = nil
    end
    if out.height ~= nil and out.height == d.height then
        out.height = nil
    end
    if out.layer ~= nil and out.layer == (d.layer or 0) then
        out.layer = nil
    end
    if out.priority == 0 then
        out.priority = nil
    end
    local kindPlacement = normalPlacement(d.placement or { mode = "fixed" })
    if out.placement ~= nil and equal(normalPlacement(out.placement), kindPlacement) then
        out.placement = nil
    end
    local mode = (out.placement and normalPlacement(out.placement) or kindPlacement).mode
    if mode == "zone" then
        out.point, out.relativePoint, out.relativeTo, out.x, out.y = nil, nil, nil, nil, nil
    else
        if out.point == "BOTTOMLEFT" then
            out.point = nil
        end
        if out.relativePoint == "TOPLEFT" then
            out.relativePoint = nil
        end
        if out.relativeTo == "plate" then
            out.relativeTo = nil
        end
        if out.x == 0 then
            out.x = nil
        end
        if out.y == 0 then
            out.y = nil
        end
    end
    if out.bounds ~= nil and equal(normalBounds(out.bounds), normalBounds(d.bounds or { visual = "xy", stack = "xy" })) then
        out.bounds = nil
    end
    if type(out.reserve) == "table" and next(out.reserve) == nil then
        out.reserve = nil
    end
    if type(out.options) == "table" then
        local schema = spec and spec.schema or {}
        local options = {}
        for key, value in pairs(out.options) do
            local def = schema[key]
            local isDefault = false
            if def and def.type == "list" then
                isDefault = type(value) == "table" and #value == 0
            elseif def and def.type ~= "color" then
                isDefault = def.default == value
            end
            if not isDefault then
                options[key] = value
            end
        end
        out.options = next(options) ~= nil and options or nil
    end
    return out
end

-- ------------------------------------------------------------------------------------------------------------------ analysis

local function sigOf(e)
    return tostring(e.code) .. "|" .. tostring(e.widget) .. "|" .. tostring(e.field)
end

-- Compile once per design table: the plan, or the errors. `sig` is the set of errors (to tell old problems from new ones).
local function analyse(design)
    local plan, errors = NP.Layout.Compile(design)
    local sig = {}
    for i = 1, #(errors or {}) do
        sig[sigOf(errors[i])] = true
    end
    return { design = design, plan = plan, errors = errors or {}, sig = sig }
end

-- The size of the base surface of a plan: the first `health` part when it is on (at least 20 x 2), else the fallback.
local function baseOf(plan, fallbackW, fallbackH)
    local list = plan.widgets
    for i = 1, #list do
        local inst = list[i]
        if inst.kind == "health" then
            if inst.enabled and inst.visible then
                return max(inst.width or 0, MIN_BASE_W), max(inst.height or 0, MIN_BASE_H)
            end
            break
        end
    end
    return fallbackW, fallbackH
end

local function metricsOf(self, plan, given)
    local w, h = baseOf(plan, self.fallbackW, self.fallbackH)
    local m = { w = w, h = h, sizes = self.sizes, off = self.off }
    if given then
        m.w, m.h = given.w or w, given.h or h
        m.sizes, m.off = given.sizes or self.sizes, given.off or self.off
    end
    return m
end

local function current(self)
    local a = self.analysis
    if not a or a.design ~= self.design then
        a = analyse(self.design)
        self.analysis = a
    end
    return a
end

-- The rects of the current design for the draft's own metrics, or nil.
local function geometry(self)
    local a = current(self)
    if not a.plan then
        return nil
    end
    if not a.rects or a.stamp ~= self.stamp then
        a.rects, a.boxes = NP.Layout.Arrange(a.plan, metricsOf(self, a.plan))
        a.stamp = self.stamp
    end
    return a
end

local function find(design, id)
    if type(id) ~= "string" then
        return nil
    end
    for i, inst in ipairs(design.widgets) do
        if type(inst) == "table" and inst.id == id then
            return inst, i
        end
    end
    return nil
end

-- A new design with the part at `index` replaced (inst nil: removed; index one past the end: appended; `after`: inserted behind).
local function withPart(design, index, inst, insertAfter)
    local list = {}
    for i, w in ipairs(design.widgets) do
        list[i] = w
    end
    if inst == nil then
        remove(list, index)
    elseif insertAfter then
        insert(list, index + 1, inst)
    else
        list[index] = inst
    end
    local out = {}
    for key, value in pairs(design) do
        out[key] = value
    end
    out.widgets = list
    return out
end

-- The candidate may only bring problems the current design already had; the first new one is the refusal.
local function accept(self, candidate)
    local a = analyse(candidate)
    if #a.errors > 0 then
        local cur = current(self)
        for i = 1, #a.errors do
            if not cur.sig[sigOf(a.errors[i])] then
                return nil, a.errors[i].code
            end
        end
    end
    return a
end

-- ------------------------------------------------------------------------------------------------------------------ history

local function commit(self, candidate, key)
    local a, why = accept(self, candidate)
    if not a then
        return false, why
    end
    if equal(candidate, self.design) then
        return true
    end
    local before = self.design
    local now = self.clock()
    local last = self.undo[#self.undo]
    for i = #self.redo, 1, -1 do
        self.redo[i] = nil
    end
    if key and last and last.key == key and now - last.time <= COALESCE_SECONDS then
        last.after, last.time = candidate, now
        if equal(last.before, last.after) then
            self.undo[#self.undo] = nil
        end
    else
        self.undo[#self.undo + 1] = { before = before, after = candidate, key = key, time = now }
        if #self.undo > self.limit then
            remove(self.undo, 1)
        end
    end
    self.design = candidate
    self.analysis = a
    return true
end

-- ------------------------------------------------------------------------------------------------------------------ the draft

local Class = {}
Class.__index = Class

function Draft.Open(design, opts)
    if type(design) ~= "table" or type(design.widgets) ~= "table" then
        return nil, "design"
    end
    opts = type(opts) == "table" and opts or {}
    local copyOf = copy(design)
    return setmetatable({
        design = copyOf,
        original = copy(design),
        undo = {},
        redo = {},
        limit = type(opts.limit) == "number" and opts.limit >= 1 and opts.limit or HISTORY_LIMIT,
        clock = type(opts.clock) == "function" and opts.clock or function()
            return 0
        end,
        sizes = {},
        off = {},
        stamp = 0,
        fallbackW = 120,
        fallbackH = 12,
    }, Class)
end

function Class:Design()
    return copy(self.design)
end

function Class:Dirty()
    return not equal(self.design, self.original)
end

function Class:Plan()
    local a = current(self)
    return a.plan, a.errors
end

-- What the plate measured: sizes[id] = { w, h } for parts whose size comes from content, off[id] = true for a part that is off on
-- this plate. Nothing is stored in the design.
function Class:SetMetrics(sizes, off)
    self.sizes, self.off = copy(sizes or {}), copy(off or {})
    self.stamp = self.stamp + 1
end

function Class:Arrange(metrics)
    local a = current(self)
    if not a.plan then
        return nil, a.errors
    end
    if metrics == nil then
        local g = geometry(self)
        return g.rects, g.boxes
    end
    return NP.Layout.Arrange(a.plan, metricsOf(self, a.plan, metrics))
end

-- Does the design hold together? ok, problems: the engine's errors as { key, part, field }, `large` (the book would cut it), `invalid`.
function Class:Check()
    local a = current(self)
    local problems = {}
    for i = 1, #a.errors do
        local e = a.errors[i]
        problems[#problems + 1] = { key = e.code, part = e.widget, field = e.field }
    end
    if not a.cut then
        local _, why = NP.ReduceDesign(copy(self.design))
        a.cut = why or true
    end
    if a.cut ~= true then
        problems[#problems + 1] = { key = a.cut }
    end
    return #problems == 0, problems
end

-- History ------------------------------------------------------------------------------------------------------------------------

function Class:CanUndo()
    return #self.undo > 0
end

function Class:CanRedo()
    return #self.redo > 0
end

function Class:Count()
    return #self.undo, #self.redo
end

function Class:ClearHistory()
    self.undo, self.redo = {}, {}
end

-- A merging step is changed in place by commit (after, time), so the steps are copied; the designs inside are never changed.
local function copySteps(list)
    local out = {}
    for i = 1, #list do
        local step = list[i]
        out[i] = { before = step.before, after = step.after, key = step.key, time = step.time }
    end
    return out
end

function Class:Checkpoint()
    return { owner = self, design = self.design, undo = copySteps(self.undo), redo = copySteps(self.redo) }
end

function Class:Restore(token)
    if type(token) ~= "table" or token.owner ~= self or type(token.undo) ~= "table" or type(token.redo) ~= "table" then
        return false
    end
    self.design = token.design
    self.undo, self.redo = copySteps(token.undo), copySteps(token.redo)
    return true
end

function Class:Undo()
    local step = remove(self.undo)
    if not step then
        return false
    end
    self.redo[#self.redo + 1] = step
    self.design = step.before
    return true
end

function Class:Redo()
    local step = remove(self.redo)
    if not step then
        return false
    end
    self.undo[#self.undo + 1] = step
    self.design = step.after
    return true
end

-- Operations ---------------------------------------------------------------------------------------------------------------------

-- Common start of the operations on a part: the part, its index, the compiled part and the rects, or nil + a problem.
local function target(self, id, needGeometry)
    local inst, index = find(self.design, id)
    if not inst then
        return nil, "part"
    end
    if needGeometry then
        local g = geometry(self)
        if not g then
            return nil, "broken"
        end
        return inst, index, g.plan.byId[id], g.rects, g.plan
    end
    return inst, index
end

local function replace(self, index, inst, key)
    return commit(self, withPart(self.design, index, sparse(inst)), key)
end

-- The part as a fixed one at `rect`: complete fixed placement fields relative to `relativeTo` (plate or a part id).
local function fixAt(new, rects, W, H, point, relativePoint, relativeTo, rect)
    local t = relativeTo == "plate" and { x = 0, y = 0, w = W, h = H } or rects[relativeTo]
    local x, y = Draft.OffsetOf(rect, t, point, relativePoint)
    new.placement = { mode = "fixed" }
    new.point, new.relativePoint, new.relativeTo = point, relativePoint, relativeTo
    new.x, new.y = clamp(round3(x), -LIMIT, LIMIT), clamp(round3(y), -LIMIT, LIMIT)
end

-- The rects with the part `id` forced shown: a zone part that is not shown (disabled, invisible, off on this plate) collapses in the
-- arrangement, but a fixed offset has to be worked out for the place it takes when it is shown again.
local function rectsAsShown(self, g, id)
    local c = g.plan.byId[id]
    if g.rects[id].shown or c.placement.mode ~= "zone" then
        return g.rects
    end
    local forced = {}
    for key, value in pairs(c) do
        forced[key] = value
    end
    forced.enabled, forced.visible = true, true
    local widgets = {}
    for i, inst in ipairs(g.plan.widgets) do
        widgets[i] = inst == c and forced or inst
    end
    local plan = {}
    for key, value in pairs(g.plan) do
        plan[key] = value
    end
    plan.widgets = widgets
    local m = metricsOf(self, plan)
    local off = {}
    for key, value in pairs(m.off) do
        off[key] = value
    end
    off[id] = nil
    m.off = off
    return (NP.Layout.Arrange(plan, m))
end

-- The base surface of the current arrangement.
local function surface(self, g)
    local w, h = baseOf(g.plan, self.fallbackW, self.fallbackH)
    return w, h
end

-- Puts the part's rect at (x, y) (its lower left corner, plate units). A part of a zone becomes a fixed one on the plate.
function Class:Move(id, x, y, key)
    local inst, index, c, rects = target(self, id, true)
    if not inst then
        return false, index
    end
    if inst.kind == "health" then
        return false, "base"
    end
    if not finite(x) or not finite(y) then
        return false, "value"
    end
    local g = geometry(self)
    local W, H = surface(self, g)
    local new = copy(inst)
    local point, relativePoint, relativeTo
    if c.placement.mode == "zone" then
        point, relativePoint, relativeTo = "BOTTOMLEFT", "BOTTOMLEFT", "plate"
    else
        point, relativePoint, relativeTo = c.point, c.relativePoint, c.relativeTo
    end
    local r = rects[id]
    if c.placement.mode == "zone" then
        r = rectsAsShown(self, geometry(self), id)[id]
    end
    fixAt(new, rects, W, H, point, relativePoint, relativeTo, { x = x, y = y, w = r.w, h = r.h })
    return replace(self, index, new, key)
end

function Class:Nudge(id, dx, dy, key)
    if not finite(dx) or not finite(dy) then
        return false, "value"
    end
    local inst, index, _, rects = target(self, id, true)
    if not inst then
        return false, index
    end
    local r = rects[id]
    return self:Move(id, r.x + dx, r.y + dy, key or ("nudge:" .. id))
end

-- Sets the size of a part. health: the size of the base surface (at least 20 x 2); a part whose size comes from content (auras)
-- refuses; the text parts (name, level, healthText) take the width only. nil leaves a side as it is. Numbers are put into the
-- engine's range.
function Class:Resize(id, w, h, key)
    local inst, index = target(self, id)
    if not inst then
        return false, index
    end
    if CONTENT_KINDS[inst.kind] then
        return false, "content"
    end
    if (w ~= nil and not finite(w)) or (h ~= nil and not finite(h)) then
        return false, "value"
    end
    local base = inst.kind == "health"
    local new = copy(inst)
    if w ~= nil then
        new.width = clamp(round3(w), base and MIN_BASE_W or 0, SIZE_LIMIT)
    end
    if h ~= nil and not TEXT_KINDS[inst.kind] then
        new.height = clamp(round3(h), base and MIN_BASE_H or 0, SIZE_LIMIT)
    end
    return replace(self, index, new, key)
end

-- The first health part of the design (the bar): its index, the part and the compiled part, or nil.
local function barOf(self)
    local a = current(self)
    if not a.plan then
        return nil
    end
    for i, inst in ipairs(self.design.widgets) do
        if type(inst) == "table" and inst.kind == "health" then
            return i, inst, a.plan.byId[inst.id], a.plan
        end
    end
    return nil
end

-- Sets the size of the bar and takes along what was tied to the old size (see the rules below); one history step.
--   1. a part (not the content-sized ones) as wide as the bar gets the new width; a name as wide as the bar minus the level too
--   2. a fixed part on the bar of the bar's size (or one unit out on every side) gets the new size (or one unit out)
--   3. a fixed part on the bar that spans the bar (same y and height as the bar's rect) gets the new height
--   4. the aura row: rowWidth, and perRow when it was what the old width gave
--   5. the dot forecast of the bar's height gets the new height
-- A part with a size of its own stays as it is. Sizes are the effective ones (the part's field, or the kind's default).
function Class:ResizeBase(w, h, key)
    if (w ~= nil and not finite(w)) or (h ~= nil and not finite(h)) then
        return false, "value"
    end
    local index, bar, cbar, plan = barOf(self)
    if not index then
        return false, current(self).plan and "part" or "broken"
    end
    local oldW, oldH = cbar.width, cbar.height
    local rects = geometry(self).rects
    local barRect = rects[bar.id]
    local newW = w ~= nil and clamp(round3(w), MIN_BASE_W, SIZE_LIMIT) or oldW
    local newH = h ~= nil and clamp(round3(h), MIN_BASE_H, SIZE_LIMIT) or oldH
    local list, changed = {}, false
    for i, inst in ipairs(self.design.widgets) do
        local out = inst
        if type(inst) == "table" and inst.id ~= bar.id then
            local c = plan.byId[inst.id]
            local new = copy(inst)
            local width, height = c.width, c.height
            local tied = c.placement.mode == "fixed" and c.relativeTo == bar.id
            local wNew, hNew
            if tied and width == oldW and height == oldH then
                wNew, hNew = newW, newH
            elseif tied and width == oldW + 2 and height == oldH + 2 then
                wNew, hNew = newW + 2, newH + 2
            else
                if not CONTENT_KINDS[inst.kind] then
                    if width == oldW then
                        wNew = newW
                    elseif inst.kind == "name" and width == oldW - 28 then
                        wNew = max(newW - 28, 0)
                    end
                end
                local r = rects[inst.id]
                local spans = tied and r and barRect and abs(r.y - barRect.y) < 0.001 and abs(r.h - barRect.h) < 0.001
                if (spans or inst.kind == "dotForecast") and height == oldH then
                    hNew = newH
                end
            end
            if wNew ~= nil and wNew ~= width then
                new.width = clamp(wNew, 0, SIZE_LIMIT)
            end
            if hNew ~= nil and hNew ~= height then
                new.height = clamp(hNew, 0, SIZE_LIMIT)
            end
            if inst.kind == "auras" then
                local spec = NP.Widgets.Get("auras")
                local schema = spec and spec.schema or {}
                local o = type(inst.options) == "table" and inst.options or {}
                local function eff(key2)
                    if o[key2] ~= nil then
                        return o[key2]
                    end
                    return schema[key2] and schema[key2].default
                end
                if eff("rowWidth") == oldW then
                    local size = eff("size")
                    local rows = eff("perRow") == floor(oldW / (size + 2))
                    new.options = copy(o)
                    local rowWidth = clamp(newW, schema.rowWidth.min, schema.rowWidth.max)
                    new.options.rowWidth = rowWidth
                    if rows then
                        new.options.perRow = clamp(floor(rowWidth / (size + 2)), schema.perRow.min, schema.perRow.max)
                    end
                end
            end
            if not equal(new, inst) then
                out = sparse(new)
                changed = true
            end
        elseif i == index and (newW ~= oldW or newH ~= oldH) then
            local new = copy(inst)
            new.width, new.height = newW, newH
            out = sparse(new)
            changed = true
        end
        list[i] = out
    end
    local candidate = {}
    for k, v in pairs(self.design) do
        candidate[k] = v
    end
    candidate.widgets = list
    if not changed then
        candidate = self.design
    end
    return commit(self, candidate, key)
end

-- The parts by place: { { key = group, ids = { id ... } } ... } in the fixed order bar, above, below, left, right, free. bar = the
-- health part, then the fixed parts on it of its size or two larger (effects, outlines); above .. right = the parts of that row
-- from the one nearest to the bar outwards; free = every other fixed part. Every part is in exactly one group, disabled and
-- invisible ones too. A design that does not compile has no rows: every part but the bar is free.
function Class:Groups()
    local groups = {}
    for i, key in ipairs({ "bar", "above", "below", "left", "right", "free" }) do
        groups[i] = { key = key, ids = {} }
    end
    local a = current(self)
    local plan = a.plan
    local _, bar, cbar = barOf(self)
    local used = {}
    if bar then
        groups[1].ids[1] = bar.id
        used[bar.id] = true
    end
    if plan then
        for i, name in ipairs(Draft.ZONES) do
            for _, c in ipairs(plan.zones[name]) do
                if not used[c.id] then
                    local ids = groups[i + 1].ids
                    ids[#ids + 1] = c.id
                    used[c.id] = true
                end
            end
        end
    end
    for _, inst in ipairs(self.design.widgets) do
        if type(inst) == "table" and type(inst.id) == "string" and not used[inst.id] then
            local c = plan and plan.byId[inst.id]
            local onBar = c and cbar and c.placement.mode == "fixed" and c.relativeTo == bar.id
                and ((c.width == cbar.width and c.height == cbar.height) or (c.width == cbar.width + 2 and c.height == cbar.height + 2))
            local ids = groups[onBar and 1 or 6].ids
            ids[#ids + 1] = inst.id
            used[inst.id] = true
        end
    end
    return groups
end

-- Moves a part of a row one place towards the bar (delta -1) or away from it (1) and writes the order of the whole row as the
-- priorities 10, 20, 30 ...; one history step.
function Class:Shift(id, delta, key)
    local inst = find(self.design, id)
    if not inst then
        return false, "part"
    end
    local a = current(self)
    if not a.plan then
        return false, "broken"
    end
    local c = a.plan.byId[id]
    if c.placement.mode ~= "zone" or inst.kind == "health" then
        return false, "placement"
    end
    if delta ~= -1 and delta ~= 1 then
        return false, "value"
    end
    local row
    for i, name in ipairs(Draft.ZONES) do
        if name == c.placement.zone then
            row = self:Groups()[i + 1].ids
        end
    end
    local at
    for i, rid in ipairs(row) do
        if rid == id then
            at = i
        end
    end
    local other = row[at + delta]
    if not other then
        return false, "value"
    end
    row[at], row[at + delta] = other, id
    local order = {}
    for i, rid in ipairs(row) do
        order[rid] = i * 10
    end
    local list = {}
    for i, w in ipairs(self.design.widgets) do
        local p = type(w) == "table" and order[w.id]
        if p then
            local new = copy(w)
            new.priority = p
            w = sparse(new)
        end
        list[i] = w
    end
    local candidate = {}
    for k, v in pairs(self.design) do
        candidate[k] = v
    end
    candidate.widgets = list
    return commit(self, candidate, key)
end

-- Hangs the part on `relativeTo` ("plate" or a part) at `point` / `relativePoint` and keeps its place on the plate (x and y are
-- worked out). A part of a zone becomes a fixed one. Refuses itself and every loop.
function Class:SetAnchor(id, point, relativePoint, relativeTo, key)
    local inst, index, c, rects, plan = target(self, id, true)
    if not inst then
        return false, index
    end
    if inst.kind == "health" then
        return false, "base"
    end
    if not FX[point] or not FX[relativePoint] then
        return false, "point"
    end
    if relativeTo == nil then
        relativeTo = "plate"
    end
    if type(relativeTo) ~= "string" then
        return false, "target"
    end
    if relativeTo == id then
        return false, "self"
    end
    if relativeTo ~= "plate" and not plan.byId[relativeTo] then
        return false, "target"
    end
    local at, guard = relativeTo, 0
    while at ~= "plate" and guard < MAX_WIDGETS + 2 do
        if at == id then
            return false, "cycle"
        end
        local t = plan.byId[at]
        at = t and t.placement.mode == "fixed" and t.relativeTo or "plate"
        guard = guard + 1
    end
    local g = geometry(self)
    local W, H = surface(self, g)
    local new = copy(inst)
    rects = rectsAsShown(self, g, id)
    fixAt(new, rects, W, H, point, relativePoint, relativeTo, rects[id])
    return replace(self, index, new, key)
end

function Class:ToZone(id, zone, align, key)
    local inst, index, c = target(self, id, true)
    if not inst then
        return false, index
    end
    if inst.kind == "health" then
        return false, "base"
    end
    if not ZONES[zone] then
        return false, "zone"
    end
    local kindPl = kindDefault(NP.Widgets.Get(inst.kind)).placement
    local gap, offset, was = 0, 0, nil
    if c.placement.mode == "zone" then
        gap, offset, was = c.placement.gap, c.placement.offset, c.placement.align
    elseif type(kindPl) == "table" and kindPl.mode == "zone" then
        gap, was = kindPl.gap or 0, kindPl.align
    end
    if align == nil then
        align = was or "start"
    end
    if not ALIGNS[align] then
        return false, "align"
    end
    local new = copy(inst)
    new.placement = zonePlacement(zone, gap, offset, align)
    return replace(self, index, new, key)
end

-- A part of a zone stays where it is, now as a fixed part on the plate; a fixed part is already fixed.
function Class:ToFixed(id, key)
    local inst, index, c, rects = target(self, id, true)
    if not inst then
        return false, index
    end
    if c.placement.mode ~= "zone" then
        return true
    end
    local g = geometry(self)
    local W, H = surface(self, g)
    local new = copy(inst)
    rects = rectsAsShown(self, g, id)
    fixAt(new, rects, W, H, "BOTTOMLEFT", "BOTTOMLEFT", "plate", rects[id])
    return replace(self, index, new, key)
end

-- gap, offset (-2000 .. 2000), align (start | center | end) of a part in a zone, priority (its order inside the zone: lower stands
-- nearer to the bar, equal ones in list order).
function Class:SetZoneField(id, field, value, key)
    local inst, index, c = target(self, id, true)
    if not inst then
        return false, index
    end
    if field ~= "gap" and field ~= "offset" and field ~= "align" and field ~= "priority" then
        return false, "value"
    end
    if c.placement.mode ~= "zone" then
        return false, "placement"
    end
    local pl = c.placement
    local gap, offset, align = pl.gap, pl.offset, pl.align
    local new = copy(inst)
    if field == "align" then
        if not ALIGNS[value] then
            return false, "value"
        end
        align = value
    elseif not finite(value) then
        return false, "value"
    elseif field == "gap" then
        gap = clamp(round3(value), -LIMIT, LIMIT)
    elseif field == "offset" then
        offset = clamp(round3(value), -LIMIT, LIMIT)
    else
        new.priority = round3(value)
    end
    if field ~= "priority" then
        new.placement = zonePlacement(pl.zone, gap, offset, align)
    end
    return replace(self, index, new, key)
end

local function switch(self, id, field, on, key)
    local inst, index = target(self, id)
    if not inst then
        return false, index
    end
    if type(on) ~= "boolean" then
        return false, "value"
    end
    if inst.kind == "health" and not on then
        return false, "base"
    end
    local new = copy(inst)
    new[field] = on
    return replace(self, index, new, key)
end

function Class:SetEnabled(id, on, key)
    return switch(self, id, "enabled", on, key)
end

function Class:SetVisible(id, on, key)
    return switch(self, id, "visible", on, key)
end

-- One setting of the part, checked against the kind's schema (unknown: "unknown", a value the schema refuses: "value"). A value
-- equal to the default (or nil) takes the setting out of the part.
function Class:SetOption(id, name, value, key)
    local inst, index = target(self, id)
    if not inst then
        return false, index
    end
    local spec = NP.Widgets.Get(inst.kind)
    if type(name) ~= "string" or not (spec and spec.schema and spec.schema[name]) then
        return false, "unknown"
    end
    if value ~= nil then
        local ok = NP.Widgets.CheckOptions(inst.kind, { [name] = value })
        if not ok then
            return false, "value"
        end
    end
    local new = copy(inst)
    new.options = new.options or {}
    new.options[name] = copy(value)
    return replace(self, index, new, key)
end

-- Back to the kind's defaults; id and kind stay.
function Class:ResetPart(id, key)
    local inst, index = target(self, id)
    if not inst then
        return false, index
    end
    return commit(self, withPart(self.design, index, { id = inst.id, kind = inst.kind }), key)
end

-- A fresh id from the kind's name: the name itself, then name2, name3 ...
local function freshId(design, kind)
    local taken = {}
    for _, w in ipairs(design.widgets) do
        if type(w) == "table" and type(w.id) == "string" then
            taken[w.id] = true
        end
    end
    if not taken[kind] and kind ~= "plate" then
        return kind
    end
    local n = 2
    while taken[kind .. n] do
        n = n + 1
    end
    return kind .. n
end

local function count(design, kind)
    local n = 0
    for _, w in ipairs(design.widgets) do
        if type(w) == "table" and w.kind == kind then
            n = n + 1
        end
    end
    return n
end

-- A new part of the kind at its defaults, at the end of the list. Returns its id, or nil, problem (kind, count).
function Class:Add(kind, key)
    local spec = type(kind) == "string" and NP.Widgets.Get(kind) or nil
    if not spec then
        return nil, "kind"
    end
    if #self.design.widgets >= MAX_WIDGETS then
        return nil, "count"
    end
    if count(self.design, kind) >= (spec.max or 1) then
        return nil, "single"
    end
    local id = freshId(self.design, kind)
    local fresh = { id = id, kind = kind }
    local pl = kindDefault(spec).placement
    if type(pl) == "table" and pl.mode == "zone" then
        -- last in its row: above the highest order of the parts that stand in the same zone
        local plan = current(self).plan
        local top
        for _, inst in ipairs(plan and plan.widgets or {}) do
            if inst.placement.mode == "zone" and inst.placement.zone == pl.zone and (top == nil or inst.priority > top) then
                top = inst.priority
            end
        end
        if top then
            fresh.priority = top + 10
        end
    end
    local ok, why = commit(self, withPart(self.design, #self.design.widgets + 1, fresh), key)
    if not ok then
        return nil, why
    end
    return id
end

-- Takes a part out. The health bar stays. What hung on the part is hung on the plate where it stands.
function Class:Remove(id, key)
    local inst, index = target(self, id)
    if not inst then
        return false, index
    end
    if inst.kind == "health" then
        return false, "base"
    end
    -- a design that does not compile has no rects: what hung on the part then simply hangs on the plate
    local g = geometry(self)
    local W, H
    if g then
        W, H = surface(self, g)
    end
    local list = {}
    for i, w in ipairs(self.design.widgets) do
        if i ~= index then
            if type(w) == "table" then
                local c = g and g.plan.byId[w.id]
                if c and c.placement.mode == "fixed" and c.relativeTo == id then
                    local moved = copy(w)
                    fixAt(moved, g.rects, W, H, c.point, c.relativePoint, "plate", g.rects[w.id])
                    w = sparse(moved)
                elseif not g and w.relativeTo == id then
                    w = copy(w)
                    w.relativeTo = nil
                end
            end
            list[#list + 1] = w
        end
    end
    local out = {}
    for k, v in pairs(self.design) do
        out[k] = v
    end
    out.widgets = list
    return commit(self, out, key)
end

-- A copy of a part of a kind that may exist more than once (targetArrows), behind the original. Returns the new id or nil, problem.
function Class:Duplicate(id, key)
    local inst, index = target(self, id)
    if not inst then
        return nil, index
    end
    local spec = NP.Widgets.Get(inst.kind)
    if not spec or (spec.max or 1) < 2 then
        return nil, "single"
    end
    if #self.design.widgets >= MAX_WIDGETS then
        return nil, "count"
    end
    if count(self.design, inst.kind) >= spec.max then
        return nil, "single"
    end
    local new = copy(inst)
    new.id = freshId(self.design, inst.kind)
    local ok, why = commit(self, withPart(self.design, index, new, true), key)
    if not ok then
        return nil, why
    end
    return new.id
end

function Class:Rename(name, key)
    local label = NP.CleanName(name)
    if not label then
        return false, "name"
    end
    local out = {}
    for k, v in pairs(self.design) do
        out[k] = v
    end
    out.name = label
    return commit(self, out, key)
end

-- Where the first part of a zone starts (distance from the plate, 0 .. 2000); 0 takes the entry out.
function Class:SetZoneStart(zone, value, key)
    if type(zone) ~= "string" or not ZONES[zone] then
        return false, "zone"
    end
    if not finite(value) then
        return false, "value"
    end
    local v = clamp(round3(value), 0, LIMIT)
    local zones = {}
    for name, z in pairs(type(self.design.zones) == "table" and self.design.zones or {}) do
        zones[name] = z
    end
    if v == 0 then
        local z = {}
        for k, x in pairs(zones[zone] or {}) do
            z[k] = x
        end
        z.start = nil
        zones[zone] = next(z) ~= nil and z or nil
    else
        local z = {}
        for k, x in pairs(zones[zone] or {}) do
            z[k] = x
        end
        z.start = v
        zones[zone] = z
    end
    local out = {}
    for k, x in pairs(self.design) do
        out[k] = x
    end
    out.zones = next(zones) ~= nil and zones or nil
    return commit(self, out, key)
end
