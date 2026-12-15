local ADDON, ns = ...

local C, D, Pixel, Perf = ns.C, ns.D, ns.Pixel, ns.Perf

local max = math.max

local k = Perf.k
local px = Pixel.px

local EXP
if C.has.interpolation then
    EXP = Enum.StatusBarInterpolation.ExponentialEaseOut
end

local BAR_TEXTURES = { BarSoft = true, BarGloss = true, BarMatte = true, Flat = true }

local function barTexture(name)
    if BAR_TEXTURES[name] then
        return D.tex[name]
    end
    return D.tex.BarSoft
end

-- Status bars -------------------------------------------------------------------------------------------------------

-- A bar with a damage trail (D.barTrail, zuiTrailOn) counts as a focus bar; the performance profile (trail "none") still
-- switches every trail off.
local function trailAllowed(bar)
    if not bar.zuiTrailWanted then
        return false
    end
    local mode = k.trail
    return mode == "all" or (mode == "focus" and (bar.zuiFocus or bar.zuiTrailOn == true))
end

-- The trail takes its own colour (damage trail) or a lighter shade of the fill; a secret fill colour gives no shade.
local function paintTrail(bar)
    local trail = bar.zuiTrailFrame
    if not trail then
        return
    end
    local own = bar.zuiTrailColor
    if own then
        trail:SetStatusBarColor(own[1], own[2], own[3], 0.85)
    elseif not bar.zuiSecretColor then
        local c = bar.zuiColor
        local r, g, b = c[1], c[2], c[3]
        trail:SetStatusBarColor(r + (1 - r) * 0.4, g + (1 - g) * 0.4, b + (1 - b) * 0.4, 0.85)
    end
end

local function paintBar(bar)
    if bar.zuiSecretColor then
        return
    end
    local c = bar.zuiColor
    local r, g, b = c[1], c[2], c[3]
    local theme = ns.Theme
    local dim = theme.barBgDim
    if type(dim) ~= "number" then
        dim = 0.75
    end
    local keep = 1 - (dim < 0 and 0 or (dim > 1 and 1 or dim))
    bar:SetStatusBarColor(r, g, b, 1)
    bar.bg:SetColorTexture(r * keep, g * keep, b * keep, 1)
    paintTrail(bar)
end

local function createTrail(bar)
    local trail = CreateFrame("StatusBar", nil, bar.zuiUnder)
    trail:SetAllPoints(bar)
    trail:SetMinMaxValues(0, 1)
    trail:SetValue(0)
    bar.zuiTrailFrame = trail
    return trail
end

-- Bar style (theme.barStyle) ------------------------------------------------------------------------------------------
-- "plain" is the theme's bar texture. "structured" swaps the fill texture for a neutral textured one (HealthFill or
-- PowerFill, stretched over the bar and cropped by the status bar like every fill), so the colour paths stay as they
-- are: SetStatusBarColor, or the vertex colour of the fill for secret colours. "animated" adds a clip frame over the
-- filled part with a drifting overlay and a highlight sweep, both engine-driven translation animations (no OnUpdate).
-- "spatial" (shown as "Verlauf" / "Gradient") swaps the fill for a neutral dark-to-light gradient (HealthGradient or
-- PowerGradient), tinted by the same colour paths; nothing moves. Unknown values are plain.
-- Only bars created with a kind ("health" / "power") take part; the animation additionally needs opts.motion.
local TILE_ASPECT, SWEEP_ASPECT = 8, 4 -- tile and sweep width as multiples of the bar height (see zui_bar_art.py)
local FLOW_ALPHA, SWEEP_ALPHA = 0.30, 0.22
local DRIFT_SECONDS, SWEEP_SECONDS, SWEEP_PAUSE = 10, 1.6, 5

-- The style this bar wears now.
local function styleOf(bar)
    if not bar.zuiKind or Perf.profile == "performance" then
        return "plain"
    end
    local style = ns.Theme.barStyle
    if style == "animated" then
        if bar.zuiMotion and k.animLevel >= 2 then
            return "animated"
        end
        return "structured"
    end
    if style == "structured" or style == "spatial" then
        return style
    end
    return "plain"
end

