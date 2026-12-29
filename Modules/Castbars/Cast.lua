local ADDON, ns = ...

local C, E, D, Pixel, Anim = ns.C, ns.E, ns.D, ns.Pixel, ns.Anim
local L = ns.L

local px = Pixel.px
local Art = ns.CB.Art -- themed look (Art.lua); a bar without a theme is the plain bar
local GetTime = GetTime
local issecret = C.secret

-- The shared cast display (castbars module now; nameplates and group frames later). A bar is a plain, non-secure
-- frame. Cast data of units other than the player and the pet is secret, so nothing here computes with it:
--   * progress: StatusBar:SetTimerDuration with the duration object of UnitCastingDuration / UnitChannelDuration
--     (the client moves the bar; no OnUpdate, no time arithmetic)
--   * name and icon: the secret return values go straight into SetText / SetTexture
--   * "cannot be interrupted": SetAlphaFromBoolean and SetVertexColorFromBoolean take the secret boolean
--   * remaining time: a duration text binding that the client keeps up to date
-- Every client path that has not been seen in game runs through ns.C.guard; when the timer path is missing or
-- trips, the bar of the player and the pet shows name and icon without progress and other units stay hidden.
local Cast = {}
ns.Cast = Cast

local function api(name)
    local fn = _G[name]
    if type(fn) == "function" then
        return fn
    end
end
local UnitCastingInfo, UnitChannelInfo = api("UnitCastingInfo"), api("UnitChannelInfo")
local UnitCastingDuration, UnitChannelDuration = api("UnitCastingDuration"), api("UnitChannelDuration")

-- Enum.StatusBarTimerDirection: ElapsedTime fills the bar, RemainingTime drains it (SimpleStatusBarConstants).
local DIRECTION = type(Enum) == "table" and Enum.StatusBarTimerDirection
local DIR_FILL, DIR_DRAIN = DIRECTION and DIRECTION.ElapsedTime, DIRECTION and DIRECTION.RemainingTime
local INTERPOLATION = type(Enum) == "table" and Enum.StatusBarInterpolation
local IMMEDIATE = INTERPOLATION and INTERPOLATION.Immediate or 0

-- The scale of SetAlphaFromBoolean is not documented (defaults 255 / 0): the values are passed explicitly (ns.C.ALPHA_ON
-- and ns.C.ALPHA_OFF, Core/Compat.lua). Assumption: 0 to 1 like SetAlpha.
local ALPHA_ON, ALPHA_OFF = C.ALPHA_ON, C.ALPHA_OFF

local HOLD, FADE = 0.6, 0.25
local OWN = { player = true, pet = true } -- units whose cast data is never secret

-- Circuit breakers: the own units and every other unit have their own, so three failures on enemy casts never take
-- the progress away from the player's bar (and with it Blizzard's hidden bar).
local KEY_OWN = { timer = "cast.timer.own", info = "cast.info.own", shield = "cast.shield.own", time = "cast.timetext.own" }
local KEY_OTHER = { timer = "cast.timer.other", info = "cast.info.other", shield = "cast.shield.other",
    time = "cast.timetext.other" }
Cast.KEYS = { own = KEY_OWN, other = KEY_OTHER }

local function keysFor(unit)
    return OWN[unit] and KEY_OWN or KEY_OTHER
end

-- Enemy cast (Cast.SetEnemy, set by the owner of the bar: target and focus of the castbars module, hostile nameplates, when
-- "emphasise enemy casts" is on). The bar of a hostile unit says by form what the player can do about the cast:
--   * every enemy cast: the bar is taller. It grows upwards out of its own rectangle (body and icon reach `grow` above the
--     frame); the frame, its anchors and the size stored in the layout stay. Upwards because below a target cast bar the
--     templates put the aura rows of the target, above it stands the frame of the same unit (its foot, the power bar, is the least
--     needed line while the unit casts) and the bar already draws above the unit frames. A bar in an art theme keeps the
--     geometry of its art and does not grow.
--   * interruptible: a 2 px contour in the warning colour along the edge of the bar and the interrupt mark at the tip of the fill (a bright
--     tick and a diamond, both shapes), at the start of the cast one short pulse of an outer ring (animation level "Standard" and
--     up, never a loop). All of it lies on one frame whose alpha is the only thing the state changes: SetAlphaFromBoolean with the
--     secret "not interruptible" flag of other units, so nothing reads the flag.
--   * not interruptible: the hatched grey fill (shieldBar) and a shield taller than the bar instead of the small one.
local ENEMY_GROW_MAX = 6
local ENEMY_PULSE_UP, ENEMY_PULSE_DOWN = 0.12, 0.33

-- The height a bar draws with: its size and, for an enemy cast, what it grows.
local function heightOf(bar)
    return (bar.zuiH or 20) + (bar.zuiGrow or 0)
end
-- Visual design family (Design/VisualDesigns.lua) ---------------------------------------------------------------------------------
-- The bars of the castbars module (and their preview) wear the frame of the active family when no art theme is on them: an explicit theme of
-- the cast bar art stays in charge and draws as before; "auto" (class and talents) gives way to an active family. The family draws a frame around the
-- body and the icon (the edge of their panels); no tint, no fill; the interrupted state takes the warn colour on the edge. Progress,
-- direction and times are not touched. legacy and raid give no view: nothing is drawn.
local FAMILY_OWNERS = { ["castbars"] = false, ["castbars.preview"] = true }
local COMPACT_HEIGHT = 14

-- The view of the family for this bar, ignoring the art of the bar.
local CTX_PREVIEW, CTX_LIVE = { preview = true }, { preview = false } -- no table per call on the cast path
local function familyBase(bar)
    local preview = FAMILY_OWNERS[bar.zuiOwner]
    if preview == nil or not ns.VisualDesigns then
        return nil
    end
    -- no design chosen (the common case): no view, and nothing is built on the cast hot path
    if not preview then
        if ns.VisualDesigns.Saved() == "legacy" then
            return nil
        end
    end
    return ns.VisualDesigns.ViewFor(preview and CTX_PREVIEW or CTX_LIVE)
end

-- Art.Effective decides between the art and the family (an explicit theme beats the family; "auto" gives way to it).
Art.familyBase = familyBase

local function familyView(bar)
    local _, view = Art.Effective(bar)
    return view
end

-- The slanted end of a family that has one (params.castEnd { texture, ratio }: ZENIAL Signature A): one texture outside the body at
-- its far end (the left end when the icon sits on the right), as wide as ratio x height so the angle of the cut stays. Made once per
-- bar on the first family with an end, then only shown, hidden or resized when design, height or icon side change.
local function familyEnd(bar, view)
    -- (a chosen frame style gives its own piece, drawn in a colour of the family: Identity.CastEnd)
    local spec, tint = ns.Identity.CastEnd(view)
    local body = bar.zuiBody
    local tex = bar.zuiFamEnd
    if not spec or not body then
        if tex and bar.zuiFamEndKey ~= false then
            tex:Hide()
            bar.zuiFamEndKey = false
        end
        return
    end
    local h = heightOf(bar)
    local left = bar.zuiCfg and bar.zuiCfg.icon == "right"
    local alpha = D.surfaceAlpha(ns.Theme.borderAlpha)
    local key = spec.texture .. (left and "L" or "R") .. h .. "|" .. alpha
    local r, g, b = 1, 1, 1
    if tint then
        r, g, b = tint[1], tint[2], tint[3]
        key = key .. "|" .. r .. "," .. g .. "," .. b
    end
    if bar.zuiFamEndKey == key then
        return
    end
    bar.zuiFamEndKey = key
    if not tex then
        tex = body:CreateTexture(nil, "BORDER", nil, 2)
        bar.zuiFamEnd = tex
    end
    tex:SetTexture(spec.texture)
    tex:SetTexCoord(left and 1 or 0, left and 0 or 1, 0, 1)
    tex:ClearAllPoints()
    if left then
        tex:SetPoint("TOPRIGHT", body, "TOPLEFT", 0, 0)
        tex:SetPoint("BOTTOMRIGHT", body, "BOTTOMLEFT", 0, 0)
    else
        tex:SetPoint("TOPLEFT", body, "TOPRIGHT", 0, 0)
        tex:SetPoint("BOTTOMLEFT", body, "BOTTOMRIGHT", 0, 0)
    end
    tex:SetWidth(math.max(1, math.floor(h * (spec.ratio or 0.5) + 0.5)))
    tex:SetVertexColor(r, g, b, alpha)
    tex:Show()
