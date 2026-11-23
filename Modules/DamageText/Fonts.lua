local ADDON, ns = ...

local L = ns.L
local DT = ns.DT

-- The fonts the module offers, which scripts each covers, and the world font (the global DAMAGE_TEXT_FONT that the engine
-- reads for the numbers over enemies). The game's own fonts have the paths ZENIAL Crit uses for its styles. A font that does not
-- cover the language of the client is never applied (the choice stays saved, the game keeps its font).
local MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"

DT.FONTS = {
    { key = "keep", label = L("Nicht ändern", "Don't change") },
    { key = "russo", label = "Russo One", path = MEDIA .. "Fonts\\RussoOne-Regular.ttf", scripts = { latin = true, cyrillic = true } },
    { key = "fugaz", label = "Fugaz One", path = MEDIA .. "Fonts\\FugazOne-Regular.ttf", scripts = { latin = true } },
    { key = "kanit", label = "Kanit", path = MEDIA .. "Fonts\\Kanit-Bold.ttf", scripts = { latin = true } },
    { key = "quantico", label = "Quantico", path = MEDIA .. "Fonts\\Quantico-Bold.ttf", scripts = { latin = true } },
    { key = "noto", label = "Noto Sans", path = MEDIA .. "NotoSans-SemiBold.ttf", scripts = { latin = true, cyrillic = true } },
    { key = "friz", label = "Friz Quadrata", path = "Fonts\\FRIZQT__.TTF", scripts = { latin = true } },
    { key = "arial", label = "Arial Narrow", path = "Fonts\\ARIALN.TTF", scripts = { latin = true, cyrillic = true } },
    { key = "skurri", label = "Skurri", path = "Fonts\\SKURRI_CYR.TTF", scripts = { latin = true, cyrillic = true } },
    { key = "morpheus", label = "Morpheus", path = "Fonts\\MORPHEUS_CYR.TTF", scripts = { latin = true, cyrillic = true } },
}
local byKey = {}
for i = 1, #DT.FONTS do
    byKey[DT.FONTS[i].key] = DT.FONTS[i]
end

-- "latin", "cyrillic" or "cjk": the script the texts of the client are written in.
function DT.Script()
    local locale = _G.GetLocale and _G.GetLocale() or "enUS"
    if locale == "koKR" or locale == "zhCN" or locale == "zhTW" then
        return "cjk"
    end
    if locale == "ruRU" then
        return "cyrillic"
    end
    return "latin"
end

-- The entry of a key, or nil when the key is unknown.
function DT.FontEntry(key)
    return byKey[key]
end

-- True when the font covers the script of the client; "keep" needs no coverage.
function DT.Covers(entry)
    if entry == nil then
        return false
    end
    if entry.key == "keep" then
        return true
    end
    return entry.scripts[DT.Script()] == true
end

-- The choices of a font select: only fonts that cover the client's language, none on a client without a Latin or Cyrillic font.
function DT.FontValues()
    local out = {}
    if DT.Script() == "cjk" then
        return { { "keep", byKey.keep.label } }
    end
    for i = 1, #DT.FONTS do
        local entry = DT.FONTS[i]
        if DT.Covers(entry) then
            out[#out + 1] = { entry.key, entry.label }
        end
    end
    return out
end

-- Whether the client accepts the file: a hidden font string takes the font (SetFont answers true). Remembered per path.
local probe, verdict = nil, {}

function DT.PathOk(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    if verdict[path] ~= nil then
        return verdict[path]
    end
    local ok = false
    local made, fontString = pcall(function()
        if not probe then
            probe = _G.CreateFrame("Frame"):CreateFontString()
        end
        return probe
    end)
    if made and fontString then
        local set, result = pcall(fontString.SetFont, fontString, path, 12, "")
        ok = set and result == true
        if not set then
            DT.Fail("font.probe", result)
        end
    end
    verdict[path] = ok
    return ok
end

-- The path of a chosen font when it may be applied (known, covers the language, accepted by the client), else nil.
function DT.UsablePath(key)
    local entry = byKey[key]
    if entry and entry.path and DT.Covers(entry) and DT.PathOk(entry.path) then
        return entry.path
    end
end

-- World font ---------------------------------------------------------------------------------------------------------------------

-- original: what DAMAGE_TEXT_FONT held before the first own assignment (nil is a value too, hence the flag); assigned: what the
-- module wrote last. The engine reads the global at login, so a change at run time is seen at the next login at the earliest.
local world = { has = false, original = nil, assigned = nil }
DT.world = world

function DT.RestoreWorldFont()
    if not world.has then
        return
    end
    -- put back only what the module wrote itself: a font another addon set since then stays
    if _G.DAMAGE_TEXT_FONT == world.assigned then
        _G.DAMAGE_TEXT_FONT = world.original
    end
    world.has, world.original, world.assigned = false, nil, nil
end

-- key: the choice of the profile. "keep" and every choice that cannot be applied give the global back.
function DT.ApplyWorldFont(key)
    local path = DT.UsablePath(key)
    if key == "keep" or path == nil then
        DT.RestoreWorldFont()
        return false
    end
    if not world.has then
        world.has, world.original = true, _G.DAMAGE_TEXT_FONT
    end
    _G.DAMAGE_TEXT_FONT = path
    world.assigned = path
    return true
end