local function setFill(bar, path)
    bar.zuiPath = path
    bar:SetStatusBarTexture(path)
    return true
end

local function wrapRepeat(texture, path)
    texture:SetTexture(path, "REPEAT", "CLAMP")
    return true
end

local function additive(texture)
    texture:SetBlendMode("ADD")
    return true
end

local function stopGroups(m)
    if m.drift:IsPlaying() then
        m.drift:Stop()
    end
    if m.sweep:IsPlaying() then
        m.sweep:Stop()
    end
end

local function playGroups(m)
    if not m.drift:IsPlaying() then
        m.drift:Play()
    end
    if not m.sweep:IsPlaying() then
        m.sweep:Play()
    end
end

-- Sizes follow the bar: the flow region is N whole tiles (N tile widths cover the bar plus one tile), the drift moves
-- it by exactly one tile, so the loop is seamless whatever the engine does with tiling. Runs when the size changes.
local function layoutMotion(bar, w, h)
    local m = bar.zuiMotionObj
    if not m or type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then
        return
    end
    if m.w == w and m.h == h then
        return
    end
    m.w, m.h = w, h
    local tile = h * TILE_ASPECT
    local count = math.ceil(w / tile) + 1
    local flow, sweep = m.flow, m.band
    flow:ClearAllPoints()
    flow:SetPoint("TOPLEFT", bar, "TOPLEFT", -tile, 0)
    flow:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", -tile, 0)
    flow:SetWidth(count * tile)
    flow:SetTexCoord(0, count, 0, 1)
    m.driftMove:SetOffset(tile, 0)
    local sw = h * SWEEP_ASPECT
    sweep:ClearAllPoints()
    sweep:SetPoint("TOPLEFT", bar, "TOPLEFT", -sw, 0)
    sweep:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", -sw, 0)
    sweep:SetWidth(sw)
    m.sweepMove:SetOffset(w + sw, 0)
    -- a changed offset takes effect with the next start
    if m.drift:IsPlaying() then
        stopGroups(m)
        playGroups(m)
    end
end

local function onSize(bar, w, h)
    C.guard("bars.motion", layoutMotion, bar, w, h)
end

local function onHide(bar)
    local m = bar.zuiMotionObj
    if m then
        stopGroups(m)
    end
end

local function onShow(bar)
    local m = bar.zuiMotionObj
    if m and bar.zuiMotionOn then
        playGroups(m)
    end
end

-- The clip frame, its two textures and their animations. Created once, the first time a bar animates.
local function createMotion(bar)
    local clip = CreateFrame("Frame", nil, bar)
    clip:SetClipsChildren(true)
    local flow = clip:CreateTexture(nil, "ARTWORK", nil, 0)
    wrapRepeat(flow, D.tex.FlowStrip)
    additive(flow)
    flow:SetAlpha(FLOW_ALPHA)
    local band = clip:CreateTexture(nil, "ARTWORK", nil, 1)
    band:SetTexture(D.tex.Sweep)
    additive(band)
    band:SetAlpha(SWEEP_ALPHA)

    local drift = flow:CreateAnimationGroup()
    drift:SetLooping("REPEAT")
    local driftMove = drift:CreateAnimation("Translation")
    driftMove:SetOffset(1, 0)
    driftMove:SetDuration(DRIFT_SECONDS)

    local sweepGroup = band:CreateAnimationGroup()
    sweepGroup:SetLooping("REPEAT")
    local sweepMove = sweepGroup:CreateAnimation("Translation")
    sweepMove:SetOffset(1, 0)
    sweepMove:SetDuration(SWEEP_SECONDS)
    sweepMove:SetSmoothing("IN_OUT")
    -- the pause: the band rests behind the right edge of the clip frame, where nothing shows
    sweepMove:SetEndDelay(SWEEP_PAUSE)

    local m = { clip = clip, flow = flow, band = band, drift = drift, driftMove = driftMove, sweep = sweepGroup,
        sweepMove = sweepMove }
    bar.zuiMotionObj = m
    bar:HookScript("OnHide", onHide)
    bar:HookScript("OnShow", onShow)
    bar:HookScript("OnSizeChanged", onSize)
    return m
end

