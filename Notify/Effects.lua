local ADDON, ns = ...

-- Notifications: the effect building blocks and the recipes per event (N-01).
--
-- Seven effects built from animation groups on an overlay frame that is created lazily per target
-- (`target.zuiFX`), parented to the target, above its content and never taking the mouse. There is no OnUpdate:
-- the client runs the animations. Textures are white and tinted with theme colours when an effect starts.
local D, E, DB, Perf = ns.D, ns.E, ns.DB, ns.Perf

local pcall, type, pairs, setmetatable = pcall, type, pairs, setmetatable
local floor, max, min = math.floor, math.max, math.min

local FX = {}
ns.FX = FX

local OVERLAY_LEVEL = 12 -- frame levels above the target
local DEFAULT_SIZE = 32

-- Three well-tuned steps per effect (index = intensity 1 subtle, 2 standard, 3 intense).
local POP = { alpha = { 0.5, 0.7, 0.9 }, up = { 0.08, 0.09, 0.10 }, down = { 0.14, 0.18, 0.24 }, peak = { 1.1, 1.2, 1.3 },
    size = { 1.4, 1.6, 1.8 } }
local RING = { alpha = { 0.6, 0.8, 1.0 }, time = { 0.40, 0.50, 0.60 }, to = { 1.4, 1.7, 2.1 }, size = 1.0 }
local BURST = { alpha = { 0.7, 0.9, 1.0 }, time = { 0.45, 0.55, 0.65 }, to = { 1.1, 1.3, 1.5 }, turn = { -12, -18, -25 },
    size = 1.3 }
local GLOW = { alpha = { 0.45, 0.65, 0.85 }, size = { 1.6, 1.8, 2.0 }, fadeIn = 0.25 }
local PULSE = { alpha = { 0.4, 0.6, 0.8 }, half = { 0.5, 0.45, 0.4 }, low = 0.3, grow = 1.08, size = { 1.5, 1.7, 1.9 } }
local FLASH = { alpha = { 0.45, 0.65, 0.85 }, up = 0.06, upSoft = 0.15, down = { 0.20, 0.26, 0.32 } }
local FADE = { time = { 0.25, 0.4, 0.6 } }

-- Recipes: which effects a kind plays at which intensity. Shared tables, callers must not change them.
local RECIPES = {
    reset = { { "pop", "ring" }, { "pop", "ring" }, { "pop", "ring", "burst" } },
    ready = { { "flash" }, { "flash" }, { "flash" } },
    proc = { { "pop", "glow" }, { "pop", "glow" }, { "pop", "glow" } },
    expire = { { "pulse" }, { "pulse" }, { "pulse" } },
    missing = { { "fade" }, { "fade" }, { "fade" } },
    threat = { { "flash" }, { "flash" }, { "flash" } },
    aggroLost = { { "flash" }, { "flash" }, { "flash" } },
}
local EMPTY = {}

FX.EFFECTS = { "pop", "glow", "pulse", "flash", "ring", "burst", "fade" }

-- Gating ----------------------------------------------------------------------------------------------------------------------------

-- One source: the animation level (Perf.k.animLevel; the performance profile limits it to 0). Unlike D.glow this does not look
-- at Perf.k.glow: these are the notifications themselves.
--   2 and 3  every effect as built
--   1        "Reduced": no motion, only fading in and out. Pop, ring and burst become the mark (a ring round the target) that
--            fades in and out; a repeating pulse becomes the mark held until it is stopped (no lasting blinking area); flash, fade
--            and the fade-in of the glow stay
--   0        "Off": static. Every one-shot effect is the mark, shown at once and gone at once after MARK_HOLD seconds; a repeating
--            pulse is the mark until it is stopped; the glow is static; "fade" shows the target as it is
-- The mark lies round the target and leaves its middle free, so its count, key and time stay readable. The held mark of a repeating
-- pulse is an entry of its own ("steady"): a one-shot mark played meanwhile on the same target does not end it.
local function tier()
    local level = Perf.k.animLevel
    if type(level) ~= "number" or level >= 2 then
        return 3
    end
    return level >= 1 and 2 or 1
end

local MOTION = { pop = true, ring = true, burst = true }
local MARK = { alpha = { 0.6, 0.8, 1.0 }, size = 1.25, hold = 0.9, fadeIn = 0.2, fadeOut = 0.45 }

