local ADDON, ns = ...

local C, D, NP = ns.C, ns.D, ns.NP

local max, min, pairs, type = math.max, math.min, pairs, type
local px = ns.Pixel.px

-- The style of a plate: the form of its bar and what is drawn round its parts. The option `style` of the health bar names it
-- ("standard": what the visual design gives by itself). A style says only forms; the colours come from the visual design the plate wears
-- (params.plateColors in Design/VisualDesigns.lua) or, without one, from the theme, so every style goes with every design. The forms follow
-- the places the parts have in the design: nothing is moved, a part that is missing or stands elsewhere just gets no form.
--   bar       the shape of the bar (Design/BarShape.lua)
--   fill      the shape of the end of the filling: it ends slanted wherever the health stands
--   case      a body round the bar and the name and level that stand right above it; the highlights follow its contour
--   chip      a body behind the level
--   tab       a body behind the name (and the level in its row)
--   brackets  corner pieces outside the bar
--   cells     the bar parted into this many cells
--   accent    which form carries the accent colour on its slanted end: "bar", "case" or "tab"
-- A new style is one more entry here, its name in the schema of the health bar (Widgets/Core.lua) and its words (DesignWords.lua).
--   NP.PlateStyle.Apply(P)   draws the style of P.plateStyle after the layout (P.rects); NP.PlateStyle.Clear(P) takes it away
--   NP.PlateStyle.Fill(P)    cuts the end of the filling (again after the bar got a new fill texture)
--   NP.PlateColors(P)        edge, accent, body: three colour tables
--   NP.Outer(P)              the frame and the geometry the highlights of the bar follow
local CUT = { profile = "cut", depth = 0.5, max = 0.25 }
local SLANT = { profile = "cut", depth = 0.5, max = 0.25, both = true }
local CHAMFER = { profile = "chamfer", depth = 0.4, max = 0.12, both = true }
local BODY = { profile = "cut", depth = 0.5, max = 0.6 }
local CHIP = { profile = "cut", depth = 0.5, max = 0.45, both = true }

NP.PlateStyles = {
    blade = { bar = CUT, fill = CUT, case = BODY, accent = "case" },
    double = { bar = SLANT, fill = CUT, chip = CHIP, accent = "bar" },
    brackets = { bar = CHAMFER, brackets = true },
    rail = { bar = CUT, fill = CUT, tab = BODY, accent = "tab" },
    cells = { bar = SLANT, fill = CUT, cells = 10 },
}
NP.PLATE_STYLES = { "blade", "double", "brackets", "rail", "cells" }

local PlateStyle = {}
NP.PlateStyle = PlateStyle

local WHITE = "Interface\\Buttons\\WHITE8X8"
local DARK = { 0.07, 0.08, 0.1 }
local theme = { edge = {}, accent = {} }

function NP.PlateColors(P)
    local view = P.lookView
    local params = view and view.params
    local plate = params and (params.plateColors or params.barShape)
    local edge, accent, body = plate and plate.edge, plate and plate.accent, plate and plate.body
    if not edge then
        edge = theme.edge
        edge[1], edge[2], edge[3] = D.color("muted")
    end
    if not accent then
        accent = theme.accent
        accent[1], accent[2], accent[3] = D.color("accent")
    end
    return edge, accent, body or DARK
end

function NP.Outer(P)
    if P.outerGeo then
        return P.outerBox, P.outerGeo
    end
    return P, P.shape
end

-- The parts of the plan that are drawn, by kind.
local function rectOf(P, kind)
    local plan, rects = P.plan, P.rects
    if not plan or not rects then
        return nil
    end
    for i = 1, #plan.widgets do
        local inst = plan.widgets[i]
        if inst.kind == kind then
            local rect = rects[inst.id]
            if rect and rect.shown and (kind ~= "name" or inst.options.show) then
                return rect
            end
            return nil
        end
    end
    return nil
end

-- Bodies -------------------------------------------------------------------------------------------------------------------------------

local function hideBody(b)
    if b then
        b.fill:Hide()
        b.contour:SetShown(false)
        b.accent:SetShown(false)
        b.on = false
    end
end