-- Puts the clip frame on the filled part and starts the animations (or stops and hides everything).
local function applyMotion(bar, fill, on)
    local m = bar.zuiMotionObj
    if not on then
        bar.zuiMotionOn = false
        if m then
            stopGroups(m)
            m.clip:Hide()
        end
        return true
    end
    m = m or createMotion(bar)
    bar.zuiMotionOn = true
    m.clip:ClearAllPoints()
    m.clip:SetPoint("TOPLEFT", fill, "TOPLEFT", 0, 0)
    m.clip:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
    m.clip:SetFrameLevel(bar:GetFrameLevel() + 1)
    m.clip:Show()
    m.w = nil
    layoutMotion(bar, bar:GetWidth(), bar:GetHeight())
    if bar:IsVisible() then
        playGroups(m)
    else
        stopGroups(m)
    end
    return true
end

-- Fill texture and animation for the current style. Returns the style that is in effect.
local function applyStyle(bar)
    local style = styleOf(bar)
    local plain = barTexture(ns.Theme.barTexture)
    if style ~= "plain" then
        local path
        if style == "spatial" then
            path = bar.zuiKind == "health" and D.tex.HealthGradient or D.tex.PowerGradient
        else
            path = bar.zuiKind == "health" and D.tex.HealthFill or D.tex.PowerFill
        end
        local fill
        if bar.zuiPath == path or C.guard("bars.style", setFill, bar, path) then
            fill = bar:GetStatusBarTexture()
        end
        if fill then
            bar.zuiPath = path
            if C.guard("bars.motion", applyMotion, bar, fill, style == "animated") then
                return style
            end
            -- the still look stays when only the motion failed
            C.guard("bars.motion", applyMotion, bar, fill, false)
            return style == "spatial" and "spatial" or "structured"
        end
        style = "plain"
    end
    if bar.zuiMotionObj then
        C.guard("bars.motion", applyMotion, bar, nil, false)
    end
    if bar.zuiPath ~= plain then
        bar.zuiPath = plain
        bar:SetStatusBarTexture(plain)
    end
    return style
end

local function restyleBar(bar)
    local style = applyStyle(bar)
    local path = barTexture(ns.Theme.barTexture) -- the trail keeps the theme's plain texture
    local trail = bar.zuiTrailFrame
    if trailAllowed(bar) then
        if not trail then
            trail = createTrail(bar)
            paintTrail(bar)
        end
        trail:Show()
        bar.trail = trail
    else
        if trail then
            trail:Hide()
        end
        bar.trail = nil
    end
    if trail and trail.zuiPath ~= path then
        trail.zuiPath = path
        trail:SetStatusBarTexture(path)
    end
    -- the gloss line only costs when the performance profile is not selected
    local fill = bar:GetStatusBarTexture()
    if Perf.profile ~= "performance" and style == "plain" and fill then
        local line = bar.highlight
        if not line then
            line = bar:CreateTexture(nil, "ARTWORK", nil, 2)
            bar.highlight = line
        end
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", fill, "TOPLEFT", 0, 0)
        line:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
        line:SetHeight(px(1))
        line:SetColorTexture(1, 1, 1, 0.12)
        line:Show()
    elseif bar.highlight then
        bar.highlight:Hide()
    end
    paintBar(bar)
    if bar.zuiOnStyle then
        bar.zuiOnStyle(bar) -- the owner puts its own treatment (a mask) on the textures again
    end
end