end

-- The end piece of a family whose bar ends on the slope of the piece (params.castEnd.shape, a shape of Design/BarShape.lua): the width
-- the bar reaches into the piece, and the shape. Only at the right end (with the icon on the right the piece is the left end and stays
-- a piece beside the bar).
local function endShape(bar, view)
    local spec = ns.Identity.CastEnd(view)
    if not (spec and spec.shape and ns.BarShape) or (bar.zuiCfg and bar.zuiCfg.icon == "right") then
        return 0, nil
    end
    -- the lowest performance level draws no masks, a client without them cannot cut: the rectangle beside the end piece
    if ns.Perf and ns.Perf.profile == "performance" then
        return 0, nil
    end
    if bar.zuiEndMask == nil then
        bar.zuiEndMask = ns.BarShape.Mask(bar.zuiBar) or false
    end
    if not bar.zuiEndMask then
        return 0, nil
    end
    return math.max(1, math.floor(heightOf(bar) * (spec.ratio or 0.5) + 0.5)), spec.shape
end

-- The contour of the interruptible state (an enemy cast) on a bar with a slanted end: the outline of bar and end piece instead of the
-- four straight lines, and the pulse ring around both. Without a shape the lines are the rectangle again.
local function alertShape(bar)
    local alert = bar.zuiAlert
    if not alert then
        return
    end
    local shape, reach = bar.zuiEndShape, bar.zuiEndReach or 0
    local w = (bar.zuiW or bar:GetWidth() or 0) + reach
    local h = heightOf(bar)
    local geo = shape and not alert.markOnly and w > h and ns.BarShape.Get(shape, w, h) or nil
    local line = alert.shapeLine
    if not geo then
        if line and alert.shaped then
            alert.shaped = false
            line:SetShown(false)
            for i = 1, 4 do
                alert.lines[i]:SetShown(not alert.markOnly)
            end
        end
        return
    end
    if not line then
        alert.box = CreateFrame("Frame", nil, alert)
        line = ns.BarShape.Contour(alert, "OVERLAY")
        alert.shapeLine = line
    end
    alert.shaped = true
    alert.box:ClearAllPoints()
    alert.box:SetPoint("TOPLEFT", alert, "TOPLEFT", 0, 0)
    alert.box:SetPoint("BOTTOMRIGHT", alert, "BOTTOMRIGHT", reach, 0)
    for i = 1, 4 do
        alert.lines[i]:SetShown(false)
    end
    local t = px(2)
    line:Place(alert.box, geo, 0, t)
    local wr, wg, wb = D.color("warning")
    line:SetColor(wr, wg, wb, 1)
    line:SetShown(true)
    alert.ring:ClearAllPoints()
    alert.ring:SetPoint("TOPLEFT", alert, "TOPLEFT", -t, t)
    alert.ring:SetPoint("BOTTOMRIGHT", alert, "BOTTOMRIGHT", reach + t, -t)
end

-- Cuts the bar on the slope of its end piece: fill, background and the stripes take the mask, the accent of the family lies on the
-- slope. Runs with the layout and when the bar gets its size; no shape (another design, an art theme) takes everything off again.
local function cutEnd(bar)
    local sb = bar.zuiBar
    local shape, mask = bar.zuiEndShape, bar.zuiEndMask
    alertShape(bar)
    -- (the size the layout gave the bar, from the frame the owner sized: no size is read from a frame the anchors alone size)
    local w = (bar.zuiW or bar:GetWidth() or 0) - (bar.zuiEndLess or 0)
    local h = bar.zuiEndH or 0
    local geo = shape and w > h and h > 0 and ns.BarShape.Get(shape, w, h) or nil
    if not geo or not mask then
        if mask then
            mask:Shape(nil, nil)
        end
        if bar.zuiEndLine then
            bar.zuiEndLine:SetShown(false)
        end
        return
    end
    mask:Shape(sb, geo)
    local list = D.barTextures(sb)
    for i = 1, #list do
        mask:Put(list[i])
    end
    mask:Put(bar.zuiStripes)
    local line = bar.zuiEndLine
    if not line then
        line = ns.BarShape.Contour(bar.zuiOver, "OVERLAY", -1)
        bar.zuiEndLine = line
    end
    local view = familyView(bar)
    local plate = view and view.params and view.params.plateColors
    local r, g, b
    if plate and plate.accent then
        r, g, b = plate.accent[1], plate.accent[2], plate.accent[3]
    else
        r, g, b = D.color("accent")
    end
    line:Put(sb, geo:End(0, px(2)))
    line:SetColor(r, g, b, 1)
    line:SetShown(true)
end

