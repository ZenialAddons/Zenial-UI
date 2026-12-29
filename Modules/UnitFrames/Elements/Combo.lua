local ADDON, ns = ...

local C, D, E, UF = ns.C, ns.D, ns.E, ns.UF

local GetComboPoints, UnitPowerMax, UnitPowerType = GetComboPoints, UnitPowerMax, UnitPowerType
local floor = math.floor
local secret = C.secret

-- The combo points of the player on the target frame (rogue and druid only). The drawing is ClassBar/ComboStyle.lua: the count
-- goes into its sinks untouched (it may be a secret value in combat), the maximum is a plain number that only sizes the parts.
-- The strip sits inside the frame at the bottom of the health bar, above the frame or below it; a design family with an identity
-- keeps its shape (the health bar already stands in the box of its recipe). On a frame with an identity (a design or a frame
-- style) the strip inside the frame is a seam instead: a row of its own under the health bar (Chrome.lua placeSeam), so nothing
-- lies on the health bar; the bars are placed again when the strip appears or goes (a druid changing form), as for a resource. The target frame itself listens to the events of the
-- target (its power element already takes UNIT_POWER_UPDATE for that unit), so the power events of the player come to a small
-- private frame (as in ManaRegen.lua), only while the element is on; COMBO_TARGET_CHANGED and a target switch go through the library.
local FEED_EVENTS = { "UNIT_POWER_UPDATE", "UNIT_POWER_FREQUENT", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER" }
local KEY = "uf.combo"
local DEFAULT_MAX, MAX_POINTS = 5, 12
local PREVIEW_COUNT = 3
local GAP, TIGHT, OUTSIDE = 2, 1, 2 -- units: between the strips, between round points, between the strip and the frame (above, below)
local INSET = 2 -- units: the compact row inside the frame keeps this far from the corner of the health bar
local DEFAULT_HEIGHT, MAX_DIGIT = 7, 48 -- the number is as high as the health bar, at most this much
-- inside the frame these sit together as one short row in the bottom right corner of the health bar instead of a strip over its width
local COMPACT = { orbs = true, dots = true, diamonds = true, digit = true }
local LEVEL = 10 -- above the bars, below the text layer (+20)

local ENUM = type(Enum) == "table" and type(Enum.PowerType) == "table" and Enum.PowerType or nil
local PT_COMBO = ENUM and ENUM.ComboPoints or 4
local PT_ENERGY = ENUM and ENUM.Energy or 3

local function number(v)
    return not secret(v) and type(v) == "number"
end

local function playerClass()
    local CBar = ns.CBar
    return CBar and CBar.Class() or nil
end

local function classOk()
    local class = playerClass()
    return class == "ROGUE" or class == "DRUID"
end

local function enabled(frame, cfg)
    local combo = cfg and cfg.combo
    return frame.zuiKey == "target" and type(combo) == "table" and combo.enabled == true and classOk()
end

-- Cat form: the display power of the player is energy. A secret answer is not "cat".
local function isCat()
    return C.plain((UnitPowerType("player"))) == PT_ENERGY
end

-- The maximum; a secret or unreadable answer keeps the last readable one (the first time five).
local function readMax(last)
    local m = C.guard(KEY .. ".max", UnitPowerMax, "player", PT_COMBO)
    if not number(m) or m < 1 then
        return last or DEFAULT_MAX
    end
    m = floor(m)
    return m > MAX_POINTS and MAX_POINTS or m
end

local function paint(frame)
    local view = frame.zuiComboView
    if view then
        local combo = frame.zuiCfg and frame.zuiCfg.combo
        local c = combo and combo.colorFull
        view:Color(ns.ComboStyle.Gold())
        if c then
            view:FullColor(c[1], c[2], c[3])
        end
        view:Pulse(combo ~= nil and combo.pulseFull)
    end
end

local function viewOf(frame)
    local view = frame.zuiComboView
    if view then
        return view
    end
    local holder = CreateFrame("Frame", nil, frame)
    holder:SetAllPoints(frame)
    holder:SetFrameLevel(frame:GetFrameLevel() + LEVEL)
    holder:EnableMouse(false)
    view = ns.ComboStyle.New(holder)
    view.frame:EnableMouse(false)
    view.frame:Hide()
    frame.zuiComboHolder, frame.zuiComboView = holder, view
    D.register(holder, function() paint(frame) end)
    return view
end

-- Whether the strip of this frame is a seam (the settings alone; UF.ComboSeam adds whether the strip shows).
local function seamWanted(frame)
    local cfg, art = frame.zuiCfg, frame.zuiIdArt
    local combo = cfg and cfg.combo
    local letter = frame.zuiIdLetter
    if not (art and (letter == "P" or letter == "Pr") and enabled(frame, cfg)) then
        return false
    end
    local at = combo.position
    return at ~= "above" and at ~= "below" and not COMPACT[ns.ComboStyle.Normalize(combo.style)]
end

-- Asked by the layout of the bars (Chrome.lua placeSeam): the health bar makes room only while the strip shows.
function UF.ComboSeam(frame)
    return frame.zuiComboOn == true and seamWanted(frame)
end

-- The strip appeared or went: a seam takes or returns its room.
local function seamChanged(frame)
    if seamWanted(frame) and frame.zuiHealth then
        UF.LayoutBars(frame)
    end
end

local function hide(frame)
    local view = frame.zuiComboView
    if view and frame.zuiComboOn then
        frame.zuiComboOn = false
        view.frame:Hide()
        seamChanged(frame)
    end
end

local function show(frame)
    if not frame.zuiComboOn then
        frame.zuiComboOn = true
        frame.zuiComboView.frame:Show()
        seamChanged(frame)
    end
end

-- Size and place the strip for the settings, the geometry of the frame and the maximum. Inside the frame the round points and the
-- number are a compact row in the bottom right corner (the strip would stretch five small balls over the whole bar and cover the
-- name side); the segment bar and the strokes keep the full width. The number is as high as the health bar there.
local function place(frame)
    local view, combo, geo = frame.zuiComboView, frame.zuiCfg.combo, frame.zuiGeo
    if not (view and combo and geo and geo.barWidth) then
        return
    end
    local height = UF.ComboHeight(frame) or DEFAULT_HEIGHT
    local Pixel, style = ns.Pixel, ns.ComboStyle.Normalize(combo.style)
    local at, anchor, count = combo.position, view.frame, frame.zuiComboMax or DEFAULT_MAX
    local inside = at ~= "above" and at ~= "below"
    anchor:ClearAllPoints()
    local seam = frame.zuiSeam
    if seam and inside and not COMPACT[style] then
        view:Layout(seam.w, seam.h, Pixel.px(GAP), count)
        anchor:SetPoint("TOPLEFT", frame, "TOPLEFT", seam.l, -seam.t)
        return
    end
    if inside and COMPACT[style] then
        if style == "digit" then
            local room = frame.zuiHealth and frame.zuiHealth:GetHeight()
            if type(room) == "number" and room > height then
                height = floor(room < MAX_DIGIT and room or MAX_DIGIT)
            end
        end
        local gap = Pixel.px(TIGHT)
        local width = ns.ComboStyle.Fit(style, height, gap, count)
        view:Layout(width < geo.barWidth and width or geo.barWidth, height, gap, count)
        anchor:SetPoint("BOTTOMRIGHT", frame.zuiHealth, "BOTTOMRIGHT", -Pixel.px(INSET), Pixel.px(INSET))
        return
    end
    view:Layout(geo.barWidth, height, Pixel.px(COMPACT[style] and TIGHT or GAP), count)
    if at == "above" then
        anchor:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", geo.barLeft, Pixel.px(OUTSIDE))
    elseif at == "below" then
        anchor:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", geo.barLeft, -Pixel.px(OUTSIDE))
    else
        anchor:SetPoint("BOTTOMLEFT", frame.zuiHealth, "BOTTOMLEFT", 0, 0)
    end
end

-- Hot path: the count is passed on untouched; only plain facts (class, form, a readable count above zero) decide.
local function update(frame)
    if not enabled(frame, frame.zuiCfg) then
        hide(frame)
        return
    end
    if frame.zuiPreview or frame.zuiSuspended or not frame:IsShown() then
        return
    end
    local count = C.guard(KEY .. ".count", GetComboPoints, "player", "target")
    if count == nil then
        count = 0
    end
    if playerClass() == "DRUID" and not (isCat() or (number(count) and count > 0)) then
        hide(frame)
        return
    end
    local view = viewOf(frame)
    local max = readMax(frame.zuiComboMax)
    if max ~= frame.zuiComboMax then
        frame.zuiComboMax = max
        place(frame)
    end
    view:Value(count)
    show(frame)
end

-- The power events of the player: one handler on the private frame, the update itself allocates nothing.
local function onFeed(listener)
    local frame = listener.zuiComboFrame
    if frame then
        update(frame)
    end
end

local function listen(frame, wanted)
    local listener = frame.zuiComboListener
    if wanted and not frame.zuiAdopted then
        if not listener then
            listener = CreateFrame("Frame")
            listener.zuiComboFrame = frame
            frame.zuiComboListener = listener
        end
        E.UnitEvents(listener, UF.owner, "player", FEED_EVENTS, onFeed)
    elseif listener then
        E.ReleaseUnitFrame(listener)
    end
end

UF.Element("combo", {
    globalEvents = { "COMBO_TARGET_CHANGED" },
    Update = update,

    Enabled = function(frame, cfg)
        return enabled(frame, cfg)
    end,

    Style = function(frame, cfg)
        local wanted = enabled(frame, cfg)
        listen(frame, wanted)
        if not wanted then
            hide(frame)
            return
        end
        local view = viewOf(frame)
        view:Style(cfg.combo.style)
        paint(frame)
    end,

    Layout = function(frame)
        if frame.zuiComboView and enabled(frame, frame.zuiCfg) then
            place(frame)
        end
    end,

    -- The preview shows three points when the class of the player has combo points, else nothing.
    Preview = function(frame)
        if not enabled(frame, frame.zuiCfg) then
            hide(frame)
            return
        end
        local view = viewOf(frame)
        frame.zuiComboMax = frame.zuiComboMax or DEFAULT_MAX
        place(frame)
        view:Value(PREVIEW_COUNT)
        show(frame)
    end,
})