-- Every texture that draws the bar: fill, background, trail, gloss line and the animated style's overlays. For a mask
-- the owner puts on all of them (the round unit frames); read again after each restyle, the fill texture may be new.
function D.barTextures(bar)
    local list = {}
    local function add(texture)
        if texture then
            list[#list + 1] = texture
        end
    end
    add(bar:GetStatusBarTexture())
    add(bar.bg)
    add(bar.highlight)
    if bar.zuiTrailFrame then
        add(bar.zuiTrailFrame:GetStatusBarTexture())
    end
    if bar.zuiMotionObj then
        add(bar.zuiMotionObj.flow)
        add(bar.zuiMotionObj.band)
    end
    return list
end

-- opts: trail (bool), focus (bool; with the "focus" trail knob only focus bars get a trail), kind ("health" | "power":
-- the bar takes part in the bar style), motion (bool: the style "animated" may move it).
function D.bar(parent, opts)
    opts = opts or {}
    local bar = CreateFrame("StatusBar", nil, parent)
    bar.zuiTrailWanted = opts.trail == true
    bar.zuiFocus = opts.focus == true
    bar.zuiKind = opts.kind == "health" and "health" or (opts.kind == "power" and "power" or nil)
    bar.zuiMotion = opts.motion == true
    bar.zuiColor = { 0.6, 0.63, 0.7 }
    if bar.zuiTrailWanted then
        -- background and trail sit in a frame below the fill: parent + 1 (under), + 2 (trail), + 3 (bar)
        local level = bar:GetFrameLevel()
        bar:SetFrameLevel(level + 2)
        local under = CreateFrame("Frame", nil, bar)
        under:SetAllPoints(bar)
        under:SetFrameLevel(max(level, 0))
        bar.zuiUnder = under
        bar.bg = under:CreateTexture(nil, "BACKGROUND")
    else
        bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    end
    bar.bg:SetAllPoints(bar)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    D.register(bar, restyleBar)
    restyleBar(bar)
    return bar
end

local function tintFill(bar, r, g, b)
    local fill = bar:GetStatusBarTexture()
    if fill then
        fill:SetVertexColor(r, g, b, 1)
    end
    return fill ~= nil
end

-- Colours the fill, the background and the trail together. Secret colours (curve results) only reach the fill,
-- through its texture: StatusBar:SetStatusBarColor refuses secret numbers, Texture:SetVertexColor takes them. The
-- derived colours need plain numbers. Returns false when a secret colour could not be applied.
function D.barColor(bar, r, g, b)
    if C.secret(r) or C.secret(g) or C.secret(b) then
        bar.zuiSecretColor = true
        return C.guard("bars.fillcolor", tintFill, bar, r, g, b) == true
    end
    if bar.zuiSecretColor then
        -- no stale tint from a curve colour
        C.guard("bars.fillcolor", tintFill, bar, 1, 1, 1)
    end
    bar.zuiSecretColor = nil
    local c = bar.zuiColor
    c[1], c[2], c[3] = r, g, b
    paintBar(bar)
end

-- Damage trail (D.barTrail): the trail holds the last value for `hold` seconds, then eases to the newest one. The values
-- may be secret: they are only stored and handed to the trail, never compared. One timer at a time: a value that comes
-- while the trail holds only replaces the stored one, so the trail runs down at least every `hold` seconds.
local function drain(bar)
    bar.zuiTrailDue = nil
    local trail = bar.trail
    if not trail or bar.zuiTrailMax == nil then
        return
    end
    trail:SetMinMaxValues(0, bar.zuiTrailMax)
    if EXP then
        trail:SetValue(bar.zuiTrailValue, EXP)
    else
        trail:SetValue(bar.zuiTrailValue)
    end
    bar.zuiTrailAt, bar.zuiTrailAtMax = bar.zuiTrailValue, bar.zuiTrailMax
end

-- True when the trail already shows these plain numbers: a full update without a change starts no timer. A secret
-- number on either side is never compared (it counts as a change).
local secret = C.secret
local function trailAt(bar, value, maximum)
    local at, atMax = bar.zuiTrailAt, bar.zuiTrailAtMax
    if secret(value) or secret(maximum) or secret(at) or secret(atMax) then
        return false
    end
    return value == at and maximum == atMax
end

-- on: the bar shows a trail like a focus bar (only a bar made with opts.trail can; not at the performance profile); hold: seconds the
-- trail waits before it runs down (nil or 0: at once, as without a damage trail); color: { r, g, b } of the trail or nil (a
-- lighter shade of the fill). Off puts the bar back to the trail of the performance profile.
function D.barTrail(bar, on, hold, color)
    on = on == true
    bar.zuiTrailOn = on
    bar.zuiTrailHold = (on and type(hold) == "number" and hold > 0) and hold or nil
    bar.zuiTrailColor = on and color or nil
    if bar.zuiTrailHold and not bar.zuiTrailDrain then
        bar.zuiTrailDrain = function()
            drain(bar)
        end
    end
    restyleBar(bar)
    paintTrail(bar)
end

-- The one setter for bar values. `value` and `max` may be secret: they only go to SetMinMaxValues and
-- SetValue. With a trail the fill moves at once and the trail eases down behind it; with a damage trail
-- (D.barTrail) it holds first. snap: the bar shows another unit now, a held trail jumps to the value at once.
function D.setBar(bar, value, maximum, snap)
    bar:SetMinMaxValues(0, maximum)
    local trail = bar.trail
    local hold = bar.zuiTrailHold
    if trail and hold then
        bar:SetValue(value)
        bar.zuiTrailValue, bar.zuiTrailMax = value, maximum
        if snap then
            trail:SetMinMaxValues(0, maximum)
            trail:SetValue(value)
            bar.zuiTrailAt, bar.zuiTrailAtMax = value, maximum
        elseif not bar.zuiTrailDue and not trailAt(bar, value, maximum) then
            bar.zuiTrailDue = true
            C_Timer.After(hold, bar.zuiTrailDrain)
        end
    elseif trail then
        bar:SetValue(value)
        trail:SetMinMaxValues(0, maximum)
        if EXP then
            trail:SetValue(value, EXP)
        else
            trail:SetValue(value)
        end
    elseif EXP and k.smooth then
        bar:SetValue(value, EXP)
    else
        bar:SetValue(value)
    end
end

-- Icons -------------------------------------------------------------------------------------------------------------

local function restyleIcon(icon)
    local t = px(1)
    local tex = icon.tex
    tex:ClearAllPoints()
    tex:SetPoint("TOPLEFT", icon, "TOPLEFT", t, -t)
    tex:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -t, t)
    local lines = icon.border
    lines.top:SetHeight(t)
    lines.bottom:SetHeight(t)
    lines.left:SetWidth(t)
    lines.right:SetWidth(t)
    local r, g, b = D.color("line")
    local a = D.surfaceAlpha(ns.Theme.borderAlpha)
    for _, line in pairs(lines) do
        line:SetColorTexture(r, g, b, a)
    end
    icon.count:ClearAllPoints()
    icon.count:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -px(2), px(2))
