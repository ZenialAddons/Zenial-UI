local ADDON, ns = ...

local C, D, NP = ns.C, ns.D, ns.NP

local secret = C.secret
local ALPHA_ON, ALPHA_OFF = C.ALPHA_ON, C.ALPHA_OFF
local yes = NP.Kit.yes
local px = ns.Pixel.px

-- The highlights of the health bar: sections of the bar (Widgets/BarParts.lua), each switched by an option of `health` and drawn as
-- an outline or a glow around the bar while something is the case with the unit: it is the target, under the mouse pointer, the
-- focus, it just gained or lost the aggro, it casts, its health is low, it is a boss. Every frame lies on the rect of the bar grown by
-- one pixel on every side, its lines `<key>Thickness` pixels wide inwards (so the target at thickness 2 is the old target outline).
-- Every section owns ONE frame, and only that frame's alpha changes: a plain truth sets 1 or 0, a secret boolean goes to
-- SetAlphaFromBoolean (without that sink the highlight stays hidden), a secret number to SetAlpha. The alpha is never read where it
-- may have come from a secret. The animations of ns.Anim (flash, pulse) take plain triggers only and run at animation level 2 and
-- above; below it the static drawing shows. No logic depends on the game language: ids, enums and plain flags only. Every call of a
-- section runs behind its own breaker (BarParts), so a call that raises switches this section off and no other. No OnUpdate and no
-- ticker of its own: the mouse pointer is followed by the hover pass of the module (NP.HoverEffects), the target by the target
-- update of the plates (NP.UpdateTarget, Update.lua), which also dims the other plates and grows the target.
-- The target and the mouse pointer draw their lines into the frames every plate has (P.hl with P.lines and the arrows, P.hover with
-- P.hoverLines) and their glow into a frame of its own below the texts (P.hlGlow, P.hoverGlow, made on first use of the glow); the
-- others make their frame on first use, a child of the plate's shared effect overlay.

-- Above the bar and the hairline border (level 5), below every text: the cast bar's text frame (level 8) and the name frame of the
-- plate (level 10). The effect frames sit one above the overlay (7).
local LEVEL_OVERLAY = 6
local FLASH_SECONDS = 0.6
local GLOW_MARGIN, GLOW_SIZE, GLOW_OUTSET = 24, 64, 24
local HOVER_EVENT = "UPDATE_MOUSEOVER_UNIT"
local CAST_EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_INTERRUPTED" }
local SIDES = { "top", "bottom", "left", "right" }

-- Drawing -------------------------------------------------------------------------------------------------------------------------

-- The overlay of the plate, made by the first highlight that makes its frame on it. Mouse transparent; its own alpha is never touched.
local function overlayOf(P)
    local ov = P.zOverlay
    if not ov then
        ov = CreateFrame("Frame", nil, P)
        ov:SetFrameLevel(P:GetFrameLevel() + LEVEL_OVERLAY)
        ov:EnableMouse(false)
        P.zOverlay = ov
    end
    return ov
end

local function lines(el)
    local set = el.zLines
    if not set then
        set = {}
        for i = 1, #SIDES do
            set[SIDES[i]] = el:CreateTexture(nil, "OVERLAY")
        end
        el.zLines = set
    end
    return set
end

