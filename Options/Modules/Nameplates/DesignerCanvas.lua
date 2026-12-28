local ADDON, ns = ...

local C, D, L, Config, NP = ns.C, ns.D, ns.L, ns.Config, ns.NP
local Designer = NP.Designer

local E = ns.E
local min, max = math.min, math.max

-- The canvas of the designer page: one example plate of the design being edited (NP.NewPreviewPlate, made once and never
-- recreated), shown enlarged in a box, the chips that switch the example data, the outline of the selected part and the click that
-- selects a part. The plate is never bound to a unit and reads no unit; it is filled from the plain example data of
-- NP.PreviewSample. The plate carries the design as `previewDesign`, so it is drawn by the same plan and layout as a real plate.
--   Designer.Canvas.plate       the example plate (nil until it was built: not in combat, not before the first paint)
--   Designer.Canvas.ToPlate(cx, cy) -> x, y    the cursor (root units) in plate units (origin bottom-left of the bar, y up)
--   Designer.Canvas.Rects()     the rects of the plate by part ({ x, y, w, h, shown })
--   Designer.PartAt(rects, x, y) -> id | nil   pure: the part under a point
--   Designer.Canvas.Draggable(id) -> boolean   a press on the part may start a drag (not the bar, its parts, the forecast)
--   Designer.Canvas.drag        the running drag (nil when none): { id, dragging, rect0, rect, ... }; Canvas.guides = { x, y }
--   Designer.Canvas.CancelDrag()   ends a drag without a write
-- A press on a part selects it and arms a drag; once the cursor is more than DRAG_START screen units away the part follows it
-- (snapped against the bar and the other parts, with guide lines), only on the picture: the plate is not styled and nothing is
-- written. One Designer.Apply with Move on release. The arrow keys nudge the selected part, one write per press.

local HEIGHT = 220     -- the box
local CHIP_H, CHIP_GAP = 24, 6
local GAP = 10         -- between the chips and the box
local MARGIN = 10      -- room around the plate
local MAX_ZOOM = 3     -- the plate is shown up to three times as large
local DRAG_START = 3   -- screen units the cursor has to move before a press becomes a drag
local REACH = 400      -- a dragged part stays within this many plate units of the bar
local WATCH = "designer.canvas.drag"
local NUDGE, NUDGE_BIG = 1, 5

local Canvas = { states = { cast = true }, height = CHIP_H + GAP + HEIGHT, boxHeight = HEIGHT, width = 400, guides = { x = {}, y = {} } }
Designer.Canvas = Canvas

-- Which part is under a point ------------------------------------------------------------------------------------------------