-- The rail of a family that has one (params.castRule { height }: Modern, issue #55): one strip of the user's accent along the foot of the
-- whole bar (icon and body), the same rail as at the foot of player and target. On the frame over the bar (under the texts' frame level
-- it would hide behind the fill), inside the bar: it covers the lowest pixels of the fill, never the name or the time. Made once per bar,
-- then only shown, hidden or recoloured.
local function familyRule(bar, view)
    local spec = view and view.params and view.params.castRule
    local tex = bar.zuiFamRule
    if not spec or not bar.zuiOver then
        if tex and bar.zuiFamRuleKey ~= false then
            tex:Hide()
            bar.zuiFamRuleKey = false
        end
        return
    end
    local r, g, b = D.color("accent")
    local alpha = D.surfaceAlpha(ns.Theme.borderAlpha)
    local height = math.max(1, math.min(spec.height or 2, math.floor(heightOf(bar) / 6)))
    local key = r + g * 3 + b * 7 + alpha * 11 + height * 13
    if bar.zuiFamRuleKey == key then
        return
    end
    bar.zuiFamRuleKey = key
    if not tex then
        tex = bar.zuiOver:CreateTexture(nil, "OVERLAY", nil, -1)
        tex:SetTexture(D.tex.white)
        bar.zuiFamRule = tex
    end
    tex:ClearAllPoints()
    tex:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
    tex:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    tex:SetHeight(Pixel.px(height))
    tex:SetVertexColor(r, g, b, alpha)
    tex:Show()
end

-- Draws (or takes away) the family on the bar. Cheap; called when the look, the size, the state or the design changes.
-- The family is the compact plate of the body panel (Panel:SetFamilyPlate: edge, inner line and body in the material; the body
-- follows the user's background transparency); the left accent edge of the bar stays above it. A family without a plate keeps
-- the material edge. The interrupted state colours the inner line (warn), never a surface.
function Cast.FamilyRefresh(bar)
    local view = familyView(bar)
    familyEnd(bar, view)
    familyRule(bar, view)
    -- nothing changed since the last drawing (same view, same state, same size class): nothing to do on the cast path
    local compactNow = view and (bar.zuiH or 20) < (view.params.compactHeight or COMPACT_HEIGHT) or false
    local warnNow = view ~= nil and bar.zuiFamilyWarn == true -- without a family the state is of no interest
    if bar.zuiFamView == (view or false) and bar.zuiFamWarn == warnNow and bar.zuiFamCompact == compactNow then
        return
    end
    bar.zuiFamView, bar.zuiFamWarn, bar.zuiFamCompact = view or false, warnNow, compactNow
    local panel = bar.zuiPanel
    local ipanel = bar.zuiIcon and bar.zuiIcon.zuiPanel
    if not view then
        if panel then
            if panel.plate ~= nil then
                panel:SetFamilyPlate(nil) -- (it makes a table of its own: only when there is a plate to take away)
            end
            panel:SetFamilyEdge(nil)
        end
        if ipanel then
            ipanel:SetFamilyEdge(nil)
        end
        return
    end
    local VD = ns.VisualDesigns
    local compact = (bar.zuiH or 20) < (view.params.compactHeight or COMPACT_HEIGHT)
    local state = bar.zuiFamilyWarn and "warn" or (compact and "compact" or "normal")
    local warn = state == "warn"
    local plateSpec = VD.Style(view, "borderCompact", "normal")
    local spec = VD.Style(view, compact and "borderCompact" or "border", state)
    if panel then
        if plateSpec and type(plateSpec.plate) == "table" then
            panel:SetFamilyEdge(nil)
            panel:SetFamilyPlate(plateSpec, {})
            if warn then
                local wr, wg, wb = D.color("warning")
                panel:SetFamilyLineColor(wr, wg, wb, 1)
            else
                panel:SetFamilyLineColor(nil)
            end
        else
            panel:SetFamilyPlate(nil)
            panel:SetFamilyEdge(spec and spec.material or nil)
        end
    end
    if ipanel then
        local ispec = VD.Style(view, "iconFrame", state == "warn" and "warn" or "normal")
        ipanel:SetFamilyEdge(ispec and ispec.material or nil)
    end
end

local function familyWarn(bar, on)
    on = on == true
    if bar.zuiFamilyWarn == on then
        return
    end
    bar.zuiFamilyWarn = on
    if FAMILY_OWNERS[bar.zuiOwner] ~= nil then
        Cast.FamilyRefresh(bar)
    end
end

local familyBars = setmetatable({}, { __mode = "k" })
E.On("ZUI_THEME_CHANGED", function()
    for bar in pairs(familyBars) do
        if bar.zuiCfg and bar.zuiCfg.art == "auto" then
            Cast.Style(bar) -- the family or the art, as Art.Effective decides
        else
            Cast.FamilyRefresh(bar)
        end
    end
end, "castfamily")

local WORD_INTERRUPT = L("Unterbrochen", "Interrupted")
local WORD_FAILED = L("Fehlgeschlagen", "Failed")

local EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_UPDATE",
    "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_INTERRUPTIBLE", "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" }
Cast.EVENTS = EVENTS

-- True while the native timer path can be used for the unit (the breaker of its group: own units or others); without
-- a unit, for the own units.
function Cast.TimerAvailable(unit)
    return C.has.timerDuration == true and DIR_FILL ~= nil and DIR_DRAIN ~= nil and UnitCastingDuration ~= nil
        and UnitChannelDuration ~= nil and not C.broken[keysFor(unit or "player").timer]
end

-- True once an own SetTimerDuration worked: only then Blizzard's player castbar is silenced (until then both bars may
-- show; the player would otherwise see no cast at all).
Cast.ownTimerWorked = false
Cast.petTimerWorked = false

-- Guarded client calls: plain functions, so a call allocates no closure ---------------------------------------------

local function readCasting(unit)
    return UnitCastingDuration(unit)
end

local function readChannel(unit)
    return UnitChannelDuration(unit)
end

local function setTimer(bar, duration, kind)
    bar.zuiBar:SetTimerDuration(duration, IMMEDIATE, kind == "channel" and DIR_DRAIN or DIR_FILL)
    return true
end

-- The own units' plain fallback: which kind of cast runs. The first return is a name; a name is not a boolean, so
-- a truth test is safe even when it is secret.
local function ownKind(unit)
    if UnitCastingInfo and UnitCastingInfo(unit) then
        return "cast"
    end
    if UnitChannelInfo and UnitChannelInfo(unit) then
        return "channel"
    end
end

local formatter
local function getFormatter()
    if not formatter then
        local f = C_StringUtil.CreateSecondsFormatter()
        f:SetDefaultAbbreviation(Enum.SecondsFormatterAbbreviation.OneLetter)
        f:SetMinInterval(Enum.SecondsFormatterInterval.Seconds)
        f:SetDesiredUnitCount(1)
        f:SetMillisecondsThreshold(10) -- below ten seconds: "3.4"
        formatter = f
    end
    return formatter
end

local function bindTime(bar, duration)
    local binding = bar.zuiBinding
    if not binding then
        binding = C_DurationUtil.CreateDurationTextBinding()
        binding:SetFontString(bar.zuiTime)
        binding:SetFormatter(getFormatter())
        binding:SetUpdateInterval(0.1)
        bar.zuiBinding = binding
    end
    binding:SetDuration(duration)
    binding:SetEnabled(true)
    return true
end

local function unbindTime(bar)
    bar.zuiBinding:SetEnabled(false)
    return true
end

local function stopTime(bar)
    if bar.zuiBinding then
        C.guard(keysFor(bar.unit).time, unbindTime, bar)
    end
    bar.zuiTime:Hide()
end

-- Interruptible state ----------------------------------------------------------------------------------------------------

-- What the bar does while the cast cannot be interrupted (cfg.shieldBar): "gray" (the default) greys the fill, "hatch" greys it and
-- shows the stripes layer over it, "none" keeps the fill of an interruptible cast. The shield follows the state in every case; on the
-- spell icon (cfg.shieldSide "icon") a dark backing under it covers the icon and follows the same state.

-- The stripes when they can show (made by layout and set up without a failure), anchored to the current fill: a look change may
-- have given the bar a new fill texture after the layout.
local function readyStripes(bar)
    local stripes = bar.zuiStripes
    if stripes and bar.zuiStripesReady then
        stripes:ClearAllPoints()
        stripes:SetAllPoints(bar.zuiBar:GetStatusBarTexture())
        if bar.zuiEndMask then
            bar.zuiEndMask:Put(stripes) -- (the bar ends on the slope of its end piece)
        end
        return stripes
    end
end

-- The interrupt mark at the tip of the fill, anchored to the current fill texture (a look change may have given the bar a new one).
local function anchorMark(bar, alert, force)
    local fill = bar.zuiBar:GetStatusBarTexture()
    if alert.fill == fill and not force then
        return -- anchored to this fill already (nothing to do on the cast path)
    end
    alert.fill = fill
    local o = px(2)
    alert.tick:ClearAllPoints()
    alert.tick:SetPoint("TOP", fill, "TOPRIGHT", 0, o)
    alert.tick:SetPoint("BOTTOM", fill, "BOTTOMRIGHT", 0, -o)
    alert.knob:ClearAllPoints()
    alert.knob:SetPoint("CENTER", fill, "TOPRIGHT", 0, o)
    alert.knobBack:ClearAllPoints()
    alert.knobBack:SetPoint("CENTER", alert.knob, "CENTER", 0, 0)
end

-- The parts of an interruptible enemy cast off (no enemy, the end of a cast, a state that is not known).
local function alertOff(bar)
    local alert = bar.zuiAlert
    if alert then
        alert:SetAlpha(ALPHA_OFF)
    end
end

-- Plain path of the enemy parts: a known boolean.
local function alertPlain(bar, notInterruptible)
    local alert = bar.zuiAlert
    if not alert then
        return
    end
    if bar.zuiEnemy and not notInterruptible then
        anchorMark(bar, alert)
        alert:SetAlpha(ALPHA_ON)
    else
        alert:SetAlpha(ALPHA_OFF)
    end
end

