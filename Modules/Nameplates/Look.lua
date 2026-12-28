local ADDON, ns = ...

local C, D, NP = ns.C, ns.D, ns.NP

local type, pairs = type, pairs
local px = ns.Pixel.px

-- The look of the health bar: which visual design a plate wears, and the shape of the bar that follows from it. ONE resolver for the
-- plates of the game and the example plates, so both show the same.
-- The option `look` of the health bar says it:
--   global   the visual design of the profile (Design/VisualDesigns.lua)
--   fixed    always the design named by `lookDesign`; an unknown one draws like "own"
--   own      no visual design: the design looks as it was made
--   unset    nothing was ever chosen (the default of the schema, never stored, no choice of the designer): the rule from before the option.
--            The unedited default template wears the design of the profile, also as the chosen standard or by a rule
--            (NP.IsPlainStandard); every other design is its own.
-- The first change of an unedited template and a copy of one store "global" (NP.AdoptLook); a design a player already changed stays
-- unset until the player chooses.
-- The option `style` names a style of the plate (PlateStyle.lua): it gives the bar its shape whatever design the plate wears, the design
-- gives the colours. "standard" (the default, never stored) is what the design gives by itself.
--   NP.ResolveLook(P)          sets P.lookView (view of the visual design or nil), P.plateStyle (the style or nil) and P.shape
--                              (geometry of ns.BarShape or nil)
--   NP.LookOf(design, id)      what the designer shows: "global" | "fixed" | "own", id of the visual design that is drawn (or nil)
--   NP.AdoptLook(design)       a copy with "global" where nothing is chosen
--   NP.UsesLook(design)        does the design store one of the options (decides the version of the book and of an export)
--   NP.Cut(P, texture)         gives a texture that covers the bar the shape of the bar (nothing on a rectangular bar)
--   NP.CutDots(P)              the same for the strips of the DoT forecast
--   NP.ShapeInset(P, size)     what a text of this height loses at the right end of the bar
--   NP.StyleShape(P)           the contour of the bar and the masks of its own textures; true when the bar has a shape
--   NP.PaintClassBorder(P, r, g, b)  the colour of the rank border
local UNSET = "unset"

-- The part of a design that is the bar.
local function barOf(design)
    if type(design) == "table" and type(design.widgets) == "table" then
        for _, inst in pairs(design.widgets) do
            if type(inst) == "table" and inst.kind == "health" then
                return inst
            end
        end
    end
    return nil
end

local contexts = {} -- one table per visual design, so a plate that asks makes none

local function fixedView(id)
    local VD = ns.VisualDesigns
    if type(id) ~= "string" or not VD.IsKnown(id) then
        return nil
    end
    local context = contexts[id]
    if not context then
        context = { design = id }
        contexts[id] = context
    end
    return VD.ViewFor(context)
end

local function viewOf(P, options)
    local VD = ns.VisualDesigns
    if not VD then
        return nil
    end
    local look = options and options.look or UNSET
    if look == "global" then
        return VD.ViewFor()
    elseif look == "fixed" then
        return fixedView(options.lookDesign)
    elseif look == UNSET and NP.IsPlainStandard(P) then
        return VD.ViewFor()
    end
    return nil
end

-- The mask of the plate, made with its first shaped bar; false where the client refuses it (the bar stays a rectangle then).
local function maskOf(P)
    local mask = P.shapeMask
    if mask == nil then
        mask = ns.BarShape.Mask(P) or false
        P.shapeMask = mask
        if mask then
            -- a restyle of the bar may bring a new fill texture
            P.bar.zuiOnStyle = function()
                NP.CutBar(P)
            end
        end
    end
    return mask
end

function NP.ResolveLook(P)
    local inst = P.mode == "bar" and P.baseInst or nil
    if inst and C.broken[NP.Widgets.Get(inst.kind).guardKey] then
        inst = nil -- the bar is switched off after an error: nothing is drawn round it
    end
    local view = inst and viewOf(P, inst.options) or nil
    local style = inst and inst.options and NP.PlateStyles[inst.options.style] or nil
    local spec = style and style.bar or (view and view.params and view.params.barShape)
    local shape
    -- the lowest performance level draws no masks: the bar and its contour are the complete rectangle
    if spec and (P.detail or 1) >= 2 then
        shape = ns.BarShape.Get(spec, P.baseW, P.baseH)
        if shape and not maskOf(P) then
            shape = nil
        end
    end
    P.lookView, P.shape, P.plateStyle = view, shape, shape and style or nil
    if not (P.plateStyle and P.plateStyle.case) then
        P.outerGeo, P.outerBox = nil, nil -- the highlights follow the bar again, before they are drawn
    end
    if P.shapeMask then
        P.shapeMask:Shape(P, shape)
    end
end

function NP.Cut(P, texture)
    if P.shape then
        P.shapeMask:Put(texture)
    end
end

