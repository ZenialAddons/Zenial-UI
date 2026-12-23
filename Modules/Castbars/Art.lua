local ADDON, ns = ...

local C, E, D, Pixel, Perf, CB = ns.C, ns.E, ns.D, ns.Pixel, ns.Perf, ns.CB

local px = Pixel.px

-- Themed cast bars: layer art (ArtData.lua, guide in _dev/addons/ZenialUI/castbar-art/README.md) around the status
-- bar of a cast bar. The status bar keeps its size and position (it is the channel); every layer is a static texture
-- anchored to it or to its fill texture, scaled by (channel height / channel height of the art). Nothing runs per
-- frame, and the art never reads a cast value: crown, crown_low and spark follow the progress because they are
-- anchored to the edge of the fill texture, which the client moves. Draw order: glow, back, fill, crown, crown_low,
-- frame, spark, text.
local Art = {}
CB.Art = Art

local MIN_HEIGHT, MIN_WIDTH = 12, 120 -- physical pixels of the channel; below that the art would be mush
local END_REACH = 26 -- art px an end piece reaches beyond the channel (limit in the art guide)
local GLOW_ALPHA = 0.5
local THEME_OUTLINE = "thin"

-- Class and tree (order of the classic talent window) -> theme id. A theme that is not in ns.CastArt.themes means plain.
local AUTO = {
    MAGE = { "arcane", "fire", "frost" }, PRIEST = { "holy", "holy", "shadow" }, WARLOCK = { "shadow", "fel", "fire" },
    SHAMAN = { "thunder", "earth", "water" }, DRUID = { "lunar", "nature", "nature" },
    PALADIN = { "holy", "holy", "holy" }, HUNTER = { "nature", "steel", "poison" },
    ROGUE = { "poison", "steel", "shadow" }, WARRIOR = { "steel", "blood", "steel" },
}
local CLASS_DEFAULT = {
    MAGE = "frost", PRIEST = "holy", WARLOCK = "shadow", SHAMAN = "thunder", DRUID = "nature", PALADIN = "holy",
    HUNTER = "nature", ROGUE = "steel", WARRIOR = "steel",
}
Art.AUTO, Art.CLASS_DEFAULT = AUTO, CLASS_DEFAULT

local dressed = setmetatable({}, { __mode = "k" }) -- bars that have layers

-- Choice -------------------------------------------------------------------------------------------------------------

-- Theme id for the player's class and main talent tree; nil when the class is unknown.
function Art.AutoTheme()
    local situation = ns.Situation
    local class, tree
    if situation and situation.MainTree then
        class, tree = situation.MainTree()
    end
    class = class or (situation and situation.class)
    local list = class and AUTO[class]
    if not list then
        return nil
    end
    return (tree and list[tree]) or CLASS_DEFAULT[class]
end