-- Plain path: a known boolean, a plain colour.
local function plainShield(bar, notInterruptible, kind)
    local c, sb, mode = bar.zuiColors, bar.zuiBar, bar.zuiCfg.shieldBar
    local rgb = c.ca
    if notInterruptible and mode ~= "none" then
        rgb = c.sh
    elseif kind == "channel" then
        rgb = c.ch
    end
    D.barColor(sb, rgb[1], rgb[2], rgb[3])
    local shown = notInterruptible and bar.zuiCfg.showShield and ALPHA_ON or ALPHA_OFF
    bar.zuiShield:SetAlpha(shown)
    local back = bar.zuiShieldBack
    if back then
        back:SetAlpha(bar.zuiBackOn and shown or ALPHA_OFF)
    end
    local stripes = bar.zuiStripes
    if stripes then
        if notInterruptible and mode == "hatch" and readyStripes(bar) then
            stripes:SetAlpha(ALPHA_ON)
        else
            stripes:SetAlpha(ALPHA_OFF)
        end
    end
    alertPlain(bar, notInterruptible)
end

-- Secret path: the boolean only goes to the boolean-driven setters.
local function secretShield(bar, flag, kind)
    local c, sb, mode = bar.zuiColors, bar.zuiBar, bar.zuiCfg.shieldBar
    local rgb, object = c.ca, c.caObj
    if kind == "channel" then
        rgb, object = c.ch, c.chObj
    end
    D.barColor(sb, rgb[1], rgb[2], rgb[3]) -- plain colour for the background; resets the secret-colour mark
    local back = bar.zuiShieldBack
    if bar.zuiCfg.showShield then
        bar.zuiShield:SetAlphaFromBoolean(flag, ALPHA_ON, ALPHA_OFF)
        if back and bar.zuiBackOn then
            back:SetAlphaFromBoolean(flag, ALPHA_ON, ALPHA_OFF)
        elseif back then
            back:SetAlpha(ALPHA_OFF)
        end
    elseif back then
        back:SetAlpha(ALPHA_OFF)
    end
    local stripes = bar.zuiStripes
    if stripes then
        if mode == "hatch" and readyStripes(bar) then
            stripes:SetAlphaFromBoolean(flag, ALPHA_ON, ALPHA_OFF)
        else
            stripes:SetAlpha(ALPHA_OFF)
        end
    end
    if mode ~= "none" then
        sb.zuiSecretColor = true -- the fill colour now comes from the boolean; D.bar leaves it alone
        sb:GetStatusBarTexture():SetVertexColorFromBoolean(flag, c.shObj, object)
    end
    local alert = bar.zuiAlert
    if alert and bar.zuiEnemy then
        anchorMark(bar, alert)
        alert:SetAlphaFromBoolean(flag, ALPHA_OFF, ALPHA_ON) -- shown while the cast can be interrupted
    elseif alert then
        alert:SetAlpha(ALPHA_OFF)
    end
    return true
end

-- Shield, its backing and the stripes off (the end of a cast).
local function shieldOff(bar)
    bar.zuiShield:SetAlpha(ALPHA_OFF)
    local back = bar.zuiShieldBack
    if back then
        back:SetAlpha(ALPHA_OFF)
    end
    local stripes = bar.zuiStripes
    if stripes then
        stripes:SetAlpha(ALPHA_OFF)
    end
    alertOff(bar)
end

-- `flag` is true / false / nil for the player and the pet, a secret boolean for everybody else.
local function applyInterruptible(bar, flag, kind)
    if issecret(flag) then
        if not C.guard(keysFor(bar.unit).shield, secretShield, bar, flag, kind) then
            plainShield(bar, false, kind)
            alertOff(bar) -- the state is not known: no interrupt mark
        end
    else
        plainShield(bar, flag == true, kind)
    end
end

-- Presenting a cast ---------------------------------------------------------------------------------------------------

local fitName -- (below, with the fonts of the bar: a spell name too wide for its room gets a smaller font)

-- The label of a cast: its display text, the second answer of UnitCastingInfo / UnitChannelInfo and what Blizzard's bar
-- shows ("Opening" for the spell "Opening - No Text" of a clicked item); the spell name when the text is missing or empty.
-- A secret text cannot be compared and goes on as it is.
function Cast.Label(name, text)
    if issecret(text) or (type(text) == "string" and text ~= "") then
        return text
    end
    return name
end

local function fillInfo(bar, unit, kind)
    local _, name, text, icon, castID, flag
    if kind == "channel" then
        name, text, icon, _, _, _, flag = UnitChannelInfo(unit)
    else
        name, text, icon, _, _, _, castID, flag = UnitCastingInfo(unit)
    end
    name = Cast.Label(name, text)
    if name then
        bar.zuiName:SetText(name)
    else
        bar.zuiName:SetText("")
    end
    fitName(bar)
    bar.zuiIcon.tex:SetTexture(icon)
    if issecret(castID) then
        bar.castID = nil
    else
        bar.castID = castID
    end
    applyInterruptible(bar, flag, kind)
    return true
end

-- Back to a clean, hidden bar. `silent` skips the idle hook (the caller continues with something else).
local function hardHide(bar, silent)
    local previous = bar.zuiState
    stopTime(bar)
    bar.zuiState, bar.castID = nil, nil
    familyWarn(bar, false)
    shieldOff(bar) -- a reused bar (a nameplate for another unit) starts without them
    local alert = bar.zuiAlert
    if alert and alert.pulse:IsPlaying() then
        alert.pulse:Stop()
    end
    if bar.zuiExtra and Cast.Extras then
        Cast.Extras.Clear(bar)
    end
    if bar.zuiDim then
        bar.zuiDim = false
        Anim.fade(bar, 1, 0) -- stops a running fade and puts the alpha back for the next cast
    end
    bar:Hide()
    if previous and previous ~= "preview" and not silent and bar.zuiOnIdle then
        bar.zuiOnIdle(bar)
    end
end

-- The one pulse at the start of an enemy cast: the outer ring rises and goes (its frame rests at alpha 0; the group never writes
-- its alpha). It lies on the frame of the interruptible parts, so it shows only when the cast can be interrupted. From the
-- animation level "Standard" on; below that the contour says the same without motion.
local function pulseEnemy(bar)
    local alert = bar.zuiAlert
    local pulse = alert and alert.pulse
    if not pulse or alert.markOnly then
        return -- an art bar has no ring (layoutAlert)
    end
    local k = ns.Perf and ns.Perf.k
    if pulse:IsPlaying() then
        pulse:Stop()
    end
    if k and type(k.animLevel) == "number" and k.animLevel >= 2 then
        pulse:Play()
    end
end

local function present(bar, kind, duration)
    local sb, unit = bar.zuiBar, bar.unit
    if bar.zuiDim then
        bar.zuiDim = false
        Anim.fade(bar, 1, 0)
    end
    local isNew = bar.zuiState ~= kind -- not a delay or an update of the cast that already shows
    bar.zuiState = kind
    familyWarn(bar, false)
    if duration then
        local keys = keysFor(unit)
        if not C.guard(keys.timer, setTimer, bar, duration, kind) then
            if not OWN[unit] then
                hardHide(bar, true)
                return
            end
            duration = nil -- own units keep a bar without progress
        elseif keys == KEY_OWN then
            -- a pet cast proves the pet bar only: Blizzard's player bar stays until an own cast of the player worked
            if unit == "pet" then
                if not Cast.petTimerWorked then
                    Cast.petTimerWorked = true
                    local blizzard = ns.CB and ns.CB.DisableBlizzardPet
                    if blizzard then
                        blizzard()
                    end
                end
            elseif not Cast.ownTimerWorked then
                Cast.ownTimerWorked = true
                local blizzard = ns.CB and ns.CB.DisableBlizzardPlayer
                if blizzard then
                    blizzard()
                end
            end
        end
    end
    if not duration then
        sb:SetMinMaxValues(0, 1)
        sb:SetValue(1)
    end
    if not C.guard(keysFor(unit).info, fillInfo, bar, unit, kind) then
        bar.zuiName:SetText("")
        plainShield(bar, false, kind)
        alertOff(bar)
    end
    if duration and bar.zuiCfg.showTime and C.guard(keysFor(unit).time, bindTime, bar, duration) then
        bar.zuiTime:Show()
    else
        stopTime(bar)
    end
    bar:Show()
    if isNew and bar.zuiEnemy then
        pulseEnemy(bar)
    end
    local extras = Cast.Extras
    if extras and (bar.zuiExtra or extras.Wants(bar.zuiCfg)) then
        extras.Present(bar, kind, isNew)
        bar.zuiExtra = extras.Wants(bar.zuiCfg)
    end