function NP.CutBar(P)
    if P.shape then
        local list = D.barTextures(P.bar)
        -- the end of the filling of a style has a mask of its own (PlateStyle.Fill): the bar cuts only its left end
        local fill = P.plateStyle and P.plateStyle.fill and P.bar:GetStatusBarTexture() or nil
        for i = 1, #list do
            P.shapeMask:Put(list[i], list[i] == fill and "left" or nil)
        end
    end
    NP.PlateStyle.Fill(P)
end

function NP.CutDots(P)
    if P.shape and P.dotW then
        local list = ns.Dots.Widget.Textures(P.dotW)
        for i = 1, #list do
            P.shapeMask:Put(list[i])
        end
        NP.PlateStyle.Fill(P)
    end
end

function NP.ShapeInset(P, size)
    local shape = P.shape
    if not shape then
        return 0
    end
    local half = size / shape.h / 2
    return shape:Inset(0.5 - half, 0.5 + half)
end

function NP.ShapeInsetLeft(P, size)
    local shape = P.shape
    if not shape then
        return 0
    end
    local half = size / shape.h / 2
    return shape:InsetLeft(0.5 - half, 0.5 + half)
end

function NP.StyleShape(P)
    local shape = P.shape
    local frame = P.shapeFrame
    if not shape then
        if frame then
            frame:Hide()
        end
        NP.PlateStyle.Clear(P)
        return false
    end
    if not frame then
        frame = CreateFrame("Frame", nil, P)
        frame:SetAllPoints(P)
        frame:SetFrameLevel(P.border:GetFrameLevel())
        frame:EnableMouse(false)
        P.shapeFrame, P.shapeContour = frame, ns.BarShape.Contour(frame, "BORDER")
    end
    local contour, style = P.shapeContour, P.plateStyle
    local edge, accent = NP.PlateColors(P)
    local alpha = D.surfaceAlpha(ns.Theme.borderAlpha)
    contour:Place(P, shape, 0, px(1))
    if style then
        contour:SetColor(edge[1], edge[2], edge[3], alpha) -- (the style draws its accent itself)
    else
        contour:SetColor(edge[1], edge[2], edge[3], alpha, accent[1], accent[2], accent[3])
    end
    contour:SetShown(true)
    frame:Show()
    NP.CutBar(P)
    -- the forms of the style; an error leaves the plain shaped bar
    local was = P.outerGeo
    local changed = C.guard("plates.style", NP.PlateStyle.Apply, P)
    if changed == nil and C.broken["plates.style"] then
        changed = NP.PlateStyle.Clear(P)
        if P.plateStyle then
            P.plateStyle = nil
            NP.CutBar(P) -- (the filling takes the whole mask of the bar again)
        end
    end
    if (changed or was ~= P.outerGeo) and P.baseInst then
        NP.BarParts.Acquire(P, P.baseInst) -- the highlights follow another contour now
    end
    contour:SetShown(P.outerGeo == nil) -- inside a body the bar has no line of its own
    return true
end

local SIDES = { "top", "bottom", "left", "right" }

function NP.PaintClassBorder(P, r, g, b)
    local cf = P.classFrame
    if P.shape and cf.contour then
        cf.contour:SetColor(r, g, b, 1)
        return
    end
    for i = 1, #SIDES do
        cf.lines[SIDES[i]]:SetColorTexture(r, g, b, 1)
    end
end

-- Designs ------------------------------------------------------------------------------------------------------------------------------

function NP.UsesLook(design)
    local inst = barOf(design)
    local o = inst and inst.options
    return type(o) == "table" and ((o.look ~= nil and o.look ~= UNSET) or o.lookDesign ~= nil
        or (o.style ~= nil and o.style ~= "standard"))
end

function NP.AdoptLook(design)
    local out = NP.DeepCopy(design)
    local inst = barOf(out)
    if inst and (type(inst.options) ~= "table" or inst.options.look == nil or inst.options.look == UNSET) then
        inst.options = type(inst.options) == "table" and inst.options or {}
        inst.options.look = "global"
    end
    return out
end

-- An unedited template: its first change and a copy of it take the visual design of the profile.
function NP.IsPristineTemplate(id)
    return NP.IsTemplateID(id) and NP.Templates.Get(id) ~= nil and not NP.TemplateEdited(id)
end

local probe = { mode = "bar", preview = true }

function NP.LookOf(design)
    local VD = ns.VisualDesigns
    local inst = barOf(design)
    local o = inst and type(inst.options) == "table" and inst.options or {}
    local look = o.look or UNSET
    if look == UNSET then
        probe.previewDesign = design
        look = NP.IsPlainStandard(probe) and "global" or "own"
        probe.previewDesign = nil
    end
    if look == "global" then
        return look, (VD.Effective())
    elseif look == "fixed" then
        return look, VD.IsKnown(o.lookDesign) and o.lookDesign or nil
    end
    return look, nil
end
