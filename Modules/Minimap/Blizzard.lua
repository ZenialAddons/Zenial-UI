local ADDON, ns = ...

local C, E = ns.C, ns.E
local MM = ns.MM

local type, ipairs = type, ipairs

-- What the module does to Blizzard's minimap frames (all named in Blizzard_Minimap/Mainline/Minimap.xml, GameTime.xml,
-- AddonCompartment.xml and Camelot/Diel.lua). Alpha, mouse and anchors of single frames only: nothing is hidden with
-- Hide (the client shows and hides most of them itself), nothing is re-parented, and MinimapCluster, MinimapContainer
-- and Minimap keep the parents and anchors Edit Mode gave them. Every call is guarded and every change is reversible:
-- Restore puts the saved alpha, mouse state and anchors back. All of it runs out of combat, and only after the own part
-- (the mask) works.
local saved = setmetatable({}, { __mode = "k" })

local function remember(object)
    local rec = saved[object]
    if rec then
        return rec
    end
    rec = { alpha = 1, points = {} }
    if type(object.GetAlpha) == "function" then
        rec.alpha = object:GetAlpha()
    end
    if type(object.IsMouseEnabled) == "function" then
        rec.mouse = object:IsMouseEnabled()
    end
    for i = 1, object:GetNumPoints() do
        rec.points[i] = { object:GetPoint(i) }
    end
    saved[object] = rec
    return rec
end

local function setAlpha(object, alpha)
    object:SetAlpha(alpha)
    return true
end

local function setMouse(object, on)
    object:EnableMouse(on)
    return true
end

-- Hides (alpha 0, no mouse) or brings back (the saved alpha and mouse state) one frame; a frame already in the wanted
-- state is not touched. `name` is the circuit breaker group.
local function hide(object, hidden, name)
    local rec = remember(object)
    if (rec.hidden == true) == hidden then
        return
    end
    rec.hidden = hidden
    C.guard(name, setAlpha, object, hidden and 0 or rec.alpha)
    if rec.mouse ~= nil and type(object.EnableMouse) == "function" then
        C.guard(name, setMouse, object, (not hidden) and rec.mouse or false)
    end
end

local function hideAll(list, hidden, name)
    for _, object in ipairs(list) do
        hide(object, hidden, name)
    end
end

local function place(object, point, relative, relativePoint, x, y)
    object:ClearAllPoints()
    object:SetPoint(point, relative, relativePoint, x, y)
    return true
end

local function restorePoints(object)
    local rec = saved[object]
    if not rec or not rec.moved or #rec.points == 0 then
        return true
    end
    rec.moved = false
    object:ClearAllPoints()
    for i = 1, #rec.points do
        local p = rec.points[i]
        object:SetPoint(p[1], p[2], p[3], p[4], p[5])
    end
    return true
end

-- The frames, looked up when needed (some exist only once their Blizzard addon part ran).
local function frames()
    local cluster, map = _G.MinimapCluster, _G.Minimap
    local tracking = cluster and cluster.Tracking
    return {
        cluster = cluster, map = map, tracking = tracking, trackingButton = tracking and tracking.Button,
        borderTop = cluster and cluster.BorderTop, zoneButton = cluster and cluster.ZoneTextButton,
        dial = cluster and cluster.DielFrame, calendar = _G.GameTimeFrame, compartment = _G.AddonCompartmentFrame,
        compass = _G.MinimapCompassTexture, underlay = _G.MinimapCompassTextureUnderlay,
        zoomIn = map and map.ZoomIn, zoomOut = map and map.ZoomOut,
    }
end

