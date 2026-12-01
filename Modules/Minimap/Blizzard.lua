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

-- Reads never raise: a frame whose reads fail is remembered with what could be read (nothing to restore for the rest).
local function remember(object)
    local rec = saved[object]
    if rec then
        return rec
    end
    rec = { alpha = 1, points = {} }
    saved[object] = rec
    pcall(function()
        if type(object.GetAlpha) == "function" then
            rec.alpha = object:GetAlpha()
        end
        if type(object.IsMouseEnabled) == "function" then
            rec.mouse = object:IsMouseEnabled()
        end
    end)
    pcall(function()
        local points = {}
        for i = 1, object:GetNumPoints() do
            points[i] = { object:GetPoint(i) }
        end
        rec.points = points
    end)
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
-- state is not touched. `name` is the circuit breaker key of this one frame.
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

-- Every frame of a list has its own breaker key (`prefix.frameName`), so one bad frame never stops the others.
local function hideOne(object, hidden, name)
    if type(object) == "table" then
        hide(object, hidden, name)
    end
end

local function hideAll(f, names, hidden, prefix)
    for _, key in ipairs(names) do
        local object = f[key]
        if type(object) == "table" then
            hide(object, hidden, prefix .. "." .. key)
        end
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
        zoomIn = map and map.ZoomIn, zoomOut = map and map.ZoomOut, clock = _G.TimeManagerClockButton,
        indicator = cluster and cluster.IndicatorFrame, difficulty = cluster and cluster.InstanceDifficulty,
        coords = cluster and cluster.MinimapContainer and cluster.MinimapContainer.PlayerCoords,
    }
end

-- The frames of Blizzard's part as a set (frame -> true), built once per scan by callers that test many children.
function MM.BlizzardParts()
    local set = {}
    for _, part in pairs(frames()) do
        set[part] = true
    end
    return set
end

-- True for a frame of Blizzard's part named above (the zoom buttons among them): buttons of other addons are the rest.
-- `parts` is an optional set from MM.BlizzardParts().
function MM.IsBlizzardPart(object, parts)
    return (parts or MM.BlizzardParts())[object] == true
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
local ART = { "compass", "underlay", "borderTop", "zoneButton" }

-- The client sets the alpha of the zone text button again (zone changes, skin refreshes): while the module wants it
-- hidden, the alpha goes back to 0. Installed once; the passed value is not read.
local zoneHooked, zoneBusy = false, false

local function watchZone(button)
    if zoneHooked or type(button) ~= "table" or type(_G.hooksecurefunc) ~= "function" then
        return
    end
    zoneHooked = true
    C.guard("minimap.art.zoneHook", function()
        _G.hooksecurefunc(button, "SetAlpha", function(self)
            local rec = saved[self]
            if zoneBusy or not rec or rec.hidden ~= true then
                return
            end
            zoneBusy = true
            pcall(self.SetAlpha, self, 0)
            zoneBusy = false
        end)
        return true
    end)
end

-- Blizzard's art follows the own frames in one place: hidden while they are in use, restored otherwise.
function MM.SyncArt(own)
    local f = frames()
    if own then
        watchZone(f.zoneButton)
    end
    hideAll(f, ART, own, "minimap.art")
end

-- The own frames and Blizzard's art in one step (every path that shows or removes the own frames comes here).
function MM.SetOwn(ok)
    MM.SetOwnShown(ok)
    MM.ApplyBlizzard(ok)
end

-- A corner of the map keeps the indicator inside the round map as well: 14.6 % of the width is where a circle
-- leaves a square corner. The collector button of Collector.lua sits in a corner as well.
function MM.CornerInset(map)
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

