local ADDON, ns = ...

local C, D, Pixel, CBar = ns.C, ns.D, ns.Pixel, ns.CBar

local guard, secret = C.guard, C.secret
local GetComboPoints, UnitPower, UnitPowerMax, UnitPowerType = GetComboPoints, UnitPower, UnitPowerMax, UnitPowerType
local floor = math.floor

-- Combo points as one segmented status bar: the value goes straight into the bar (it may be a secret), the
-- maximum is a plain number that only drives the dividers. This flavour reads the count the way ComboFrame.lua does:
-- GetComboPoints("player", "target") and UnitPowerMax("player", Enum.PowerType.ComboPoints).
local comp = { id = "combo", order = 20, fixedWidth = true,
    unitEvents = { "UNIT_POWER_UPDATE", "UNIT_POWER_FREQUENT", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER" },
    globalEvents = { "PLAYER_TARGET_CHANGED" }, power = true }
CBar.Register(comp)

local PT_COMBO, PT_ENERGY = CBar.PT.ComboPoints, CBar.PT.Energy
local DEFAULT_MAX, MAX_SEGMENTS = 5, 12

local PREVIEW_VALUE = 3

function comp.applies(class)
    if class == "ROGUE" or class == "DRUID" then
        return true
    end
    if not CBar.hasPowerEnum or type(UnitPowerMax) ~= "function" then
        return false
    end
    local max = guard("classbar.combo.max", UnitPowerMax, "player", PT_COMBO)
    return CBar.Number(max) and max > 0
end

local function readMax()
    local m = guard("classbar.combo.max", UnitPowerMax, "player", PT_COMBO)
    if not CBar.Number(m) or m < 1 then
        return DEFAULT_MAX
    end
    m = floor(m)
    return m > MAX_SEGMENTS and MAX_SEGMENTS or m
end

local function readCount()
    local n
    if type(GetComboPoints) == "function" then
        n = guard("classbar.combo.count", GetComboPoints, "player", "target")
    else
        n = guard("classbar.combo.power", UnitPower, "player", PT_COMBO)
    end
    if not n then
        return 0
    end
    return n
end

-- Druids show the bar in cat form (display power energy) and while they hold readable combo points elsewhere.
local function druidWants(count)
    local display = type(UnitPowerType) == "function" and UnitPowerType("player")
    if display == PT_ENERGY then
        return true
    end
    return CBar.Number(count) and count > 0
end

function comp.wanted()
    local cfg = CBar.Cfg("combo")
    if not cfg or not cfg.enabled then
        return false
    end
    if comp.previewing then
        return true
    end
    if not comp.isDruid then
        return true
    end
    return druidWants(comp.count)
end

function comp.size()
    local cfg = CBar.Cfg("combo")
    return cfg.width, cfg.height
end

-- Dividers ----------------------------------------------------------------------------------------------------------

local function placeDividers()
    local max, width = comp.max, CBar.Cfg("combo").width
    local lines = comp.dividers
    for i = 1, MAX_SEGMENTS - 1 do
        local line = lines[i]
        if i < max then
            if not line then
                line = D.line(comp.over, true)
                lines[i] = line
            end
            local x = Pixel.snap(width * i / max)
            line:ClearAllPoints()
            line:SetPoint("TOPLEFT", comp.over, "TOPLEFT", x - Pixel.px(1) / 2, 0)
            line:SetPoint("BOTTOMLEFT", comp.over, "BOTTOMLEFT", x - Pixel.px(1) / 2, 0)
            line:Show()
        elseif line then
            line:Hide()
        end
    end
end

local function paint()
    local cfg = CBar.Cfg("combo")
    if comp.full then
        local c = cfg.colorFull
        D.barColor(comp.bar, c[1], c[2], c[3])
    else
        D.barColor(comp.bar, D.powerColor("COMBO_POINTS"))
    end
end

local function setMax(max)
    comp.max = max
    comp.bar:SetMinMaxValues(0, max)
    placeDividers()
end

-- Frame -------------------------------------------------------------------------------------------------------------

function comp.create(parent)
    local frame = CreateFrame("Frame", nil, parent)
    comp.frame = frame
    comp.bar = D.bar(frame, {})
    comp.bar:SetAllPoints(frame)
    comp.over = CreateFrame("Frame", nil, frame)
    comp.over:SetAllPoints(frame)
    comp.over:SetFrameLevel(comp.bar:GetFrameLevel() + 2)
    comp.dividers = {}
    comp.max, comp.full, comp.count = DEFAULT_MAX, false, 0
    comp.previewing, comp.isDruid = false, CBar.Class() == "DRUID"
end

function comp.style()
    local cfg = CBar.Cfg("combo")
    comp.frame:SetSize(cfg.width, cfg.height)
    setMax(comp.max or DEFAULT_MAX)
    paint()
end

-- Hot path: the value is passed on untouched, a plain count only decides the colour.
function comp.update()
    if not comp.frame or comp.previewing then
        return
    end
    local count = readCount()
    comp.count = count
    if comp.isDruid then
        local now = druidWants(count)
        if now ~= comp.druidShown then
            comp.druidShown = now
            CBar.Changed()
        end
    end
    local max = readMax()
    if max ~= comp.max then
        setMax(max)
    end
    comp.bar:SetValue(count)
    local full = false
    if CBar.Number(count) then
        full = count >= max
        comp.zero = count == 0
    else
        comp.zero = false
    end
    if full ~= comp.full then
        comp.full = full
        paint()
    end
    CBar.Fade()
end

function comp.idle()
    return comp.zero == true and not comp.previewing
end

function comp.preview(on)
    if not comp.frame then
        return
    end
    comp.previewing = on == true
    if on then
        setMax(DEFAULT_MAX)
        comp.bar:SetValue(PREVIEW_VALUE)
        comp.full = false
        paint()
    else
        comp.update()
    end
end
