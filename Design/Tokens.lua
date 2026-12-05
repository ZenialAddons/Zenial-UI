local ADDON, ns = ...

local C, E = ns.C, ns.E

local D = {}
ns.D = D

local floor = math.floor
local type = type

-- Colours ------------------------------------------------------------------------------------------------

local function hex(value)
    local r, g, b = string.match(value, "^#(%x%x)(%x%x)(%x%x)$")
    return { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255, 1 }
end

-- Obsidian Line (KONZEPT section 3). Combo points use the gold of the accent.
local BASE_HEX = {
    bg = "#101217", panel = "#171a21", raised = "#1f232d", line = "#272c37", lineStrong = "#343a47",
    text = "#eceef4", muted = "#9aa1b2", accent = "#f2bd42",
    danger = "#e5484d", warning = "#f5a524", success = "#3ecf8e", info = "#5aa9ff",
    MANA = "#4a8dff", RAGE = "#e0473e", ENERGY = "#f5d142", FOCUS = "#d98a4e", COMBO_POINTS = "#e8643c",
    TANK = "#5aa9ff", HEALER = "#3ecf8e", DAMAGER = "#e5484d",
    threatHigh = "#f5d142", threatUnsafe = "#ff8a3d", threatAggro = "#e5484d",
    Magic = "#4a8dff", Curse = "#a66bff", Disease = "#c98a3c", Poison = "#3ecf8e",
    -- classification of mobs: elite = gold, rare = silver (cool light grey-blue); bosses use danger
    elite = "#e8b422", rare = "#b9c8e2",
    black = "#000000", white = "#ffffff",
}

-- Contrast "high": brighter text and lines. Backgrounds become opaque in the widgets (D.surfaceAlpha).
local HIGH_HEX = { text = "#ffffff", muted = "#c3c8d4", line = "#4b5365", lineStrong = "#7a8499" }

-- Colour vision: Okabe-Ito based. The sets were picked so that the threat steps and the dispel types stay
-- apart (CIE76 delta E of at least 15, checked against Machado simulations in the tests).
local PROTAN_DEUTAN = {
    threatHigh = "#F0E442", threatUnsafe = "#56B4E9", threatAggro = "#0072B2",
    Magic = "#56B4E9", Curse = "#D55E00", Disease = "#F0E442", Poison = "#009E73",
}
local VISION_HEX = {
    protan = PROTAN_DEUTAN,
    deutan = PROTAN_DEUTAN,
    tritan = {
        threatHigh = "#F0E442", threatUnsafe = "#E69F00", threatAggro = "#D55E00",
        Magic = "#56B4E9", Curse = "#CC79A7", Disease = "#D55E00", Poison = "#F0E442",
    },
}

local base, palette = {}, {}
for key, value in pairs(BASE_HEX) do
    base[key] = hex(value)
    palette[key] = hex(value)
end
local high, vision = {}, {}
for key, value in pairs(HIGH_HEX) do
    high[key] = hex(value)
end
for mode, set in pairs(VISION_HEX) do
    vision[mode] = {}
    for key, value in pairs(set) do
        vision[mode][key] = hex(value)
    end
end

D.palette = palette
D.base = base
D.contrast = "standard"
D.colorVision = "none"
D.highContrast = false

local function assign(key, from)
    local dst = palette[key]
    dst[1], dst[2], dst[3], dst[4] = from[1], from[2], from[3], from[4] or 1
end

-- Recomputes the live palette from the base colours, the contrast and colour vision settings and the
-- theme accent. Cheap; called whenever one of them may have changed.
function D.Refresh()
    local profile = ns.DB and ns.DB.profile
    local general = profile and profile.general
    local contrast = general and general.contrast == "high" and "high" or "standard"
    local mode = general and general.colorVision
    if mode ~= "none" and not vision[mode] then
        mode = "none"
    end
    D.contrast, D.colorVision, D.highContrast = contrast, mode, contrast == "high"
    for key, color in pairs(base) do
        assign(key, color)
    end
    if D.highContrast then
        for key, color in pairs(high) do
            assign(key, color)
        end
    end
    if vision[mode] then
        for key, color in pairs(vision[mode]) do
            assign(key, color)
        end
    end
    local theme = profile and profile.theme
    local accent = theme and theme.accent
    if type(accent) == "table" and type(accent[1]) == "number" and type(accent[2]) == "number"
        and type(accent[3]) == "number" then
        assign("accent", accent)
    end
end

function D.color(key)
    local c = palette[key] or palette.muted
    return c[1], c[2], c[3], c[4]
end