end

-- Reads the unit's current cast again and shows it. Nothing running: the bar hides (an ending animation is only
-- cut when `force` is set, as on a unit change).
function Cast.Refresh(bar, force)
    local unit = bar.unit
    if not unit then
        return
    end
    local kind, duration
    local timerKey = keysFor(unit).timer
    if Cast.TimerAvailable(unit) then
        duration = C.guard(timerKey, readCasting, unit)
        if duration then
            kind = "cast"
        else
            duration = C.guard(timerKey, readChannel, unit)
            if duration then
                kind = "channel"
            end
        end
    end
    if not kind and OWN[unit] and not Cast.TimerAvailable(unit) then
        kind = C.guard(KEY_OWN.info, ownKind, unit)
    end
    if kind then
        present(bar, kind, duration)
        return
    end
    local state = bar.zuiState
    if state == nil or state == "preview" or (state == "end" and not force) then
        return
    end
    hardHide(bar)
end

-- End of a cast ------------------------------------------------------------------------------------------------------

local function startFade(bar)
    bar.zuiEnding, bar.zuiDim = "fade", true
    -- the bar is at full alpha here (present and hardHide put it back); under a party member the client would
    -- hand out its alpha as a secret number
    Anim.fade(bar, 0, FADE, 1)
    bar.zuiDue = GetTime() + FADE
    C_Timer.After(FADE + 0.05, bar.zuiTick)
end

-- hold > 0: stay for that long first. One reusable callback per bar; a stale timer is recognised by the due time.
local function beginEnd(bar, hold)
    if Anim.level < 1 or not C_Timer then
        hardHide(bar)
        return
    end
    bar.zuiState = "end"
    if hold > 0 then
        bar.zuiEnding = "hold"
        bar.zuiDue = GetTime() + hold
        C_Timer.After(hold, bar.zuiTick)
    else
        startFade(bar)
    end
end

local function onTick(bar)
    if bar.zuiState ~= "end" or GetTime() + 0.001 < bar.zuiDue then
        return
    end
    if bar.zuiEnding == "hold" then
        startFade(bar)
    else
        hardHide(bar)
    end
end

-- how: "success" (colour flash), "interrupt" / "failed" (danger colour and word), "fade" (just fade out)
local function finish(bar, how)
    local sb = bar.zuiBar
    stopTime(bar)
    if bar.zuiExtra and Cast.Extras then
        Cast.Extras.Ended(bar)
    end
    if how == "fade" then
        alertOff(bar)
        beginEnd(bar, 0)
        return
    end
    if how == "success" then
        sb:SetMinMaxValues(0, 1)
        sb:SetValue(1)
        shieldOff(bar)
        D.barColor(sb, D.color("success"))
        beginEnd(bar, 0)
    elseif bar.zuiCfg.flashOnInterrupt then
        sb:SetMinMaxValues(0, 1)
        sb:SetValue(1)
        shieldOff(bar)
        D.barColor(sb, D.color("danger"))
        familyWarn(bar, true)
        bar.zuiName:SetText(how == "failed" and WORD_FAILED or WORD_INTERRUPT)
        fitName(bar)
        beginEnd(bar, HOLD)
    else
        alertOff(bar) -- the contour and the mark go with the cast, not with the fade
        beginEnd(bar, 0)
    end
end

-- Events ---------------------------------------------------------------------------------------------------------------

-- An event about another cast of the player (a late STOP of the one before): the ids are plain only for own units.
local function foreign(bar, castGUID)
    local mine = bar.castID
    if mine == nil or issecret(castGUID) then
        return false
    end
    return castGUID ~= nil and castGUID ~= mine
end

local HANDLERS = {}

local function refresh(bar)
    Cast.Refresh(bar, false)
end
HANDLERS.UNIT_SPELLCAST_START = refresh
HANDLERS.UNIT_SPELLCAST_DELAYED = refresh
HANDLERS.UNIT_SPELLCAST_CHANNEL_START = refresh
HANDLERS.UNIT_SPELLCAST_CHANNEL_UPDATE = refresh

local function onSuccess(bar, castGUID)
    if bar.zuiState == "cast" and not foreign(bar, castGUID) then
        finish(bar, "success")
    end
end
HANDLERS.UNIT_SPELLCAST_STOP = onSuccess
HANDLERS.UNIT_SPELLCAST_SUCCEEDED = onSuccess

HANDLERS.UNIT_SPELLCAST_FAILED = function(bar, castGUID)
    if bar.zuiState == "cast" and not foreign(bar, castGUID) then
        finish(bar, "failed")
    end
end

HANDLERS.UNIT_SPELLCAST_INTERRUPTED = function(bar, castGUID)
    local state = bar.zuiState
    if (state == "cast" or state == "channel") and not foreign(bar, castGUID) then
        finish(bar, "interrupt")
    end
end

-- The payload of other units is secret; the word "interrupted" is only known for the own units here.
HANDLERS.UNIT_SPELLCAST_CHANNEL_STOP = function(bar, _, _, interruptedBy)
    if bar.zuiState == "channel" then
        finish(bar, (not issecret(interruptedBy) and interruptedBy ~= nil) and "interrupt" or "fade")
    end
end

HANDLERS.UNIT_SPELLCAST_INTERRUPTIBLE = function(bar)
    local state = bar.zuiState
    if state == "cast" or state == "channel" then
        applyInterruptible(bar, false, state)
    end
end

HANDLERS.UNIT_SPELLCAST_NOT_INTERRUPTIBLE = function(bar)
    local state = bar.zuiState
    if state == "cast" or state == "channel" then
        applyInterruptible(bar, true, state)
    end
end

-- Only registered when the settings ask for them (Cast.Extras).
HANDLERS.UNIT_SPELLCAST_SENT = function(bar)
    local extras = Cast.Extras
    if extras then
        extras.OnSent(bar)
    end
end

HANDLERS.UNIT_TARGET = function(bar)
    local extras = Cast.Extras
    if extras then
        extras.OnTarget(bar)
    end
end

local function onEvent(bar, event, _, a2, a3, a4)
    local fn = HANDLERS[event]
    if fn then
        fn(bar, a2, a3, a4)
    end
end