-- The theme a setting value stands for: a theme id of the data, or nil for plain ("plain", "auto" on any bar but
-- the player's, an unknown id, no art data, performance profile).
function Art.Chosen(isPlayer, value)
    if Perf.profile == "performance" then
        return nil
    end
    local data = ns.CastArt
    if not (data and type(data.themes) == "table") then
        return nil
    end
    if value == "auto" then
        if not isPlayer then
            return nil
        end
        value = Art.AutoTheme()
    end
    if type(value) == "string" and type(data.themes[value]) == "table" then
        return value
    end
    return nil
end

-- Size of the channel in root units (the status bar's rectangle, as Cast lays it out); width nil when not known.
-- `width`/`height` are the bar's size, `icon` its icon side.
local function channelSize(width, height, icon)
    local h = (height or 0) - 2 * px(1)
    local w
    if width then
        w = width - ((icon == "left" or icon == "right") and (height or 0) or 0) - px(4)
    end
    return w, h
end

-- The one decision about the art: the theme a setting value gives a bar of this size, or nil (plain). A theme id the user
-- picked always stays in charge. "auto" (by class and talents) gives way to a visual design family (Design/VisualDesigns.lua)
-- when `familyHeld` says one takes the bar: the design comes first, the class only where no family is active (legacy,
-- raid). Also nil for "plain", "auto" on a bar that is not the player's, an unknown id, no art data, performance
-- profile and a channel too small. Used by the drawing, the preview and the colour rows of the settings page.
function Art.ThemeFor(isPlayer, value, width, height, icon, familyHeld)
    if value == "auto" and familyHeld then
        return nil
    end
    local id = Art.Chosen(isPlayer, value)
    if not id then
        return nil
    end
    local w, h = channelSize(width, height, icon)
    local K = Pixel.K()
    if h * K < MIN_HEIGHT or (w and w * K < MIN_WIDTH) then
        return nil
    end
    return id
end

-- Does this view of a visual design take the bar? Every family does, Modern too (issue #55: its matte plate and accent rail, as
-- on its frames and the target's cast bar); legacy/raid (no view) leave "auto" to the class and talents. Only "auto" gives way:
-- a theme the player picked stays in charge (Art.ThemeFor).
function Art.HoldsAuto(view)
    return view ~= nil
end

-- Set by Cast.lua: the view of a visual design family (Design/VisualDesigns.lua) for this bar, or nil.
Art.familyBase = nil

-- The theme this bar wears now: its choice, unless a family takes "auto" or the channel is too small.
function Art.Theme(bar)
    local cfg = bar.zuiCfg
    if not cfg then
        return nil
    end
    local held = cfg.art == "auto" and Art.familyBase ~= nil and Art.HoldsAuto(Art.familyBase(bar))
    return Art.ThemeFor(bar.unit == "player", cfg.art, bar.zuiW, bar.zuiH, cfg.icon, held)
end

-- What the bar wears: (theme id, nil) when art is in charge, else (nil, family view or nil). Never both.
function Art.Effective(bar)
    local theme = Art.Theme(bar)
    if theme then
        return theme, nil
    end
    return nil, Art.familyBase and Art.familyBase(bar) or nil
end

-- Scale of the art on this bar: channel height / channel height of the art.
local function scaleOf(bar)
    local g = ns.CastArt.geometry
    local _, h = channelSize(bar.zuiW, bar.zuiH, bar.zuiCfg and bar.zuiCfg.icon)
    return h / (g.channel.b - g.channel.t)
end

-- Distance the icon moves out of the way of the left or right end piece.
function Art.IconShift(bar)
    if not Art.Theme(bar) then
        return 0
    end
    return END_REACH * scaleOf(bar)
end

-- Guarded client calls (plain functions: no closure per call) --------------------------------------------------------

local function setFill(sb, path)
    sb:SetStatusBarTexture(path)
    sb:GetStatusBarTexture():SetHorizTile(true)
    return true
end

local function setWrap(texture, path)
    texture:SetTexture(path, "REPEAT", "CLAMP")
    return true
end

local function setTile(texture, on)
    texture:SetHorizTile(on)
    return true
end

local function plainFill(sb, path)
    sb:SetStatusBarTexture(path)
    sb:GetStatusBarTexture():SetHorizTile(false)
    return true
end

local function additive(texture)
    texture:SetBlendMode("ADD")
    return true
end

-- Called by the layout before it anchors the status bar: back to scale 1 (Art.Apply scales it again).
function Art.Unscale(bar)
    local sb = bar.zuiBar
    if sb.zuiFit and sb.zuiFit ~= 1 then
        sb:SetScale(1)
        sb.zuiFit = 1
    end
end

-- Layers -----------------------------------------------------------------------------------------------------------------

local function filePath(theme, name)
    return ns.CastArt.path .. theme .. "\\" .. name .. ".tga"
end

local function slice(parent, layer, sub)
    return {
        parent:CreateTexture(nil, layer, nil, sub), parent:CreateTexture(nil, layer, nil, sub),
        parent:CreateTexture(nil, layer, nil, sub),
    }
end

local function create(bar)
    local art = {}
    local body, over = bar.zuiBody, bar.zuiOver
    art.glow = slice(body, "BACKGROUND", -6)
    art.back = slice(body, "ARTWORK", -8)
    -- Crown and crown_low tile at the native width of their texture, scaled by the scale of the frame they live in; a
    -- frame scaled like the art keeps the aspect of the pattern. It sits between the fill (the status bar) and the
    -- frame art (over).
    art.crownFrame = CreateFrame("Frame", nil, body)
    art.crownFrame:SetFrameLevel(bar.zuiBar:GetFrameLevel() + 2)
    art.crownFrame:SetAllPoints(over)
    art.crown = art.crownFrame:CreateTexture(nil, "ARTWORK", nil, 0)
    art.crownLow = art.crownFrame:CreateTexture(nil, "ARTWORK", nil, 0)
    art.frame = slice(over, "ARTWORK", 1)
    art.spark = over:CreateTexture(nil, "ARTWORK", nil, 5)
    for i = 1, 3 do
        C.guard("castart.blend", additive, art.glow[i])
    end
    C.guard("castart.blend", additive, art.spark)
    return art
end

-- Three-slice texture: left cap, stretched middle, right cap. `k` is the screen size of one art pixel; the region's
-- top edge is `top` above the status bar's top edge, its left edge `left` right of the bar's left edge and its right
-- edge `right` right of the bar's right edge.
local function place(set, sb, texW, texH, capL, capR, k, left, right, top)
    local l, m, r = set[1], set[2], set[3]
    l:ClearAllPoints()
    l:SetPoint("TOPLEFT", sb, "TOPLEFT", left, top)
    l:SetSize(capL * k, texH * k)
    r:ClearAllPoints()
    r:SetPoint("TOPRIGHT", sb, "TOPRIGHT", right, top)
    r:SetSize(capR * k, texH * k)
    m:ClearAllPoints()
    m:SetPoint("TOPLEFT", l, "TOPRIGHT", 0, 0)
    m:SetPoint("BOTTOMRIGHT", r, "BOTTOMLEFT", 0, 0)
    local a, b = capL / texW, 1 - capR / texW
    l:SetTexCoord(0, a, 0, 1)
    m:SetTexCoord(a, b, 0, 1)
    r:SetTexCoord(b, 1, 0, 1)
end

local function showSet(set, shown)
    for i = 1, 3 do
        set[i]:SetShown(shown)
    end
end

local function setPaths(set, path)
    for i = 1, 3 do
        set[i]:SetTexture(path)
    end
end

-- The status bar's fill tiles at the native size of its texture, scaled by the bar's scale: a bar scaled by
-- (channel height / height of the fill texture) shows the pattern at the aspect of the art and exactly as high as the
-- channel. The anchors keep their screen positions: their offsets are divided by the scale.
local function fitScale(sb, k)
    local old = sb.zuiFit or 1
    if old == k then
        return
    end
    local points = {}
    for i = 1, sb:GetNumPoints() do
        local point, rel, relPoint, x, y = sb:GetPoint(i)
        points[i] = { point, rel, relPoint, (x or 0) * old / k, (y or 0) * old / k }
    end
    sb:SetScale(k)
    sb:ClearAllPoints()
    for i = 1, #points do
        local p = points[i]
        sb:SetPoint(p[1], p[2], p[3], p[4], p[5])
    end
    sb.zuiFit = k
end

local function fillTexture(sb)
    return sb:GetStatusBarTexture()
end

-- The static anchors of one theme. Runs when the theme, the size or the fill texture changes.
local function layout(bar, art, theme, data)
    local g, sb = data.geometry, bar.zuiBar
    local fill = fillTexture(sb)
    local s = scaleOf(bar)
    local ch = g.channel
    local info = data.themes[theme]

    place(art.back, sb, g.frameW, g.frameH, g.capL, g.capR, s, -ch.l * s, (g.frameW - ch.r) * s, ch.t * s)
    place(art.frame, sb, g.frameW, g.frameH, g.capL, g.capR, s, -ch.l * s, (g.frameW - ch.r) * s, ch.t * s)

    -- glow: its core rectangle maps onto the channel plus the pad on every side
    local core, pad = g.glowCore, g.glowPad * s
    local k = (ch.b - ch.t) * s + 2 * pad
    k = k / (core.b - core.t)
    place(art.glow, sb, g.glowW, g.glowH, core.l, g.glowW - core.r, k, -pad - core.l * k,
        pad + (g.glowW - core.r) * k, pad + core.t * k)

    art.crownFrame:SetScale(s)
    local crown, low = art.crown, art.crownLow
    crown:ClearAllPoints()
    if info.crown then
        local off = ch.t - (g.bodyT + g.crownOverlap) -- art px, the crown frame is scaled by s
        crown:SetPoint("BOTTOMLEFT", sb, "TOPLEFT", 0, off)
        crown:SetPoint("BOTTOMRIGHT", fill, "TOPRIGHT", 0, off)
        crown:SetHeight(g.crownH)
    end
    low:ClearAllPoints()
    if info.crownLow then
        local off = -(g.bodyB - g.crownLowOverlap - ch.b)
        low:SetPoint("TOPLEFT", sb, "BOTTOMLEFT", 0, off)
        low:SetPoint("TOPRIGHT", fill, "BOTTOMRIGHT", 0, off)
        low:SetHeight(g.crownLowH)
    end

    local spark = art.spark
    spark:ClearAllPoints()
    spark:SetPoint("CENTER", fill, "RIGHT", 0, 0)
    spark:SetSize(g.sparkW * s, g.sparkH * s)
end

-- rgb nil: the plain text colour without a shadow.
local function paintOne(fs, rgb)
    if rgb then
        fs:SetTextColor(rgb[1], rgb[2], rgb[3])
        if fs.SetShadowColor then
            fs:SetShadowColor(0, 0, 0, 0.9)
            fs:SetShadowOffset(1, -1)
        end
    else
        fs:SetTextColor(D.color("text"))
        if fs.SetShadowColor then
            fs:SetShadowColor(0, 0, 0, 0)
            fs:SetShadowOffset(0, 0)
        end
    end
end

local function paintText(bar, rgb)
    paintOne(bar.zuiName, rgb)
    paintOne(bar.zuiTime, rgb)
end

-- scale of the status bar relative to the art scale: channel height over fill texture height = s * channel / fillH
local function fillRatio(data)
    local g = data.geometry
    return (g.channel.b - g.channel.t) / g.fillH
end

-- The whole dressing; guarded as one unit by Apply.
local function dress(bar, theme)
    local data, sb = ns.CastArt, bar.zuiBar
    local art = bar.zuiArt
    if not art then
        art = create(bar)
        bar.zuiArt = art
        dressed[bar] = true
    end
    local info = data.themes[theme]

    -- fill: the status bar's own texture, tiled horizontally
    local fillPath = filePath(theme, "fill")
    if sb.zuiPath ~= fillPath then
        if sb.zuiPath ~= art.fillPath then
            art.plainPath = sb.zuiPath -- the plain path the widget keeps
        end
        sb.zuiPath, art.fillPath = fillPath, fillPath -- recorded first: a failing call below is undone from here
        setFill(sb, fillPath)
        C.guard("castart.wrap", setWrap, sb:GetStatusBarTexture(), fillPath)
    end
    if sb.bg then
        sb.bg:Hide()
    end
    if sb.highlight then
        sb.highlight:Hide() -- the gloss line of the plain bar would be a hair on the art
    end

    if art.theme ~= theme then
        art.theme = theme
        setPaths(art.back, filePath(theme, "back"))
        setPaths(art.frame, filePath(theme, "frame"))
        setPaths(art.glow, filePath(theme, "glow"))
        art.spark:SetTexture(filePath(theme, "spark"))
        for _, name in ipairs({ "crown", "crownLow" }) do
            local texture = art[name]
            local wanted = name == "crown" and info.crown or info.crownLow
            if wanted then
                texture:SetTexture(filePath(theme, name == "crown" and "crown" or "crown_low"))
                C.guard("castart.wrap", setWrap, texture, filePath(theme, name == "crown" and "crown" or "crown_low"))
                C.guard("castart.tile", setTile, texture, true)
            end
        end
    end
    layout(bar, art, theme, data)
    fitScale(sb, scaleOf(bar) * (fillRatio(data)))

    for i = 1, 3 do
        art.glow[i]:SetAlpha(GLOW_ALPHA)
    end
    showSet(art.glow, true)
    showSet(art.back, true)
    showSet(art.frame, true)
    art.crown:SetShown(info.crown == true)
    art.crownLow:SetShown(info.crownLow == true)
    art.spark:Show()
    paintText(bar, info.text or { 1, 1, 1 })
    return true
end

-- Back to the plain look: layers hidden, the plain fill texture and the plain text come back.
local function undress(bar)
    local art, sb = bar.zuiArt, bar.zuiBar
    if not art then
        return
    end
    showSet(art.glow, false)
    showSet(art.back, false)
    showSet(art.frame, false)
    art.crown:Hide()
    art.crownLow:Hide()
    art.spark:Hide()
    if art.fillPath and sb.zuiPath == art.fillPath then
        local path = art.plainPath or (D.tex and D.tex.BarSoft)
        if path then
            C.guard("castart.tile", plainFill, sb, path)
            sb.zuiPath = path
        end
    end
    fitScale(sb, 1)
    art.fillPath, art.theme = nil, nil
    art.crownFrame:SetScale(1)
    if sb.bg then
        sb.bg:Show()
    end
    if sb.highlight and Perf.profile ~= "performance" then
        sb.highlight:Show()
    end
    paintText(bar, nil)
end

-- Puts the theme the bar should wear on it, or takes it off. Returns the theme id or nil.
function Art.Apply(bar)
    local theme = Art.Theme(bar)
    if theme and C.guard("castart.dress", dress, bar, theme) then
        bar.zuiArtTheme = theme
        return theme
    end
    local was = bar.zuiArtTheme or bar.zuiArt
    bar.zuiArtTheme = nil
    if was then
        undress(bar)
    end
    return nil
end

-- Outline of the bar's texts: a themed bar needs a clear edge on the fill.
function Art.Outline(bar)
    if not bar.zuiArtTheme then
        return "theme"
    end
    return ns.Theme and ns.Theme.hudOutline == "thick" and "thick" or THEME_OUTLINE
end

-- A widget restyle (theme change) puts the plain texture back on every status bar. This handler is registered after
-- the widgets' own (Design loads first), so it runs after them and takes the themed fill back.
E.On("ZUI_THEME_CHANGED", function()
    for bar in pairs(dressed) do
        if bar.zuiArtTheme then
            Art.Apply(bar)
        end
    end
end, "castart")
