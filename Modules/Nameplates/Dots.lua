local ADDON, ns = ...

local C, D, NP = ns.C, ns.D, ns.NP

local pairs = pairs
local UnitIsDeadOrGhost = UnitIsDeadOrGhost

-- The DoT forecast on the health bar of hostile plates (DOT-FORECAST.md 7). The service and the display (ns.Dots,
-- ns.Dots.Widget) load after the nameplates and may be missing: every function looks them up when it runs and does nothing
-- without them. A plate that is released shows and remembers nothing of its old unit.

local function widgetApi()
    local Dots = ns.Dots
    return Dots, Dots and Dots.Widget
end

-- The plate is bound to a unit: remember its guid when it is readable (the entry follows the guid across plates).
function NP.DotBind(P)
    local Dots = widgetApi()
    -- false: known to be unreadable, Dots.For does not look it up again on every message
    P.dotGuid = nil
    if Dots and P.hostile then
        P.dotGuid = Dots.Guid(P.unit) or false
    end
    NP.DotUpdate(P)
end

-- Where the number of the forecast stands on plates: "right" of the kill mark (the default), "inside" the bar or "above" the
-- kill mark; nil while no number is shown on plates. NP.Style makes room for it (and moves the forecast behind the icons
-- that stand right of the bar).
local PLACES = { right = true, inside = true, above = true }

function NP.DotNumberPlace()
    local Dots = ns.Dots
    local profile = ns.DB.profile
    local cfg = profile and profile.modules and profile.modules.dots
    if not (Dots and Dots.Widget and Dots.Active and Dots.Active()) or type(cfg) ~= "table" then
        return nil
    end
    if cfg.plates == false or cfg.number ~= true then
        return nil
    end
    return PLACES[cfg.plateNumber] and cfg.plateNumber or "right"
end

-- The widget stands behind what is on the right of the bar (NP.Style: P.dotShift).
local function place(P, w)
    local shift = P.dotShift or 0
    local inset = NP.ShapeInset(P, D.type.tiny)
    if w.shiftX ~= shift or w.insetX ~= inset then
        w.shiftX, w.insetX = shift, inset
        w.styleVer = nil -- the window and the number are anchored again with the next style
    end
end

local function create(P, W)
    -- The client draws the children of a clipping frame on that frame's own level, so the frame of the strips itself has to lie
    -- above the bar: the widget's default, one level above the bar (below the border at + 5). The kill mark lies above the
    -- target highlight (+ 15).
    local w = W.New(P, P.bar, { place = "right", kind = "plate", iconLevel = P:GetFrameLevel() + 16,
        numKey = "plateNumber", shiftX = P.dotShift })
    if w then
        W.Size(w, NP.BaseSize(P))
        place(P, w)
        W.Style(w)
        P.dotW = w
        NP.CutDots(P)
    end
    return w
end

-- Shows the forecast of the plate's unit, or takes it away. Plates that have no widget and no entry cost a few reads.
function NP.DotUpdate(P)
    local Dots, W = widgetApi()
    if not W then
        return
    end
    local entry
    if P.bound and P.barOn and P.hostile and Dots.Active() then
        local db = Dots.M and Dots.M.db
        if db and db.plates == true then
            entry = Dots.For(P.unit, P.dotGuid)
        end
    end
    if entry and C.plain(UnitIsDeadOrGhost(P.unit)) == true then
        entry = nil
    end
    local w = P.dotW
    if entry and w and w.on and w.entry == entry and w.ver == entry.ver and w.styleVer == W.version then
        return -- nothing changed; the health events keep the limits current
    end
    if entry then
        w = w or create(P, W)
        if w then
            W.Style(w)
            W.Show(w, P.unit, entry)
        end
    elseif w and w.on then
        W.Hide(w)
    end
end

-- UNIT_HEALTH and UNIT_MAXHEALTH of a plate that shows a forecast: only the limits.
function NP.DotHealth(P)
    local w = P.dotW
    if w and w.on then
        ns.Dots.Widget.Health(w, P.unit)
    end
end

function NP.DotUnbind(P)
    local w = P.dotW
    if w and w.on then
        ns.Dots.Widget.Hide(w)
    end
    P.dotGuid = nil
end

-- The plate got a new size or shape.
function NP.DotStyle(P, width, height)
    local w = P.dotW
    if not w then
        return
    end
    local W = ns.Dots.Widget
    W.Size(w, width, height)
    place(P, w)
    W.Style(w)
    NP.CutDots(P)
    if not P.barOn then
        W.Hide(w)
    end
end

-- Every bound plate: the forecast changed (ZUI_DOTS), or the module, a setting or the theme did (restyle).
function NP.DotAll()
    local M = NP.M
    if not M then
        return
    end
    for _, P in pairs(M.bound) do
        NP.DotUpdate(P)
    end
end

-- The settings or the module of the forecast changed: when that moves the number, the plates make room for it again.
function NP.DotRestyle()
    local M = NP.M
    if M and (NP.DotNumberPlace() or false) ~= NP.dotSig then
        NP.version = NP.version + 1
        NP.Context.Update() -- (the context follows the new version before the plates are styled)
        for _, P in pairs(M.bound) do
            NP.RestylePlate(P) -- (the sequence of every restyle: Module.lua refresh)
        end
    end
    NP.DotAll()
end

local function getPlate(unit)
    return C_NamePlate.GetNamePlateForUnit(unit)
end

-- The plate of a unit token as the service wants it: the token of a bound plate of ours, or nil. A client that cannot
-- answer is a normal outcome.
function NP.DotResolve(unit)
    local M = NP.M
    local plate = C.call(getPlate, unit)
    if plate == nil then
        return nil
    end
    local P = M.byPlate[plate]
    if P and P.bound then
        return P.unit
    end
    return nil
end