-- Alpha for theme-derived backgrounds and borders: high contrast forces opaque surfaces.
function D.surfaceAlpha(alpha)
    if D.highContrast then
        return 1
    end
    return alpha
end

local WATCHED = { ["general.contrast"] = true, ["general.colorVision"] = true }
E.On("ZUI_SETTING_CHANGED", function(_, path)
    if WATCHED[path] then
        D.Refresh()
        D.NotifyTheme()
    end
end, "design")
E.On("ZUI_PROFILE_CHANGED", function()
    D.Refresh()
    D.NotifyTheme()
end, "design")
E.On("PLAYER_LOGIN", D.Refresh, "design")

-- Class and power colours ------------------------------------------------------------------------------------

local CLASS_FALLBACK = {
    WARRIOR = { 0.78, 0.61, 0.43 }, PALADIN = { 0.96, 0.55, 0.73 }, PRIEST = { 1, 1, 1 },
    SHAMAN = { 0, 0.44, 0.87 }, DRUID = { 1, 0.49, 0.04 }, ROGUE = { 1, 0.96, 0.41 },
    MAGE = { 0.41, 0.8, 0.94 }, WARLOCK = { 0.58, 0.51, 0.79 }, HUNTER = { 0.67, 0.83, 0.45 },
}

local function clientClassColor(classFile)
    local source = _G.C_ClassColor
    if type(source) ~= "table" or type(source.GetClassColor) ~= "function" then
        return nil
    end
    local color = C.guard("tokens.classColor", source.GetClassColor, classFile)
    if type(color) == "table" and type(color.GetRGB) == "function" then
        return C.guard("tokens.classColorRGB", color.GetRGB, color)
    end
    return nil
end

-- A secret or unknown class gives the muted colour; the nine Forever classes use the client colour when
-- the client has one.
function D.classColor(classFile)
    local fallback
    if classFile ~= nil and not C.secret(classFile) then
        fallback = CLASS_FALLBACK[classFile]
    end
    if not fallback then
        local m = palette.muted
        return m[1], m[2], m[3]
    end
    local raid = _G.RAID_CLASS_COLORS
    local entry = raid and raid[classFile]
    if entry and type(entry.r) == "number" and type(entry.g) == "number" and type(entry.b) == "number" then
        return entry.r, entry.g, entry.b
    end
    local r, g, b = clientClassColor(classFile)
    if type(r) == "number" and type(g) == "number" and type(b) == "number" then
        return r, g, b
    end
    return fallback[1], fallback[2], fallback[3]
end

-- Class and reaction colours as bar fills are blended toward the panel colour by theme.classTint (0..0.6), so a
-- white or yellow class does not turn a frame into a glaring slab. Text, edges and icons use the pure colours.
-- Plain arithmetic, no allocation: it returns three numbers.
local TINT_DEFAULT, TINT_MAX = 0.3, 0.6

function D.tint(r, g, b)
    local theme = ns.Theme
    local t = theme and theme.classTint
    if type(t) ~= "number" or t ~= t then
        t = TINT_DEFAULT
    end
    if t <= 0 then
        return r, g, b
    end
    if t > TINT_MAX then
        t = TINT_MAX
    end
    local p = palette.panel
    return r + (p[1] - r) * t, g + (p[2] - g) * t, b + (p[3] - b) * t
end

function D.barClassColor(classFile)
    return D.tint(D.classColor(classFile))
end

local POWER = { MANA = true, RAGE = true, ENERGY = true, FOCUS = true, COMBO_POINTS = true }

function D.powerColor(powerToken)
    if powerToken ~= nil and not C.secret(powerToken) and POWER[powerToken] then
        local c = palette[powerToken]
        return c[1], c[2], c[3]
    end
    local m = palette.muted
    return m[1], m[2], m[3]
end

-- Spacing, type scale, textures, icons -----------------------------------------------------------------------

D.space = { xxs = 2, xs = 4, sm = 6, md = 8, lg = 12, xl = 16, xxl = 24, xxxl = 32 }
D.type = { tiny = 10, small = 11, body = 12, label = 13, title = 16, display = 20 }

