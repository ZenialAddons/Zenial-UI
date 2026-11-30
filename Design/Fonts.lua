local ADDON, ns = ...

local C, E, D, Pixel = ns.C, ns.E, ns.D, ns.Pixel

local pcall, pairs, type = pcall, pairs, type

local MEDIA = "Interface\\AddOns\\ZenialUI\\Media\\"
local FONTS = MEDIA .. "Fonts\\"

-- The choices of "Schrift" (theme.fontFace). `regular` serves the role body, `strong` the roles strong and number.
-- `cyrillic`: the face has Cyrillic glyphs; without them a Russian client keeps Noto Sans. Noto Sans is the default and
-- the fallback for an unknown key.
local FACES = {
    { key = "noto", label = "Noto Sans", regular = MEDIA .. "NotoSans-Regular.ttf",
        strong = MEDIA .. "NotoSans-SemiBold.ttf", cyrillic = true },
    { key = "inter", label = "Inter", regular = FONTS .. "Inter-Regular.ttf", strong = FONTS .. "Inter-SemiBold.ttf",
        cyrillic = true },
    { key = "exo2", label = "Exo 2", regular = FONTS .. "Exo2-Regular.ttf", strong = FONTS .. "Exo2-SemiBold.ttf",
        cyrillic = true },
    { key = "fira", label = "Fira Sans", regular = FONTS .. "FiraSans-Regular.ttf",
        strong = FONTS .. "FiraSans-SemiBold.ttf", cyrillic = true },
    { key = "oxanium", label = "Oxanium", regular = FONTS .. "Oxanium-Regular.ttf",
        strong = FONTS .. "Oxanium-SemiBold.ttf", cyrillic = false },
    { key = "russo", label = "Russo One", regular = FONTS .. "RussoOne-Regular.ttf",
        strong = FONTS .. "RussoOne-Regular.ttf", cyrillic = true },
}
local FACE_BY_KEY = {}
for i = 1, #FACES do
    FACE_BY_KEY[FACES[i].key] = FACES[i]
end
D.fontFaces = FACES

-- The face in use: the chosen one, or Noto Sans when the key is unknown or the client's language needs glyphs it lacks.
local function activeFace()
    local face = FACE_BY_KEY[ns.Theme and ns.Theme.fontFace]
    if not face or (not face.cyrillic and GetLocale() == "ruRU") then
        return FACES[1]
    end
    return face
end
D.ActiveFontFace = activeFace

-- The choices of the select on the page "Aussehen": every face that covers the client's language.
function D.FontFaceValues()
    local out = {}
    for i = 1, #FACES do
        if FACES[i].cyrillic or GetLocale() ~= "ruRU" then
            out[#out + 1] = { FACES[i].key, FACES[i].label }
        end
    end
    return out
end

-- D.fonts[role] is the file of the chosen face; read it again at every use, it follows the choice by itself.
D.fonts = setmetatable({}, { __index = function(_, role)
    if role == "body" then
        return activeFace().regular
    elseif role == "strong" or role == "number" then
        return activeFace().strong
    end
end })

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

local LOG_LIMIT = 3
local logged = 0

local function style(fs, spec)
    local size = sizeFor(spec.size)
    local flags = flagsFor(spec.outline)
    local file = D.fonts[spec.role] or D.fonts.body
    if NO_NOTO[GetLocale()] then
        file = standardFont()
    end
    -- No circuit breaker here. Measured in the game: font strings on aura buttons are forbidden objects for addon
    -- code while auras are restricted, SetFont on them raises, and three such errors switched the font off for
    -- every other text of the session. A failure concerns this one font string only.
    local ok, set = pcall(fs.SetFont, fs, file, size, flags)
    if ok and set == true then
        return
    end
    if not ok then
        if logged < LOG_LIMIT then
            logged = logged + 1
            C.LogFailure("fonts.set", set)
        end
        return -- the object refuses calls now; a fallback font would be refused as well
    end
    pcall(fs.SetFont, fs, standardFont(), size, flags)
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

-- Cold start ---------------------------------------------------------------------------------------------------------
-- Measured in the game (2026-11-24, build 71037): after a login from the character screen the player name and the key
-- texts of the action bars stayed undrawn, although font, size, alpha and text were in place and the text fitted its
-- width (94.5 of 145.75). Setting the same text again drew it; after /reload nothing was missing. Why the client skips
-- these texts is not known, and nothing readable tells when it is ready. So after an initial login every styled font
-- string gets its text set again, three times while the client settles.

-- Seconds of drawn time after the first PLAYER_ENTERING_WORLD. A frame counts 0.25 s at most, so the long first frame
-- after the loading screen does not use up all three passes at once.
local REDRAW_AT = { 1, 4, 12 }
local REDRAW_FRAME_MAX = 0.25

local function redraw(fs)
    -- edit boxes are styled here too: their text change runs scripts and moves the cursor
    if type(fs.GetObjectType) ~= "function" or fs:GetObjectType() ~= "FontString" then
        return
    end
    local text = fs:GetText()
    -- a secret text belongs to a value that changes by itself
    if C.secret(text) or text == nil or text == "" then
        return
    end
    fs:SetText("")
    fs:SetText(text)
end

local function redrawAll()
    for fs in pairs(registry) do
        pcall(redraw, fs) -- a font string the client forbids raises: that concerns this one only
    end
end

local function onWorld(_, initial)
    E.Off("PLAYER_ENTERING_WORLD", onWorld)
    if C.plain(initial) ~= true then
        return
    end
    -- an own frame, gone after the last pass: the shared ticker and the timers stay idle for everything else
    local drawn, pass = 0, 1
    local driver = CreateFrame("Frame")
    driver:SetScript("OnUpdate", function(self, elapsed)
        drawn = drawn + (elapsed < REDRAW_FRAME_MAX and elapsed or REDRAW_FRAME_MAX)
        if drawn < REDRAW_AT[pass] then
            return
        end
        pass = pass + 1
        if not REDRAW_AT[pass] then
            self:SetScript("OnUpdate", nil)
            self:Hide()
        end
        redrawAll()
    end)
end
E.On("PLAYER_ENTERING_WORLD", onWorld, "design")