local function resolve(effect, t, once)
    if t == 3 then
        return effect
    end
    if effect == "pulse" and not once then
        return "steady"
    end
    if MOTION[effect] or effect == "pulse" or (t == 1 and effect == "flash") then
        return "mark"
    end
    return effect
end

local function levelOf(intensity)
    if type(intensity) ~= "number" or intensity ~= intensity then
        local db = DB.profile and DB.profile.notify
        intensity = db and db.intensity
    end
    if type(intensity) ~= "number" or intensity ~= intensity then
        return 2
    end
    return max(1, min(3, floor(intensity + 0.5)))
end

-- Overlay and textures --------------------------------------------------------------------------------------------------------------

local overlays = setmetatable({}, { __mode = "k" }) -- overlay -> true, to settle running effects on a level change
local fades = setmetatable({}, { __mode = "k" }) -- target -> fade entry (the fade animates the target itself)

local function buildOverlay(target)
    local frame = CreateFrame("Frame", nil, target)
    frame:SetAllPoints(target)
    frame:EnableMouse(false)
    frame:SetFrameLevel(target:GetFrameLevel() + OVERLAY_LEVEL)
    frame.fx = {}
    frame.zuiTarget = target -- a level change plays a held pulse again in its new form
    return frame
end

-- Only a table we built counts as the overlay: another file may have stored something else under the name.
local function isOverlay(value)
    return type(value) == "table" and type(value.fx) == "table" and overlays[value] == true
end

local function overlayOf(target)
    local frame = target.zuiFX
    if isOverlay(frame) then
        return frame
    end
    local ok, built = pcall(buildOverlay, target)
    if not ok or not built then
        return nil
    end
    target.zuiFX = built
    overlays[built] = true
    return built
end

local function newTexture(frame, path, sublevel, additive)
    local t = frame:CreateTexture(nil, "OVERLAY")
    t:SetDrawLayer("OVERLAY", sublevel)
    t:SetTexture(path)
    if additive then
        t:SetBlendMode("ADD")
    end
    t:Hide()
    return t
end

local function setScale(anim, from, to)
    if anim.SetScaleFrom then
        anim:SetScaleFrom(from, from)
        anim:SetScaleTo(to, to)
    else
        anim:SetScale(to / from, to / from)
    end
end

local function sizeOf(target)
    local w, h = target:GetWidth(), target:GetHeight()
    w = type(w) == "number" and w or 0
    h = type(h) == "number" and h or 0
    local s = max(w, h)
    if s < 8 then
        s = DEFAULT_SIZE
    end
    return s
end

-- The accent mixed `mix` of the way towards white. The texture keeps its own alpha at 1: the intensity lives in the
-- alpha values of the animations only (a vertex alpha would multiply with them and weaken the effect).
local function tint(e, mix)
    local r, g, b = D.color("accent")
    e.tex:SetVertexColor(r + (1 - r) * mix, g + (1 - g) * mix, b + (1 - b) * mix, 1)
end

local function stopEntry(e)
    if e.group:IsPlaying() then
        e.group:Stop()
    end
    if e.tex then
        e.tex:Hide()
    end
    e.running = false
end

-- A centered texture of `factor` times the target size, scaled around its centre.
local function place(e, frame, s, factor)
    e.tex:ClearAllPoints()
    e.tex:SetPoint("CENTER", frame, "CENTER", 0, 0)
    e.tex:SetSize(s * factor, s * factor)
end

local function oneShot(e)
    e.group:SetScript("OnFinished", function()
        e.tex:Hide()
        e.running = false
    end)
end

-- Builders create the animation objects once; starters set their numbers on every start. -----------------------------------------

local BUILD, START = {}, {}

function BUILD.pop(frame)
    local tex = newTexture(frame, D.tex.FxGlow, 4, true)
    local g = tex:CreateAnimationGroup()
    local e = { tex = tex, group = g, a1 = g:CreateAnimation("Alpha"), s1 = g:CreateAnimation("Scale"),
        a2 = g:CreateAnimation("Alpha"), s2 = g:CreateAnimation("Scale") }
    e.a1:SetOrder(1)
    e.s1:SetOrder(1)
    e.a2:SetOrder(2)
    e.s2:SetOrder(2)
    e.s1:SetOrigin("CENTER", 0, 0)
    e.s2:SetOrigin("CENTER", 0, 0)
    oneShot(e)
    return e
