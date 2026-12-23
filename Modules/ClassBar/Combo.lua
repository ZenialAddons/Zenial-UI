local ADDON, ns = ...

local D, CBar, ComboStyle = ns.D, ns.CBar, ns.ComboStyle

local guard = ns.C.guard
local GetComboPoints, UnitPower, UnitPowerMax, UnitPowerType = GetComboPoints, UnitPower, UnitPowerMax, UnitPowerType
local floor = math.floor

-- Combo points drawn by ComboStyle (orbs, a segmented status bar, dots, diamonds, strokes or a digit, the setting `style`; gold by default): the value goes
-- straight into the sinks (it may be a secret), the maximum is a plain number that only drives the parts. This flavour reads the count the way ComboFrame.lua does:
-- GetComboPoints("player", "target") and UnitPowerMax("player", Enum.PowerType.ComboPoints). Points that move to another enemy keep
-- their number and send no power event, only COMBO_TARGET_CHANGED.
local comp = { id = "combo", order = 20, fixedWidth = true,
    unitEvents = { "UNIT_POWER_UPDATE", "UNIT_POWER_FREQUENT", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER" },
    globalEvents = { "PLAYER_TARGET_CHANGED", "COMBO_TARGET_CHANGED" }, power = true }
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

-- A secret or unreadable maximum keeps the last readable one (six or more points must not fall back to five in combat).
local lastMax = DEFAULT_MAX
local function readMax()
    local m = guard("classbar.combo.max", UnitPowerMax, "player", PT_COMBO)
    if not CBar.Number(m) or m < 1 then
        return lastMax
    end
    m = floor(m)
    lastMax = m > MAX_SEGMENTS and MAX_SEGMENTS or m
    return lastMax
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

-- Drawing -----------------------------------------------------------------------------------------------------------------------

local function paint()
    local cfg = CBar.Cfg("combo")
    local c = cfg.colorFull
    comp.view:Color(ComboStyle.Gold())
    comp.view:FullColor(c[1], c[2], c[3])
    comp.view:Pulse(cfg.pulseFull)
end

-- The visual design may slant the segment bar (params.classBar = "slant": ZENIAL Signature); read on every restyle, which a design
-- change brings (M:OnTheme).
local function slanted()
    local VD = ns.VisualDesigns
    local view = VD and VD.ViewFor()
    return view ~= nil and view.params ~= nil and view.params.classBar == "slant"
end

local function setMax(max)
    local cfg = CBar.Cfg("combo")
    comp.max = max
    comp.view:Slant(slanted())
    comp.view:Style(cfg.style)
    comp.view:Layout(cfg.width, cfg.height, CBar.Gap(), max)
end

-- Frame -------------------------------------------------------------------------------------------------------------

function comp.create(parent)
    local view = ComboStyle.New(parent)
    comp.view = view
    comp.frame = view.frame
    comp.bar, comp.over, comp.dividers = view.bar, view.over, view.dividers
    comp.max, comp.count = DEFAULT_MAX, 0
    comp.previewing, comp.isDruid = false, CBar.Class() == "DRUID"
end

function comp.style()
    setMax(comp.max or DEFAULT_MAX)
    paint()
end

-- Hot path: the value is passed on untouched, the view shows full points by itself.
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
    comp.view:Value(count)
    comp.zero = CBar.Number(count) and count == 0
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
        comp.view:Value(PREVIEW_VALUE)
    else
        comp.update()
    end
end