local function placeLines(el, set, t)
    for i = 1, #SIDES do
        set[SIDES[i]]:ClearAllPoints()
    end
    local top, bottom, left, right = set.top, set.bottom, set.left, set.right
    top:SetPoint("TOPLEFT", el, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", el, "TOPRIGHT", 0, 0)
    top:SetHeight(t)
    bottom:SetPoint("BOTTOMLEFT", el, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", el, "BOTTOMRIGHT", 0, 0)
    bottom:SetHeight(t)
    left:SetPoint("TOPLEFT", el, "TOPLEFT", 0, -t)
    left:SetPoint("BOTTOMLEFT", el, "BOTTOMLEFT", 0, t)
    left:SetWidth(t)
    right:SetPoint("TOPRIGHT", el, "TOPRIGHT", 0, -t)
    right:SetPoint("BOTTOMRIGHT", el, "BOTTOMRIGHT", 0, t)
    right:SetWidth(t)
end

-- The frame lies on the bar (the plate) grown by one pixel on every side.
local function placeOnBar(P, el)
    local o = px(1)
    el:ClearAllPoints()
    el:SetPoint("TOPLEFT", P, "TOPLEFT", -o, o)
    el:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", o, -o)
end

-- The colour of a section: the stored colour, else the palette token of the section (so a theme change reaches it).
local function colorOf(color, token)
    if type(color) == "table" then
        return color[1], color[2], color[3], color[4] or 1
    end
    local r, g, b = D.color(token)
    return r, g, b, 1
end

-- Will the section draw its glow (and not its lines)?
local function glows(style, lit)
    return lit ~= false and style == "glow" and ns.Perf.k.glow == true
end

-- The drawing of a section into `el` with the line set `set`: the glow (the glow texture as a nine-slice that follows the frame's
-- alpha) or, when the style is the outline or the performance profile has no glow, the lines `thickness` pixels wide; `lit` false
-- hides both (the old look's arrows without the outline). On a bar with a shape both follow the contour (Design/BarShape.lua).
local function draw(P, el, set, style, thickness, r, g, b, a, lit)
    local glow = glows(style, lit)
    el.zGlow = glow
    local anchor, shape = NP.Outer(P)
    if el.zContour then
        el.zContour:SetShown(false)
    end
    if el.zShapeGlow then
        el.zShapeGlow:SetShown(false)
    end
    if shape then
        -- the bar has a shape: the outline and the glow follow its contour, the lines of the rectangle stay away
        if el.zSlice then
            el.zSlice:SetShown(false)
        end
        for i = 1, #SIDES do
            set[SIDES[i]]:Hide()
        end
        if glow then
            el.zShapeGlow = el.zShapeGlow or ns.BarShape.Glow(el, "OVERLAY", 3)
            el.zShapeGlow:Place(anchor, shape)
            el.zShapeGlow:SetColor(r, g, b, a)
            el.zShapeGlow:SetShown(true)
        elseif lit ~= false then
            el.zContour = el.zContour or ns.BarShape.Contour(el, "OVERLAY")
            el.zContour:Place(anchor, shape, px(1), px(thickness))
            el.zContour:SetColor(r, g, b, a)
            el.zContour:SetShown(true)
        end
        return
    end
    if glow then
        local slice = el.zSlice
        if not slice then
            slice = D.Slice(el, "OVERLAY", 3)
            slice:Configure(D.tex.Glow, GLOW_MARGIN, GLOW_SIZE, GLOW_OUTSET)
            el.zSlice = slice
        end
        slice:SetColor(r, g, b, a)
        slice:SetShown(true)
        for i = 1, #SIDES do
            set[SIDES[i]]:Hide()
        end
        return
    end
    if el.zSlice then
        el.zSlice:SetShown(false)
    end
    placeLines(el, set, px(thickness))
    for i = 1, #SIDES do
        local line = set[SIDES[i]]
        line:SetColorTexture(r, g, b, a)
        line:SetShown(lit ~= false)
    end
end

-- The glow of the target and of the mouse pointer lies in a frame of its own at the level of the other sections' frames, below every
-- text; their lines and the arrows stay in P.hl / P.hover. Made on first use of the glow (P[key]), reused, hidden with the outline.
local function glowFrame(P, key)
    local el = P[key]
    if not el then
        el = CreateFrame("Frame", nil, overlayOf(P))
        el:SetFrameLevel(P.zOverlay:GetFrameLevel() + 1)
        el:EnableMouse(false)
        el:SetAlpha(ALPHA_OFF)
        el:Hide()
        P[key] = el
    end
    return el
end

-- Draws a section of a plate frame (P.hl, P.hover) with the line set `set`: the glow into its own frame P[key] (the lines hidden),
-- else the lines into `frame` and the glow frame hidden. P[key .. "On"] says whether the glow frame shows.
local function drawSplit(P, frame, set, key, style, thickness, r, g, b, a, lit)
    if glows(style, lit) then
        local el = glowFrame(P, key)
        placeOnBar(P, el)
        if frame.zContour then
            frame.zContour:SetShown(false) -- the outline that was drawn before lies in the other frame
        end
        draw(P, el, set, style, thickness, r, g, b, a, lit)
        el:Show()
        P[key .. "On"] = true
        return
    end
    if P[key] then
        P[key]:Hide()
    end
    P[key .. "On"] = false
    draw(P, frame, set, style, thickness, r, g, b, a, lit)
end

-- Animations ----------------------------------------------------------------------------------------------------------------------

-- Stops what ns.Anim started on the frame (a pulse through its own switch, a flash through the groups of the frame) and hides the
-- effect. Only frames that ever animated are asked, and only at Unbind, the clear and the end of a cast: never on an event path of
-- a section that does not animate.
-- Only the running groups, the alpha stays as it is (the static drawing of the aggro section leaves a running flash this way).
local function stopGroups(el)
    if el.zAnimated then
        local get = el.GetAnimationGroups
        if type(get) == "function" then
            local a, b, c, d = get(el)
            if a then a:Stop() end
            if b then b:Stop() end
            if c then c:Stop() end
            if d then d:Stop() end
        end
    end
end

local function stopAnimation(el)
    if el.zPulsing then
        el.zPulsing = false
        ns.Anim.pulse(el, false)
    end
    stopGroups(el)
    el:SetAlpha(ALPHA_OFF)
end

-- The alpha of the effect follows a flag: a plain answer sets it, a secret boolean goes to SetAlphaFromBoolean (without that sink
-- the effect stays hidden). Never a truth test of a secret.
local function follow(el, flag)
    if secret(flag) then
        if C.has.alphaFromBoolean then
            el:SetAlphaFromBoolean(flag, ALPHA_ON, ALPHA_OFF)
        else
            el:SetAlpha(ALPHA_OFF)
        end
    else
        el:SetAlpha(flag == true and ALPHA_ON or ALPHA_OFF)
    end
end

-- Animations of ns.Anim read the alpha of the frame they run on, so they run only where that alpha cannot come from a secret: not below a
-- plate whose own alpha was set from a secret boolean (P.alphaSecret, kept by Update.lua / Frame.lua), and only at animation level 2.
local function animates(P)
    return P.alphaSecret ~= true and ns.Perf.k.animLevel >= 2
end

local function reset(el)
    el.zState, el.zSeen, el.zAggro, el.zMaybe, el.zStatic = nil, false, false, false, false
end

-- Registration ---------------------------------------------------------------------------------------------------------------------

local Register = NP.BarParts.Register

local function set(list)
    local out = {}
    for i = 1, #(list or {}) do
        out[list[i]] = true
    end
    return out
end

-- A section with its own frame below the overlay. def: token, events / globalEvents, update(P, el, inst, event) (only for its own
-- events and the full update, event nil), preview(el, inst, sample) -> bool, prepare(el, inst) (optional extra style). The options are
-- <key>Style, <key>Color, <key>Thickness.
local function effect(key, def)
    local styleKey, colorKey, thicknessKey = key .. "Style", key .. "Color", key .. "Thickness"
    local own = set(def.events)
    for name in pairs(set(def.globalEvents)) do
        own[name] = true
    end
    local update = def.update
    Register(key, {
        switch = key,
        own = own,
        minDetail = 2, -- the effect kinds were drawn from detail 2 on
        events = function()
            return def.events, def.globalEvents
        end,
        make = function(P)
            local el = CreateFrame("Frame", nil, overlayOf(P))
            el:SetFrameLevel(P.zOverlay:GetFrameLevel() + 1)
            el:EnableMouse(false)
            el:Hide()
            el:SetAlpha(ALPHA_OFF)
            return el
        end,
        style = function(P, el, inst)
            local o = inst.options
            stopAnimation(el)
            reset(el)
            placeOnBar(P, el)
            local r, g, b, a = colorOf(o[colorKey], def.token)
            draw(P, el, lines(el), o[styleKey], o[thicknessKey], r, g, b, a)
            if def.prepare then
                def.prepare(el, inst)
            end
            el:Show()
        end,
        -- the bar hears the events of all its sections: each one takes its own (no table, no closure on this path)
        update = function(P, el, inst, event)
            if event == nil or own[event] then
                update(P, el, inst, event)
            end
        end,
        unbind = function(_, el)
            reset(el)
            stopAnimation(el)
        end,
        clear = function(_, el)
            reset(el)
            stopAnimation(el)
            el:Hide()
        end,
        preview = function(_, el, inst, sample)
            el:SetAlpha(def.preview(el, inst, sample) and ALPHA_ON or ALPHA_OFF)
        end,
    })
end

-- Target --------------------------------------------------------------------------------------------------------------------------

-- The frame P.hl holds the outline lines and the arrows; its alpha follows "is the target" through NP.UpdateTarget (the plate the client
-- names for the target, else UnitIsUnit; a secret answer goes to SetAlphaFromBoolean), on the target event the plates always hear.
-- So the section listens to nothing of its own. The arrows stand 3 pixels beside the bar, as large as the bar is high plus 4; the
-- layout starts the zones on their side behind them and counts them in the visible box (NP.Layout.Arrange).
local ARROWS = { none = { false, false }, left = { true, false }, right = { false, true }, both = { true, true } }

Register("target", {
    switch = "target",
    make = function(P)
        return P.hl
    end,
    style = function(P, hl, inst)
        local o = inst.options
        P.hlOn = true
        placeOnBar(P, hl)
        local r, g, b, a = colorOf(o.targetColor, "accent")
        drawSplit(P, hl, P.lines, "hlGlow", o.targetStyle, o.targetThickness, r, g, b, a, true)
        local _, h = NP.BaseSize(P)
        local size = NP.Layout.ArrowSize(h) -- (the layout keeps the room of the arrows free beside the bar)
        local shown = ARROWS[o.targetArrows] or ARROWS.none
        local left, right = P.arrowL, P.arrowR
        left:SetSize(size, size)
        left:ClearAllPoints()
        local outer = NP.Outer(P) -- (the body of a style where the plate has one)
        left:SetPoint("RIGHT", outer, "LEFT", -px(3), 0)
        left:SetVertexColor(r, g, b)
        left:SetShown(shown[1])
        right:SetSize(size, size)
        right:ClearAllPoints()
        right:SetPoint("LEFT", outer, "RIGHT", px(3), 0)
        right:SetVertexColor(r, g, b)
        right:SetShown(shown[2])
        hl:Show()
    end,
    clear = function(P, hl)
        P.hlOn = false
        hl:Hide()
        if P.hlGlow then
            P.hlGlowOn = false
            P.hlGlow:Hide()
        end
    end,
    preview = function(P, hl, _, sample)
        local alpha = (sample ~= nil and sample.target == true) and ALPHA_ON or ALPHA_OFF
        hl:SetAlpha(alpha)
        if P.hlGlow then
            P.hlGlow:SetAlpha(alpha)
        end
    end,
})

-- Mouse pointer ---------------------------------------------------------------------------------------------------------------------

-- Frames that follow the mouse pointer: frame -> plate, set by bind and the update, dropped by unbind and clear.
local hovering = {}
local HOVER_KEY = "plates.part.mouse"
local HOVER_GLOBALS = { HOVER_EVENT }

-- The client sends no event when the pointer leaves, so the module's hover pass (Module.lua, an event and a 0.2 s ticker that runs
-- while a plate is, or may be, under the pointer) calls this too. `zMaybe` says whether the pointer is (or, with a secret answer,
-- may be) on this plate: the pass keeps running as long as one frame says so.
local function mouseUpdate(P, el)
    hovering[el] = P
    local same = UnitIsUnit
    if type(same) ~= "function" then
        el:SetAlpha(ALPHA_OFF)
        if P.hoverGlow then
            P.hoverGlow:SetAlpha(ALPHA_OFF)
        end
        el.zMaybe = false
        return
    end
    local flag = same(P.unit, "mouseover")
    follow(el, flag)
    if P.hoverGlowOn then
        follow(P.hoverGlow, flag)
    end
    if secret(flag) then
        el.zMaybe = UnitExists ~= nil and yes(UnitExists("mouseover"))
    else
        el.zMaybe = flag == true
    end
end

local function leave(P, hv)
    hovering[hv] = nil
    hv.zMaybe = false
    hv:SetAlpha(ALPHA_OFF)
    if P.hoverGlow then
        P.hoverGlow:SetAlpha(ALPHA_OFF)
    end
end

-- The frame P.hover with P.hoverLines.
Register("mouse", {
    switch = "mouse",
    minDetail = 2, -- the old outline and the effect kind were drawn from detail 2 on
    events = function()
        return nil, HOVER_GLOBALS -- (the hover pass owns this event: Module.lua listens while a plan holds it)
    end,
    make = function(P)
        return P.hover
    end,
    style = function(P, hv, inst)
        local o = inst.options
        P.hoverOn = true
        hv.zMaybe = false
        placeOnBar(P, hv)
        local r, g, b, a = colorOf(o.mouseColor, "text")
        drawSplit(P, hv, P.hoverLines, "hoverGlow", o.mouseStyle, o.mouseThickness, r, g, b, a)
        hv:SetAlpha(ALPHA_OFF)
        if P.hoverGlow then
            P.hoverGlow:SetAlpha(ALPHA_OFF)
        end
        hv:Show()
    end,
    update = function(P, hv, _, event)
        if event == nil or event == HOVER_EVENT then
            mouseUpdate(P, hv)
        end
    end,
    bind = function(P, hv)
        hovering[hv] = P
    end,
    unbind = leave,
    clear = function(P, hv)
        leave(P, hv)
        P.hoverOn = false
        hv:Hide()
        if P.hoverGlow then
            P.hoverGlowOn = false
            P.hoverGlow:Hide()
        end
    end,
    preview = function(P, hv, _, sample)
        local alpha = (sample ~= nil and sample.mouseover == true) and ALPHA_ON or ALPHA_OFF
        hv:SetAlpha(alpha)
        if P.hoverGlow then
            P.hoverGlow:SetAlpha(alpha)
        end
    end,
})

-- One pass over the bound mouse-pointer frames, called by the hover pass of the module: behind the breaker of the section. True while
-- the pointer is (or may be) on a plate with this section. A section that raises is switched off like anywhere else.
function NP.HoverEffects()
    local any = false
    if next(hovering) == nil then
        return false
    end
    for el, P in pairs(hovering) do
        if not (P.bound and P.unit) then
            hovering[el] = nil
        elseif not C.broken[HOVER_KEY] then
            C.guard(HOVER_KEY, mouseUpdate, P, el)
            if C.broken[HOVER_KEY] then
                if NP.KindTripped then
                    NP.KindTripped()
                end
            elseif el.zMaybe then
                any = true
            end
        end
    end
    return any
end

-- Focus ----------------------------------------------------------------------------------------------------------------------------

effect("focus", {
    token = "info",
    globalEvents = { "PLAYER_FOCUS_CHANGED" },
    update = function(P, el)
        local same = UnitIsUnit
        if type(same) ~= "function" then
            el:SetAlpha(ALPHA_OFF)
            return
        end
        follow(el, same(P.unit, "focus"))
    end,
    preview = function(el, inst, sample)
        return sample ~= nil and sample.focus == true
    end,
})

-- Aggro ----------------------------------------------------------------------------------------------------------------------------

-- A flash when the plain threat status changes to or from 3 (the unit has the aggro of the player). The status of the first answer
-- after Bind is only remembered. A secret status does nothing. Where no animation may run (animation level below 2, reduced motion, or
-- a plate whose alpha came from a secret boolean) the drawing shows statically while the status is 3.
effect("aggro", {
    token = "threatAggro",
    events = { "UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE" },
    update = function(P, el)
        local fn = UnitThreatSituation
        if type(fn) ~= "function" then
            return
        end
        local status = fn("player", P.unit)
        if secret(status) then
            return
        end
        local holds = type(status) == "number" and status >= 3
        local seen, was = el.zSeen, el.zAggro
        el.zSeen, el.zAggro = true, holds -- (before anything that can raise)
        if animates(P) then
            if el.zStatic then
                el.zStatic = false
                el:SetAlpha(ALPHA_OFF)
            end
            if seen and holds ~= was then
                el.zAnimated = true
                ns.Anim.flash(el, FLASH_SECONDS)
            end
        else
            stopGroups(el)
            el.zStatic = true
            el:SetAlpha(holds and ALPHA_ON or ALPHA_OFF)
        end
    end,
    preview = function(el, inst, sample)
        return sample ~= nil and sample.aggro == true
    end,
})

-- Casts ----------------------------------------------------------------------------------------------------------------------------

-- The first return of the cast and channel functions is the name; only whether it exists is used (a truth test of a value that is not
-- a boolean is allowed for a secret too).
local function casts(unit)
    local info = UnitCastingInfo
    if type(info) == "function" and info(unit) then
        return true
    end
    local channel = UnitChannelInfo
    if type(channel) == "function" and channel(unit) then
        return true
    end
    return false
end

effect("cast", {
    token = "warning",
    events = CAST_EVENTS,
    update = function(P, el)
        local on = casts(P.unit)
        if on == el.zState then
            return
        end
        el.zState = on
        if on then
            el:SetAlpha(ALPHA_ON)
            if animates(P) then
                el.zPulsing, el.zAnimated = true, true
                ns.Anim.pulse(el, true)
            end
        else
            stopAnimation(el)
        end
    end,
    preview = function(el, inst, sample)
        return sample ~= nil and type(sample.cast) == "table"
    end,
})

-- Low health ---------------------------------------------------------------------------------------------------------------------

-- One step curve per threshold (alpha 1 below it, 0 from it), never per plate or per event.
local curves = {}

local function buildCurve(threshold)
    local curve = C_CurveUtil.CreateCurve()
    curve:SetType(Enum.LuaCurveType.Step)
    curve:AddPoint(0, 1)
    curve:AddPoint(threshold, 0)
    return curve
end

local function curveFor(threshold)
    local curve = curves[threshold]
    if curve == nil and C.has.curves and C.has.healthPercent then
        curve = C.guard("plates.effectLowHealth.curve", buildCurve, threshold)
        curves[threshold] = curve
    end
    return curve
end

-- The alpha comes from the client straight into SetAlpha, as the unit frame's low-health overlay does it: no comparison of the
-- health in Lua. A dead unit (plainly) shows nothing. Without curves or the percentage function: hidden. No animation (the alpha may
-- be secret).
effect("low", {
    token = "danger",
    events = { "UNIT_HEALTH", "UNIT_MAXHEALTH" },
    prepare = function(el, inst)
        el.zCurve = curveFor(inst.options.lowThreshold)
    end,
    update = function(P, el)
        local curve, percent = el.zCurve, UnitHealthPercent
        if curve == nil or type(percent) ~= "function" then
            el:SetAlpha(ALPHA_OFF)
            return
        end
        local unit = P.unit
        local dead = UnitIsDeadOrGhost
        if dead ~= nil and yes(dead(unit)) then
            el:SetAlpha(ALPHA_OFF)
            return
        end
        local alpha = percent(unit, true, curve)
        if type(alpha) == "number" then
            el:SetAlpha(alpha)
        else
            el:SetAlpha(ALPHA_OFF)
        end
    end,
    preview = function(el, inst, sample)
        local health, max = sample and sample.health, sample and sample.healthMax
        return type(health) == "number" and type(max) == "number" and max > 0 and health / max < inst.options.lowThreshold
    end,
})

-- Hostile player --------------------------------------------------------------------------------------------------------------------

-- A red outline round the bar of a player the own character can attack. One setting of the module for every design (playerBorder),
-- so no option of `health`: the section is only on hostile plates while the setting is on (a change of the setting restyles the
-- plates, a unit that turns hostile gets a new plate style). Whether the unit is a player is asked once per unit, with the full
-- update; the answer may be a secret and only sets the alpha. Two pixels: the target outline of the plate lies above it.
local FOE_THICKNESS = 2

Register("foe", {
    minDetail = 2,
    own = {}, -- (no event of its own: only the full update reaches it)
    on = function(P)
        local M = NP.M
        return P.hostile == true and M ~= nil and M.db ~= nil and M.db.playerBorder == true
    end,
    make = function(P)
        local el = CreateFrame("Frame", nil, overlayOf(P))
        el:SetFrameLevel(P.zOverlay:GetFrameLevel() + 1)
        el:EnableMouse(false)
        el:Hide()
        el:SetAlpha(ALPHA_OFF)
        return el
    end,
    style = function(P, el)
        reset(el)
        placeOnBar(P, el)
        local r, g, b, a = colorOf(nil, "danger")
        draw(P, el, lines(el), "outline", FOE_THICKNESS, r, g, b, a)
        el:Show()
    end,
    update = function(P, el, _, event)
        if event == nil then
            follow(el, UnitIsPlayer(P.unit))
        end
    end,
    unbind = function(_, el)
        reset(el)
    end,
    clear = function(_, el)
        reset(el)
        el:Hide()
    end,
    preview = function(_, el, _, sample)
        el:SetAlpha((sample ~= nil and sample.player == true) and ALPHA_ON or ALPHA_OFF)
    end,
})

-- Boss -----------------------------------------------------------------------------------------------------------------------------

-- UnitClassification is a string, so a secret answer cannot be told: then nothing is shown.
effect("boss", {
    token = "elite",
    events = { "UNIT_CLASSIFICATION_CHANGED" },
    update = function(P, el)
        local fn = UnitClassification
        if type(fn) ~= "function" then
            el:SetAlpha(ALPHA_OFF)
            return
        end
        local class = fn(P.unit)
        el:SetAlpha((not secret(class) and class == "worldboss") and ALPHA_ON or ALPHA_OFF)
    end,
    preview = function(el, inst, sample)
        return sample ~= nil and sample.classification == "worldboss"
    end,
})
