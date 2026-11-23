local ADDON, ns = ...

local C, D, NP = ns.C, ns.D, ns.NP

local L = ns.L
local secret = C.secret
local ALPHA_ON, ALPHA_OFF = C.ALPHA_ON, C.ALPHA_OFF
local Kit = NP.Kit
local define, yes = Kit.define, Kit.yes
local px = ns.Pixel.px

-- The visual effect kinds: an outline or a glow around a rect (by default the one of the health bar) that shows while something is
-- the case with the unit: it is the target, the focus, under the mouse pointer, it casts, its cast cannot be interrupted, its health
-- is low, it is a boss, or it just gained or lost the aggro. Every kind owns ONE frame (a child of the plate's shared effect overlay),
-- and only that frame's alpha changes: a plain truth sets 1 or 0, a secret boolean goes to SetAlphaFromBoolean (without that sink
-- the effect stays hidden), a secret number to SetAlpha. The alpha is never read where it may have come from a secret. The
-- animations of ns.Anim (flash, pulse) take plain triggers only and run at animation level 2 and above; below it the static drawing
-- shows. No logic depends on the game language: ids, enums and plain flags only. Bind, Unbind and Update run inside the guard of the
-- kind (Update.lua), so a call that raises switches this kind off and no other. No OnUpdate and no ticker of its own: the mouse
-- pointer is followed by the hover pass of the module (NP.HoverEffects).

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

-- The overlay of the plate, made by the first effect kind that is acquired on it. Mouse transparent; its own alpha is never touched.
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