end

function START.pop(e, frame, s, i)
    place(e, frame, s, POP.size[i])
    tint(e, 0.35)
    e.tex:SetAlpha(1)
    e.a1:SetFromAlpha(0)
    e.a1:SetToAlpha(POP.alpha[i])
    e.a1:SetDuration(POP.up[i])
    setScale(e.s1, 0.8, POP.peak[i])
    e.s1:SetDuration(POP.up[i])
    e.a2:SetFromAlpha(POP.alpha[i])
    e.a2:SetToAlpha(0)
    e.a2:SetDuration(POP.down[i])
    setScale(e.s2, POP.peak[i], 1.0)
    e.s2:SetDuration(POP.down[i])
end

function BUILD.ring(frame)
    local tex = newTexture(frame, D.tex.FxRing, 3, true)
    local g = tex:CreateAnimationGroup()
    local e = { tex = tex, group = g, a = g:CreateAnimation("Alpha"), s = g:CreateAnimation("Scale") }
    e.s:SetOrigin("CENTER", 0, 0)
    oneShot(e)
    return e
end

function START.ring(e, frame, s, i)
    place(e, frame, s, RING.size)
    tint(e, 0.15)
    e.tex:SetAlpha(1)
    e.a:SetFromAlpha(RING.alpha[i])
    e.a:SetToAlpha(0)
    e.a:SetDuration(RING.time[i])
    setScale(e.s, 0.7, RING.to[i])
    e.s:SetDuration(RING.time[i])
    e.s:SetSmoothing("OUT")
end

function BUILD.burst(frame)
    local tex = newTexture(frame, D.tex.FxBurst, 2, true)
    local g = tex:CreateAnimationGroup()
    local e = { tex = tex, group = g, a = g:CreateAnimation("Alpha"), s = g:CreateAnimation("Scale"),
        r = g:CreateAnimation("Rotation") }
    e.s:SetOrigin("CENTER", 0, 0)
    e.r:SetOrigin("CENTER", 0, 0)
    oneShot(e)
    return e
end

function START.burst(e, frame, s, i)
    place(e, frame, s, BURST.size)
    tint(e, 0.5)
    e.tex:SetAlpha(1)
    e.a:SetFromAlpha(BURST.alpha[i])
    e.a:SetToAlpha(0)
    e.a:SetDuration(BURST.time[i])
    setScale(e.s, 0.6, BURST.to[i])
    e.s:SetDuration(BURST.time[i])
    e.s:SetSmoothing("OUT")
    e.r:SetDegrees(BURST.turn[i])
    e.r:SetDuration(BURST.time[i])
end

function BUILD.glow(frame)
    local tex = newTexture(frame, D.tex.FxGlow, 1, true)
    local g = tex:CreateAnimationGroup()
    local e = { tex = tex, group = g, a = g:CreateAnimation("Alpha") }
    g:SetToFinalAlpha(true)
    return e
end

-- The glow stays until FX.Stop. At the animation level 0 it is shown without the fade-in.
function START.glow(e, frame, s, i, t)
    place(e, frame, s, GLOW.size[i])
    tint(e, 0.1)
    e.fadeIn = t >= 2
    if e.fadeIn then
        e.tex:SetAlpha(1)
        e.a:SetFromAlpha(0)
        e.a:SetToAlpha(GLOW.alpha[i])
        e.a:SetDuration(GLOW.fadeIn)
    else
        e.tex:SetAlpha(GLOW.alpha[i])
    end
end

function BUILD.pulse(frame)
    local tex = newTexture(frame, D.tex.FxGlow, 5, true)
    local g = tex:CreateAnimationGroup()
    local e = { tex = tex, group = g, up = g:CreateAnimation("Alpha"), down = g:CreateAnimation("Alpha"),
        grow = g:CreateAnimation("Scale"), shrink = g:CreateAnimation("Scale") }
    e.up:SetOrder(1)
    e.grow:SetOrder(1)
    e.down:SetOrder(2)
    e.shrink:SetOrder(2)
    e.grow:SetOrigin("CENTER", 0, 0)
    e.shrink:SetOrigin("CENTER", 0, 0)
    oneShot(e) -- only fires when the pulse is played once
    return e
