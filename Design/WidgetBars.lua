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

local function trailAllowed(bar)
    local mode = k.trail
    return bar.zuiTrailWanted and (mode == "all" or (mode == "focus" and bar.zuiFocus))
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
    local trail = bar.zuiTrailFrame
    if trail then
        trail:SetStatusBarColor(r + (1 - r) * 0.4, g + (1 - g) * 0.4, b + (1 - b) * 0.4, 0.85)
    end
end

local function createTrail(bar)
    local trail = CreateFrame("StatusBar", nil, bar.zuiUnder)
    trail:SetAllPoints(bar)
    trail:SetMinMaxValues(0, 1)
    trail:SetValue(0)
    bar.zuiTrailFrame = trail
    return trail
end

local function restyleBar(bar)
    local path = barTexture(ns.Theme.barTexture)
    if bar.zuiPath ~= path then
        bar.zuiPath = path
        bar:SetStatusBarTexture(path)
    end
    local trail = bar.zuiTrailFrame
    if trailAllowed(bar) then
        trail = trail or createTrail(bar)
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
    if Perf.profile ~= "performance" and fill then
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
end

-- opts: trail (bool), focus (bool; with the "focus" trail knob only focus bars get a trail).
function D.bar(parent, opts)
    opts = opts or {}
    local bar = CreateFrame("StatusBar", nil, parent)
    bar.zuiTrailWanted = opts.trail == true
    bar.zuiFocus = opts.focus == true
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

-- The one setter for bar values. `value` and `max` may be secret: they only go to SetMinMaxValues and
-- SetValue. With a trail the fill moves at once and the trail eases down behind it.
function D.setBar(bar, value, maximum)
    bar:SetMinMaxValues(0, maximum)
    local trail = bar.trail
    if trail then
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

function D.icon(parent, size)
    local icon = CreateFrame("Frame", nil, parent)
    icon:SetSize(size, size)
    icon.tex = icon:CreateTexture(nil, "ARTWORK")
    icon.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local lines = {}
    for _, name in ipairs({ "top", "bottom", "left", "right" }) do
        lines[name] = icon:CreateTexture(nil, "BORDER")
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
