local ADDON, ns = ...

local C, E = ns.C, ns.E

local Pixel = {}
ns.Pixel = Pixel

local floor, min, max = math.floor, math.min, math.max

-- general.sizeStep 1..4
local SIZE_FACTOR = { 0.85, 1.0, 1.15, 1.3 }
local ASPECT = { ["16:9"] = 16 / 9, ["21:9"] = 21 / 9 }
local REFERENCE_HEIGHT = 1080

-- The root is the parent of every ZenialUI frame. It is not secure itself, but secure frames hang below
-- it, so its scale and size only change out of combat.
local root = CreateFrame("Frame", "ZenialUIRoot", UIParent)
root:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
ns.Root = root

local canvas = CreateFrame("Frame", "ZenialUICanvas", root)
canvas:SetPoint("CENTER", root, "CENTER", 0, 0)
ns.Canvas = canvas

-- Applied state: what the frames really use right now.
local state = { K = 1, width = 1920, height = 1080, scale = 1, canvasWidth = 1920, physicalW = 1920,
    physicalH = 1080, sizeFactor = 1, aspect = "16:9" }
Pixel.state = state

local function physicalSize()
    local w, h = C.guard("pixel.screen", GetPhysicalScreenSize)
    if type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then
        w, h = UIParent:GetWidth(), UIParent:GetHeight()
        if type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then
            return 1920, 1080
        end
    end
    return w, h
end

local function settings()
    local profile = ns.DB and ns.DB.profile
    local general = profile and profile.general
    local step = general and general.sizeStep
    if type(step) ~= "number" then
        step = 2
    end
    step = max(1, min(4, floor(step + 0.5)))
    local aspect = general and general.hudAspect
    if aspect ~= "21:9" and aspect ~= "full" then
        aspect = "16:9"
    end
    return SIZE_FACTOR[step], aspect
end

local function apply(force)
    local physW, physH = physicalSize()
    local factor, aspect = settings()
    local K = (physH / REFERENCE_HEIGHT) * factor
    local parentScale = UIParent:GetEffectiveScale()
    if type(parentScale) ~= "number" or parentScale <= 0 then
        parentScale = 1
    end
    local scale = (768 / physH) * K / parentScale
    local width, height = physW / K, physH / K
    local canvasWidth = width
    if ASPECT[aspect] then
        canvasWidth = min(width, height * ASPECT[aspect])
    end
    local changed = state.K ~= K or state.width ~= width or state.height ~= height or state.scale ~= scale
        or state.canvasWidth ~= canvasWidth
    state.K, state.width, state.height, state.scale, state.canvasWidth = K, width, height, scale, canvasWidth
    state.physicalW, state.physicalH, state.sizeFactor, state.aspect = physW, physH, factor, aspect
    root:SetScale(scale)
    root:SetSize(width, height)
    canvas:SetSize(canvasWidth, height)
    if changed or force then
        E.Fire("ZUI_SCALE_CHANGED")
    end
end

-- Applies now when out of combat, otherwise after combat. Several requests collapse into one.
function Pixel.Request(force)
    E.AfterCombat("ZUI_pixelApply", function()
        apply(force)
    end)
end

-- Length of n physical pixels in root units.
function Pixel.px(n)
    return n / state.K
end

-- Length of n physical pixels in the units of `frame`. px is only right below the root: a frame of the client hangs
-- below UIParent, whose units are another size, and a line of px(1) there can be thinner than a pixel and vanish.
function Pixel.pxOn(frame, n)
    local scale = frame.GetEffectiveScale and frame:GetEffectiveScale()
    if type(scale) ~= "number" or scale <= 0 then
        return n / state.K
    end
    return n * 768 / (state.physicalH * scale)
end

-- Snaps a root-unit length to whole physical pixels; a positive length never becomes 0.
function Pixel.snap(v)
    local K = state.K
    if v < 0 then
        return -Pixel.snap(-v)
    end
    local n = floor(v * K + 0.5)
    if n < 1 and v > 0 then
        n = 1
    end
    return n / K
end

-- Rounds a root-unit offset to whole physical pixels. Unlike snap, a tiny value becomes 0: offsets are
-- positions, not lengths.
function Pixel.round(v)
    local K = state.K
    return floor(v * K + 0.5) / K
end

function Pixel.K()
    return state.K
end

function Pixel.Size()
    return state.width, state.height
end

apply(false)

local WATCHED = { ["general.sizeStep"] = true, ["general.hudAspect"] = true }
E.On("ZUI_SETTING_CHANGED", function(_, path)
    if WATCHED[path] then
        Pixel.Request()
    end
end, "design")
E.On("ZUI_PROFILE_CHANGED", function()
    Pixel.Request()
end, "design")
E.On("UI_SCALE_CHANGED", function()
    Pixel.Request()
end, "design")
E.On("DISPLAY_SIZE_CHANGED", function()
    Pixel.Request()
end, "design")
-- Registered at file load, so it runs before the Boot file enables the modules.
E.On("PLAYER_LOGIN", function()
    Pixel.Request(true)
end, "design")