-- Binds the bar to a unit (nil releases it) and shows whatever that unit is casting now.
-- The events of the bar: the common ones, plus those the extras of its settings need (none with every extra off).
local function registerEvents(bar)
    local extras = Cast.Extras
    local extra = extras and extras.Wants(bar.zuiCfg) and extras.ExtraEvents(bar) or nil
    local key = extra and table.concat(extra, ",") or ""
    if bar.zuiEventKey == key then
        return
    end
    bar.zuiEventKey = key
    local list = EVENTS
    if extra then
        list = {}
        for i = 1, #EVENTS do
            list[i] = EVENTS[i]
        end
        for i = 1, #extra do
            list[#list + 1] = extra[i]
        end
    end
    E.UnitEvents(bar, bar.zuiOwner, bar.unit, list, onEvent)
end

function Cast.SetUnit(bar, unit)
    bar.unit = unit
    if not unit then
        bar.zuiEventKey = nil
        E.ReleaseUnitFrame(bar)
        hardHide(bar, true)
        return
    end
    bar.zuiEventKey = nil
    registerEvents(bar)
    if bar.zuiCfg and bar.zuiCfg.art == "auto" then
        Cast.Style(bar) -- "auto" depends on whether this is the player's bar
    end
    Cast.Refresh(bar, true)
end

-- Preview (plain fake data) -----------------------------------------------------------------------------------------------

-- fake = { name, icon, duration, progress, interruptible } or nil to take the preview away. A running real cast wins.
function Cast.SetPreview(bar, fake)
    local state = bar.zuiState
    if not fake then
        if state == "preview" then
            hardHide(bar, true)
        end
        return false
    end
    if state ~= nil and state ~= "preview" then
        return false
    end
    stopTime(bar)
    local sb, cfg = bar.zuiBar, bar.zuiCfg
    bar.zuiState = "preview"
    sb:SetMinMaxValues(0, 1)
    sb:SetValue(fake.progress or 0.5)
    bar.zuiName:SetText(fake.name or "")
    fitName(bar)
    bar.zuiIcon.tex:SetTexture(fake.icon)
    plainShield(bar, fake.interruptible == false, "cast")
    if cfg.showTime then
        local left = (fake.duration or 2.5) * (1 - (fake.progress or 0.5))
        bar.zuiTime:SetText(string.format("%.1f", left))
        bar.zuiTime:Show()
    end
    bar:Show()
    return true
end

-- Look ----------------------------------------------------------------------------------------------------------------------

local function textSize(bar)
    if bar.zuiEmph then
        return "label"
    end
    return (bar.zuiH or 20) < 14 and "tiny" or "small"
end

-- cfg.nameFit (nameplates): a spell name wider than its room (bar.zuiNameRoom, from the layout) is written two sizes smaller, never
-- below NAME_SMALLEST. The name may be a secret string, so the font string is asked for the width of the text it shows; without a
-- plain answer the font of the bar stays.
local NAME_SMALLER, NAME_SMALLEST = 2, 9

local function nameFont(bar, small)
    if (bar.zuiNameSmall == true) == small then
        return
    end
    bar.zuiNameSmall = small
    local size = textSize(bar)
    if small then
        size = math.max(NAME_SMALLEST, (D.type[size] or D.type.small) - NAME_SMALLER)
    end
    D.font(bar.zuiName, "strong", size, bar.zuiTextOutline)
end

fitName = function(bar)
    local cfg, room = bar.zuiCfg, bar.zuiNameRoom
    local fs = bar.zuiName
    local measure = fs.GetUnboundedStringWidth
    local base = D.type[textSize(bar)] or D.type.small
    if not (cfg and cfg.nameFit) or type(room) ~= "number" or not measure or base - NAME_SMALLEST < 1 then
        nameFont(bar, false)
        return
    end
    nameFont(bar, false)
    local ok, w = pcall(measure, fs)
    if ok and not issecret(w) and type(w) == "number" and w > room then
        nameFont(bar, true)
    end
end

local function styleText(bar)
    local outline = Art.Outline(bar)
    bar.zuiTextOutline, bar.zuiNameSmall = outline, false
    D.font(bar.zuiName, "strong", textSize(bar), outline)
    D.font(bar.zuiTime, "number", (bar.zuiH or 20) < 14 and "tiny" or "small", outline)
end

local function paintBorder(bar)
    if bar.zuiEmph then
        bar.zuiPanel:SetBorderColor(D.color("lineStrong"))
    else
        bar.zuiPanel:SetBorderColor(nil)
    end
end

local TIME_WIDTH = 38

-- The stripes layer of the hatched bar: dark diagonal stripes over the fill, below the name, the time and the shield. Its alpha is the
-- only thing the state changes. The texture is made once and kept; the tiling is guarded (not seen in game) and, until it worked, the
-- stripes never show.
local function setupStripes(stripes)
    stripes:SetTexture(D.tex.Stripes, "REPEAT", "REPEAT")
    stripes:SetHorizTile(true)
    stripes:SetVertTile(true)
    stripes:SetVertexColor(0, 0, 0, 0.4)
    return true
end

-- The frame of the parts of an interruptible enemy cast (made on the first enemy cast of the bar, then only laid out): the contour,
-- the interrupt mark and the ring of the start pulse. Its alpha is the state (alertPlain / secretShield); the ring frame rests at
-- alpha 0 and only its animation shows it.
local function makeAlert(bar)
    local alert = CreateFrame("Frame", nil, bar)
    alert:SetFrameLevel(bar.zuiBar:GetFrameLevel() + 3) -- over the fill, under the name and the time
    alert:SetAlpha(ALPHA_OFF)
    local lines = {}
    for i = 1, 4 do
        lines[i] = alert:CreateTexture(nil, "OVERLAY")
        lines[i]:SetTexture(D.tex.white)
    end
    alert.lines = lines
    alert.tick = alert:CreateTexture(nil, "OVERLAY", nil, 2)
    alert.tick:SetTexture(D.tex.white)
    alert.knobBack = alert:CreateTexture(nil, "OVERLAY", nil, 3)
    alert.knobBack:SetTexture(D.tex.Diamond)
    alert.knob = alert:CreateTexture(nil, "OVERLAY", nil, 4)
    alert.knob:SetTexture(D.tex.Diamond)
    local ring = CreateFrame("Frame", nil, alert)
    ring:SetAlpha(0)
    local rings = {}
    for i = 1, 4 do
        rings[i] = ring:CreateTexture(nil, "OVERLAY")
        rings[i]:SetTexture(D.tex.white)
    end
    ring.lines = rings
    alert.ring = ring
    local group = ring:CreateAnimationGroup()
    group:SetToFinalAlpha(false)
    local up = group:CreateAnimation("Alpha")
    up:SetOrder(1)
    up:SetFromAlpha(0)
    up:SetToAlpha(1)
    up:SetDuration(ENEMY_PULSE_UP)
    local down = group:CreateAnimation("Alpha")
    down:SetOrder(2)
    down:SetFromAlpha(1)
    down:SetToAlpha(0)
    down:SetDuration(ENEMY_PULSE_DOWN)
    alert.pulse = group
    bar.zuiAlert = alert
    return alert
end

-- Four lines of thickness t on the inside of `frame`.
local function frameLines(lines, frame, t)
    for i = 1, 4 do
        lines[i]:ClearAllPoints()
    end
    lines[1]:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    lines[1]:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    lines[1]:SetHeight(t)
    lines[2]:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    lines[2]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    lines[2]:SetHeight(t)
    lines[3]:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -t)
    lines[3]:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, t)
    lines[3]:SetWidth(t)
    lines[4]:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -t)
    lines[4]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, t)
    lines[4]:SetWidth(t)
end

