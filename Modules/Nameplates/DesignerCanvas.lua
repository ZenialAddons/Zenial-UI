local ADDON, ns = ...

local C, D, L, Config, Controls, NP = ns.C, ns.D, ns.L, ns.Config, ns.Controls, ns.NP
local Designer = NP.Designer

local min, max = math.min, math.max

-- The canvas of the designer page: one example plate of the design being edited (NP.NewPreviewPlate, made once and never
-- recreated), shown enlarged in a box, the chips that switch the example data, the outline of the selected part and the click that
-- selects a part. The plate is never bound to a unit and reads no unit; it is filled from the plain example data of
-- NP.PreviewSample. The plate carries the design as `previewDesign`, so it is drawn by the same plan and layout as a real plate.
--   Designer.Canvas.plate       the example plate (nil until it was built: not in combat, not before the first paint)
--   Designer.Canvas.ToPlate(cx, cy) -> x, y    the cursor (root units) in plate units (origin bottom-left of the bar, y up)
--   Designer.Canvas.Rects()     the rects of the plate by part ({ x, y, w, h, shown })
--   Designer.PartAt(rects, x, y) -> id | nil   pure: the part under a point

local HEIGHT = 220     -- the box
local CHIP_H, CHIP_GAP = 24, 6
local GAP = 10         -- between the chips and the box
local MARGIN = 10      -- room around the plate
local MAX_ZOOM = 3     -- the plate is shown up to three times as large

local Canvas = { states = { cast = true }, height = CHIP_H + GAP + HEIGHT, boxHeight = HEIGHT, width = 400 }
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

local function paintChip(chip)
    local on = chip.frame.zuiGold == true
    chip.text:SetTextColor(D.color(on and "accent" or "text"))
    Controls.StyleField(chip.frame, nil)
end

local function newChip(parent, key, label)
    local frame = CreateFrame("Button", nil, parent)
    frame:SetHeight(CHIP_H)
    frame:RegisterForClicks("LeftButtonUp")
    Controls.Field(frame)
    local chip = { frame = frame, key = key }
    chip.text = D.text(frame, "body", "tiny")
    chip.text:SetPoint("CENTER", frame, "CENTER", 0, 0)
    chip.text:SetText(label)
    local w = chip.text:GetStringWidth()
    if type(w) ~= "number" or w <= 0 then
        w = #label * 6
    end
    frame:SetWidth(math.floor(w) + 20)
    frame:SetScript("OnEnter", function()
        if frame.zuiGold ~= true then
            Controls.StyleField(frame, "hover")
        end
    end)
    frame:SetScript("OnLeave", function()
        Controls.StyleField(frame, nil)
    end)
    frame:SetScript("OnClick", function()
        Canvas.states[key] = Canvas.states[key] ~= true
        Canvas.Repaint()
    end)
    D.register(frame, function()
        if not Controls.suspended then
            paintChip(chip)
        end
    end)
    return chip
end

local function placeChips()
    local x = 0
    for _, chip in ipairs(Canvas.chips) do
        local available = chip.key ~= "dots" or NP.PreviewDotsAvailable()
        chip.frame:SetShown(available)
        if available then
            chip.frame:ClearAllPoints()
            chip.frame:SetPoint("TOPLEFT", Canvas.root, "TOPLEFT", x, 0)
            chip.frame.zuiGold = Canvas.states[chip.key] == true
            paintChip(chip)
            x = x + chip.frame:GetWidth() + CHIP_GAP
        end
    end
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

local function paintOutline(o, thickness)
    local r, g, b = D.color("accent")
    o.fill:SetColorTexture(r, g, b, 0.14)
    local f, t = o.frame, thickness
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
    paintOutline(o, max(1, 1.5 / (zoom * scale)))
    o.frame:Show()
end

-- The plate -----------------------------------------------------------------------------------------------------------------

local function ensurePlate()
    if Canvas.plate then
        return Canvas.plate
    end
    if C.inCombat() then
        Canvas.waiting = true
        return nil
    end
    if not (NP.M and NP.M.db) then
        return nil
    end
    Canvas.waiting = false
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
    hit:RegisterForClicks("LeftButtonUp")
    hit:SetScript("OnClick", function()
        local P = Canvas.plate
        if not (P and P:IsShown()) then
            return
        end
        local x, y = Canvas.ToPlate(cursor())
        Designer.SelectPart(x and Designer.PartAt(P.rects, x, y, Designer.OverlayIds()) or nil)
    end)
    Canvas.hit = hit
    return Canvas
end
