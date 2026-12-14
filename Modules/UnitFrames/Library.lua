local ADDON, ns = ...

local C, E = ns.C, ns.E

local pcall, type, ipairs = pcall, type, ipairs
local geterrorhandler = geterrorhandler
local CreateFrame = CreateFrame
local UnitExists = UnitExists
local RegisterUnitWatch, UnregisterUnitWatch = RegisterUnitWatch, UnregisterUnitWatch

-- The unit frame element library (ARCHITECTURE section 9). A unit frame is a SecureUnitButtonTemplate button
-- plus a list of elements; one OnEvent script per frame dispatches through prebuilt per-event arrays, so a
-- unit event costs a table lookup and one call per interested element and allocates nothing.
local UF = { elements = {}, frames = {}, singles = {}, owner = "unitframes", tickInterval = 0.25 }
ns.UF = UF

local TICK_KEY = "zui_uf_tick"

local function report(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end

-- def: Create(frame, cfg), Style(frame, cfg), Update(frame, event) (event nil = full update), optional
-- events (unit events; a list or function(frame, cfg) -> list), on = { [event] = fn } (specialised handlers),
-- feedbackEvents (unit events that always carry the unit "player"), globalEvents (events without a unit),
-- Preview(frame, fake), Hover(frame, on), Enabled(frame, cfg) -> boolean.
function UF.Element(name, def)
    assert(type(name) == "string" and type(def) == "table", "UF.Element(name, def)")
    def.name = name
    UF.elements[name] = def
    return def
end

-- Eventless units: the client sends no events for the target of a unit (ARCHITECTURE section 9).
function UF.IsEventless(unit)
    return unit ~= "target" and type(unit) == "string" and unit:sub(-6) == "target"
end

-- Dispatch ----------------------------------------------------------------------------------------------------

-- The arguments of the event go to the handlers too (UNIT_COMBAT needs them, Elements/HitText.lua).
local function onEvent(frame, event, ...)
    local list = frame.zuiEvents[event]
    if list then
        for i = 1, #list do
            local ok, err = pcall(list[i], frame, event, ...)
            if not ok then
                report(err)
            end
        end
    end
end

local function add(map, event, fn)
    local list = map[event]
    if not list then
        list = {}
        map[event] = list
    end
    list[#list + 1] = fn
end

local function handlerFor(def, event)
    return (def.on and def.on[event]) or def.Update
end

local onGlobal, onSwitch

-- Unregisters every event of a frame: the unit events and the "player" feedback events.
local function releaseEvents(frame)
    E.ReleaseUnitFrame(frame)
    local feedback = frame.zuiFeedback
    for i = 1, #feedback do
        frame:UnregisterEvent(feedback[i])
    end
end

local globalSeen = {}
local function ensureGlobal(event)
    if not globalSeen[event] and E.On(event, onGlobal, UF.owner) then
        globalSeen[event] = true
    end
end

-- Rebuilds the event tables of one frame from the elements that are enabled for its settings and
-- re-registers the unit events. Called at spawn, on restyle and when the unit changes.
local function rebuild(frame)
    local cfg, unit = frame.zuiCfg, frame.unit
    local active, events, names, global, hover, feedback = {}, {}, {}, {}, {}, {}
    local elements = frame.zuiElements
    for i = 1, #elements do
        local def = elements[i]
        if not def.Enabled or def.Enabled(frame, cfg) then
            active[#active + 1] = def
            local list = def.events
            if type(list) == "function" then
                list = list(frame, cfg)
            end
            if list then
                for j = 1, #list do
                    if not events[list[j]] then
                        names[#names + 1] = list[j]
                    end
                    add(events, list[j], handlerFor(def, list[j]))
                end
            end
            list = def.feedbackEvents
            if list then
                for j = 1, #list do
                    if unit == "player" then
                        if not events[list[j]] then
                            names[#names + 1] = list[j]
                        end
                    elseif not events[list[j]] then
                        feedback[#feedback + 1] = list[j]
                    end
                    add(events, list[j], handlerFor(def, list[j]))
                end
            end
            list = def.globalEvents
            if list then
                for j = 1, #list do
                    add(global, list[j], handlerFor(def, list[j]))
                    ensureGlobal(list[j])
                end
            end
            if def.Hover then
                hover[#hover + 1] = def.Hover
            end
        end
    end
    releaseEvents(frame)
    frame.zuiActive, frame.zuiEvents, frame.zuiGlobal, frame.zuiHover, frame.zuiFeedback = active, events, global, hover, feedback
    if frame.zuiPreview or frame.zuiEventless or frame.zuiSuspended or unit == nil then
        frame.zuiFeedback = {}
        return
    end
    E.UnitEvents(frame, frame.zuiOwner or UF.owner, unit, names, onEvent)
    for i = 1, #feedback do
        C.unitEvent(frame, feedback[i], "player")
    end
end
UF.Rebuild = rebuild

-- Global events: a plain loop over the (few) frames that listen. Hidden frames catch up on show.
function onGlobal(event, a1, a2)
    local frames = UF.frames
    for i = 1, #frames do
        local frame = frames[i]
        local list = frame.zuiGlobal[event]
        -- a group button the secure header shows before it gets its unit attribute has no unit yet: it waits for Retarget
        if list and not frame.zuiPreview and frame.unit ~= nil and frame:IsShown() then
            for j = 1, #list do
                local ok, err = pcall(list[j], frame, event, a1, a2)
                if not ok then
                    report(err)
                end
            end
        end
    end
end

-- Unit switches: which frames a global event concerns. Several triggers in one frame collapse into one
-- full update through E.NextFrame, keyed per frame (the key string is built once at spawn).
local SWITCH = {
    PLAYER_TARGET_CHANGED = function(frame)
        return frame.unit == "target" or frame.unit == "targettarget"
    end,
    PLAYER_FOCUS_CHANGED = function(frame)
        return frame.unit == "focus" or frame.unit == "focustarget"
    end,
    UNIT_PET = function(frame, a1)
        return frame.unit == "pet" and a1 == "player"
    end,
    INSTANCE_ENCOUNTER_ENGAGE_UNIT = function(frame)
        return frame.zuiBoss == true
    end,
    PLAYER_ENTERING_WORLD = function() return true end,
    GROUP_ROSTER_UPDATE = function() return true end,
}

-- Events after which the frame shows another unit: zuiSwitchGen counts them, so an element can tell a real switch
-- from a refresh of the same unit also while the unit's identity is secret (the portrait uses it).
local NEW_UNIT = { PLAYER_TARGET_CHANGED = true, PLAYER_FOCUS_CHANGED = true, UNIT_PET = true, INSTANCE_ENCOUNTER_ENGAGE_UNIT = true }

local function dispatch(event, a1)
    local rule = SWITCH[event]
    local frames = UF.frames
    for i = 1, #frames do
        local frame = frames[i]
        if rule(frame, a1) then
            if NEW_UNIT[event] then
                frame.zuiSwitchGen = (frame.zuiSwitchGen or 0) + 1
            end
            UF.Queue(frame)
        end
    end
end

-- GROUP_ROSTER_UPDATE comes in bursts (battlegrounds, raids forming) and concerns every frame: the first event is handled
-- at once, the rest of a 0.25 s window collapses into one trailing pass at its end, which reads the state as it is then.
local ROSTER_WINDOW = 0.25
local rosterAt, rosterTrailing = nil, false

local function rosterTrail()
    rosterTrailing = false
    rosterAt = GetTime()
    dispatch("GROUP_ROSTER_UPDATE")
end

function onSwitch(event, a1)
    if event == "GROUP_ROSTER_UPDATE" and C_Timer and C_Timer.After then
        local now = GetTime()
        if rosterAt and now - rosterAt < ROSTER_WINDOW then
            if not rosterTrailing then
                rosterTrailing = true
                C_Timer.After(rosterAt + ROSTER_WINDOW - now, rosterTrail)
            end
            return
        end
        rosterAt = now
    end
    dispatch(event, a1)
end

local switchReady = false
local function ensureSwitch()
    if switchReady then
        return
    end
    switchReady = true
    for event in pairs(SWITCH) do
        E.On(event, onSwitch, UF.owner)
    end
end

function UF.Queue(frame)
    E.NextFrame(frame.zuiEventKey, frame.zuiRun)
end

-- Updates ---------------------------------------------------------------------------------------------------

-- Full update of every enabled element. Hidden frames and frames whose unit does not exist wait for OnShow.
function UF.UpdateAll(frame)
    if frame.zuiPreview or not frame:IsShown() or frame.unit == nil or not UnitExists(frame.unit) then
        return
    end
    if UF.UpdateChrome then
        UF.UpdateChrome(frame)
    end
    local active = frame.zuiActive
    for i = 1, #active do
        local ok, err = pcall(active[i].Update, frame, nil)
        if not ok then
            report(err)
        end
    end
end

-- The shared 4 Hz ticker: only while at least one eventless frame is shown.
local ticking = 0

local function tick()
    local frames = UF.frames
    for i = 1, #frames do
        local frame = frames[i]
        if frame.zuiTicking then
            UF.UpdateAll(frame)
        end
    end
end

local function tickAdd(frame)
    if not frame.zuiTicking then
        frame.zuiTicking = true
        ticking = ticking + 1
        if ticking == 1 then
            E.Every(TICK_KEY, UF.tickInterval, tick)
        end
    end
end

local function tickRemove(frame)
    if frame.zuiTicking then
        frame.zuiTicking = false
        ticking = ticking - 1
        if ticking == 0 then
            E.Cancel(TICK_KEY)
        end
    end
end

function UF.Ticking()
    return ticking
end

local function onShow(frame)
    if frame.zuiEventless then
        tickAdd(frame)
    end
    UF.Queue(frame)
end

local function onHide(frame)
    tickRemove(frame)
end

-- Tooltip and hover ---------------------------------------------------------------------------------------------

-- Like C.guard without the session breaker: one odd item or unit must not switch the function off for everybody. The first
-- failures per key are logged, the count stays for the diagnosis page.
local function soft(key, fn, ...)
    local ok, a, b = pcall(fn, ...)
    if ok then
        return a, b
    end
    local count = (C.counts[key] or 0) + 1
    C.counts[key] = count
    if count <= 3 then
        C.LogFailure(key, a)
    end
    return nil
end

local function tooltipUnit(frame)
    GameTooltip_SetDefaultAnchor(GameTooltip, frame)
    GameTooltip:SetUnit(frame.unit)
end

local function onEnter(frame)
    local hover = frame.zuiHover
    for i = 1, #hover do
        hover[i](frame, true)
    end
    -- no unit (a secure-header button before its unit attribute arrives): SetUnit(nil) raises through securecall, which the pcall cannot catch
    if not frame.zuiPreview and frame.unit ~= nil and GameTooltip and GameTooltip_SetDefaultAnchor then
        soft("uf.tooltip", tooltipUnit, frame)
    end
end

local function onLeave(frame)
    local hover = frame.zuiHover
    for i = 1, #hover do
        hover[i](frame, false)
    end
    if GameTooltip then
        if GameTooltip.FadeOut then
            GameTooltip:FadeOut()
        else
            GameTooltip:Hide()
        end
    end
end

-- Spawning --------------------------------------------------------------------------------------------------------

-- The part of the setup that touches no protected attribute of the frame itself.
local function init(frame, key, unit, cfg)
    frame.zuiKey, frame.unit, frame.zuiCfg = key, unit, cfg
    frame.zuiBoss = key:sub(1, 4) == "boss"
    frame.zuiEventKey = "zui_uf_update_" .. key
    frame.zuiUnitKey = "zui_uf_unit_" .. key
    frame.zuiEventless = unit ~= nil and UF.IsEventless(unit)
    frame.zuiW, frame.zuiH = cfg.width or 200, cfg.height or 40
    frame.zuiGeo = {}
    frame.zuiRun = function()
        UF.UpdateAll(frame)
    end
    frame.zuiElements = {}
    frame.zuiActive, frame.zuiEvents, frame.zuiGlobal, frame.zuiHover, frame.zuiFeedback = {}, {}, {}, {}, {}
end

-- Chrome, elements, scripts and the first restyle: child regions and scripts only, so it also runs on a
-- protected frame in combat.
local function build(frame, cfg, elementNames)
    if UF.CreateChrome then
        UF.CreateChrome(frame)
    end
    for i = 1, #elementNames do
        local def = UF.elements[elementNames[i]]
        assert(def, "unknown unit frame element: " .. tostring(elementNames[i]))
        frame.zuiElements[#frame.zuiElements + 1] = def
        if def.Create then
            def.Create(frame, cfg)
        end
    end
    frame:SetScript("OnEnter", onEnter)
    frame:SetScript("OnLeave", onLeave)
    frame:SetScript("OnShow", onShow)
    frame:SetScript("OnHide", onHide)
    UF.frames[#UF.frames + 1] = frame
    ensureSwitch()
    UF.Restyle(frame, cfg)
end

-- Protected creation: out of combat only. `cfg` is the unit's settings table (width, height, ...).
function UF.Spawn(key, unit, holder, cfg, elementNames)
    assert(not C.inCombat(), "UF.Spawn: unit frames are created out of combat")
    assert(type(key) == "string" and type(unit) == "string" and holder and type(cfg) == "table", "UF.Spawn arguments")
    local frame = CreateFrame("Button", "ZenialUIUnit_" .. key, holder, "SecureUnitButtonTemplate")
    init(frame, key, unit, cfg)

    frame:SetAttribute("unit", unit)
    frame:SetAttribute("*type1", "target")
    frame:SetAttribute("*type2", "togglemenu")
    frame:RegisterForClicks("AnyUp")
    frame:SetSize(frame.zuiW, frame.zuiH)
    frame:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)

    build(frame, cfg, elementNames)

    -- the frames made by Spawn, for the click bindings of the group frames module (UF.OnSpawn is its hook)
    UF.singles[#UF.singles + 1] = frame
    if UF.OnSpawn then
        local ok, err = pcall(UF.OnSpawn, frame)
        if not ok then
            report(err)
        end
    end

    if unit == "player" then
        frame:Show()
    else
        frame:Hide()
        RegisterUnitWatch(frame)
        frame.zuiWatch = true
    end
    return frame
end

-- Turns a frame somebody else created (a button of a secure group header, or a plain preview frame) into a
-- library frame. No protected call on the frame: size, anchors, attributes, visibility and unit watch stay with the
-- creator, so this also runs in combat. `unit` may be nil until the creator assigns one (see UF.Retarget);
-- `owner` names the profiler owner of the unit events.
function UF.Adopt(frame, key, unit, cfg, elementNames, owner)
    assert(type(key) == "string" and frame and type(cfg) == "table", "UF.Adopt arguments")
    frame.zuiOwner = owner
    frame.zuiAdopted = true
    init(frame, key, unit, cfg)
    build(frame, cfg, elementNames)
    return frame
end

-- Re-points an adopted frame at another unit after its creator changed the unit attribute. Non-protected work
-- only (also in combat): the unit events move to the new unit, the elements that keep per-unit state follow
-- through their Retarget hook, and one full update is queued (several changes in a frame collapse into one).
function UF.Retarget(frame, unit)
    if frame.unit == unit then
        return
    end
    frame.unit = unit
    frame.zuiEventless = unit ~= nil and UF.IsEventless(unit)
    rebuild(frame)
    local elements = frame.zuiElements
    for i = 1, #elements do
        if elements[i].Retarget then
            local ok, err = pcall(elements[i].Retarget, frame, unit)
            if not ok then
                report(err)
            end
        end
    end
    if unit ~= nil then
        UF.Queue(frame)
    end
end

-- Re-points a frame at another unit. The attribute is protected, so in combat it waits.
function UF.SetUnit(frame, unit)
    local function apply()
        frame.unit = unit
        frame.zuiEventless = UF.IsEventless(unit)
        frame:SetAttribute("unit", unit)
        rebuild(frame)
        if frame:IsShown() then
            if frame.zuiEventless then
                tickAdd(frame)
            else
                tickRemove(frame)
            end
        end
        UF.UpdateAll(frame)
    end
    E.AfterCombat(frame.zuiUnitKey, apply)
end

-- Values the frames work out themselves (the settings no longer ask for them) --------------------------------------------------

-- Which side the portrait stands on: mirrored when the centre of the frame lies right of the middle of the screen. A frame
-- without a position yet (or a preview) keeps the side of its unit in the defaults.
function UF.MirrorOf(frame)
    if frame.zuiCfg and frame.zuiCfg.groupCell == true then
        return false
    end
    local cx = (frame.zuiOwner == nil and not frame.zuiPreview and frame.GetCenter) and frame:GetCenter() or nil -- previews have no place of their own
    local root = UIParent
    if type(cx) == "number" and root and root.GetWidth and root.GetEffectiveScale then
        local rw = root:GetWidth()
        if type(rw) == "number" and rw > 0 then
            local scale = frame.GetEffectiveScale and frame:GetEffectiveScale() or 1
            return cx * scale > rw * root:GetEffectiveScale() / 2
        end
    end
    local base = UF.defaults and UF.defaults[frame.zuiKey]
    return base ~= nil and base.mirror == true
end

-- The resource bar is on when its height is above 0. The settings of the group frames (cfg.groupCell, built by the group
-- module, not stored) add the gate of their own: the bar of a member is on only when its role asks for it.
function UF.PowerOn(cfg)
    local height = cfg and cfg.powerHeight
    if type(height) ~= "number" or height <= 0 then
        return false
    end
    return cfg.groupCell ~= true or (cfg.power ~= nil and cfg.power.enabled == true)
end

-- The height of the combo points follows the frame: 14 percent of its height, rounded, at least 3.
function UF.ComboHeight(frame)
    local h = frame.zuiH or (frame.zuiCfg and frame.zuiCfg.height)
    if type(h) ~= "number" then
        return nil
    end
    local value = math.floor(h * 14 / 100 + 0.5)
    return value < 3 and 3 or value
end

-- Styles every element for the (possibly new) settings and the current size, rebuilds the event tables for
-- the enabled elements and updates. Touches only children of the protected frame, so it runs in combat.
function UF.Restyle(frame, cfg)
    frame.zuiCfg = cfg or frame.zuiCfg
    cfg = frame.zuiCfg
    if UF.Geometry then
        UF.Geometry(frame)
    end
    local elements = frame.zuiElements
    for i = 1, #elements do
        local def = elements[i]
        if def.Style then
            local ok, err = pcall(def.Style, frame, cfg)
            if not ok then
                report(err)
            end
        end
    end
    rebuild(frame)
    if UF.LayoutBars then
        UF.LayoutBars(frame)
    end
    if frame.zuiPreview then
        UF.FeedPreview(frame, frame.zuiPreview)
    else
        UF.UpdateAll(frame)
    end
end

-- New size (root units). Protected, so it waits for the end of combat.
function UF.SetSize(frame, w, h)
    E.AfterCombat("zui_uf_size_" .. frame.zuiKey, function()
        frame.zuiW, frame.zuiH = w, h
        frame:SetSize(w, h)
        UF.Restyle(frame)
    end)
end

-- Preview ---------------------------------------------------------------------------------------------------------

function UF.FeedPreview(frame, fake)
    if UF.UpdateChromePreview then
        UF.UpdateChromePreview(frame, fake)
    end
    local active = frame.zuiActive
    for i = 1, #active do
        local def = active[i]
        if def.Preview then
            local ok, err = pcall(def.Preview, frame, fake)
            if not ok then
                report(err)
            end
        end
    end
end

-- fake: a plain table as ns.Preview.Unit returns it, or nil to restore the real unit. Protected calls
-- (unit watch, Show, Hide): out of combat, or inside the PLAYER_REGEN_DISABLED handler.
function UF.SetPreview(frame, fake)
    if fake then
        local starting = not frame.zuiPreview
        frame.zuiPreview = fake
        if starting then
            releaseEvents(frame)
            if frame.zuiWatch then
                UnregisterUnitWatch(frame)
                frame.zuiWatch = false
            end
        end
        frame:Show()
        UF.FeedPreview(frame, fake)
        return
    end
    if not frame.zuiPreview then
        return
    end
    frame.zuiPreview = nil
    rebuild(frame)
    if frame.unit ~= "player" then
        if not frame.zuiWatch then
            RegisterUnitWatch(frame)
            frame.zuiWatch = true
        end
        if not UnitExists(frame.unit) then
            frame:Hide()
        end
    end
    UF.UpdateAll(frame)
end

-- A frame whose unit is switched off at runtime: hidden, no events, no unit watch (out of combat).
function UF.Suspend(frame)
    frame.zuiSuspended = true
    tickRemove(frame)
    releaseEvents(frame)
    if frame.zuiWatch then
        UnregisterUnitWatch(frame)
        frame.zuiWatch = false
    end
    frame.zuiPreview = nil
    frame:Hide()
end

function UF.Resume(frame)
    frame.zuiSuspended = nil
    UF.Restyle(frame)
    if frame.unit == "player" then
        frame:Show()
    elseif not frame.zuiWatch then
        RegisterUnitWatch(frame)
        frame.zuiWatch = true
    end
end

-- For the elements: guarded call without the session breaker (see soft).
function UF.Soft(key, fn, ...)
    return soft(key, fn, ...)
end

-- Only the real frames made by UF.Spawn: adopted frames (settings page previews, group buttons) share keys with them.
function UF.Frame(key)
    for i = 1, #UF.frames do
        if UF.frames[i].zuiKey == key and not UF.frames[i].zuiAdopted then
            return UF.frames[i]
        end
    end
end
