local ADDON, ns = ...

local C, UF = ns.C, ns.UF

local UnitIsDeadOrGhost = UnitIsDeadOrGhost

-- The DoT forecast on the health bar of the target and the focus frame (DOT-FORECAST.md 7). The service and the display
-- (ns.Dots, ns.Dots.Widget) load after the unit frames, so they are looked up when they are needed. Every other frame leaves
-- this element inert. The widget is made when a frame shows a forecast for the first time; its frames are plain children of
-- the (protected) unit frame, so this also runs in combat.

local Widget -- ns.Dots.Widget, set as soon as the first widget is made
local sample, sampleCaution

local function service()
    local Dots = ns.Dots
    return Dots, Dots and Dots.Widget
end

local function enabled(frame)
    local key = frame.zuiKey
    if key ~= "target" and key ~= "focus" then
        return false
    end
    local Dots, W = service()
    if not (W and Dots.Active()) then
        return false
    end
    local db = Dots.M and Dots.M.db
    return db ~= nil and db[key] == true
end

-- The health bar is the reference for the display; a widget that cannot be made leaves the frame without one.
local function widgetOf(frame)
    local w = frame.zuiDotW
    if w then
        return w
    end
    local _, W = service()
    if not W or not frame.zuiHealth then
        return nil
    end
    w = W.New(frame, frame.zuiHealth, { place = "top", kind = "unit", textParent = UF.TextLayer(frame),
        iconLevel = UF.TextLayer(frame):GetFrameLevel() + 1 })
    if w then
        Widget = W
        frame.zuiDotW = w
        W.Size(w, frame.zuiGeo.barWidth)
        W.Style(w)
        -- the bar may be cut by a mask (the round frames, a design with an identity): the strips take it too
        UF.Pill.Refresh(frame)
        UF.Family.ApplyIdentityMasks(frame)
    end
    return w
end

local function hide(frame)
    local w = frame.zuiDotW
    if w then
        Widget.Hide(w)
    end
end

local function update(frame)
    if not enabled(frame) then
        hide(frame)
        return
    end
    local unit = frame.unit
    local Dots = ns.Dots
    local entry = Dots.For(unit)
    if entry and C.plain(UnitIsDeadOrGhost(unit)) ~= true then
        local w = widgetOf(frame)
        if w then
            Widget.Style(w)
            Widget.Show(w, unit, entry)
        end
    else
        hide(frame)
    end
end

-- Only the limits: the health of a unit that shows a forecast changed.
local function onHealth(frame)
    local w = frame.zuiDotW
    if w and w.on then
        Widget.Health(w, frame.unit)
    end
end

-- The sample of the layout editor: two dots on the scale 0..1000.
local function sampleEntry()
    local Dots = ns.Dots
    local caution = Dots.Caution()
    if not sample or sampleCaution ~= caution then
        sample = Dots.Sample({ { amount = 120, school = 32 }, { amount = 80, school = 4 } })
        sampleCaution = caution
    end
    return sample
end

-- A switched module, a changed setting or the theme: events and styles of the two frames follow, content is drawn again.
local function refresh(frame)
    UF.Rebuild(frame)
    local w = frame.zuiDotW
    if w then
        if enabled(frame) then
            Widget.Style(w)
        else
            Widget.Hide(w)
        end
    end
    if frame.zuiPreview then
        UF.FeedPreview(frame, frame.zuiPreview)
    else
        UF.UpdateAll(frame)
    end
end

local function restyle()
    local target, focus = UF.Frame("target"), UF.Frame("focus")
    if target then
        refresh(target)
    end
    if focus then
        refresh(focus)
    end
end

local hooked = false

UF.Element("dotforecast", {
    events = { "UNIT_HEALTH", "UNIT_MAXHEALTH" },
    on = { UNIT_HEALTH = onHealth, UNIT_MAXHEALTH = onHealth },
    globalEvents = { "ZUI_DOTS" },
    Update = update,

    Enabled = function(frame)
        return enabled(frame)
    end,

    Create = function(frame)
        local key = frame.zuiKey
        if hooked or (key ~= "target" and key ~= "focus") then
            return
        end
        local _, W = service()
        if W then
            hooked = true
            W.OnRestyle(restyle)
        end
    end,

    Style = function(frame)
        local w = frame.zuiDotW
        if w then
            if enabled(frame) then
                Widget.Style(w)
            else
                Widget.Hide(w)
            end
        end
    end,

    Layout = function(frame)
        local w = frame.zuiDotW
        if w then
            Widget.Size(w, frame.zuiGeo.barWidth)
        end
    end,

    Preview = function(frame, fake)
        if not enabled(frame) or fake.dead then
            hide(frame)
            return
        end
        local w = widgetOf(frame)
        if w then
            Widget.Style(w)
            Widget.Preview(w, (fake.health or 0.5) * 1000, 1000, sampleEntry())
        end
    end,
})