local TEXTURES = "Interface\\AddOns\\ZenialUI\\Media\\Textures\\"
local BARS = "Interface\\AddOns\\ZenialUI\\Media\\Bars\\"
local EFFECTS = "Interface\\AddOns\\ZenialUI\\Media\\Effects\\"
D.tex = {
    BarSoft = TEXTURES .. "BarSoft.tga",
    BarGloss = TEXTURES .. "BarGloss.tga",
    BarMatte = TEXTURES .. "BarMatte.tga",
    HealthFill = BARS .. "HealthFill.tga", -- bar style "structured": neutral fills, tinted like the plain ones
    PowerFill = BARS .. "PowerFill.tga",
    HealthGradient = BARS .. "HealthGradient.tga", -- bar style "spatial" (Verlauf): neutral dark-to-light gradient fills
    PowerGradient = BARS .. "PowerGradient.tga",
    FlowStrip = BARS .. "FlowStrip.tga", -- bar style "animated": drift overlay (tiles horizontally) and highlight sweep
    Sweep = BARS .. "Sweep.tga",
    Flat = "Interface\\Buttons\\WHITE8X8",
    white = "Interface\\Buttons\\WHITE8X8",
    Shadow = TEXTURES .. "Shadow.tga",
    Glow = TEXTURES .. "Glow.tga",
    FxRing = EFFECTS .. "Ring.tga", -- notification effects (Notify/Effects.lua): white, tinted at runtime
    FxBurst = EFFECTS .. "Burst.tga",
    FxGlow = EFFECTS .. "Glow.tga",
    Round3 = TEXTURES .. "Round3.tga",
    Round6 = TEXTURES .. "Round6.tga",
    Circle = TEXTURES .. "Circle.tga", -- the combo point shapes (ClassBar/ComboStyle.lua): white, tinted at runtime
    Diamond = TEXTURES .. "Diamond.tga",
    RoundBorder3 = TEXTURES .. "RoundBorder3.tga",
    RoundBorder6 = TEXTURES .. "RoundBorder6.tga",
    Icons = TEXTURES .. "Icons.tga",
    NavIcons = TEXTURES .. "NavIcons.tga", -- second icon atlas (Icons.tga is full): glyphs of the settings sidebar
    MicroIcons = TEXTURES .. "MicroIcons.tga", -- the pictograms of the micro menu buttons (skins area "micromenu")
    BagIcons = TEXTURES .. "BagIcons.tga", -- the pictograms of the bag bar buttons (skins area "bags")
    PortraitMask = TEXTURES .. "PortraitMask.tga", -- round portrait: circle mask for icon and 2D face (white, 128 x 128)
    PortraitRing = TEXTURES .. "PortraitRing.tga", -- round portrait ring band: white, tinted at runtime
    PortraitRim = TEXTURES .. "PortraitRim.tga", -- round portrait: the dark outer edge around the ring band (fixed colour)
    Stripes = TEXTURES .. "Stripes.tga", -- 16 x 16 diagonal stripes, tiles both ways (the hatched cast bar of "not interruptible")
    Brand = "Interface\\AddOns\\ZenialUI\\Media\\Icon.tga", -- the ZENIAL mark of all ZENIAL addons
}

-- Pill textures of the round unit frames (_dev/tools/generate_zenialui_media.py, PILL_RADII): rounded fill / mask and
-- outline per corner radius, drawn as nine-slices with the radius as margin. D.PillRadius picks the largest radius that
-- fits half the given height (nil when the height is too small to round).
D.PILL_RADII = { 6, 8, 10, 12, 16, 20, 24 }
-- PillRim: dark frame with a white inner line (tinted with the edge colour), drawn above the bars; PillShade: inner
-- shadow, gloss at the top and shade at the bottom, drawn over the bars.
D.tex.Pill, D.tex.PillEdge, D.tex.PillRim, D.tex.PillShade = {}, {}, {}, {}
for _, radius in ipairs(D.PILL_RADII) do
    D.tex.Pill[radius] = TEXTURES .. "Pill" .. radius .. ".tga"
    D.tex.PillEdge[radius] = TEXTURES .. "PillEdge" .. radius .. ".tga"
    D.tex.PillRim[radius] = TEXTURES .. "PillRim" .. radius .. ".tga"
    D.tex.PillShade[radius] = TEXTURES .. "PillShade" .. radius .. ".tga"
end

function D.PillRadius(height)
    local half = type(height) == "number" and height / 2 or 0
    local best
    for _, radius in ipairs(D.PILL_RADII) do
        if radius <= half then
            best = radius
        end
    end
    return best
end

-- Proc effect arcs (_dev/tools/zui_proc_art.py), drawn with blend mode ADD, colour fixed in the texture.
-- side 128 x 256: arc for the left place, mirrored for the right; top 256 x 128: arc for the top place, mirrored for the bottom.
local PROCS = "Interface\\AddOns\\ZenialUI\\Media\\Procs\\"
D.tex.Proc = {}
for _, theme in ipairs({ "thunder", "earth", "water", "arcane", "fire", "frost", "neutral" }) do
    D.tex.Proc[theme] = { side = PROCS .. theme .. "\\side.tga", top = PROCS .. theme .. "\\top.tga" }