-- A filled form with its contour on the plate itself, below the bar and every text. Returns its geometry (nil: no room, no masks).
local function body(P, S, key, spec, x, y, w, h, accentOn)
    local geo = ns.BarShape.Get(spec, w, h)
    local b = S[key]
    if not geo then
        hideBody(b)
        return nil
    end
    if not b then
        local box = CreateFrame("Frame", nil, P)
        box:EnableMouse(false)
        b = { box = box, fill = P:CreateTexture(nil, "BACKGROUND", nil, -8), mask = ns.BarShape.Mask(P) or false,
            contour = ns.BarShape.Contour(P, "BACKGROUND", -6), accent = ns.BarShape.Contour(P, "BACKGROUND", -5) }
        b.fill:SetTexture(WHITE)
        b.fill:SetAllPoints(box)
        S[key] = b
    end
    if not b.mask then
        hideBody(b)
        return nil
    end
    local box = b.box
    box:ClearAllPoints()
    box:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", x, y)
    box:SetSize(w, h)
    b.mask:Shape(box, geo)
    b.mask:Put(b.fill)
    local edge, accent, dark = NP.PlateColors(P)
    local alpha = D.surfaceAlpha(ns.Theme.borderAlpha)
    b.fill:SetVertexColor(dark[1], dark[2], dark[3], D.surfaceAlpha(0.92))
    b.fill:Show()
    b.contour:Place(box, geo, 0, px(1))
    b.contour:SetColor(edge[1], edge[2], edge[3], alpha)
    b.contour:SetShown(true)
    if accentOn then
        b.accent:Put(box, geo:End(0, px(2)))
        b.accent:SetColor(accent[1], accent[2], accent[3], 1)
    end
    b.accent:SetShown(accentOn == true)
    b.on = true
    return geo
end

-- Is the rect in the row right above the bar?
local function above(rect, w, h)
    return rect and rect.y >= h - 1 and rect.y <= h + px(8) and rect.x + rect.w > 0 and rect.x < w
end

-- The size of the body round the bar and the row above it (name and level rects of the layout): width, height, padding, top.
local function caseSize(style, barCut, w, h, name, level)
    local pad, gap = px(3), px(4)
    local top = h
    if above(name, w, h) then
        top = max(top, name.y + name.h)
    end
    if above(level, w, h) then
        top = max(top, level.y + level.h)
    end
    local ch = top + 2 * pad
    local cut = ch * style.case.depth
    return w - barCut / 2 + gap + pad + cut * (1 - (h / 2 + pad) / ch), ch, pad, top
end

-- What the body of the style of this bar takes right and left of the bar, for the layout (WidgetLayout.lua: the rows beside the bar
-- and the arrows start behind it). `base` = the health instance, `rects` = the rects of the layout, `detail` = the performance level
-- of the plate (nil = full). 0, 0 for a style without a body.
function PlateStyle.Room(plan, base, rects, w, h, detail)
    local style = base and base.options and NP.PlateStyles[base.options.style]
    if not (style and style.case) or (detail and detail < 2) or not ns.BarShape then
        return 0, 0
    end
    local geo = ns.BarShape.Get(style.bar, w, h)
    if not geo then
        return 0, 0
    end
    local name, level
    for i = 1, #plan.widgets do
        local inst = plan.widgets[i]
        -- (the first of its kind, as the body takes them: rectOf)
        if inst.kind == "name" and name == nil then
            local rect = rects[inst.id]
            name = rect and rect.shown and inst.options.show and rect or false
        elseif inst.kind == "level" and level == nil then
            local rect = rects[inst.id]
            level = rect and rect.shown and rect or false
        end
    end
    name, level = name or nil, level or nil
    local cw, _, pad = caseSize(style, geo.cut, w, h, name, level)
    return max(0, cw - pad - w), pad
end

-- The body round the bar and the row above it: the slanted end runs beside the end of the bar at the same slope.
local function case(P, S, style, w, h)
    local cw, ch, pad, top = caseSize(style, P.shape.cut, w, h, rectOf(P, "name"), rectOf(P, "level"))
    local geo = body(P, S, "case", style.case, -pad, -pad, cw, ch, style.accent == "case")
    if geo then
        P.extL, P.extB = max(P.extL or 0, pad), max(P.extB or 0, pad)
        P.extR, P.extT = max(P.extR or 0, cw - pad - w), max(P.extT or 0, top + pad - h)
        -- the arrows of the target stand beside the body (Widgets/Effects.lua)
        local o = P.baseInst and P.baseInst.options
        local side = o and o.target == true and o.targetArrows
        if side == "left" or side == "right" or side == "both" then
            local room = NP.Layout.ArrowSize(h) + px(3)
            if side ~= "right" then
                P.extL = max(P.extL, pad + room)
            end
            if side ~= "left" then
                P.extR = max(P.extR, cw - pad - w + room)
            end
        end
    end
    return geo
end

local function chip(P, S, style)
    local rect = rectOf(P, "level")
    if not rect then
        return hideBody(S.chip)
    end
    local pad = rect.h * style.chip.depth / 2 + px(2) -- the text keeps clear of both slanted ends
    if body(P, S, "chip", style.chip, rect.x - pad, rect.y, rect.w + 2 * pad, rect.h, false) then
        -- (beside the bar it counts in what the plate draws on)
        P.extL = max(P.extL or 0, pad - rect.x)
        P.extR = max(P.extR or 0, rect.x + rect.w + pad - (P.baseW or 0))
    end
