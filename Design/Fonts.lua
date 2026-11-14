local ADDON, ns = ...

local C, E, D, Pixel = ns.C, ns.E, ns.D, ns.Pixel

local pcall, pairs, type = pcall, pairs, type

local MEDIA = "Interface\\AddOns\\ZenialUI\\Media\\"
D.fonts = {
    body = MEDIA .. "NotoSans-Regular.ttf",
    strong = MEDIA .. "NotoSans-SemiBold.ttf",
    number = MEDIA .. "NotoSans-SemiBold.ttf",
}

local FLAGS = { thin = "OUTLINE", thick = "THICKOUTLINE" }
local NO_NOTO = { koKR = true, zhCN = true, zhTW = true }
local FALLBACK_FILE = "Fonts\\FRIZQT__.TTF"

-- Font strings styled through D.font; weak so a dropped font string disappears.
local registry = setmetatable({}, { __mode = "k" })
D._fonts = registry

local function standardFont()
    local font = _G.STANDARD_TEXT_FONT
    if type(font) == "string" and font ~= "" then
        return font
    end
    return FALLBACK_FILE
end

local function flagsFor(outline)
    if outline == "theme" then
        outline = ns.Theme and ns.Theme.hudOutline
    end
    return FLAGS[outline] or ""
end

local function sizeFor(size)
    if type(size) == "string" then
        size = D.type[size] or D.type.body
    elseif type(size) ~= "number" or size <= 0 then
        size = D.type.body
    end
    local scale = ns.Theme and ns.Theme.fontScale
    if type(scale) ~= "number" or scale <= 0 then
        scale = 1
    end
    -- whole physical pixels keep the glyph stems sharp
    return Pixel.snap(size * scale)
end

local function style(fs, spec)
    local size = sizeFor(spec.size)
    local flags = flagsFor(spec.outline)
    local file = D.fonts[spec.role] or D.fonts.body
    if NO_NOTO[GetLocale()] then
        file = standardFont()
    end
    local ok = C.guard("fonts.set", fs.SetFont, fs, file, size, flags)
    if ok ~= true then
        pcall(fs.SetFont, fs, standardFont(), size, flags)
    end
end

-- role: "body" | "strong" | "number"; size: root units or a key of D.type;
-- outline: nil | "none" | "thin" | "thick" | "theme".
function D.font(fs, role, size, outline)
    local spec = registry[fs]
    if not spec then
        spec = {}
        registry[fs] = spec
    end
    spec.role, spec.size, spec.outline = role, size, outline
    style(fs, spec)
end

local function restyleAll()
    for fs, spec in pairs(registry) do
        style(fs, spec)
    end
end

E.On("ZUI_THEME_CHANGED", restyleAll, "design")
E.On("ZUI_SCALE_CHANGED", restyleAll, "design")