-- Among the shown rects that contain the point the one with the smallest area (the first by name when two are equally large); the
-- part `health` only when no other contains it. `skip` = { [id] = true }: parts that are no target of a click.
function Designer.PartAt(rects, x, y, skip)
    local best, bestArea, bar
    if type(rects) ~= "table" or type(x) ~= "number" or type(y) ~= "number" then
        return nil
    end
    local ids = {}
    for id in pairs(rects) do
        ids[#ids + 1] = id
    end
    table.sort(ids, function(a, b)
        return tostring(a) < tostring(b)
    end)
    for _, id in ipairs(ids) do
        local r = rects[id]
        if not (skip and skip[id]) and type(r) == "table" and r.shown and (r.w or 0) > 0 and (r.h or 0) > 0 and x >= r.x and x <= r.x + r.w and y >= r.y
            and y <= r.y + r.h then
            if id == "health" then
                bar = id
            else
                local area = r.w * r.h
                if not bestArea or area < bestArea then
                    best, bestArea = id, area
                end
            end
        end
    end
    return best or bar
end

-- The example data -----------------------------------------------------------------------------------------------------------

local CHIPS = {
    { "target", L("Ziel", "Target") },
    { "cast", L("Zaubert", "Casting") },
    { "uninterruptible", L("Nicht unterbrechbar", "Not interruptible") },
    { "elite", L("Elite", "Elite") },
    { "control", L("Kontrolle", "Control") },
    { "dots", L("Mit DoT", "With DoT") },
    { "quest", L("Quest", "Quest") },
}

-- The states that are on (the forecast only while it can show on plates).
function Canvas.States()
    local out = {}
    for key, on in pairs(Canvas.states) do
        if on == true and (key ~= "dots" or NP.PreviewDotsAvailable()) then
            out[key] = true
        end
    end
    return out
end

-- The parts of a design that the performance level switches off: true when at least one shown part would not be drawn.
function Designer.LevelHides(plan)
    local detail = ns.Perf and ns.Perf.k and ns.Perf.k.plateDetail
    if not (plan and type(detail) == "number") then
        return false
    end
    for _, inst in ipairs(plan.widgets) do
        local spec = inst.enabled and inst.visible and NP.Widgets.Get(inst.kind) or nil
        if spec and spec.minDetail and detail < spec.minDetail then
            return true
        end
    end
    return false
end

-- Cursor and rects -------------------------------------------------------------------------------------------------------------

function Canvas.Rects()
    local P = Canvas.plate
    return P and P.rects or {}
end

-- The cursor in root units (GetCursorPosition divided by the scale of the root) in plate units. The plate has its own scale (the
-- zoom of the canvas times its size setting); GetLeft and GetBottom of a frame count in its own units.
function Canvas.ToPlate(cx, cy)
    local P = Canvas.plate
    if not P or type(cx) ~= "number" or type(cy) ~= "number" then
        return nil
    end
    local root = ns.Root and ns.Root:GetEffectiveScale() or 1
    local own = P:GetEffectiveScale()
    if type(root) ~= "number" or root <= 0 then
        root = 1
    end
    if type(own) ~= "number" or own <= 0 then
        own = 1
    end
    local left, bottom = P:GetLeft(), P:GetBottom()
    if type(left) ~= "number" or type(bottom) ~= "number" then
        return nil
    end
    return cx * root / own - left, cy * root / own - bottom
end

local function cursor()
    local x, y = GetCursorPosition()
    local scale = ns.Root and ns.Root:GetEffectiveScale() or 1
    if type(scale) ~= "number" or scale <= 0 then
        scale = 1
    end
    return x / scale, y / scale
end

-- Chips ----------------------------------------------------------------------------------------------------------------------

local function newChip(parent, key, label)
    local chip = Config.NewChip(parent, function()
        Canvas.states[key] = Canvas.states[key] ~= true
        Canvas.Repaint()
    end, CHIP_H)
    chip.key = key
    chip.text:SetText(label)
    local w = chip.text:GetStringWidth()
    if type(w) ~= "number" or w <= 0 then
        w = #label * 6
    end
    chip.frame:SetWidth(math.floor(w) + 20)
    return chip
end

-- The chips stand in a row; a chip that does not fit the width of the canvas starts the next row. The box moves down by the rows.
local function placeChips()
    local x, row = 0, 0
    for _, chip in ipairs(Canvas.chips) do
        local available = chip.key ~= "dots" or NP.PreviewDotsAvailable()
        chip.frame:SetShown(available)
        if available then
            local w = chip.frame:GetWidth()
            if x > 0 and x + w > Canvas.width + 1e-6 then
                x, row = 0, row + 1
            end
            chip.frame:ClearAllPoints()
            chip.frame:SetPoint("TOPLEFT", Canvas.root, "TOPLEFT", x, -row * (CHIP_H + CHIP_GAP))
            chip.frame.zuiGold = Canvas.states[chip.key] == true
            Config.PaintChip(chip)
            x = x + w + CHIP_GAP
        end
    end
    local chipsH = (row + 1) * CHIP_H + row * CHIP_GAP
    Canvas.height = chipsH + GAP + HEIGHT
    local root, box = Canvas.root, Canvas.box
    root:SetHeight(Canvas.height)
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -(chipsH + GAP))
    box:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, -(chipsH + GAP))
end

-- The outline of the selected part -------------------------------------------------------------------------------------------