local function present(list)
    local out = {}
    for _, object in ipairs(list) do
        if type(object) == "table" then
            out[#out + 1] = object
        end
    end
    return out
end

-- Mask --------------------------------------------------------------------------------------------------------------

local function setMask(map, asset)
    map:SetMaskTexture(asset)
    return true
end

-- Square: the plain white texture; round: the client's own mask. True when the mask is set (or already was).
function MM.ApplyMask()
    local map = _G.Minimap
    if type(map) ~= "table" or type(map.SetMaskTexture) ~= "function" then
        return false
    end
    local state = MM.state
    state.applying = true
    local ok = C.guard("minimap.mask", setMask, map, MM.Mask())
    state.applying = false
    return ok == true
end

-- Mouse wheel zoom. The client's own minimap already has a wheel script (MinimapMixin:OnMouseWheel); it is left alone.
-- Only a map without one gets this handler, which stays inside the zoom levels (GetZoomLevels is their number).
local function onWheel(map, delta)
    local levels, zoom = map:GetZoomLevels(), map:GetZoom()
    if type(levels) ~= "number" or type(zoom) ~= "number" or type(delta) ~= "number" then
        return
    end
    local target = zoom + (delta > 0 and 1 or -1)
    if target < 0 then
        target = 0
    elseif target > levels - 1 then
        target = levels - 1
    end
    if target ~= zoom then
        map:SetZoom(target)
    end
end

local function installWheel(map)
    if type(map.GetScript) ~= "function" or map:GetScript("OnMouseWheel") ~= nil then
        return false
    end
    map:EnableMouseWheel(true)
    map:SetScript("OnMouseWheel", function(self, delta)
        C.guard("minimap.wheel.run", onWheel, self, delta)
    end)
    return true
end

function MM.ApplyWheel()
    local map = _G.Minimap
    if type(map) == "table" then
        C.guard("minimap.wheel", installWheel, map)
    end
end

-- Art, options, indicator corners ----------------------------------------------------------------------------------------

-- Blizzard's frame art: the compass ring and its underlay, the top border and the old zone text button (the own bar
-- replaces it, including the click that opens the world map).
local function artList(f)
    return present({ f.compass, f.underlay, f.borderTop, f.zoneButton })
end

-- A corner of the map keeps the indicator inside the round map as well: 14.6 % of the width is where a circle
-- leaves a square corner.
local function corner(map)
    local cfg = MM.Cfg()
    local inset = 2
    if cfg.shape == "round" then
        local width = map:GetWidth()
        if type(width) == "number" then
            inset = inset + math.floor(width * 0.146 + 0.5)
        end
    end
    return inset
end

-- Tracking (the mail and crafting order icons hang below it), the calendar and the addon compartment move into the
-- corners of the map; buttons other addons attach to the minimap are not touched.
local function indicators(f, own)
    if not f.map then
        return
    end
    local inset = corner(f.map)
    local list = {
        { f.tracking, "TOPLEFT", inset, -inset }, { f.calendar, "TOPRIGHT", -inset, -inset },
        { f.compartment, "BOTTOMRIGHT", -inset, inset },
    }
    for _, item in ipairs(list) do
        local object = item[1]
        if type(object) == "table" then
            local rec = remember(object)
            if own then
                rec.moved = true
                C.guard("minimap.place", place, object, item[2], f.map, item[2], item[3], item[4])
            else
                C.guard("minimap.unplace", restorePoints, object)
            end
        end
    end
end

-- Applies (own = true) or takes back (own = false) everything the module does to Blizzard's frames. Out of combat.
function MM.ApplyBlizzard(own)
    local f = frames()
    local cfg = MM.Cfg()
    hideAll(artList(f), own, "minimap.art")
    hideAll(present({ f.dial }), own and cfg.hideDial, "minimap.dial")
    hideAll(present({ f.zoomIn, f.zoomOut }), own and cfg.hideZoom, "minimap.zoom")
    hideAll(present({ f.calendar }), own and cfg.hideCalendar, "minimap.calendar")
    hideAll(present({ f.tracking, f.trackingButton }), own and cfg.hideTracking, "minimap.tracking")
    indicators(f, own)
end

-- Runs the whole thing: the own part first, the Blizzard part after it, out of combat only.
function MM.Apply()
    if not MM.Build() then
        return
    end
    MM.Rescale()
    MM.LayoutZone()
    MM.UpdateZone()
    MM.ApplyWheel()
    E.AfterCombat("zui_minimap_apply", function()
        local ok = MM.ApplyMask()
        MM.state.maskOk = ok
        MM.SetOwnShown(ok)
        MM.ApplyBlizzard(ok)
    end)
end