end

local function tab(P, S, style, w, h)
    local rect = rectOf(P, "name")
    if not rect then
        return hideBody(S.tab)
    end
    local pad = px(3)
    local x0, x1, y0, y1 = rect.x, rect.x + rect.w, rect.y, rect.y + rect.h
    local level = rectOf(P, "level")
    if level and level.y < y1 and level.y + level.h > y0 then
        x0, x1 = min(x0, level.x), max(x1, level.x + level.w)
    end
    -- a row right above the bar stands on it
    if y0 >= h - 1 and y0 <= h + px(4) then
        y0 = h
    else
        y0 = y0 - px(1)
    end
    y1 = y1 + px(1)
    local th = y1 - y0
    body(P, S, "tab", style.tab, x0 - pad, y0, x1 - x0 + 2 * pad + th * style.tab.depth, th, style.accent == "tab")
end

-- The bar ------------------------------------------------------------------------------------------------------------------------------

function PlateStyle.Fill(P)
    local S, style = P.styleParts, P.plateStyle
    local geo = style and style.fill and P.shape and ns.BarShape.Get(style.fill, P.baseW, P.baseH) or nil
    local mask = S and S.fillMask
    if not geo then
        if mask then
            mask:Shape(nil, nil)
        end
        return
    end
    if not S then
        S = {}
        P.styleParts = S
    end
    if mask == nil then
        mask = ns.BarShape.Mask(P.bar) or false
        S.fillMask = mask
    end
    if mask then
        local fill = P.bar:GetStatusBarTexture()
        if fill then
            mask:Shape(fill, geo)
            mask:Put(fill)
            -- the strips of the DoT forecast end where the filling ends
            if P.dotW then
                local list = ns.Dots.Widget.Textures(P.dotW)
                for i = 1, #list do
                    mask:Put(list[i])
                end
            end
        end
    end
end

local function line(S, key, frame, layer)
    local contour = S[key]
    if not contour then
        contour = ns.BarShape.Contour(frame, layer)
        S[key] = contour
    end
    return contour
end

local function hide(contour)
    if contour then
        contour:SetShown(false)
    end
end

function PlateStyle.Clear(P)
    local S = P.styleParts
    local had = P.outerGeo
    P.outerGeo, P.outerBox = nil, nil
    if not S then
        return had ~= nil
    end
    hideBody(S.case)
    hideBody(S.chip)
    hideBody(S.tab)
    hide(S.brackets)
    hide(S.cells)
    hide(S.accent)
    if S.fillMask then
        S.fillMask:Shape(nil, nil)
    end
    return had ~= nil
end

-- Draws the style. True when the frame the highlights follow changed (the caller draws them again).
function PlateStyle.Apply(P)
    local style, shape = P.plateStyle, P.shape
    if not style or not shape then
        return PlateStyle.Clear(P)
    end
    local S = P.styleParts
    if not S then
        S = {}
        P.styleParts = S
    end
    local w, h = P.baseW, P.baseH
    local frame = P.shapeFrame
    local edge, accent, dark = NP.PlateColors(P)
    local hadGeo = P.outerGeo
    local outer
    if style.case then
        outer = case(P, S, style, w, h)
    else
        hideBody(S.case)
    end
    P.outerGeo, P.outerBox = outer, outer and S.case.box or nil
    if style.chip then
        chip(P, S, style)
    else
        hideBody(S.chip)
    end
    if style.tab then
        tab(P, S, style, w, h)
    else
        hideBody(S.tab)
    end
    if style.accent == "bar" then
        local contour = line(S, "accent", frame, "BORDER")
        contour:Put(P, shape:End(0, px(2)))
        contour:SetColor(accent[1], accent[2], accent[3], 1)
        contour:SetShown(true)
    else
        hide(S.accent)
    end
    if style.brackets then
        local contour = line(S, "brackets", frame, "BORDER")
        contour:Put(P, shape:Brackets(px(4), px(2), w * 0.14, h * 0.5))
        contour:SetColor(edge[1], edge[2], edge[3], 1)
        contour:SetShown(true)
    else
        hide(S.brackets)
    end
    if style.cells then
        local contour = line(S, "cells", frame, "BACKGROUND")
        contour:Put(P, shape:Cells(style.cells, px(1)))
        contour:SetColor(dark[1], dark[2], dark[3], 0.9)
        contour:SetShown(true)
    else
        hide(S.cells)
    end
    PlateStyle.Fill(P)
    return hadGeo ~= outer
end
