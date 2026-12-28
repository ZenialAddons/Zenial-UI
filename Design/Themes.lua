local ADDON, ns = ...

local E, DB, D, L, Perf = ns.E, ns.DB, ns.D, ns.L, ns.Perf

local Themes = { presets = {}, order = {} }
ns.Themes = Themes

local GOLD = { 242 / 255, 189 / 255, 66 / 255, 1 }

-- Every preset carries the full key set (KONZEPT section 8). `modern` is also the default of every key.
local KEYS = { "barTexture", "corner", "shadow", "bgAlpha", "borderAlpha", "edge", "edgeWidth", "accent",
    "fontScale", "hudOutline", "portrait", "gap", "barBgDim", "classColorBars", "classColorEdge",
    "classTint", "barStyle", "portraitShape", "portraitRing" }

local function style(values)
    values.accent = values.accent or { GOLD[1], GOLD[2], GOLD[3], GOLD[4] }
    return values
end

local function register(id, title, desc, values)
    local preset = { id = id, title = title, desc = desc, style = style(values) }
    Themes.presets[id] = preset
    Themes.order[#Themes.order + 1] = preset
end

register("modern", L("ZENIAL Modern", "ZENIAL Modern"),
    L("Ausgewogen: weiche Balken, eckige Flächen, Schatten und Akzentkante.",
        "Balanced: soft bars, square panels, shadows and the accent edge."),
    { barTexture = "BarSoft", corner = 0, shadow = true, bgAlpha = 0.88, borderAlpha = 0.8, edge = true,
        edgeWidth = 2, fontScale = 1.0, hudOutline = "thin", portrait = "none", gap = 4, barBgDim = 0.75,
        classColorBars = true, classColorEdge = true, classTint = 0.30, barStyle = "structured",
        portraitShape = "square", portraitRing = "off" })
register("minimal", L("ZENIAL Minimal", "ZENIAL Minimal"),
    L("Zurückhaltend: flache Balken, fast transparente Flächen, keine Porträts.",
        "Restrained: flat bars, nearly transparent panels, no portraits."),
    { barTexture = "Flat", corner = 0, shadow = false, bgAlpha = 0.35, borderAlpha = 0.5, edge = false,
        edgeWidth = 0, fontScale = 1.0, hudOutline = "thin", portrait = "none", gap = 2, barBgDim = 0.7,
        classColorBars = true, classColorEdge = false, classTint = 0.45, barStyle = "plain",
        portraitShape = "square", portraitRing = "off" })
register("tactical", L("ZENIAL Tactical", "ZENIAL Tactical"),
    L("Kontrastreich für PvP: matte Balken, deckende Flächen, kräftige Kanten und Schrift.",
        "High contrast for PvP: matte bars, opaque panels, strong edges and text."),
    { barTexture = "BarMatte", corner = 0, shadow = true, bgAlpha = 1.0, borderAlpha = 1.0, edge = true,
        edgeWidth = 3, fontScale = 1.0, hudOutline = "thick", portrait = "none", gap = 4, barBgDim = 0.8,
        classColorBars = true, classColorEdge = true, classTint = 0.12, barStyle = "structured",
        portraitShape = "square", portraitRing = "off" })
register("raid", L("ZENIAL Raid", "ZENIAL Raid"),
    L("Kompakt und informationsdicht: flache Balken, kleine Schrift, enge Abstände.",
        "Compact and dense: flat bars, smaller text, tight spacing."),
    { barTexture = "Flat", corner = 0, shadow = false, bgAlpha = 0.7, borderAlpha = 0.6, edge = true,
        edgeWidth = 2, fontScale = 0.9, hudOutline = "thin", portrait = "none", gap = 1, barBgDim = 0.7,
        classColorBars = true, classColorEdge = true, classTint = 0.30, barStyle = "plain",
        portraitShape = "square", portraitRing = "off" })
register("classic", L("ZENIAL Classic", "ZENIAL Classic"),
    L("Nah am Original: glänzende Balken, leicht gerundete Ecken, Modellporträts.",
        "Close to the original: glossy bars, slightly rounded corners, model portraits."),
    { barTexture = "BarGloss", corner = 3, shadow = true, bgAlpha = 1.0, borderAlpha = 1.0, edge = false,
        edgeWidth = 0, fontScale = 1.0, hudOutline = "thin", portrait = "model", gap = 4, barBgDim = 0.5,
        classColorBars = false, classColorEdge = false, classTint = 0.20, barStyle = "structured",
        portraitShape = "square", portraitRing = "off" })

Themes.keys = KEYS

-- The accent edge follows its width: on when the width is above 0 (the width slider starts at 0). The saved
-- `edge` switch is no longer read.
function Themes.EdgeWidth(theme)
    local width = theme and theme.edgeWidth
    if type(width) ~= "number" or width ~= width or width <= 0 then
        return 0
    end
    return width > 4 and 4 or width
end

function Themes.EdgeOn(theme)
    return Themes.EdgeWidth(theme) > 0
end

local function copy(value)
    if type(value) == "table" then
        local out = {}
        for i = 1, #value do
            out[i] = value[i]
        end
        return out
    end
    return value
end

-- The font face is no part of a preset: choosing a style keeps the chosen font. The same holds for the frame style (frameStyle: the
-- forms of the unit frames, "design" = those of the visual design; Design/Identity.lua Style).
local defaults = { preset = "modern", fontFace = "noto", frameStyle = "design" }
for _, key in ipairs(KEYS) do
    defaults[key] = copy(Themes.presets.modern.style[key])
end
DB.RegisterDefaults("theme", defaults)

local function same(a, b)
    if type(a) == "table" and type(b) == "table" then
        for i = 1, math.max(#a, #b) do
            if a[i] ~= b[i] then
                return false
            end
        end
        return true
    end
    return a == b
end

-- Presets in display order. The table is shared; do not modify it.
function Themes.List()
    return Themes.order
end

-- Writes every style key and the preset name. Returns false for an unknown id.
function Themes.Apply(id)
    local preset = Themes.presets[id]
    if not preset then
        return false
    end
    for _, key in ipairs(KEYS) do
        DB.Set("theme." .. key, copy(preset.style[key]))
    end
    DB.Set("theme.preset", id)
    return true
end

-- True when a style value differs from the preset the profile names (or the name is unknown).
function Themes.IsModified()
    local theme = ns.Theme
    local preset = theme and Themes.presets[theme.preset]
    if not preset then
        return true
    end
    for _, key in ipairs(KEYS) do
        if not same(theme[key], preset.style[key]) then
            return true
        end
    end
    return false
end

-- ns.Theme is always the live table of the active profile. Until the database is resolved it is a copy of
-- the defaults, so reading it never fails.
function Themes.Refresh()
    local profile = DB.profile
    ns.Theme = profile and profile.theme or ns.Theme or copy(defaults)
end
ns.Theme = { preset = "modern" }
for key, value in pairs(defaults) do
    ns.Theme[key] = copy(value)
end

local function syncPointer()
    if DB.profile and DB.profile.theme ~= ns.Theme then
        Themes.Refresh()
    end
end

-- ZUI_THEME_CHANGED: at most one per frame, and only when something that widgets show has changed since the
-- last one (style values, accent, contrast, colour vision, and the performance knobs that gate effects).
local lastSignature

local function signature()
    local t, parts = ns.Theme, { tostring(ns.Theme.fontFace) .. "/" .. tostring(ns.Theme.frameStyle) }
    for i, key in ipairs(KEYS) do
        local value = t[key]
        if type(value) == "table" then
            value = table.concat(value, ",")
        end
        parts[i + 1] = tostring(value)
    end
    local pk = Perf.k
    parts[#parts + 1] = ns.VisualDesigns and ns.VisualDesigns.Signature() or ""
    parts[#parts + 1] = D.contrast .. D.colorVision .. Perf.profile .. tostring(pk.shadows) .. tostring(pk.corners)
        .. tostring(pk.glow) .. tostring(pk.trail) .. tostring(pk.smooth) .. tostring(pk.animLevel)
    return table.concat(parts, "|")
end

local function fireTheme()
    D.Refresh()
    local sig = signature()
    if sig ~= lastSignature then
        lastSignature = sig
        E.Fire("ZUI_THEME_CHANGED")
    end
end

function D.NotifyTheme()
    E.NextFrame("ZUI_themeChanged", fireTheme)
end

E.On("PLAYER_LOGIN", function()
    Themes.Refresh()
    D.Refresh()
    lastSignature = signature()
end, "design")
E.On("ZUI_PROFILE_CHANGED", function()
    Themes.Refresh()
end, "design")
E.On("ZUI_SETTING_CHANGED", function(_, path)
    if type(path) == "string" and string.sub(path, 1, 6) == "theme." then
        syncPointer()
        D.Refresh()
        D.NotifyTheme()
    end
end, "design")
-- Shadows and corners depend on the performance knobs.
E.On("ZUI_PERF_CHANGED", function()
    D.NotifyTheme()
end, "design")
