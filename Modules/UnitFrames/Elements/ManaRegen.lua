local ADDON, ns = ...

local C, D, E, UF = ns.C, ns.D, ns.E, ns.UF

local GetTime = GetTime
local secret = C.secret

-- Five-second window on the mana bar of the player frame. After every own spell that costs mana a thin strip along the
-- lower edge of the bar fills for five seconds; then the full regeneration is on. A further mana spell starts the strip
-- again. The mana itself is never read: only the spell id of the cast and the list of its costs decide, and the client
-- moves the strip (StatusBar:SetTimerDuration with a duration object, no code per frame; one timer hides it at the end).
-- A secret cost list or amount counts as a cost; only a readable zero or no mana entry does not.
local SECONDS = 5
local KEY = "uf.manaregen"
local MANA = (type(Enum) == "table" and type(Enum.PowerType) == "table" and Enum.PowerType.Mana) or 0
local STRIP_ALPHA = 0.9

local DIRECTION = type(Enum) == "table" and Enum.StatusBarTimerDirection
local DIR_FILL = DIRECTION and DIRECTION.ElapsedTime or 0
local INTERPOLATION = type(Enum) == "table" and Enum.StatusBarInterpolation
local IMMEDIATE = INTERPOLATION and INTERPOLATION.Immediate or 0

local function stripColor(strip)
    local r, g, b = D.color("text")
    strip:SetStatusBarColor(r, g, b, STRIP_ALPHA)
end

local function strip(frame)
    local bar = frame.zuiRegenBar
    if bar then
        return bar
    end
    local parent = frame.zuiPower
    bar = CreateFrame("StatusBar", nil, parent)
    bar:SetFrameLevel(parent:GetFrameLevel() + 3)
    bar:SetStatusBarTexture(D.tex.Flat)
    bar:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 0, 0)
    bar:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    bar:SetHeight(ns.Pixel.px(2))
    bar:EnableMouse(false)
    bar:Hide()
    stripColor(bar)
    D.register(bar, stripColor)
    frame.zuiRegenBar = bar
    return bar
end

local function hide(frame)
    frame.zuiRegenEnd = nil
    local bar = frame.zuiRegenBar
    if bar then
        bar:Hide()
    end
end

-- True while the bar of the frame shows mana (a druid in bear or cat form shows another resource).
local function barIsMana(frame)
    if not frame.zuiPowerAvail then
        return false
    end
    local powerType = UnitPowerType(frame.unit)
    return not secret(powerType) and powerType == MANA
end

-- Does the spell cost mana? A secret list, entry or amount counts as yes; a readable zero or no mana entry does not.
local function costsMana(id)
    local spell = C_Spell
    if not (spell and spell.GetSpellPowerCost) then
        return false
    end
    local list = spell.GetSpellPowerCost(id)
    if secret(list) or (issecrettable ~= nil and issecrettable(list) == true) then
        return true
    end
    if type(list) ~= "table" then
        return false
    end
    for i = 1, #list do
        local info = list[i]
        if secret(info) then
            return true
        end
        if type(info) == "table" then
            local kind, cost = info.type, info.cost
            if secret(kind) then
                return true
            end
            if kind == MANA and (secret(cost) or (type(cost) == "number" and cost > 0)) then
                return true
            end
        end
    end
    return false
end

-- The end of the window: only the newest start hides the strip, an older timer finds the window still running.
local function expire(frame)
    local finish = frame.zuiRegenEnd
    if finish and GetTime() >= finish then
        hide(frame)
    end
end

local function paint(frame)
    local bar = strip(frame)
    local duration = frame.zuiRegenDuration
    if not duration then
        duration = C_DurationUtil.CreateDuration()
        frame.zuiRegenDuration = duration
    end
    local now = GetTime()
    duration:SetTimeFromStart(now, SECONDS)
    bar:SetMinMaxValues(0, 1)
    bar:SetTimerDuration(duration, IMMEDIATE, DIR_FILL)
    bar:Show()
    frame.zuiRegenEnd = now + SECONDS
    return true
end

local function start(frame, id)
    if not barIsMana(frame) or secret(id) or type(id) ~= "number" or C.guard(KEY .. ".cost", costsMana, id) ~= true then
        return
    end
    if C.guard(KEY, paint, frame) then
        frame.zuiRegenExpire = frame.zuiRegenExpire or function() expire(frame) end
        C_Timer.After(SECONDS + 0.05, frame.zuiRegenExpire)
    else
        hide(frame)
    end
end

-- The own spell events live on a private frame: the library hands handlers only the event name, the spell id is the
-- third argument of the client event.
local function onCast(listener, _, unit, _, id)
    local frame = listener.zuiRegenFrame
    if frame and unit == "player" then
        start(frame, id)
    end
end

local function listen(frame, on)
    local listener = frame.zuiRegenListener
    if on then
        if not listener then
            listener = CreateFrame("Frame")
            listener.zuiRegenFrame = frame
            frame.zuiRegenListener = listener
        end
        E.UnitEvents(listener, UF.owner, "player", { "UNIT_SPELLCAST_SUCCEEDED" }, onCast)
    elseif listener then
        E.ReleaseUnitFrame(listener)
    end
end

local function enabled(frame, cfg)
    return frame.unit == "player" and frame.zuiOwner == nil and cfg.power ~= nil and cfg.power.enabled == true
        and cfg.power.fiveSecond == true and cfg.powerHeight > 0 and C.has.timerDuration == true
        and C.has.durationObjects == true
end

-- A resource type or maximum change, or a full update: the strip goes when the bar no longer shows mana.
local function update(frame)
    if frame.zuiRegenEnd and not barIsMana(frame) then
        hide(frame)
    end
end

UF.Element("manaregen", {
    events = { "UNIT_DISPLAYPOWER", "UNIT_MAXPOWER" },
    Update = update,

    Enabled = function(frame, cfg)
        return enabled(frame, cfg)
    end,

    Style = function(frame, cfg)
        hide(frame)
        listen(frame, enabled(frame, cfg))
    end,
})
