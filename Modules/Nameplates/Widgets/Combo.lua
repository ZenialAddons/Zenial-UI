local ADDON, ns = ...

local C, D, E, NP = ns.C, ns.D, ns.E, ns.NP

local L = ns.L
local Widgets = NP.Widgets
local secret = C.secret
local ALPHA_ON, ALPHA_OFF = C.ALPHA_ON, C.ALPHA_OFF
local floor, max, min = math.floor, math.max, math.min

-- The plate part "comboPoints": the combo points of the player on the plate of the current hostile target, in one of the six styles
-- of ClassBar/ComboStyle.lua, with an optional energy bar beside them (rogue, and the druid in cat form). The part is made on the plate
-- of every hostile unit (when the class has combo points) and only the plate of the target shows it: the target flag is the decision
-- of NP.IsTargetQuiet (plain, or secret and then only a boolean-driven alpha sees it). Moving along on a target change costs nothing
-- but the update of the parts that listen.
-- Where the count comes from: the part reads GetComboPoints("player", "target") itself, the way ClassBar/Combo.lua does (the class
-- bar may be switched off or hidden, and a plate must not depend on it). It listens to PLAYER_TARGET_CHANGED and to the message
-- ZUI_COMBO, which a small private frame sends for the power events of the player while a part is bound: the registry only
-- dispatches unit events of the plate's own unit, and listening to UNIT_POWER_UPDATE as a global event would wake the part for the
-- power of every unit in the world.
-- With the option `others` the plate of any other enemy that still holds points shows them too, paler and without empty places: in
-- Forever the points stay on an enemy until another one gets some, and GetComboPoints answers for every unit.
-- The count and the energy are never compared: they go to the sinks of ComboStyle / the status bar. The only decisions in Lua are
-- plain ones (the class, the form, a readable count for the colour of a full bar).

local LEVEL = 12
local DEFAULT_MAX, MAX_POINTS = 5, 12
local ENERGY_GAP = 2
local OTHER_ALPHA = 0.6 -- the points left on an enemy that is not the target

local DEFAULT_STYLE = "orbs"
local STYLE = { type = "string", default = DEFAULT_STYLE, values = { "orbs", "segments", "dots", "diamonds", "bars", "digit" } }

-- Helpers ------------------------------------------------------------------------------------------------------------------------

local function style()
    return ns.ComboStyle
end

local function pt()
    return ns.CBar and ns.CBar.PT
end

local function number(v)
    return not secret(v) and type(v) == "number"
end

-- The maximum of combo points; a secret or unreadable answer keeps `last` (the last readable value), the first time it is 5.
local function readMax(last)
    local keep = last or DEFAULT_MAX
    local types = pt()
    if not types or type(UnitPowerMax) ~= "function" then
        return keep
    end
    local m = C.guard("plates.combo.max", UnitPowerMax, "player", types.ComboPoints)
    if not number(m) or m < 1 then
        return keep
    end
    m = floor(m)
    return m > MAX_POINTS and MAX_POINTS or m
end

-- The count as the class bar reads it; a secret count is passed on untouched.
local function readCount(unit)
    local n
    if type(GetComboPoints) == "function" then
        n = C.guard("plates.combo.count", GetComboPoints, "player", unit)
    elseif pt() and type(UnitPower) == "function" then
        n = C.guard("plates.combo.power", UnitPower, "player", pt().ComboPoints)
    end
    if n == nil then
        return 0
    end
    return n
end

-- Cat form: the display power of the player is energy. A secret answer is not "cat".
local function isCat()
    local types = pt()
    if not types or type(UnitPowerType) ~= "function" then
        return false
    end
    local display = C.plain(UnitPowerType("player"))
    return display == types.Energy
end

-- Rogue and cat druid have energy to show; any other class has none.
local function hasEnergy(class)
    return class == "ROGUE" or (class == "DRUID" and isCat())
end

-- The druid shows combo points in cat form and while he holds readable ones on the target; every other class always.
local function wantsPoints(class, count)
    if class ~= "DRUID" then
        return true
    end
    return isCat() or (number(count) and count > 0)
end

-- One curve (alpha 1 below a full resource, 0 from it): the percentage of the client goes straight into SetAlpha.
local fullCurve
local function hideWhenFull()
    if fullCurve == nil and C.has.curves then
        local made = C.guard("plates.combo.curve", function()
            local curve = C_CurveUtil.CreateCurve()
            curve:SetType(Enum.LuaCurveType.Step)
            curve:AddPoint(0, 1)
            curve:AddPoint(0.9999, 0)
            return curve
        end)
        fullCurve = made or false
    end
    return fullCurve or nil
end

-- The feed ------------------------------------------------------------------------------------------------------------------------