end

function START.pulse(e, frame, s, i, _, once)
    place(e, frame, s, PULSE.size[i])
    tint(e, 0.2)
    e.tex:SetAlpha(1)
    e.up:SetFromAlpha(PULSE.alpha[i] * PULSE.low)
    e.up:SetToAlpha(PULSE.alpha[i])
    e.up:SetDuration(PULSE.half[i])
    setScale(e.grow, 1.0, PULSE.grow)
    e.grow:SetDuration(PULSE.half[i])
    e.down:SetFromAlpha(PULSE.alpha[i])
    e.down:SetToAlpha(PULSE.alpha[i] * PULSE.low)
    e.down:SetDuration(PULSE.half[i])
    setScale(e.shrink, PULSE.grow, 1.0)
    e.shrink:SetDuration(PULSE.half[i])
    e.group:SetLooping(once and "NONE" or "REPEAT")
end

function BUILD.flash(frame)
    local tex = newTexture(frame, D.tex.white, 6, true)
    tex:SetAllPoints(frame)
    local g = tex:CreateAnimationGroup()
    local e = { tex = tex, group = g, up = g:CreateAnimation("Alpha"), down = g:CreateAnimation("Alpha"), whole = true }
    e.up:SetOrder(1)
    e.down:SetOrder(2)
    oneShot(e)
    return e
end

function START.flash(e, _, _, i, t)
    e.tex:SetVertexColor(1, 1, 1, 1)
    e.tex:SetAlpha(1)
    e.up:SetFromAlpha(0)
    e.up:SetToAlpha(FLASH.alpha[i])
    e.up:SetDuration(t == 2 and FLASH.upSoft or FLASH.up) -- "Reduced": a fade in, not a blink
    e.down:SetFromAlpha(FLASH.alpha[i])
    e.down:SetToAlpha(0)
    e.down:SetDuration(FLASH.down[i])
end

-- The mark of the levels below 2 (see tier): a ring round the target, no scale and no turn. Three alpha steps: in, hold, out; at
-- level 0 in and out take no time (the mark is there at once and gone at once), at level 1 it fades. `lasting`: the mark stays
-- until FX.Stop (the static form of a repeating pulse).
function BUILD.mark(frame)
    local tex = newTexture(frame, D.tex.FxRing, 3, true)
    local g = tex:CreateAnimationGroup()
    local e = { tex = tex, group = g, up = g:CreateAnimation("Alpha"), hold = g:CreateAnimation("Alpha"),
        down = g:CreateAnimation("Alpha") }
    e.up:SetOrder(1)
    e.hold:SetOrder(2)
    e.down:SetOrder(3)
    oneShot(e)
    return e
end

function START.mark(e, frame, s, i, t, once, lasting)
    place(e, frame, s, MARK.size)
    tint(e, 0.15)
    local a = MARK.alpha[i]
    e.lasting = lasting
    if lasting then
        e.tex:SetAlpha(a)
        return
    end
    e.tex:SetAlpha(1)
    local soft = t == 2
    e.up:SetFromAlpha(soft and 0 or a)
    e.up:SetToAlpha(a)
    e.up:SetDuration(soft and MARK.fadeIn or 0)
    e.hold:SetFromAlpha(a)
    e.hold:SetToAlpha(a)
    e.hold:SetDuration(MARK.hold)
    e.down:SetFromAlpha(a)
    e.down:SetToAlpha(soft and 0 or a)
    e.down:SetDuration(soft and MARK.fadeOut or 0)
end

-- The held mark of a repeating pulse: the same ring, its own entry.
BUILD.steady, START.steady = BUILD.mark, START.mark

-- Public ----------------------------------------------------------------------------------------------------------------------------

local function playFade(target, i)
    local e = fades[target]
    if not e then
        local g = target:CreateAnimationGroup()
        e = { group = g, a = g:CreateAnimation("Alpha") }
        e.a:SetFromAlpha(0)
        e.a:SetToAlpha(1)
        fades[target] = e
    end
    stopEntry(e)
    e.a:SetDuration(FADE.time[i])
    e.running = true
    e.group:Play()
    return true
