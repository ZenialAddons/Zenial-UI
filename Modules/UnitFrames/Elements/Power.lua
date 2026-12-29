local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF
local Text = UF.Text

local UnitPower, UnitPowerMax, UnitPowerType = UnitPower, UnitPowerMax, UnitPowerType
local UnitCastingInfo = UnitCastingInfo
local setBar, secret = D.setBar, C.secret

local COST_ALPHA = 0.5
local COST_KEY = "uf.manacost"

-- Cost segment (player frame only). While the player casts a spell with a cost in the resource of the bar, the
-- segment hangs on the right edge of the fill and reaches cost / maximum of the bar width to the left: what is left
-- of the fill beside it is what would remain. A channel shows none: the client takes its cost when the channel
-- starts, so the bar already shows it. The current power is secret in combat, so nothing is computed
-- from it; the clip frame cuts a segment that is larger than the fill at the bar edge. The bar fills from left to right.
-- The power text shows what remains after the cast and the cost (Text.PowerAfter): the client evaluates curves on the
-- secret percentage (UnitPowerPercent), built here from the plain cost and maximum. A small lift (LIFT) keeps a value that
-- comes back as 119.9999 from being shown as 119 when it is rounded down.
local LIFT = 0.01

local function costColor(clip)
    local seg = clip.zuiCostTexture
    if seg then
        local r, g, b = D.color("text")
        seg:SetColorTexture(r, g, b, COST_ALPHA)
    end
end

local function costTexture(frame)
    local seg = frame.zuiPowerCost
    if seg then
        return seg
    end
    local bar = frame.zuiPower
    local clip = CreateFrame("Frame", nil, bar)
    clip:SetAllPoints(bar)
    clip:SetClipsChildren(true)
    clip:SetFrameLevel(bar:GetFrameLevel() + 2)
    seg = clip:CreateTexture(nil, "OVERLAY")
    clip.zuiCostTexture = seg
    costColor(clip)
    D.register(clip, costColor)
    frame.zuiPowerCost = seg
    return seg
end

-- The power text in its normal form, or what remains after the cast while a cost is known.
local function renderText(frame)
    if not frame.zuiPowerShowText or not frame.zuiPowerRender then
        return
    end
    local unit = frame.unit
    local powerType = UnitPowerType(unit)
    local fs = frame.zuiPowerText
    local cost, after = frame.zuiCost, frame.zuiPowerAfter
    if cost and cost.on and after then
        after(fs, unit, powerType, cost)
    else
        frame.zuiPowerRender(fs, unit, powerType)
    end
    Text.maskZero(fs, UnitPowerMax(unit, powerType))
end

local function hideCost(frame)
    local seg = frame.zuiPowerCost
    if seg then
        seg:Hide()
    end
    local cost = frame.zuiCost
    if cost and cost.on then
        cost.on = false
        renderText(frame)
    end
end

local function points(curve, c, low, high)
    curve:ClearPoints()
    curve:AddPoint(0, low)
    if c < 1 then
        curve:AddPoint(c, low)
        curve:AddPoint(1, high)
    else
        curve:AddPoint(1, low)
    end
end

-- The curves and texts of the cost (made once per player frame, filled when cost or maximum change).
local function costState(frame, cost, maximum)
    local st = frame.zuiCost
    if not st then
        if not (C.has.curves and frame.zuiPowerAfter) then
            return nil
        end
        local create = C_CurveUtil.CreateCurve
        st = { remain = create(), percent = create(), missing = create() }
        frame.zuiCost = st
    end
    if st.cost ~= cost or st.max ~= maximum then
        st.cost, st.max = cost, maximum
        local c = cost / maximum
        points(st.remain, c, LIFT, maximum - cost + LIFT)
        points(st.percent, c, 0, (1 - c) * 100)
        points(st.missing, c, maximum + LIFT, cost + LIFT)
        st.text, st.percentText = Text.Cost(cost, maximum)
    end
    return st
end

-- The spell id of the running cast (readable for the player), nil without one. A channel does not count: its cost
-- is already paid.
local function runningSpell(unit)
    local id
    if UnitCastingInfo then
        id = select(9, UnitCastingInfo(unit))
    end
    if secret(id) or type(id) ~= "number" then
        return nil
    end
    return id
end

-- The cost of the running spell in the resource of the bar, nil when there is none or it is not readable.
local function readCost(unit, powerType)
    local id = runningSpell(unit)
    local spell = C_Spell
    if not id or not (spell and spell.GetSpellPowerCost) then
        return nil
    end
    local list = spell.GetSpellPowerCost(id)
    if secret(list) or type(list) ~= "table" or (issecrettable ~= nil and issecrettable(list) == true) then
        return nil
    end
    for i = 1, #list do
        local info = list[i]
        if type(info) == "table" and not secret(info.type) and info.type == powerType then
            local cost = info.cost
            if secret(cost) or type(cost) ~= "number" or cost <= 0 then
                return nil
            end
            return cost
        end
    end
    return nil
