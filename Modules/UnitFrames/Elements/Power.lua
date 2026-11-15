local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF
local Text = UF.Text

local UnitPower, UnitPowerMax, UnitPowerType = UnitPower, UnitPowerMax, UnitPowerType
local setBar, secret = D.setBar, C.secret

-- Power bar and text. The resource type decides the colour; the maximum decides whether the bar exists:
-- a readable maximum of zero hides the bar and gives its height to the health bar, a secret maximum keeps it.

local function update(frame)
    local unit = frame.unit
    local bar = frame.zuiPower
    local powerType, token = UnitPowerType(unit)
    local maximum = UnitPowerMax(unit, powerType)
    local available = secret(maximum) or maximum > 0
    if available ~= frame.zuiPowerAvail then
        frame.zuiPowerAvail = available
        UF.LayoutBars(frame)
    end
    if not available then
        return
    end
    if token ~= frame.zuiPowerToken then
        frame.zuiPowerToken = token
        D.barColor(bar, D.powerColor(token))
    end
    setBar(bar, UnitPower(unit, powerType), maximum)
    if frame.zuiPowerShowText then
        local fs = frame.zuiPowerText
        frame.zuiPowerRender(fs, unit, powerType)
        -- a zero maximum shows no text on an empty bar: native alpha masking instead of a test
        Text.maskZero(fs, maximum)
    end
end

local EVENTS_PLAYER = { "UNIT_POWER_FREQUENT", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER" }
local EVENTS_OTHER = { "UNIT_POWER_UPDATE", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER" }

UF.Element("power", {
    events = function(frame)
        return frame.unit == "player" and EVENTS_PLAYER or EVENTS_OTHER
    end,
    Update = update,

    Enabled = function(_, cfg)
        return cfg.power.enabled == true and cfg.powerHeight > 0
    end,

    Create = function(frame)
        local bar = D.bar(frame, { kind = "power", motion = frame.zuiOwner == nil })
        frame.zuiPower = bar
        frame.zuiPowerText = D.text(UF.TextLayer(frame), "number", "tiny", "theme")
    end,

    Style = function(frame, cfg)
        local on = cfg.power.enabled == true and cfg.powerHeight > 0
        frame.zuiPowerRender = Text.Power(cfg.power.text)
        -- a bar below 9 units cannot hold a legible number
        frame.zuiPowerShowText = on and cfg.power.text ~= "none" and Text.available == true and cfg.powerHeight >= 9
        frame.zuiPowerText:SetShown(frame.zuiPowerShowText)
        frame.zuiPowerToken = nil
        if not on then
            frame.zuiPower:Hide()
        end
    end,

    Layout = function(frame)
        local fs = frame.zuiPowerText
        fs:ClearAllPoints()
        fs:SetPoint("CENTER", frame.zuiPower, "CENTER", 0, 0)
    end,

    Preview = function(frame, fake)
        local cfg = frame.zuiCfg
        D.barColor(frame.zuiPower, D.powerColor(fake.powerType))
        frame.zuiPowerToken = nil
        setBar(frame.zuiPower, fake.power, 1)
        if frame.zuiPowerShowText then
            frame.zuiPowerText:SetAlpha(1)
            frame.zuiPowerText:SetText(Text.Plain(cfg.power.text, fake.power, 10000))
        end
    end,
})