-- The drawing of an instance from its options: the glow (the glow texture as a nine-slice that follows the frame's alpha) or, when
-- the performance profile has no glow, the outline; r, g, b, a from the option colour or the token of the kind.
local function draw(el, o, token)
    local color = o.color
    local r, g, b, a
    if type(color) == "table" then
        r, g, b, a = color[1], color[2], color[3], color[4] or 1
    else
        r, g, b = D.color(token)
        a = 1
    end
    local glow = o.style == "glow" and ns.Perf.k.glow == true
    el.zGlow = glow
    local set = lines(el)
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
    else
        if el.zSlice then
            el.zSlice:SetShown(false)
        end
        placeLines(el, set, px(o.thickness))
        for i = 1, #SIDES do
            local line = set[SIDES[i]]
            line:SetColorTexture(r, g, b, a)
            line:Show()
        end
    end
end

-- Animations ----------------------------------------------------------------------------------------------------------------------

-- Stops what ns.Anim started on the frame (a pulse through its own switch, a flash through the groups of the frame) and hides the
-- effect. Only frames that ever animated are asked, and only at Unbind, Release and the end of a cast: never on an event path of
-- an effect that does not animate.
-- Only the running groups, the alpha stays as it is (the static drawing of the aggro effect leaves a running flash this way).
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

-- Registration ---------------------------------------------------------------------------------------------------------------------

local function schema(extra)
    local out = {
        style = { type = "string", default = "outline", values = { "outline", "glow" } },
        color = { type = "color" }, -- no stored default: the colour of the kind's palette token, so a theme change reaches it
        thickness = { type = "number", default = 1, min = 1, max = 4 },
    }
    for key, def in pairs(extra or {}) do
        out[key] = def
    end
    return out
end

local DEFAULTS = { width = 120, height = 12, placement = { mode = "fixed" }, bounds = {} }

-- def: kind, title, token, events / globalEvents, update(P, el, inst, event), preview(el, inst, sample), prepare(el, inst) (optional
-- extra style), extra (schema entries). The element is a child of the plate's overlay.
local function effect(def)
    define(def.kind, {
        title = def.title,
        defaults = DEFAULTS,
        schema = schema(def.extra),
        events = def.events,
        globalEvents = def.globalEvents,
        make = function(P)
            local el = CreateFrame("Frame", nil, overlayOf(P))
            el:SetFrameLevel(P.zOverlay:GetFrameLevel() + 1)
            el:EnableMouse(false)
            el.zOn = true
            el:Hide()
            el:SetAlpha(ALPHA_OFF)
            return el
        end,
        style = function(P, el, inst)
            stopAnimation(el)
            el.zState, el.zSeen, el.zAggro, el.zMaybe, el.zStatic = nil, false, false, false, false
            draw(el, inst.options, def.token)
            if def.prepare then
                def.prepare(el, inst)
            end
        end,
        update = def.update,
        clear = function(el)
            if def.release then
                def.release(el)
            end
            el.zState, el.zSeen, el.zAggro, el.zMaybe, el.zStatic = nil, false, false, false, false
            stopAnimation(el)
        end,
        preview = function(P, el, inst, sample)
            if def.preview(el, inst, sample) then
                el:SetAlpha(ALPHA_ON)
            else
                el:SetAlpha(ALPHA_OFF)
            end
        end,
    })
end

-- Target, focus, mouse pointer ---------------------------------------------------------------------------------------------------

-- The target decision of the plates (Update.lua): the plate the client names for the target, else UnitIsUnit. A plain or secret flag,
-- or nil when it cannot be told: then the effect is hidden.
effect({
    kind = "effectTarget",
    title = L("Effekt: Ziel", "Effect: target"),
    token = "accent",
    globalEvents = { "PLAYER_TARGET_CHANGED" },
    update = function(P, el)
        local exists = UnitExists("target")
        if (not secret(exists) and not exists) or type(UnitIsUnit) ~= "function" then
            el:SetAlpha(ALPHA_OFF)
            return
        end
        follow(el, NP.IsTargetQuiet(P))
    end,
    preview = function(el, inst, sample)
        return sample ~= nil and sample.target == true
    end,
})

effect({
    kind = "effectFocus",
    title = L("Effekt: Fokus", "Effect: focus"),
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

-- Elements that follow the mouse pointer: element -> plate, set by the update, dropped by clear.
local hovering = {}
local HOVER_KEY = "plates.kind.effectMouseover"

-- The client sends no event when the pointer leaves, so the module's hover pass (Module.lua, an event and a 0.2 s ticker that runs
-- while a plate is, or may be, under the pointer) calls this too. `zMaybe` says whether the pointer is (or, with a secret answer,
-- may be) on this plate: the pass keeps running as long as one effect says so.
local function mouseUpdate(P, el)
    hovering[el] = P
    local same = UnitIsUnit
    if type(same) ~= "function" then
        el:SetAlpha(ALPHA_OFF)
        el.zMaybe = false
        return
    end
    local flag = same(P.unit, "mouseover")
    follow(el, flag)
    if secret(flag) then
        el.zMaybe = UnitExists ~= nil and yes(UnitExists("mouseover"))
    else
        el.zMaybe = flag == true
    end
end

effect({
    kind = "effectMouseover",
    title = L("Effekt: Mauszeiger", "Effect: mouse pointer"),
    token = "text",
    globalEvents = { HOVER_EVENT },
    update = mouseUpdate,
    release = function(el)
        hovering[el] = nil
    end,
    preview = function(el, inst, sample)
        return sample ~= nil and sample.mouseover == true
    end,
})

-- One pass over the bound mouse-pointer effects, called by the hover pass of the module outside the guard of the kind: it has its own.
-- True while the pointer is (or may be) on a plate with this effect. A kind that raises is switched off like anywhere else.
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

-- Aggro ----------------------------------------------------------------------------------------------------------------------------

-- A flash when the plain threat status changes to or from 3 (the unit has the aggro of the player). The status of the first answer
-- after Bind is only remembered. A secret status does nothing. Where no animation may run (animation level below 2, reduced motion, or
-- a plate whose alpha came from a secret boolean) the drawing shows statically while the status is 3.
effect({
    kind = "effectAggro",
    title = L("Effekt: Aggro", "Effect: aggro"),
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

effect({
    kind = "effectCastWarning",
    title = L("Effekt: Zauber", "Effect: cast"),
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

-- The alpha follows the not-interruptible flag of the running cast or channel: the 8th return of UnitCastingInfo, the 7th of
-- UnitChannelInfo (as Castbars/Cast.lua reads them). Not casting: hidden.
effect({
    kind = "effectUninterruptible",
    title = L("Effekt: Nicht unterbrechbar", "Effect: uninterruptible"),
    token = "muted",
    events = { CAST_EVENTS[1], CAST_EVENTS[2], CAST_EVENTS[3], CAST_EVENTS[4], CAST_EVENTS[5], "UNIT_SPELLCAST_INTERRUPTIBLE",
        "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" },
    update = function(P, el)
        local unit = P.unit
        local info = UnitCastingInfo
        if type(info) == "function" then
            local name, _, _, _, _, _, _, flag = info(unit)
            if name then
                follow(el, flag)
                return
            end
        end
        local channel = UnitChannelInfo
        if type(channel) == "function" then
            local name, _, _, _, _, _, flag = channel(unit)
            if name then
                follow(el, flag)
                return
            end
        end
        el:SetAlpha(ALPHA_OFF)
    end,
    preview = function(el, inst, sample)
        return sample ~= nil and type(sample.cast) == "table" and sample.cast.interruptible == false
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
effect({
    kind = "effectLowHealth",
    title = L("Effekt: Niedrige Gesundheit", "Effect: low health"),
    token = "danger",
    events = { "UNIT_HEALTH", "UNIT_MAXHEALTH" },
    extra = { threshold = { type = "number", default = 0.35, min = 0.05, max = 0.9 } },
    prepare = function(el, inst)
        el.zCurve = curveFor(inst.options.threshold)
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
        return type(health) == "number" and type(max) == "number" and max > 0 and health / max < inst.options.threshold
    end,
})

-- Boss -----------------------------------------------------------------------------------------------------------------------------

-- UnitClassification is a string, so a secret answer cannot be told: then nothing is shown.
effect({
    kind = "effectBoss",
    title = L("Effekt: Boss", "Effect: boss"),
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