end

local function paintCost(frame)
    local unit = frame.unit
    local cost, maximum, width
    if unit == "player" and frame.zuiPowerAvail then
        local powerType = UnitPowerType(unit)
        maximum = UnitPowerMax(unit, powerType)
        if not secret(powerType) and not secret(maximum) and type(maximum) == "number" and maximum > 0 then
            cost = readCost(unit, powerType)
        end
        width = frame.zuiPower:GetWidth()
    end
    if not cost or not width or width <= 0 then
        hideCost(frame)
        return
    end
    local ratio = cost / maximum
    local seg = costTexture(frame)
    local fill = frame.zuiPower:GetStatusBarTexture()
    seg:ClearAllPoints()
    seg:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
    seg:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
    seg:SetWidth(width * (ratio > 1 and 1 or ratio))
    seg:Show()
    local st = costState(frame, cost, maximum)
    if st and not st.on then
        st.on = true
        renderText(frame)
    end
    return true
end

-- A failed or broken guard leaves no segment standing.
local function updateCost(frame)
    if not C.guard(COST_KEY, paintCost, frame) then
        hideCost(frame)
    end
end

-- Power bar and text. The resource type decides the colour; the maximum decides whether the bar exists:
-- a readable maximum of zero hides the bar and gives its height to the health bar, a secret maximum keeps it.

local function update(frame, event)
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
        hideCost(frame)
        return
    end
    if token ~= frame.zuiPowerToken then
        frame.zuiPowerToken = token
        D.barColor(bar, D.powerColor(token))
    end
    setBar(bar, UnitPower(unit, powerType), maximum)
    if frame.zuiPowerShowText then
        local fs = frame.zuiPowerText
        local cost = frame.zuiCost
        if cost and cost.on and frame.zuiPowerAfter then
            frame.zuiPowerAfter(fs, unit, powerType, cost)
        else
            frame.zuiPowerRender(fs, unit, powerType)
        end
        -- a zero maximum shows no text on an empty bar: native alpha masking instead of a test
        Text.maskZero(fs, maximum)
    end
    -- a changed maximum or resource type moves the segment; plain power changes do not
    if event ~= "UNIT_POWER_FREQUENT" and event ~= "UNIT_POWER_UPDATE" then
        updateCost(frame)
    end
end

local CAST_EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_CHANNEL_START",
    "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_CHANNEL_STOP" }
local EVENTS_PLAYER = { "UNIT_POWER_FREQUENT", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER", unpack(CAST_EVENTS) }
local ON_CAST = {}
for i = 1, #CAST_EVENTS do
    ON_CAST[CAST_EVENTS[i]] = updateCost
end
local EVENTS_OTHER = { "UNIT_POWER_UPDATE", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER" }

-- a bar below this height cannot hold a legible number (the settings page names it too)
UF.POWER_TEXT_MIN_HEIGHT = 9

UF.Element("power", {
    events = function(frame)
        return frame.unit == "player" and EVENTS_PLAYER or EVENTS_OTHER
    end,
    Update = update,
    on = ON_CAST,

    Enabled = function(_, cfg)
        return UF.PowerOn(cfg)
    end,

    Create = function(frame)
        local bar = D.bar(frame, { kind = "power", motion = frame.zuiOwner == nil })
        frame.zuiPower = bar
        frame.zuiPowerText = D.text(UF.TextLayer(frame), "number", "tiny", "theme")
    end,

    Style = function(frame, cfg)
        local on = UF.PowerOn(cfg)
        frame.zuiPowerRender = Text.Power(cfg.power.text)
        frame.zuiPowerAfter = frame.unit == "player" and Text.PowerAfter(cfg.power.text) or nil
        frame.zuiPowerShowText = on and cfg.power.text ~= "none" and Text.available == true
            and cfg.powerHeight >= UF.POWER_TEXT_MIN_HEIGHT
        frame.zuiPowerText:SetShown(frame.zuiPowerShowText)
        frame.zuiPowerToken = nil
        hideCost(frame)
        if not on then
            frame.zuiPower:Hide()
        end
    end,

    Layout = function(frame)
        local fs = frame.zuiPowerText
        fs:ClearAllPoints()
        fs:SetPoint("CENTER", frame.zuiPower, "CENTER", 0, 0)
        -- a frame style: the value is not taller than its bar (the font is 10, the bar of a style 8)
        local art, box = frame.zuiIdArt, frame.zuiIdBox
        local size = "tiny"
        if frame.zuiGeo.identity and art and art.zuiStyle and box and box.power and box.power.shown then
            size = ns.Identity.FitSize("tiny", box.power.h)
        end
        if frame.zuiPowerFit ~= size then
            frame.zuiPowerFit = size
            D.font(fs, "number", size, "theme")
        end
        if frame.zuiPowerCost then
            updateCost(frame)
        end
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