-- Tracking, the calendar, the addon compartment, the instance difficulty and the indicator frame (the mail and crafting
-- order icons) move into the corners of the map; the difficulty hangs below the calendar, in the corner itself while
-- the calendar is hidden or missing; buttons other addons attach to the minimap are not touched. The client hangs the indicator
-- frame above the left end of its zone text button (Blizzard_Minimap/Camelot/Minimap.lua), which is where the own zone
-- bar draws the name of the zone: the mail icon sat on the text.
local function indicators(f, own)
    if not f.map then
        return
    end
    local inset = MM.CornerInset(f.map)
    local list = {
        { f.tracking, "TOPLEFT", inset, -inset }, { f.calendar, "TOPRIGHT", -inset, -inset },
        { f.compartment, "BOTTOMRIGHT", -inset, inset }, { f.indicator, "BOTTOMLEFT", inset, inset },
    }
    -- The collector button owns the bottom right corner; the compartment hangs left of it while the button shows.
    local knob, gap = nil, nil
    if MM.CollectorKnob then
        knob, gap = MM.CollectorKnob()
    end
    if knob then
        list[3] = { f.compartment, "BOTTOMRIGHT", -gap, 0, knob, "BOTTOMLEFT" }
    end
    if type(f.calendar) == "table" and not MM.Cfg().hideCalendar then
        list[#list + 1] = { f.difficulty, "TOPRIGHT", 0, -2, f.calendar, "BOTTOMRIGHT" }
    else
        list[#list + 1] = { f.difficulty, "TOPRIGHT", -inset, -inset }
    end
    for _, item in ipairs(list) do
        local object = item[1]
        if type(object) == "table" then
            local rec = remember(object)
            if own then
                rec.moved = true
                C.guard("minimap.place", place, object, item[2], item[5] or f.map, item[6] or item[2], item[3], item[4])
            else
                C.guard("minimap.unplace", restorePoints, object)
            end
        end
    end
end

-- Blizzard anchors the difficulty and the indicator frame again whenever the cluster changes its header or the tracking
-- button shows (SetHeaderUnderneath, MiniMapIndicatorFrame_UpdatePosition): back into the corners. Out of combat.
function MM.SyncIndicators()
    E.AfterCombat("zui_minimap_indicators", function()
        if MM.state.maskOk == true then
            indicators(frames(), true)
        end
    end)
end

-- The clock (Blizzard_TimeManager, loaded at login). The client anchors it to the right end of its zone text button
-- (Camelot/Blizzard_TimeManagerOverrides.lua), which is hidden while the own zone bar shows. While that bar is shown
-- all the time ("top", "bottom") the clock sits at its right end and the zone text ends left of it; otherwise it goes
-- back to where the client had it.
local function placeClock(button, zone)
    button:ClearAllPoints()
    button:SetPoint("RIGHT", zone, "RIGHT", 0, 0)
    button:SetFrameLevel(zone:GetFrameLevel() + 2)
    return true
end

-- "inside": the clock sits in the middle of the bottom edge of the map, above it.
local function placeClockInside(button, map)
    button:ClearAllPoints()
    button:SetPoint("BOTTOM", map, "BOTTOM", 0, 2)
    button:SetFrameLevel(map:GetFrameLevel() + 4)
    return true
end

local function restoreClock(button)
    local rec = saved[button]
    if not rec or not rec.moved then
        return true
    end
    restorePoints(button)
    if rec.level then
        button:SetFrameLevel(rec.level)
    end
    return true
end

local function clock(f, own)
    local button, zone = f.clock, MM.frames.zone
    if type(button) ~= "table" or not zone then
        MM.ZoneTextEnd(nil)
        return
    end
    local mode = MM.Cfg().zoneText
    local rec = remember(button)
    if own and mode == "inside" and type(f.map) == "table" then
        if rec.level == nil then
            local ok, level = pcall(button.GetFrameLevel, button)
            rec.level = ok and level or false
        end
        rec.moved = true
        C.guard("minimap.clock", placeClockInside, button, f.map)
    elseif own and (mode == "top" or mode == "bottom") then
        if rec.level == nil then
            local ok, level = pcall(button.GetFrameLevel, button)
            rec.level = ok and level or false
        end
        rec.moved = true
        if C.guard("minimap.clock", placeClock, button, zone) then
            MM.ZoneTextEnd(button)
            return
        end
    else
        C.guard("minimap.clock", restoreClock, button)
    end
    MM.ZoneTextEnd(nil)
end

-- The player coordinates (Minimap.xml: MinimapContainer.PlayerCoords, 18 below the map) sit inside the map at its bottom edge,
-- so that the box of the map has no gap below it. In the zone text mode "inside" the clock stands there, and they hang above
-- it. Blizzard anchors them only once (the CVar changes only their text), so nothing hooks them. They get a level above the
-- map while they sit in it (the saved one comes back with the points).
local function placeCoords(coords, map, y)
    coords:ClearAllPoints()
    coords:SetPoint("BOTTOM", map, "BOTTOM", 0, y)
    coords:SetFrameLevel(map:GetFrameLevel() + 4)
    return true
end

local function restoreCoords(coords)
    local rec = saved[coords]
    if not rec or not rec.moved then
        return true
    end
    restorePoints(coords)
    if rec.level then
        coords:SetFrameLevel(rec.level)
    end
    return true
end

local function coordinates(f, own)
    local coords = f.coords
    if type(coords) ~= "table" then
        return
    end
    local rec = remember(coords)
    if own and type(f.map) == "table" then
        local y = 2
        local button = f.clock
        if MM.Cfg().zoneText == "inside" and type(button) == "table" and button:IsShown() then
            local ok, height = pcall(button.GetHeight, button)
            y = y + (ok and type(height) == "number" and not C.secret(height) and height or 14) + 2
        end
        if rec.level == nil then
            local ok, level = pcall(coords.GetFrameLevel, coords)
            rec.level = ok and level or false
        end
        rec.moved = true
        C.guard("minimap.coords", placeCoords, coords, f.map, y)
    else
        C.guard("minimap.coords", restoreCoords, coords)
    end
end

-- The zone text mode changed: only the clock and the coordinates above it follow. Out of combat, like everything on Blizzard's frames.
function MM.SyncClock()
    E.AfterCombat("zui_minimap_clock", function()
        local f, own = frames(), MM.state.maskOk == true
        clock(f, own)
        coordinates(f, own)
    end)
end

-- The queue button (the LFG eye, QueueStatusButton). The client anchors it to the edge of a round map
-- (Camelot/QueueStatusFrameOverrides.lua, UpdateDefaultAnchor), which leaves it towards the middle of a square one. While
-- the own square map shows and the button is in its default place, it sits inside the bottom left corner of the map; one
-- the player moved in Edit Mode stays where it is. It is an Edit Mode system: SetPoint and ClearAllPoints are overridden
-- there, so only the Base methods anchor it. Out of combat.
local QUEUE_INSET = 2

local function queueAnchor(button, map)
    local clear, set = button.ClearAllPointsBase, button.SetPointBase
    clear(button)
    set(button, "BOTTOMLEFT", map, "BOTTOMLEFT", QUEUE_INSET, QUEUE_INSET)
    return true
end

local function queueRestore(button)
    local rec = saved[button]
    if not rec or not rec.moved or #rec.points == 0 then
        return true
    end
    rec.moved = false
    button:ClearAllPointsBase()
    for i = 1, #rec.points do
        local p = rec.points[i]
        button:SetPointBase(p[1], p[2], p[3], p[4], p[5])
    end
    return true
end

local function inDefaultPlace(button)
    if type(button.IsInDefaultPosition) ~= "function" then
        return true
    end
    local ok, value = pcall(button.IsInDefaultPosition, button)
    return ok and value == true
end

-- Blizzard anchors the button again (minimap scale, Edit Mode): a post-hook puts it back. Installed when the button is
-- first seen, since its Blizzard part may load after the module started.
local queueHooked = false

local function hookQueue(button)
    if queueHooked or type(_G.hooksecurefunc) ~= "function" or type(button.UpdateDefaultAnchor) ~= "function" then
        return
    end
    queueHooked = C.guard("minimap.hook.queue", function()
        _G.hooksecurefunc(button, "UpdateDefaultAnchor", function()
            MM.SyncQueue(nil)
        end)
        return true
    end) == true
end

-- `own` as in ApplyBlizzard; nil asks the state (the hook on UpdateDefaultAnchor).
function MM.SyncQueue(own)
    E.AfterCombat("zui_minimap_queue", function()
        local button, map = _G.QueueStatusButton, _G.Minimap
        if type(button) ~= "table" or type(map) ~= "table" or type(button.SetPointBase) ~= "function"
            or type(button.ClearAllPointsBase) ~= "function" then
            return
        end
        hookQueue(button)
        if own == nil then
            own = MM.state.maskOk == true
        end
        local cfg = MM.Cfg()
        if own and cfg and cfg.shape ~= "round" and inDefaultPlace(button) then
            local rec = saved[button]
            if not (rec and rec.moved) then
                saved[button] = nil -- Blizzard's anchor of now is what goes back
                rec = remember(button)
            end
            rec.moved = true
            C.guard("minimap.queue", queueAnchor, button, map)
        else
            C.guard("minimap.queue", queueRestore, button)
        end
    end)
end

-- Applies (own = true) or takes back (own = false) everything the module does to Blizzard's frames. Out of combat.
function MM.ApplyBlizzard(own)
    local f = frames()
    local cfg = MM.Cfg()
    MM.SyncArt(own)
    hideOne(f.dial, own and cfg.hideDial, "minimap.dial")
    hideAll(f, { "zoomIn", "zoomOut" }, own and cfg.hideZoom, "minimap.zoom")
    hideOne(f.calendar, own and cfg.hideCalendar, "minimap.calendar")
    hideAll(f, { "tracking", "trackingButton" }, own and cfg.hideTracking, "minimap.tracking")
    indicators(f, own)
    clock(f, own)
    coordinates(f, own)
    MM.SyncQueue(own)
    -- the minimap buttons of the ZENIAL addons follow the shape (Launcher.lua: on the edge of a square map)
    local hub = _G.ZenialMinimapHub
    if type(hub) == "table" and type(hub.RepositionAll) == "function" then
        C.guard("minimap.hub", hub.RepositionAll)
    end
    -- The buttons of other addons that LibDBIcon places: it places them at its PLAYER_LOGIN, which comes before this
    -- module defines the shape when the addon loads earlier (GetMinimapShape, Module.lua), so they stood on a circle.
    -- Its own call places them again with the shape that holds now; nothing is shown, hidden or locked by it.
    local stub = _G.LibStub
    local dbicon = type(stub) == "table" and type(stub.GetLibrary) == "function"
        and stub:GetLibrary("LibDBIcon-1.0", true) or nil
    if type(dbicon) == "table" and type(dbicon.SetButtonRadius) == "function" and type(dbicon.radius) == "number" then
        C.guard("minimap.dbicon", dbicon.SetButtonRadius, dbicon, dbicon.radius)
    end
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
        MM.SetOwn(ok)
        if MM.Relayout then
            MM.Relayout()
        end
    end)
    MM.SyncButtons()
end