local function newOutline(parent)
    local frame = CreateFrame("Frame", nil, parent)
    local o = { frame = frame, lines = {} }
    o.fill = frame:CreateTexture(nil, "BACKGROUND")
    o.fill:SetAllPoints(frame)
    for _, side in ipairs({ "top", "bottom", "left", "right" }) do
        o.lines[side] = frame:CreateTexture(nil, "OVERLAY")
    end
    frame:Hide()
    return o
end

-- shape: the geometry of the bar when it is not a rectangle (Design/BarShape.lua): the outline follows it.
local function paintOutline(o, thickness, shape)
    local r, g, b = D.color("accent")
    o.fill:SetColorTexture(r, g, b, 0.14)
    local f, t = o.frame, thickness
    if shape and not o.contour then
        o.contour, o.mask = ns.BarShape.Contour(f, "OVERLAY"), ns.BarShape.Mask(f)
    end
    if o.contour then
        o.contour:SetShown(shape ~= nil)
        if o.mask then
            o.mask:Shape(f, shape)
        end
    end
    for _, line in pairs(o.lines) do
        line:SetShown(shape == nil)
    end
    if shape then
        o.contour:Place(f, shape, 0, t)
        o.contour:SetColor(r, g, b, 1)
        if o.mask then
            o.mask:Put(o.fill)
        end
        return
    end
    local top, bottom, left, right = o.lines.top, o.lines.bottom, o.lines.left, o.lines.right
    for _, line in pairs(o.lines) do
        line:SetColorTexture(r, g, b, 1)
        line:ClearAllPoints()
    end
    top:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
    top:SetHeight(t)
    bottom:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    bottom:SetHeight(t)
    left:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    left:SetWidth(t)
    right:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    right:SetWidth(t)
end

-- The outline at a rect of the plate.
local function outlineAt(P, rect)
    local o = Canvas.outline
    local scale = P:GetScale()
    if type(scale) ~= "number" or scale <= 0 then
        scale = 1
    end
    local zoom = Canvas.zoom or 1
    local x, y, w, h = rect.x, rect.y, rect.w, rect.h
    local least = 3
    if w < least then
        x, w = x - (least - w) / 2, least
    end
    if h < least then
        y, h = y - (least - h) / 2, least
    end
    o.frame:SetScale(scale)
    o.frame:ClearAllPoints()
    o.frame:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", x, y)
    o.frame:SetSize(w, h)
    paintOutline(o, max(1, 1.5 / (zoom * scale)), P.baseInst and rect == P.rects[P.baseInst.id] and P.shape or nil)
    o.frame:Show()
end

-- The outline follows the rect of the part on the plate, also for a part that is off, invisible or disabled.
function Canvas.SetOutline(id)
    local o, P = Canvas.outline, Canvas.plate
    local rect = id and P and P.rects and P.rects[id]
    if not (o and rect) or not P:IsShown() then
        if o then
            o.frame:Hide()
        end
        return
    end
    outlineAt(P, rect)
end

-- Moving a part ---------------------------------------------------------------------------------------------------------------
-- Idle -> armed (a press on a part that may move) -> dragging (the cursor went more than DRAG_START away) -> idle. A frame watcher
-- polls the mouse button (a release outside the canvas sends no mouse-up to it) and ends the drag without a write when the page,
-- the draft or the profile it began with is no longer the current one. While it runs nothing is written and the plate is not
-- styled: the outline, the guide lines and the part's own picture follow the cursor; the picture is put back at the end.

local function profileKey()
    local char = ns.DB.Char()
    return type(char) == "table" and char.profile or nil
end

-- A part that a press may drag: every part but the bar.
function Canvas.Draggable(id)
    local draft = Designer.Draft()
    if not draft or type(id) ~= "string" then
        return false
    end
    local inst
    for _, w in ipairs(draft.design.widgets) do
        if type(w) == "table" and w.id == id then
            inst = w
        end
    end
    if not inst or inst.kind == "health" then
        return false
    end
    return true
end

