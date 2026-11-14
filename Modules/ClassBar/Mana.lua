local ADDON, ns = ...

local C, D, CBar = ns.C, ns.D, ns.CBar

local guard = C.guard
local UnitPower, UnitPowerMax, UnitPowerType = UnitPower, UnitPowerMax, UnitPowerType

-- The druid's extra mana bar: shown while the display power is something else than mana. Value and maximum go
-- straight into D.setBar (they may be secret); the optional percent text is the unit frames' secret-safe power text.
local comp = { id = "mana", order = 30, fill = true, power = true,
    unitEvents = { "UNIT_POWER_UPDATE", "UNIT_POWER_FREQUENT", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER" } }
CBar.Register(comp)

local PT_MANA = CBar.PT.Mana
local PREVIEW_FRACTION = 0.65

function comp.applies(class)
    return class == "DRUID" and type(UnitPower) == "function" and type(UnitPowerMax) == "function"
end

local function displayIsMana()
    local display = UnitPowerType("player")
    return display == PT_MANA
end

function comp.wanted()
    local cfg = CBar.Cfg("mana")
    if not cfg or not cfg.enabled then
        return false
    end
    return comp.previewing == true or not displayIsMana()
end

function comp.size()
    return nil, CBar.Cfg("mana").height
end

function comp.create(parent)
    local frame = CreateFrame("Frame", nil, parent)
    comp.frame = frame
    comp.bar = D.bar(frame, {})
    comp.bar:SetAllPoints(frame)
    comp.text = D.text(comp.bar, "number", "tiny", "theme")
    comp.text:SetPoint("RIGHT", comp.bar, "RIGHT", -D.space.xs, 0)
    comp.previewing, comp.shown = false, nil
end

function comp.style()
    local cfg = CBar.Cfg("mana")
    comp.frame:SetHeight(cfg.height)
    D.barColor(comp.bar, D.powerColor("MANA"))
    comp.text:SetShown(cfg.text == true and ns.UF ~= nil and ns.UF.Text.available == true)
    comp.percent = ns.UF and ns.UF.Text.Power("percent")
end

-- Hot path. The visibility of the bar follows the display power (readable); the values are only passed on.
function comp.update()
    if not comp.frame or comp.previewing then
        return
    end
    local show = not displayIsMana()
    if show ~= comp.shown then
        comp.shown = show
        CBar.Changed()
    end
    if not show then
        return
    end
    local cur = guard("classbar.mana.value", UnitPower, "player", PT_MANA)
    local max = guard("classbar.mana.max", UnitPowerMax, "player", PT_MANA)
    D.setBar(comp.bar, cur or 0, max or 1)
    if comp.text:IsShown() and comp.percent then
        guard("classbar.mana.text", comp.percent, comp.text, "player", PT_MANA)
    end
end

function comp.idle()
    return true
end

function comp.preview(on)
    if not comp.frame then
        return
    end
    comp.previewing = on == true
    if on then
        D.setBar(comp.bar, PREVIEW_FRACTION * 100, 100)
        if comp.text:IsShown() then
            comp.text:SetAlpha(1)
            comp.text:SetText(string.format("%d%%", PREVIEW_FRACTION * 100))
        end
    else
        comp.shown = nil
        comp.update()
    end
end
