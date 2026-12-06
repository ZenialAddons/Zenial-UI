local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF
local Text = UF.Text

local UnitHealth, UnitHealthMax, UnitHealthPercent = UnitHealth, UnitHealthMax, UnitHealthPercent
local UnitIsConnected, UnitIsDeadOrGhost, UnitIsGhost = UnitIsConnected, UnitIsDeadOrGhost, UnitIsGhost
local UnitReaction, UnitIsTapDenied, UnitPlayerControlled = UnitReaction, UnitIsTapDenied, UnitPlayerControlled
local UnitClass, UnitIsPlayer = UnitClass, UnitIsPlayer
local setBar, secret = D.setBar, C.secret

-- Health bar and health text. UnitHealth is secret under restrictions, so the value only travels to the bar
-- and to the text sinks; the colour comes from plain data (class, reaction) or from a curve the client evaluates.

local function reactionColor(unit)
    if UnitIsTapDenied(unit) and not UnitPlayerControlled(unit) then
        return D.color("muted")
    end
    local reaction = UnitReaction("player", unit)
    if not reaction or secret(reaction) then
        return D.color("muted")
    end
    if reaction < 4 then
        return D.color("danger")
    elseif reaction == 4 then
        return D.color("warning")
    end
    return D.color("success")
end

local function classColor(unit)
    local _, class = UnitClass(unit)
    if not secret(class) and class and UnitIsPlayer(unit) then
        return D.classColor(class)
    end
    return reactionColor(unit)
end

local MODES = {
    class = function(_, unit)
        return D.tint(classColor(unit))
    end,
    reaction = function(_, unit)
        return D.tint(reactionColor(unit))
    end,
    static = function(frame)
        local h = frame.zuiCfg.health
        if h.staticAccent then
            return D.color("accent")
        end
        local c = h.staticColor
        return c[1], c[2], c[3]
    end,
}

-- Only touches the bar when the colour changed (the bar derives its background and trail colours from it).
local function paint(frame, r, g, b)
    if frame.zuiHr ~= r or frame.zuiHg ~= g or frame.zuiHb ~= b then
        frame.zuiHr, frame.zuiHg, frame.zuiHb = r, g, b
        D.barColor(frame.zuiHealth, r, g, b)
    end
end

-- Gradient: a colour curve evaluated by the client from the health percentage (P-06): the result is a readable
-- table whose GetRGB components are secret in combat; D.barColor tints the fill texture with them. Should the
-- result be opaque or the tint fail, the guard trips and the class colour is used.
local curve

local function healthCurve()
    if not curve then
        curve = C_CurveUtil.CreateColorCurve()
        local r, g, b = D.color("danger")
        curve:AddPoint(0, CreateColor(r, g, b, 1))
        r, g, b = D.color("warning")
        curve:AddPoint(0.5, CreateColor(r, g, b, 1))
        r, g, b = D.color("success")
        curve:AddPoint(1, CreateColor(r, g, b, 1))
    end
    return curve
end

local function gradient(frame, unit)
    local color = UnitHealthPercent(unit, true, healthCurve())
    if not color or secret(color) then
        error("uf.healthcurve: the colour result cannot be unpacked")
    end
    if D.barColor(frame.zuiHealth, color:GetRGB()) == false then
        error("uf.healthcurve: the colour cannot be applied")
    end
    frame.zuiHr = nil
    return true
end

local function updateColor(frame)
    local unit = frame.unit
    if not UnitIsConnected(unit) then
        paint(frame, D.color("muted"))
        return
    end
    if frame.zuiGradient and C.guard("uf.healthcurve", gradient, frame, unit) == true then
        return
    end
    local mode = frame.zuiHealthMode
    paint(frame, (MODES[mode] or MODES.class)(frame, unit))
end

local function stateWord(unit)
    if not UnitIsConnected(unit) then
        return Text.WORD_OFFLINE
    end
    if UnitIsDeadOrGhost(unit) then
        return UnitIsGhost(unit) and Text.WORD_GHOST or Text.WORD_DEAD
    end
end

local function updateValue(frame)
    local unit = frame.unit
    setBar(frame.zuiHealth, UnitHealth(unit), UnitHealthMax(unit))
    if frame.zuiHealthShowText then
        local fs = frame.zuiHealthText
        local word = stateWord(unit)
        if word then
            fs:SetAlpha(1)
            fs:SetText(word)
        else
            frame.zuiHealthRender(fs, unit)
        end
    end
end

local function hot(frame)
    updateValue(frame)
    if frame.zuiGradient then
        updateColor(frame)
    end
end

local function full(frame)
    updateValue(frame)
    updateColor(frame)
end

UF.Element("health", {
    events = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_CONNECTION", "UNIT_FACTION" },
    on = { UNIT_HEALTH = hot, UNIT_MAXHEALTH = hot },
    Update = full,

    Create = function(frame)
        local key = frame.zuiKey
        local bar = D.bar(frame, { trail = true, focus = key == "player" or key == "target", kind = "health",
            motion = frame.zuiOwner == nil })
        frame.zuiHealth = bar
        frame.zuiHealthText = D.text(UF.TextLayer(frame), "number", "small", "theme")
    end,

    Style = function(frame, cfg)
        local h = cfg.health
        frame.zuiHealthMode = h.color
        frame.zuiGradient = h.color == "gradient"
        frame.zuiHealthRender = Text.Health(h.text)
        frame.zuiHealthShowText = h.text ~= "none" and Text.available == true
        frame.zuiHealthText:SetShown(frame.zuiHealthShowText)
        frame.zuiHr = nil
        curve = nil
    end,

    Layout = function(frame)
        local geo, fs, hb = frame.zuiGeo, frame.zuiHealthText, frame.zuiHealth
        local mirror = geo.mirror
        fs:ClearAllPoints()
        local point = (geo.twoLine and "BOTTOM" or "") .. (mirror and "LEFT" or "RIGHT")
        local pad = geo.pad or 4
        fs:SetPoint(point, hb, point, mirror and pad or -pad, geo.twoLine and 3 or 0)
        fs:SetJustifyH(mirror and "LEFT" or "RIGHT")
        -- a family plate with a head row: the text has to fit into the health bar (its font size plus the outline), else it
        -- would run into the name above (the compact target of target); the setting stays, the text is only not shown
        local fits = true
        if geo.plated and geo.header and geo.header > 0 then
            local _, size = fs:GetFont()
            local power = (geo.powerH or 0) > 0 and geo.powerH + 1 or 0
            fits = frame.zuiH - geo.top - geo.bottom - power >= (tonumber(size) or 11) + 2
        end
        frame.zuiHealthTextFits = fits
        fs:SetShown(frame.zuiHealthShowText == true and fits)
    end,

    Preview = function(frame, fake)
        local cfg = frame.zuiCfg.health
        setBar(frame.zuiHealth, fake.health, 1)
        frame.zuiHr = nil
        if fake.offline then
            paint(frame, D.color("muted"))
        elseif cfg.color == "static" then
            paint(frame, MODES.static(frame))
        elseif cfg.color == "reaction" or fake.hostile or not fake.class then
            paint(frame, D.tint(D.color(fake.hostile and "danger" or "success")))
        else
            paint(frame, D.barClassColor(fake.class))
        end
        if frame.zuiHealthShowText then
            local fs = frame.zuiHealthText
            fs:SetAlpha(1)
            if fake.offline then
                fs:SetText(Text.WORD_OFFLINE)
            elseif fake.dead then
                fs:SetText(Text.WORD_DEAD)
            else
                fs:SetText(Text.Plain(cfg.text, fake.health, 50000))
            end
        end
    end,
})