end

-- Starts the entry `name` (the resolved form of `effect`) on the overlay of `target`.
local function start(target, effect, name, i, t, once)
    local frame = overlayOf(target)
    if not frame then
        return false
    end
    local e = frame.fx[name]
    if not e then
        e = BUILD[name](frame)
        frame.fx[name] = e
    end
    stopEntry(e)
    e.from, e.level, e.once = effect, i, once == true
    local lasting = name == "steady"
    START[name](e, frame, sizeOf(target), i, t, once == true, lasting)
    e.tex:Show()
    e.running = true
    if (name == "glow" and not e.fadeIn) or lasting then
        return true -- static
    end
    e.group:Play()
    return true
end

-- Plays one effect on `target`. Returns true when it started. `intensity` 1..3 (default: the setting). `once` only
-- matters for "pulse": one pulse instead of repeating. Restarting an effect stops the running one first.
function FX.Play(target, effect, intensity, once)
    if type(target) ~= "table" or type(effect) ~= "string" or not target.CreateAnimationGroup then
        return false
    end
    local t = tier()
    local name = resolve(effect, t, once == true)
    if not (BUILD[name] or name == "fade") then
        return false
    end
    local ok, visible = pcall(target.IsVisible, target)
    if not ok or not visible then
        return false
    end
    local i = levelOf(intensity)
    if name == "fade" then
        if t == 1 then
            return true -- "Off": the target shows as it is, nothing fades in
        end
        return playFade(target, i)
    end
    return start(target, effect, name, i, t, once)
end

-- Stops one effect (nil: all) on the target and hides what it showed. A degraded effect (the mark standing in for a pop,
-- a ring or a pulse, the held mark of a repeating pulse, the mark for a flash at level 0) counts as that effect.
function FX.Stop(target, effect)
    if type(target) ~= "table" then
        return
    end
    local frame = target.zuiFX
    if isOverlay(frame) then
        for name, e in pairs(frame.fx) do
            if effect == nil or effect == name or ((name == "flash" or name == "mark" or name == "steady") and (e.from == effect
                or (MOTION[effect] and MOTION[e.from]))) then
                stopEntry(e)
            end
        end
    end
    local fade = fades[target]
    if fade and (effect == nil or effect == "fade") then
        stopEntry(fade)
    end
end

function FX.IsPlaying(target, effect)
    local frame = type(target) == "table" and target.zuiFX
    local e = isOverlay(frame) and frame.fx[effect] or nil
    if e and e.running then
        return true
    end
    local fade = effect == "fade" and type(target) == "table" and fades[target]
    return fade and fade.running == true or false
end

-- The effects of a kind at an intensity (a shared table).
function FX.Recipe(kind, intensity)
    local recipe = RECIPES[kind]
    if not recipe then
        return EMPTY
    end
    return recipe[levelOf(intensity)]
end

-- One dominant hint (#60): on a target that carries the glow of a proc, a reset, a ready or a running out of the same spell
-- adds nothing; the glow already says it. Such a kind counts as shown (true), so no caller plays a fallback of its own.
local UNDER_GLOW = { reset = true, ready = true, expire = true }

-- Plays the recipe of a kind with the intensity of the setting. Returns true when at least one effect started (or the
-- glow on the target already shows it).
function FX.PlayRecipe(target, kind)
    if UNDER_GLOW[kind] and FX.IsPlaying(target, "glow") then
        return true
    end
    local i = levelOf(nil)
    local list = FX.Recipe(kind, i)
    local played = false
    for n = 1, #list do
        if FX.Play(target, list[n], i) then
            played = true
        end
    end
    return played
end

-- A level change gives a repeating pulse the form of the new level: without motion the held mark, with motion the pulse again. A
-- single pulse (once) just ends.
E.On("ZUI_PERF_CHANGED", function()
    local t = tier()
    for frame in pairs(overlays) do
        local e = frame.fx[t < 3 and "pulse" or "steady"]
        if e and e.running then
            stopEntry(e)
            local target = frame.zuiTarget
            if not e.once and type(target) == "table" then
                start(target, "pulse", t < 3 and "steady" or "pulse", e.level, t)
            end
        end
    end
end, "notify")