-- The enemy parts at the size of the bar: the contour 2 px on the inside of the drawn bar (icon and body, with what it grew: the
-- emphasis reaches no further than the growth), the ring of the pulse 2 px outside, the mark as tall as the fill plus 2 px on each
-- side and a diamond at its top. A bar in an art theme keeps its geometry (growOf: 0, the fill does not step back) and its art
-- frame is its edge: a contour would lie on the fill and on the end pieces, the ring in the glow, so it shows the mark only.
local function layoutAlert(bar, h, grow, themed)
    local alert = bar.zuiAlert
    if not alert then
        return
    end
    alert.markOnly = themed
    for i = 1, 4 do
        alert.lines[i]:SetShown(not themed)
        alert.ring.lines[i]:SetShown(not themed)
    end
    if themed and alert.pulse:IsPlaying() then
        alert.pulse:Stop()
    end
    local t = px(2)
    alert:ClearAllPoints()
    alert:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, grow)
    alert:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    local wr, wg, wb = D.color("warning")
    frameLines(alert.lines, alert, t)
    for i = 1, 4 do
        alert.lines[i]:SetVertexColor(wr, wg, wb, 1)
    end
    local ring = alert.ring
    ring:ClearAllPoints()
    ring:SetPoint("TOPLEFT", alert, "TOPLEFT", -t, t)
    ring:SetPoint("BOTTOMRIGHT", alert, "BOTTOMRIGHT", t, -t)
    frameLines(ring.lines, ring, t)
    for i = 1, 4 do
        ring.lines[i]:SetVertexColor(wr, wg, wb, 0.8)
    end
    alert.tick:SetWidth(t)
    alert.tick:SetVertexColor(D.color("text"))
    local knob = math.max(6, math.floor(h * 0.45 + 0.5))
    alert.knob:SetSize(knob, knob)
    alert.knob:SetVertexColor(wr, wg, wb, 1)
    alert.knobBack:SetSize(knob + 2 * t, knob + 2 * t)
    alert.knobBack:SetVertexColor(0, 0, 0, 0.85)
    anchorMark(bar, alert, true)
    alert.shaped = alert.shapeLine ~= nil -- (the lines above are the rectangle again)
    alertShape(bar)
end

-- What an enemy bar grows (0 for any other bar and for a bar in an art theme): a quarter of its height, 2 to ENEMY_GROW_MAX.
local function growOf(bar)
    if not bar.zuiEnemy or Art.Theme(bar) then
        return 0
    end
    return math.min(ENEMY_GROW_MAX, math.max(2, math.floor((bar.zuiH or 20) / 4)))
end

local function layout(bar)
    local cfg = bar.zuiCfg
    local grow = growOf(bar)
    bar.zuiGrow = grow
    local h = (bar.zuiH or 20) + grow
    local icon, body, sb, over = bar.zuiIcon, bar.zuiBody, bar.zuiBar, bar.zuiOver
    local side = cfg.icon
    body:ClearAllPoints()
    icon:ClearAllPoints()
    local shift = Art.IconShift(bar)
    if (side == "left" or side == "right") and shift > 0 then
        -- themed: the channel stays where it is, the icon steps out of the way of the end piece
        icon:SetSize2(h)
        icon:Show()
        if side == "left" then
            body:SetPoint("TOPLEFT", bar, "TOPLEFT", h, 0)
            body:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
            icon:SetPoint("TOPRIGHT", body, "TOPLEFT", -shift, 0)
        else
            body:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
            body:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -h, 0)
            icon:SetPoint("TOPLEFT", body, "TOPRIGHT", shift, 0)
        end
    elseif side == "left" or side == "right" then
        icon:SetSize2(h)
        icon:Show()
        -- (an enemy bar: icon and body reach `grow` above the frame)
        if side == "left" then
            icon:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, grow)
            body:SetPoint("TOPLEFT", icon, "TOPRIGHT", 0, 0)
            body:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
        else
            icon:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, grow)
            body:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, grow)
            body:SetPoint("BOTTOMRIGHT", icon, "BOTTOMLEFT", 0, 0)
        end
    else
        icon:Hide()
        body:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, grow)
        body:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    end
    local lead = px(1)
    if ns.Themes.EdgeOn(ns.Theme) then
        lead = lead + px(ns.Themes.EdgeWidth(ns.Theme))
    end
    Art.Unscale(bar) -- the layout below is made at scale 1; Art.Apply scales the bar again
    -- an enemy bar: the contour lies inside the drawn rectangle, the fill steps back from it (a dark line stays between them on a
    -- bar of 16 and more); at the side of the icon the icon is the edge
    local e = (bar.zuiEnemy and grow > 0) and (h >= 16 and px(2) or px(1)) or 0
    local eLeft, eRight = side == "left" and 0 or e, side == "right" and 0 or e
    -- a family whose bar ends on the slope of its end piece: the bar reaches into the piece, texts and marks keep the old room
    local reach, shape = endShape(bar, familyView(bar))
    if shape and h - 2 * px(1) - 2 * e < 4 then
        reach, shape = 0, nil -- (too low for a form)
    end
    bar.zuiEndShape, bar.zuiEndReach = shape, reach
    sb:ClearAllPoints()
    sb:SetPoint("TOPLEFT", body, "TOPLEFT", lead + eLeft, -px(1) - e)
    sb:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -px(1) - eRight + reach, px(1) + e)
    over:ClearAllPoints()
    over:SetPoint("TOPLEFT", sb, "TOPLEFT", 0, 0)
    over:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -px(1) - eRight, px(1) + e)
    -- what the fill is narrower than the bar, and its height
    bar.zuiEndLess = ((side == "left" or side == "right") and h or 0) + lead + eLeft + px(1) + eRight - reach
    bar.zuiEndH = h - 2 * px(1) - 2 * e
    if shape and not bar.zuiEndHooked then
        bar.zuiEndHooked = true
        bar:HookScript("OnSizeChanged", function()
            cutEnd(bar) -- (a bar the owner anchors on two sides gets its width after the layout)
        end)
        local styled = sb.zuiOnStyle
        sb.zuiOnStyle = function(...)
            if styled then
                styled(...)
            end
            cutEnd(bar) -- (a new fill texture)
        end
    end
    Art.Apply(bar)
    if shape or bar.zuiEndMask then
        cutEnd(bar) -- (after the art: it may give the bar another fill texture)
    end

    -- the shield at its place (cfg.shieldSide: "right" by default, "left", or "icon" over the spell icon, which is "left" without an
    -- icon); at the ends of the bar the time and the name always leave room for it. Then the time at the right; the name takes what
    -- remains.
    local reserve, start, backOn = px(3), px(4), false
    local shield = bar.zuiShield
    shield:ClearAllPoints()
    if cfg.showShield then
        local place = cfg.shieldSide
        if place == "icon" and side ~= "left" and side ~= "right" then
            place = "left"
        end
        if place == "icon" then
            shield:SetSize(h, h)
            shield:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 0)
            shield:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 0, 0)
            -- the backing: an opaque square under the shield that covers the icon (made on first use)
            local back = bar.zuiShieldBack
            if not back then
                back = over:CreateTexture(nil, "ARTWORK")
                back:SetAlpha(ALPHA_OFF)
                bar.zuiShieldBack = back
            end
            back:SetColorTexture(D.color("bg"))
            back:ClearAllPoints()
            back:SetSize(h, h)
            back:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 0)
            back:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 0, 0)
            backOn = true
        else
            local size = cfg.shieldSize or math.max(h - 6, 8)
            if bar.zuiEnemy then
                size = math.max(size, h + 2) -- an enemy bar: a shield a little taller than the bar, never the small one
            end
            shield:SetSize(size, size)
            if place == "left" then
                shield:SetPoint("LEFT", over, "LEFT", px(3), 0)
                start = px(3) + size + px(2)
            else
                shield:SetPoint("RIGHT", over, "RIGHT", -px(3), 0)
                reserve = reserve + size + px(2)
            end
        end
        shield:Show()
    else
        shield:Hide()
    end
    bar.zuiBackOn = backOn
    if not backOn and bar.zuiShieldBack then
        bar.zuiShieldBack:SetAlpha(ALPHA_OFF)
    end
    -- the stripes of a hatched bar: made on first use, over the fill, tiled at the texture's own size
    local stripes = bar.zuiStripes
    if cfg.shieldBar == "hatch" then
        if not stripes then
            stripes = over:CreateTexture(nil, "BORDER")
            stripes:SetAlpha(ALPHA_OFF)
            bar.zuiStripes = stripes
        end
        if not bar.zuiStripesReady then
            bar.zuiStripesReady = C.guard("cast.stripes", setupStripes, stripes) == true
        end
        readyStripes(bar)
    elseif stripes then
        stripes:SetAlpha(ALPHA_OFF)
    end
    local time = bar.zuiTime
    time:ClearAllPoints()
    time:SetPoint("RIGHT", over, "RIGHT", -reserve, 0)
    -- cfg.timeWidth (nameplates): the room of the time where the bar is short; the name takes the rest
    local timeW = (type(cfg.timeWidth) == "number" and cfg.timeWidth > 0) and cfg.timeWidth or TIME_WIDTH
    time:SetWidth(timeW)
    time:SetJustifyH("RIGHT")
    if cfg.showTime then
        reserve = reserve + timeW + px(2)
    end
    local name = bar.zuiName
    name:ClearAllPoints()
    name:SetPoint("LEFT", over, "LEFT", start, 0)
    -- cfg.nameShare: the name takes at most this share of the body, the client cuts the rest with "…"
    local share, bodyW = cfg.nameShare, bar.zuiW
    bar.zuiNameRoom = nil
    if type(share) == "number" and share > 0 and share < 1 and bodyW then
        if side == "left" or side == "right" then
            bodyW = bodyW - h
        end
        local room = bodyW - start - reserve
        name:SetWidth(math.max(1, math.min(room, math.floor(bodyW * share))))
    else
        name:SetPoint("RIGHT", over, "RIGHT", -reserve, 0)
        if bodyW then
            -- the room of the name for cfg.nameFit: the width of `over` (the body less its edges), less both ends
            local iconW = (side == "left" or side == "right") and h or 0
            bar.zuiNameRoom = math.max(1, bodyW - iconW - lead - eLeft - px(1) - eRight - start - reserve)
        end
    end
    name:SetJustifyH("LEFT")
    name:SetShown(cfg.showName)
    if bar.zuiEnemy then
        if not bar.zuiAlert then
            makeAlert(bar)
        end
        layoutAlert(bar, h, grow, grow == 0) -- an enemy bar grows nothing only in an art theme (growOf)
    elseif bar.zuiAlert then
        bar.zuiAlert:SetAlpha(ALPHA_OFF)
    end