local TARGET_EVENT = "COMBO_TARGET_CHANGED"
local FEED_EVENTS = { "UNIT_POWER_UPDATE", "UNIT_POWER_FREQUENT", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER" }
local feedFrame
local bound, boundCount = {}, 0

-- The power events of one change come in pairs (UNIT_POWER_UPDATE and UNIT_POWER_FREQUENT, and several per frame while
-- regenerating): one message per frame is enough, the part reads the current values.
local function fireCombo()
    E.Fire("ZUI_COMBO")
end

local function onFeed()
    E.NextFrame("zui_plates_combo_feed", fireCombo)
end

local function feedOn(el)
    if not bound[el] then
        bound[el] = true
        boundCount = boundCount + 1
    end
    if not feedFrame then
        feedFrame = CreateFrame("Frame")
    end
    if not E.unitFrames[feedFrame] then
        E.UnitEvents(feedFrame, NP.OWNER, "player", FEED_EVENTS, onFeed)
        C.event(feedFrame, TARGET_EVENT) -- (a plain event: the combo target changed; a client without it is no error)
    end
end

local function feedOff(el)
    if bound[el] then
        bound[el] = nil
        boundCount = boundCount - 1
        if boundCount == 0 and feedFrame then
            pcall(feedFrame.UnregisterEvent, feedFrame, TARGET_EVENT)
            E.ReleaseUnitFrame(feedFrame)
        end
    end
end

-- The element -------------------------------------------------------------------------------------------------------------------

local function make(P)
    local el = CreateFrame("Frame", nil, P)
    el:SetFrameLevel(P:GetFrameLevel() + LEVEL)
    el:EnableMouse(false)
    el:SetAlpha(ALPHA_OFF)
    el:Hide()
    el.view = style().New(el)
    el.energy = D.bar(el, { kind = "power" })
    el.energy:EnableMouse(false)
    el.energy:Hide()
    return el
end

-- The energy bar is a quarter of the part, at least 3 units high.
local function energyHeight(h)
    return max(3, floor(h / 4))
end

-- The room of the points inside a part of this height: the energy bar and its gap come off.
local function pointsHeight(o, h)
    if not o.energy then
        return h
    end
    return max(1, h - ENERGY_GAP - energyHeight(h))
end

-- What an older version drew from the retired option `size` (the points as high as size, the row as wide as the style needed, with
-- the energy bar a third of size below): the width and height a part needs to look the same now. Frozen: it must not follow ComboStyle.
local function legacyFit(o, size)
    local gap = type(o.spacing) == "number" and o.spacing or 3
    local style = o.style
    local n = DEFAULT_MAX
    local w, h = n * size + (n - 1) * gap, size
    if style == "digit" then
        w = floor(size * 1.2 + 0.5)
    elseif style == "segments" then
        w = n * floor(size * 2 + 0.5)
    elseif style == "bars" then
        w = n * floor(size * 1.5 + 0.5) + (n - 1) * gap
    end
    if o.energy == true then
        local old = ENERGY_GAP + max(3, floor(size / 3))
        h = size + old
        for extra = 0, 8 do -- the first height whose new energy bar leaves the points as high as before
            local try = size + ENERGY_GAP + 3 + extra
            if try - ENERGY_GAP - energyHeight(try) == size then
                h = try
                break
            end
        end
    end
    return w, h
end

local function paint(el, inst)
    local o, view = inst.options, el.view
    local c, full = o.color, o.colorFull
    if c then
        view:Color(c[1], c[2], c[3])
    else
        view:Color(style().Gold())
    end
    if full then
        view:FullColor(full[1], full[2], full[3])
    else
        view:FullColor(style().Full())
    end
    view:Pulse(o.pulseFull)
end

-- Sizes and places the parts inside the element (as big as the part is): the points on one side, the energy bar on the other. The
-- points are as high as the room left and the row fills the width.
local function lay(el, inst)
    local o = inst.options
    local view = el.view
    local w, h = max(el:GetWidth() or 0, 1), max(el:GetHeight() or 0, 1)
    local ph = pointsHeight(o, h)
    view:Style(o.style, DEFAULT_STYLE) -- no or an unknown stored style: the standard of the plate
    view:Layout(w, ph, o.spacing, el.zMax or DEFAULT_MAX)
    paint(el, inst)
    local energy = el.energy
    view.frame:ClearAllPoints()
    energy:ClearAllPoints()
    local above = o.energyPos == "above"
    if o.energy then
        energy:SetSize(w, energyHeight(h))
        energy:SetPoint(above and "TOP" or "BOTTOM", el, above and "TOP" or "BOTTOM", 0, 0)
        view.frame:SetPoint(above and "BOTTOM" or "TOP", el, above and "BOTTOM" or "TOP", 0, 0)
    else
        view.frame:SetPoint("CENTER", el, "CENTER", 0, 0)
        energy:Hide()
    end
end

local function place(P, el, inst, rect, env)
    local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
    el:ClearAllPoints()
    el:SetSize(rect.w, rect.h)
    el:SetPoint(point, P, relPoint, x, y)
end

local function fromBoolean(el, flag)
    el:SetAlphaFromBoolean(flag, ALPHA_ON, ALPHA_OFF)
    return true
end

-- Whether the part shows: a plain flag sets the alpha, a secret one only goes to the boolean-driven setter.
local function show(el, flag)
    if secret(flag) then
        if not (C.has.alphaFromBoolean and C.broken["plates.combo.alpha"] ~= true
            and C.guard("plates.combo.alpha", fromBoolean, el, flag) == true) then
            el:SetAlpha(ALPHA_OFF)
        end
    else
        el:SetAlpha(flag == true and ALPHA_ON or ALPHA_OFF)
    end
end

local function drawEnergy(el, o, class)
    local bar = el.energy
    local types = pt()
    if not (o.energy and types and hasEnergy(class) and type(UnitPower) == "function" and type(UnitPowerMax) == "function") then
        bar:Hide()
        return
    end
    D.barColor(bar, D.powerColor("ENERGY"))
    D.setBar(bar, UnitPower("player", types.Energy), UnitPowerMax("player", types.Energy))
    local alpha = ALPHA_ON
    if o.energyHide then
        local curve, percent = hideWhenFull(), UnitPowerPercent
        if curve and type(percent) == "function" then
            local a = percent("player", types.Energy, false, curve)
            if type(a) == "number" then
                alpha = a
            end
        end
    end
    bar:SetAlpha(alpha)
    bar:Show()
end

-- Nothing to see: the pulse of full points must not run on.
local function off(el)
    el:SetAlpha(ALPHA_OFF)
    if el.view.pulsing then
        el.view:Value(0)
    end
end

local function fitMax(el, inst)
    local maximum = readMax(el.zMax)
    if maximum ~= el.zMax then
        el.zMax = maximum
        lay(el, inst)
    end
end

local TARGET, OTHER = "target", "other"

-- What the part shows on this plate now, the one decision of `update` and of the room it takes: TARGET (the points of the target,
-- empty places included), OTHER (with the option `others`: the points an enemy that is not the target still holds, at least one) or
-- nil (nothing). The flag of the target, the class and the count it was decided from come along. A secret flag is never branched on:
-- the plate may be the target, so it counts as one (only the boolean-driven alpha of `show` sees the flag); whether the class shows
-- points at all (the druid out of cat form without readable points) does not depend on the flag.
local function decide(P, inst)
    local flag = NP.IsTargetQuiet(P)
    local class = ns.CBar and ns.CBar.Class()
    if secret(flag) or flag == true then
        local count = readCount("target")
        if not wantsPoints(class, count) then
            return nil, flag, class, count
        end
        return TARGET, flag, class, count
    end
    -- the plate of an enemy that is not the target
    if not (inst.options.others and P.unit and type(GetComboPoints) == "function") then
        return nil, flag, class, nil
    end
    local count = readCount(P.unit)
    if (number(count) and count < 1) or not wantsPoints(class, count) then
        return nil, flag, class, count
    end
    return OTHER, flag, class, count
end

-- Whether the part takes room on this plate now: what `decide` says, the example plates (P.preview) always. Room (below) stores the
-- answer of the last arrangement on the element (zRoom), so `update` knows when the plate has to be arranged anew.
local function room(P, inst)
    if P.preview then
        return true
    end
    return decide(P, inst) ~= nil
end

-- The new arrangements: the plates whose answer changed, once on the next frame for all of them (P -> the binding it was asked for).
local ROOM_KEY = "zui_plates_combo_room"
local roomWait, roomList = {}, {}

local function runRoom()
    local n = 0
    for P, gen in pairs(roomWait) do
        roomWait[P] = nil -- (clearing the current field is allowed while traversing)
        if P.bound and P.gen == gen then
            n = n + 1
            roomList[n] = P
        end
    end
    for i = 1, n do
        local P = roomList[i]
        roomList[i] = nil
        local el = P.comboEl
        local inst = el and el.zInst
        if inst and el.zRoom ~= nil and P.handles and P.handles[inst.id] == el then
            local want = room(P, inst)
            if want ~= el.zRoom then
                NP.RestylePlate(P) -- (the style asks Room again, which stores the new answer)
                el.zRoom = want    -- (a style that could not arrange the plate must not ask again on every event)
            end
        end
    end
end

local function askRoom(P)
    roomWait[P] = P.gen
    E.NextFrame(ROOM_KEY, runRoom)
end

local function update(P, el, inst)
    local shows, flag, class, count = decide(P, inst)
    if not P.preview and el.zRoom ~= nil and (shows ~= nil) ~= el.zRoom then
        askRoom(P)
    end
    if shows == nil then
        off(el) -- (also a parked element: nothing shows and no pulse runs on)
        return
    end
    fitMax(el, inst)
    if shows == OTHER then
        -- without empty places and without energy, paler
        el.view:FilledOnly(true)
        el.view:Value(count)
        el.energy:Hide()
        el:SetAlpha(OTHER_ALPHA)
        return
    end
    el.view:FilledOnly(false)
    el.view:Value(count)
    drawEnergy(el, inst.options, class)
    show(el, flag)
end

local function clear(el)
    off(el)
    el.energy:Hide()
end

Widgets.Register("comboPoints", {
    title = L("Combopunkte", "Combo points"),
    minDetail = 2,
    defaults = { width = 60, height = 8, placement = { mode = "zone", zone = "below", gap = 2, align = "center" },
        bounds = { stack = "y", visual = "xy" } },
    schema = {
        style = STYLE,
        spacing = { type = "number", default = 2, min = 0, max = 12 },
        color = { type = "color" },
        colorFull = { type = "color" },
        pulseFull = { type = "boolean", default = false },
        others = { type = "boolean", default = false },
        energy = { type = "boolean", default = false },
        energyHide = { type = "boolean", default = false },
        energyPos = { type = "string", default = "below", values = { "below", "above" } },
    },
    retired = { "size" },
    -- a part without the mark `sized` was stored by an older version, whose width and height had no effect and whose points were as
    -- high as the retired option `size` (8 when it is not stored): it gets the width and height that look the same
    Upgrade = function(c, inst, merged)
        if inst.sized == true then
            return
        end
        local size = merged.size
        if type(size) ~= "number" or size ~= size or size == math.huge or size == -math.huge then
            size = 8
        end
        c.width, c.height = legacyFit(merged, floor(min(max(size, 4), 24) + 0.5))
    end,
    capabilities = { "secretSafe" },
    globalEvents = { "PLAYER_TARGET_CHANGED" },
    messages = { "ZUI_COMBO" },
    -- hostile plates of a class that has combo points: on any other plate the instance is off and takes no room. An example plate
    -- shows the part for every class (a design is also built on a character without combo points; Hint says so there)
    Acquire = function(P)
        local cbar = ns.CBar
        if not P.hostile or not cbar or not style() or not (P.preview or cbar.Applies("combo")) then
            return nil
        end
        local el = P.comboEl
        if not el then
            el = make(P)
            P.comboEl = el
        end
        el.zMax = P.preview and DEFAULT_MAX or readMax(el.zMax)
        return el
    end,
    -- the room in its zone only while the points are to be seen here (the target, or `others` with points): otherwise the next
    -- parts move up; the answer is the arrangement `update` compares with
    Room = function(P, el, inst)
        local want = room(P, inst)
        el.zRoom = want
        return want
    end,
    Apply = function(P, el, inst, rect, env)
        if el then
            place(P, el, inst, rect, env)
            lay(el, inst)
            el:Show()
        end
    end,
    Park = function(P, _, inst, rect, env)
        local el = P.comboEl
        if el and inst then
            place(P, el, inst, rect, env)
            lay(el, inst)
            el:Hide()
        end
    end,
    Bind = function(P, el, inst)
        el.zInst = inst
        feedOn(el)
    end,
    Unbind = function(_, el)
        feedOff(el)
        clear(el)
    end,
    Update = update,
    Release = function(P)
        local el = P.comboEl
        if el then
            feedOff(el)
            clear(el)
            el:Hide()
            el.zRoom = nil -- (not acquired: no arrangement to keep up to date)
        end
    end,
    -- the designer, for a character whose class has no combo points: the example shows what the game never will
    Hint = function()
        local cbar = ns.CBar
        if cbar and not cbar.Applies("combo") then
            return L("Im Spiel nur bei Klassen mit Combopunkten.", "In the game only for classes with combo points.")
        end
    end,
    -- the designer: three of five points, the energy bar at a part
    Preview = function(P, el, inst)
        if not el then
            return
        end
        local o = inst.options
        lay(el, inst)
        el.view:FilledOnly(false)
        el.view:Value(3)
        el:SetAlpha(ALPHA_ON)
        el:Show()
        if o.energy then
            D.barColor(el.energy, D.powerColor("ENERGY"))
            D.setBar(el.energy, 60, 100)
            el.energy:SetAlpha(ALPHA_ON)
            el.energy:Show()
        end
    end,
})