end

local function setSize2(icon, value)
    icon:SetSize(value, value)
    restyleIcon(icon)
end

-- Artwork and frame lines sit on BACKGROUND: the swipe shares the level of the icon (the count stays above it) and the client
-- only puts it reliably over that layer. On ARTWORK the two tie, and some icons hide their swipe. Blizzard's totem buttons
-- (TotemFrame.xml) are built the same way.
function D.icon(parent, size)
    local icon = CreateFrame("Frame", nil, parent)
    icon:SetSize(size, size)
    icon.tex = icon:CreateTexture(nil, "BACKGROUND", nil, 3)
    icon.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local lines = {}
    for _, name in ipairs({ "top", "bottom", "left", "right" }) do
        lines[name] = icon:CreateTexture(nil, "BACKGROUND", nil, 1)
    end
    lines.top:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 0)
    lines.top:SetPoint("TOPRIGHT", icon, "TOPRIGHT", 0, 0)
    lines.bottom:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", 0, 0)
    lines.bottom:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 0, 0)
    lines.left:SetPoint("TOPLEFT", icon, "TOPLEFT", 0, 0)
    lines.left:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", 0, 0)
    lines.right:SetPoint("TOPRIGHT", icon, "TOPRIGHT", 0, 0)
    lines.right:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", 0, 0)
    icon.border = lines
    local cd = CreateFrame("Cooldown", nil, icon, "CooldownFrameTemplate")
    -- same level as the icon: the count (an overlay region of the icon) stays above the swipe
    cd:SetFrameLevel(icon:GetFrameLevel())
    cd:SetAllPoints(icon.tex)
    if cd.SetDrawSwipe then
        cd:SetDrawSwipe(true)
    end
    if cd.SetDrawEdge then
        cd:SetDrawEdge(false)
    end
    icon.cd = cd
    icon.count = D.text(icon, "number", "small", "theme")
    icon.count:SetJustifyH("RIGHT")
    icon.SetSize2 = setSize2
    D.register(icon, restyleIcon)
    restyleIcon(icon)
    return icon
end