local function hideGuides()
    Canvas.guides = { x = {}, y = {} }
    local g = Canvas.guideFrame
    if g then
        g.frame:Hide()
    end
end

-- Lines at plate positions (lists of x and of y); the lines are drawn long, the box clips them.
local function showGuides(P, gx, gy)
    local g = Canvas.guideFrame
    Canvas.guides = { x = {}, y = {} }
    if not g then
        return
    end
    local scale = P:GetScale()
    if type(scale) ~= "number" or scale <= 0 then
        scale = 1
    end
    local t = max(1, 1.5 / ((Canvas.zoom or 1) * scale))
    local r, gg, b = D.color("accent")
    g.frame:SetScale(scale)
    g.frame:ClearAllPoints()
    g.frame:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", 0, 0)
    g.frame:SetSize(1, 1)
    local reach, used = REACH + 400, 0
    local function line(vertical, v)
        used = used + 1
        local tex = g.lines[used]
        if not tex then
            tex = g.frame:CreateTexture(nil, "OVERLAY")
            g.lines[used] = tex
        end
        tex:SetColorTexture(r, gg, b, 0.85)
        tex:ClearAllPoints()
        if vertical then
            tex:SetPoint("BOTTOMLEFT", g.frame, "BOTTOMLEFT", v - t / 2, -reach)
            tex:SetSize(t, 2 * reach)
        else
            tex:SetPoint("BOTTOMLEFT", g.frame, "BOTTOMLEFT", -reach, v - t / 2)
            tex:SetSize(2 * reach, t)
        end
        tex:Show()
    end
    for _, v in ipairs(gx or {}) do
        Canvas.guides.x[#Canvas.guides.x + 1] = v
        line(true, v)
    end
    for _, v in ipairs(gy or {}) do
        Canvas.guides.y[#Canvas.guides.y + 1] = v
        line(false, v)
    end
    for i = used + 1, #g.lines do
        g.lines[i]:Hide()
    end
    g.frame:SetShown(used > 0)
end

-- The part's own picture at a rect: the kind places its element as it does when the plate is styled, only for this rect.
local function putPicture(d, rect)
    local P = d.plate
    local inst = P.plan and P.plan.byId and P.plan.byId[d.id]
    local handle = P.handles and P.handles[d.id]
    local spec = inst and NP.Widgets.Get(inst.kind)
    if not (spec and spec.Apply and handle and P.metrics) then
        return
    end
    local ok, err = pcall(spec.Apply, P, handle, inst, { x = rect.x, y = rect.y, w = rect.w, h = rect.h, shown = true }, P.metrics)
    if not ok and not d.failed then
        d.failed = true
        C.LogFailure("plates.designer", err)
    end
end

-- Ends a drag without a write: the picture and the outline go back.
local function stop(d)
    if Canvas.drag == d then
        Canvas.drag = nil
    end
    hideGuides()
    if d.dragging and d.plate == Canvas.plate then
        putPicture(d, d.rect0)
        Canvas.SetOutline(Canvas.selected)
    end
end

function Canvas.CancelDrag()
    if Canvas.drag then
        stop(Canvas.drag)
    end
end

-- Does the drag still belong to what is shown?
local function valid(d)
    local S = Designer.State
    local page = S.page
    return Designer.Draft() == d.draft and S.profile == d.profile and profileKey() == d.profile and page ~= nil and page.shown == true
        and Canvas.plate == d.plate and d.plate:IsShown()
end

local function clamp(v, lo, hi)
    return min(max(v, lo), max(lo, hi))
end

-- Where the part would stand for the cursor: the grab offset kept, snapped against the bar and the other shown parts, kept within
-- REACH of the bar. -> rect, the lists of the x and y lines that coincide
local function wouldBe(d)
    local P = d.plate
    local px, py = Canvas.ToPlate(cursor())
    if not px then
        return nil
    end
    local bar = P.rects.health
    local W, Hh = bar and bar.w or P.baseW or 0, bar and bar.h or P.baseH or 0
    local w, h = d.rect0.w, d.rect0.h
    local x = clamp(px - d.grab.x, -REACH, W + REACH - w)
    local y = clamp(py - d.grab.y, -REACH, Hh + REACH - h)
    local dx, dy, gx, gy = NP.Draft.Snap(P.rects, d.id, { x = x, y = y, w = w, h = h })
    dx, dy = dx or 0, dy or 0
    local sx, sy = clamp(x + dx, -REACH, W + REACH - w), clamp(y + dy, -REACH, Hh + REACH - h)
    if sx ~= x + dx then
        gx = nil
    end
    if sy ~= y + dy then
        gy = nil
    end
    return { x = sx, y = sy, w = w, h = h }, gx, gy
end

local function follow(d)
    local rect, gx, gy = wouldBe(d)
    if not rect then
        return
    end
    d.rect = rect
    outlineAt(d.plate, rect)
    putPicture(d, rect)
    showGuides(d.plate, gx, gy)
end

-- The button went up: the part is written where it was shown (or, when the release reached the canvas, where the cursor is now).
local function finish(d, fresh)
    if fresh and d.dragging then
        d.rect = wouldBe(d) or d.rect
    end
    local rect, id, dragging = d.rect, d.id, d.dragging
    stop(d)
    if dragging and rect then
        Designer.Apply(function(draft)
            return draft:Move(id, rect.x, rect.y)
        end)
    end
end

local function step()
    local d = Canvas.drag
    if not d then
        return
    end
    if not valid(d) then
        stop(d)
        return
    end
    if not (IsMouseButtonDown and IsMouseButtonDown("LeftButton")) then
        finish(d, false)
        return
    end
    if not d.dragging then
        local cx, cy = cursor()
        local dx, dy = cx - d.cx, cy - d.cy
        if dx * dx + dy * dy > DRAG_START * DRAG_START then
            d.dragging = true
        end
    end
    if d.dragging then
        follow(d)
    end
    E.NextFrame(WATCH, Canvas.watch)
end

function Canvas.watch()
    local ok, err = pcall(step)
    if not ok then
        C.LogFailure("plates.designer", err)
        Canvas.CancelDrag()
    end
end

-- A press: the part under the cursor is selected (as a click does); a part that may move is armed for a drag.
local function onPress()
    local P = Canvas.plate
    if not (P and P:IsShown()) then
        return
    end
    Canvas.CancelDrag()
    local cx, cy = cursor()
    local px, py = Canvas.ToPlate(cx, cy)
    local id = px and Designer.PartAt(P.rects, px, py) or nil
    Designer.SelectPart(id)
    P = Canvas.plate
    local rect = id and P and P.rects and P.rects[id]
    if not (rect and Canvas.Draggable(id)) then
        return
    end
    -- the selection rebuilt the page: the canvas may stand elsewhere on the screen now (the scroll area clamps), so the cursor is
    -- converted again for the grab offset
    cx, cy = cursor()
    px, py = Canvas.ToPlate(cx, cy)
    if not px then
        return
    end
    Canvas.drag = { id = id, draft = Designer.Draft(), plate = P, profile = Designer.State.profile, dragging = false, cx = cx, cy = cy,
        grab = { x = px - rect.x, y = py - rect.y }, rect0 = { x = rect.x, y = rect.y, w = rect.w, h = rect.h } }
    E.NextFrame(WATCH, Canvas.watch)
end

local function onRelease()
    local d = Canvas.drag
    if not d then
        return
    end
    if not valid(d) then
        stop(d)
        return
    end
    local ok, err = pcall(finish, d, true)
    if not ok then
        C.LogFailure("plates.designer", err)
        Canvas.CancelDrag()
    end
end

-- Arrow keys ------------------------------------------------------------------------------------------------------------------

-- The keys frame takes keyboard input only while the page is shown and the player is out of combat. "Out of combat" must hold
-- already inside the PLAYER_REGEN_DISABLED handler, where InCombatLockdown() is still false: C.fighting() is true there. Before the
-- frame leaves the keyboard it is told to let every key through (allowed there, refused once the lockdown is on): a frame keeps the
-- last propagate state, and a frame that swallows keys in a fight swallows movement, key bindings and Escape.
function Canvas.SyncKeys()
    local keys, page = Canvas.keys, Designer.State.page
    if not keys then
        return
    end
    local on = page ~= nil and page.shown == true and not C.inCombat() and not C.fighting()
    if not C.inCombat() and keys.SetPropagateKeyboardInput then
        C.call(keys.SetPropagateKeyboardInput, keys, true)
    end
    keys:EnableKeyboard(on)
end

local ARROWS = { UP = { 0, 1 }, DOWN = { 0, -1 }, LEFT = { -1, 0 }, RIGHT = { 1, 0 } }

-- The arrow keys nudge the selected part; every other key, and an arrow key without a movable selection or while an edit box has
-- the focus, goes on (the window still closes on Escape).
local function onKey(self, key)
    -- in a fight (protected state): no propagate call, nothing consumed
    if C.inCombat() then
        return
    end
    local dir = ARROWS[key]
    local id = Designer.Selected()
    local page = Designer.State.page
    local used = dir ~= nil and not C.fighting() and Canvas.drag == nil and id ~= nil and page ~= nil and page.shown == true and Canvas.Draggable(id)
        and not (GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus())
    if self.SetPropagateKeyboardInput then
        C.call(self.SetPropagateKeyboardInput, self, not used)
    end
    if used then
        local amount = (IsShiftKeyDown and IsShiftKeyDown()) and NUDGE_BIG or NUDGE
        Designer.Apply(function(draft)
            return draft:Nudge(id, dir[1] * amount, dir[2] * amount, "nudge:" .. id)
        end)
    end
end

-- The plate -----------------------------------------------------------------------------------------------------------------

local function ensurePlate()
    if Canvas.plate then
        return Canvas.plate
    end
    if C.inCombat() then
        return nil
    end
    if not (NP.M and NP.M.db) then
        return nil
    end
    Canvas.plate = NP.NewPreviewPlate(Canvas.inner)
    return Canvas.plate
end

-- The plate is as large as its settings make it (the target at its enlarged size at most), shown up to MAX_ZOOM times larger as far
-- as the box allows, smaller when the box is too small for it.
local function fit(P, states)
    local db = NP.M.db
    local biggest = NP.clamp(db.scale, 1, 0.5, 2) * (P.tscale or 1)
    local w, h = NP.BaseSize(P)
    local left, right, top, bottom = P.extL or 0, P.extR or 0, P.extT or 0, P.extB or 0
    -- the room for the number of the forecast on the right is only kept while the forecast is shown
    if not (states.dots and P.dotW and P.dotW.on) and (P.dotPlace == "right" or P.dotPlace == "above") then
        local reach = P.dotShift or 0
        if P.questOn and P.quest and P.quest:IsShown() then
            local _, _, _, x = P.quest:GetPoint(1)
            reach = max(reach, (x or 0) + (P.quest:GetWidth() or 0))
        end
        right = min(right, max(reach, 0))
    end
    local needW = (left + w + right) * biggest + 2 * MARGIN
    local needH = (bottom + h + top) * biggest + 2 * MARGIN
    local zoom = min(MAX_ZOOM, Canvas.width / max(1, needW), HEIGHT / max(1, needH))
    Canvas.inner:SetSize(needW, needH)
    Canvas.inner:SetScale(zoom)
    Canvas.zoom = zoom
    P:ClearAllPoints()
    -- offsets count in the scale of the plate
    P:SetPoint("CENTER", Canvas.inner, "CENTER", (left - right) / 2, (bottom - top) / 2)
    P:Show()
end

-- Draws the design: `design` is the draft's design, `problem` true when it does not compile (nothing is drawn then),
-- `selected` the part with the outline.
function Canvas.Paint(design, problem, selected)
    Canvas.CancelDrag() -- a repaint puts every picture where the design says; a drag that was running is over
    Canvas.design, Canvas.problem, Canvas.selected = design, problem, selected
    Canvas.failed = false
    placeChips()
    local P = Canvas.plate
    if problem or type(design) ~= "table" then
        if P then
            P:Hide()
        end
        Canvas.SetOutline(nil)
        return
    end
    P = ensurePlate()
    if not P then
        Canvas.SetOutline(nil)
        return
    end
    local states = Canvas.States()
    local ok, err = pcall(function()
        P.previewDesign = design
        NP.Style(P)
        if P.previewProblem ~= nil then
            error("the design does not compile: " .. tostring(P.previewProblem.id), 0)
        end
        NP.FillPreview(P, NP.PreviewSample(states))
        fit(P, states)
    end)
    if not ok then
        Canvas.failed = true
        P:Hide()
        C.LogFailure("plates.designer", err)
        Canvas.SetOutline(nil)
        return
    end
    Canvas.SetOutline(selected)
end

-- Paints again from what was painted last (a chip, a window that grew).
function Canvas.Repaint()
    Canvas.Paint(Canvas.design, Canvas.problem, Canvas.selected)
end

function Canvas.SetWidth(width)
    if type(width) == "number" and width > 0 and width ~= Canvas.width then
        Canvas.width = width
    end
end

-- The frames, made once: the root (chips above, the box below it), the box with the scaled content frame, the outline and the frame
-- that takes the click. Called again with the same parent it only returns the table.
function Canvas.Build(parent)
    if Canvas.root and Canvas.root:GetParent() == parent then
        return Canvas
    end
    local root = CreateFrame("Frame", nil, parent)
    root:SetHeight(Canvas.height)
    Canvas.root = root
    local box = CreateFrame("Frame", nil, root)
    box:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -(CHIP_H + GAP))
    box:SetPoint("TOPRIGHT", root, "TOPRIGHT", 0, -(CHIP_H + GAP))
    box:SetHeight(HEIGHT)
    box:SetClipsChildren(true)
    D.panel(box, { surface = "bg", shadow = false })
    Canvas.box = box
    local inner = CreateFrame("Frame", nil, box)
    inner:SetPoint("CENTER", box, "CENTER", 0, 0)
    inner:SetSize(1, 1)
    Canvas.inner = inner
    Canvas.outline = newOutline(inner)
    Canvas.outline.frame:SetFrameLevel(inner:GetFrameLevel() + 40) -- above the parts of the plate, below the frame that takes the click
    Canvas.chips = {}
    for i, entry in ipairs(CHIPS) do
        Canvas.chips[i] = newChip(root, entry[1], entry[2])
    end
    local hit = CreateFrame("Button", nil, box)
    hit:SetAllPoints(box)
    hit:SetFrameLevel(box:GetFrameLevel() + 60)
    hit:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then
            onPress()
        end
    end)
    hit:SetScript("OnMouseUp", function(_, button)
        if button == "LeftButton" then
            onRelease()
        end
    end)
    Canvas.hit = hit
    -- the guide lines of a drag: above the parts of the plate, below the frame that takes the mouse
    local guides = CreateFrame("Frame", nil, inner)
    guides:SetFrameLevel(inner:GetFrameLevel() + 39)
    guides:Hide()
    Canvas.guideFrame = { frame = guides, lines = {} }
    -- the keys: a frame of the page (shown with it) that takes the arrow keys of a selected part and lets every other key go on
    local keys = CreateFrame("Frame", nil, root)
    keys:SetScript("OnKeyDown", onKey)
    -- resting state: let keys through
    if not C.inCombat() and keys.SetPropagateKeyboardInput then
        C.call(keys.SetPropagateKeyboardInput, keys, true)
    end
    Canvas.keys = keys
    Canvas.SyncKeys()
    -- in a fight the player moves with the arrow keys: the frame takes no keys then
    E.On("PLAYER_REGEN_DISABLED", Canvas.SyncKeys, "plates.designer.keys")
    E.On("PLAYER_REGEN_ENABLED", Canvas.SyncKeys, "plates.designer.keys")
    return Canvas
end