end

local function refreshColors(bar)
    local cfg, c = bar.zuiCfg, bar.zuiColors
    -- a themed fill is not tinted: the colours of cast and channel are white, only "cannot be interrupted" tints it
    local white = { 1, 1, 1 }
    local themed = Art.Theme(bar) ~= nil
    local list = { { "ca", themed and white or cfg.colorCast, "caObj" }, { "ch", themed and white or cfg.colorChannel, "chObj" },
        { "sh", cfg.colorShielded, "shObj" } }
    for i = 1, #list do
        local key, value, objectKey = list[i][1], list[i][2], list[i][3]
        local rgb = c[key]
        rgb[1], rgb[2], rgb[3] = value[1], value[2], value[3]
        c[objectKey] = _G.CreateColor and _G.CreateColor(rgb[1], rgb[2], rgb[3], 1) or nil
    end
end

-- Applies the settings table `cfg` (and the current theme). Cheap enough for a settings change; never a hot path.
function Cast.Style(bar, cfg)
    bar.zuiCfg = cfg or bar.zuiCfg
    if bar.unit and bar.zuiEventKey ~= nil then
        registerEvents(bar) -- an extra was switched on or off
    end
    refreshColors(bar)
    layout(bar)
    styleText(bar)
    paintBorder(bar)
    Cast.FamilyRefresh(bar)
    local state = bar.zuiState
    if state == "preview" then
        return
    end
    if state == "cast" or state == "channel" then
        Cast.Refresh(bar, false)
    elseif state == nil then
        local ca = bar.zuiColors.ca
        D.barColor(bar.zuiBar, ca[1], ca[2], ca[3]) -- the resting colour follows the look (themed: white)
    end
end

-- Size in root units; w may be nil when the bar is anchored on two sides.
function Cast.SetSize(bar, w, h)
    bar.zuiH = h or bar.zuiH
    if w then
        bar.zuiW = w
        bar:SetSize(w, bar.zuiH)
    else
        bar:SetHeight(bar.zuiH)
    end
    local before = bar.zuiArtTheme
    layout(bar)
    Cast.FamilyRefresh(bar)
    if bar.zuiArtTheme ~= before then
        Cast.Style(bar) -- the size took the theme on or off: colours and texts follow
        return
    end
    styleText(bar)
end

-- Stronger border and a larger name (PvP: enemy castbars).
function Cast.SetEmphasis(bar, on)
    on = on == true
    if bar.zuiEmph == on then
        return
    end
    bar.zuiEmph = on
    styleText(bar)
    paintBorder(bar)
end

-- The bar shows a hostile unit and the emphasis of enemy casts is on (see heightOf above): taller, and the interruptible state
-- by form. Cheap; the owner calls it when the unit, its attitude or the setting changes. A running cast takes the new look at
-- once (without the start pulse).
function Cast.SetEnemy(bar, on)
    on = on == true
    if bar.zuiEnemy == on then
        return
    end
    bar.zuiEnemy = on
    layout(bar)
    Cast.FamilyRefresh(bar)
    local state = bar.zuiState
    if state == "cast" or state == "channel" then
        Cast.Refresh(bar, false)
    elseif not on then
        alertOff(bar)
    end
end

-- cfg: width, height, icon ("left" | "right" | "none"), showName, showTime, showShield, colorCast, colorChannel,
-- colorShielded, flashOnInterrupt (the settings table of one bar); optional: shieldSide ("icon" | "left" | "right", default
-- "right"), shieldBar ("gray" | "hatch" | "none", default "gray"), shieldSize (default max(height - 6, 8); an enemy bar: its height
-- + 2), nameShare (the most of the body the name takes, 0..1; default: all that is free), timeWidth (the room of the time; default
-- TIME_WIDTH), nameFit (true: a spell name too wide for its room is written in a smaller font).
-- extra: { owner = module id for the events, onIdle = function(bar) called when a real cast display ends }.
function Cast.Create(parent, cfg, extra)
    extra = extra or {}
    local bar = CreateFrame("Frame", nil, parent)
    bar.zuiCfg, bar.zuiOwner, bar.zuiOnIdle = cfg, extra.owner or "castbars", extra.onIdle
    if FAMILY_OWNERS[bar.zuiOwner] ~= nil then
        familyBars[bar] = true
    end
    bar.zuiH = cfg.height or 20
    bar.zuiW = cfg.width
    bar.zuiColors = { ca = { 1, 1, 1 }, ch = { 1, 1, 1 }, sh = { 1, 1, 1 } }
    bar.zuiTick = function()
        onTick(bar)
    end

    bar.zuiIcon = D.icon(bar, bar.zuiH)
    bar.zuiBody = CreateFrame("Frame", nil, bar)
    bar.zuiPanel = D.panel(bar.zuiBody, { edge = "LEFT" })
    bar.zuiBar = D.bar(bar.zuiBody, {})
    bar.zuiOver = CreateFrame("Frame", nil, bar.zuiBody)
    bar.zuiOver:SetFrameLevel(bar.zuiBar:GetFrameLevel() + 5)
    bar.zuiName = D.text(bar.zuiOver, "strong", "small", "theme")
    bar.zuiName:SetWordWrap(false)
    bar.zuiTime = D.text(bar.zuiOver, "number", "small", "theme")
    bar.zuiTime:SetWordWrap(false)
    bar.zuiShield = bar.zuiOver:CreateTexture(nil, "OVERLAY")
    D.setIcon(bar.zuiShield, "shielded")
    bar.zuiShield:SetAlpha(ALPHA_OFF)

    Cast.Style(bar, cfg)
    bar:Hide()
    return bar
end