end

-- Cell order of Icons.tga (ARCHITECTURE section 10): index = position - 1, row = index / 8, row 0 on top.
local ICON_NAMES = {
    "tank", "healer", "damage", "leader", "assist", "dead", "offline", "resurrect",
    "combat", "resting", "pvp", "afk", "summon", "ready", "notready", "waiting",
    "magic", "curse", "disease", "poison", "bleed", "absorb", "shielded", "warning",
    "dashboard", "units", "group", "actionbars", "nameplate", "auras", "cooldowns", "castbar",
    "chat", "minimap", "bags", "tooltip", "quest", "profiles", "performance", "layout",
    "search", "settings", "reset", "close", "right", "down", "left", "up",
    "plus", "minus", "check", "eye", "eyeoff", "lock", "unlock", "pin",
    "grid", "magnet", "undo", "redo", "copy", "export", "import", "zenial",
}

-- Cell order of NavIcons.tga (_dev/tools/generate_zenialui_media.py, NAV_GLYPHS): the glyphs of the settings sidebar that no
-- longer fit into Icons.tga. 4 x 4 cells, index = position - 1, row 0 on top. No name is in both atlases.
local NAV_ICON_NAMES = {
    "roles", "radial", "notify", "classbar",
    "swing", "threat", "procfx", "statusbars",
    "windows", "dice",
}

D.icons = {}
local iconCoords = {}
for i = 1, #ICON_NAMES do
    local index = i - 1
    local col, row = index % 8, floor(index / 8)
    D.icons[ICON_NAMES[i]] = index
    iconCoords[ICON_NAMES[i]] = { col / 8, (col + 1) / 8, row / 8, (row + 1) / 8 }
end

D.navIcons = {}
local navCoords = {}
for i = 1, #NAV_ICON_NAMES do
    local index = i - 1
    local col, row = index % 4, floor(index / 4)
    D.navIcons[NAV_ICON_NAMES[i]] = index
    navCoords[NAV_ICON_NAMES[i]] = { col / 4, (col + 1) / 4, row / 4, (row + 1) / 4 }
end

-- Looks in Icons.tga first, then in NavIcons.tga. Returns false for an unknown icon name.
function D.setIcon(texture, name)
    local coords = iconCoords[name]
    local atlas = D.tex.Icons
    if not coords then
        coords, atlas = navCoords[name], D.tex.NavIcons
        if not coords then
            return false
        end
    end
    texture:SetTexture(atlas)
    texture:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
    return true
end

-- Cell order of MicroIcons.tga (_dev/tools/zui_micro_icons.py): 4 x 4 cells, index = position - 1, row 0 on top.
local MICRO_ICON_NAMES = {
    "character", "professions", "spellbook", "talents",
    "legacy", "quest", "housing", "guild",
    "group", "collections", "guide", "help",
    "shop", "menu", "dot", "star",
}

D.microIcons = {}
local microCoords = {}
for i = 1, #MICRO_ICON_NAMES do
    local index = i - 1
    local col, row = index % 4, floor(index / 4)
    D.microIcons[MICRO_ICON_NAMES[i]] = index
    microCoords[MICRO_ICON_NAMES[i]] = { col / 4, (col + 1) / 4, row / 4, (row + 1) / 4 }
end

-- Returns false for an unknown icon name.
function D.setMicroIcon(texture, name)
    local coords = microCoords[name]
    if not coords then
        return false
    end
    texture:SetTexture(D.tex.MicroIcons)
    texture:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
    return true
end

-- Cell order of BagIcons.tga (_dev/tools/zui_micro_icons.py): 2 x 2 cells, index = position - 1, row 0 on top.
local BAG_ICON_NAMES = { "backpack", "bag", "reagent", "key" }

D.bagIcons = {}
local bagCoords = {}
for i = 1, #BAG_ICON_NAMES do
    local index = i - 1
    local col, row = index % 2, floor(index / 2)
    D.bagIcons[BAG_ICON_NAMES[i]] = index
    bagCoords[BAG_ICON_NAMES[i]] = { col / 2, (col + 1) / 2, row / 2, (row + 1) / 2 }
end

-- Returns false for an unknown icon name.
function D.setBagIcon(texture, name)
    local coords = bagCoords[name]
    if not coords then
        return false
    end
    texture:SetTexture(D.tex.BagIcons)
    texture:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
    return true
end
