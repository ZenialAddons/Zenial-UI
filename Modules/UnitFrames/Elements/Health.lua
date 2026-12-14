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

-- The renderer of the health text: the format of the setting, or the percentage alone on the small target frame of a family with an
-- identity (recipe C; frame.zuiHealthPercentOnly, set by the layout). A format of "none" stays none.
local function renderFor(frame, format)
    if frame.zuiHealthPercentOnly and format ~= "none" then
        format = "percent"
    end
    return Text.Health(format)
end

local function updateValue(frame)
    local unit = frame.unit
    -- a damage trail jumps when the frame shows another unit (zuiSwitchGen counts the switches, Library.lua): no false trail
    -- from the health of the last target
    local gen = frame.zuiSwitchGen or 0
    local snap = frame.zuiTrailGen ~= gen
    frame.zuiTrailGen = gen
    setBar(frame.zuiHealth, UnitHealth(unit), UnitHealthMax(unit), snap)
    if frame.zuiHealthShowText then
        local fs = frame.zuiHealthText
        local word = stateWord(unit)
        if frame.zuiHealthReadout then
            -- the readout of a family with an identity: a big and a small text, each with its own renderer
            local small = frame.zuiHealthSmall
            if word then
                fs:SetAlpha(1)
                fs:SetText(word)
                small:SetText("")
            else
                frame.zuiHealthBig(fs, unit)
                frame.zuiHealthSmallRender(small, unit)
            end
        elseif word then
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

-- A family with an identity (Design/Identity.lua): the health text sits in the box `value` of the recipe. A readout (tactical) shows the
-- percentage big and the second part small (Text.Split); a format without a percentage shows its first part big. The sizes are fixed here, once, as the largest font whose widest
-- output of the format fits the box (the text never runs over the readout), and the texts keep their width. A mirrored frame swaps
-- LEFT and RIGHT.
local SWAP = { LEFT = "RIGHT", RIGHT = "LEFT", CENTER = "CENTER" }
local READOUT_INK = { 0.902, 1, 0.957 }
local MIN_SIZE = 6
-- the widest texts a format can show (abbreviated numbers, a full percentage)
local WIDEST = {
    current = { "999.9M" },
    percent = { "100%" },
    ["current-percent"] = { "999.9M", "100%" },
    ["current-max"] = { "999.9M", "999.9M" },
    deficit = { "-999.9M" },
}
-- The format whose Text.Split gives the absolute value first and the percentage second: the readout swaps the two.
local PERCENT_SECOND = "current-percent"
local probe
-- the widest text of each format as one line (built once), and six characters of the name font
local WIDEST_LINE = {}
for format, words in pairs(WIDEST) do
    WIDEST_LINE[format] = table.concat(words, " ")
end
local NAME_ROOM = "nnnnnn"

-- The largest size up to `cap` (and the height `h`) at which `sample` is not wider than `w`, measured with one font string that is reused.
local function fitSize(sample, w, h, cap)
    if not probe then
        probe = UIParent:CreateFontString(nil, "OVERLAY")
        probe:SetWordWrap(false)
    end
    local size = math.floor(math.min(h, cap))
    while size > MIN_SIZE do
        D.font(probe, "number", size, "theme")
        -- the text only after the font: the client refuses SetText on a font string without one ("Font not set")
        probe:SetText(sample)
        if probe:GetStringWidth() <= w then
            break
        end
        size = size - 1
    end
    return math.max(size, MIN_SIZE)
end

-- The small target frame (recipe C): the value is shown only when its widest text fits its box whole and the name keeps the room of
-- six characters. Measured once per layout with the one probe font string, never on an update. Else the value goes first and the
-- name takes its room (Name.lua, frame.zuiIdValueCut). When it passes, the name element still drops the value for a name that is
-- wider than its box (frame.zuiIdValueCheck, Name.lua fitValue).
local function valueFits(frame, vb, nb)
    if not probe then
        probe = UIParent:CreateFontString(nil, "OVERLAY")
        probe:SetWordWrap(false)
    end
    D.font(probe, "number", "small", "theme")
    probe:SetText(WIDEST_LINE.percent) -- the small target frame shows the percentage alone
    if probe:GetStringWidth() > vb.w then
        return false
    end
    if frame.zuiNameOn and nb.shown then
        D.font(probe, "strong", "body", "theme")
        probe:SetText(NAME_ROOM)
        if nb.w < probe:GetStringWidth() then
            return false
        end
    end
    return true
end

local function layoutIdentity(frame)
    local geo, art, box = frame.zuiGeo, frame.zuiIdArt, frame.zuiIdBox
    local mirror = geo.mirror == true
    local fs, small = frame.zuiHealthText, frame.zuiHealthSmall
    local spec = art.value
    local vb, sb = box.value, box.small
    frame.zuiHealthPercentOnly = frame.zuiIdLetter == "C" or nil
    frame.zuiHealthRender = renderFor(frame, frame.zuiCfg.health.text)
    fs:ClearAllPoints()
    small:ClearAllPoints()
    frame.zuiIdValueCut, frame.zuiIdValueCheck = nil, nil
    if not spec or not vb.shown then
        frame.zuiHealthTextFits, frame.zuiHealthReadout = false, nil
        fs:Hide()
        small:Hide()
        return
    end
    frame.zuiHealthSized = true
    if frame.zuiIdLetter == "C" and not spec.readout and frame.zuiHealthShowText == true then
        if not valueFits(frame, vb, box.name) then
            frame.zuiIdValueCut = true
            frame.zuiHealthTextFits, frame.zuiHealthReadout = false, nil
            fs:Hide()
            small:Hide()
            return
        end
        frame.zuiIdValueCheck = true
    end
    frame.zuiHealthTextFits = true
    local readout = spec.readout ~= nil
    local justify = spec.justify or "RIGHT"
    if mirror then
        justify = SWAP[justify]
    end
    fs:SetPoint("TOPLEFT", frame, "TOPLEFT", vb.l, -vb.t)
    fs:SetSize(vb.w, vb.h)
    fs:SetJustifyH(justify)
    fs:SetJustifyV("MIDDLE")
    fs:SetWordWrap(false)
    local show = frame.zuiHealthShowText == true
    if readout then
        local format = frame.zuiCfg.health.text
        local words = WIDEST[format] or WIDEST.current
        local bigWord, smallWord = words[1], words[2]
        if format == PERCENT_SECOND then
            bigWord, smallWord = smallWord, bigWord -- the percentage is the big text
        end
        D.font(fs, "number", fitSize(bigWord, vb.w, vb.h, vb.h), "theme")
        fs:SetTextColor(READOUT_INK[1], READOUT_INK[2], READOUT_INK[3])
        if sb.shown then
            small:SetPoint("TOPLEFT", frame, "TOPLEFT", sb.l, -sb.t)
            small:SetSize(sb.w, sb.h)
            small:SetJustifyH("CENTER")
            small:SetJustifyV("MIDDLE")
            D.font(small, "number", fitSize(smallWord or bigWord, sb.w, sb.h, D.type.tiny), "theme")
            local c = spec.smallColor
            if c then
                small:SetTextColor(c[1], c[2], c[3])
            end
        end
        small:SetShown(show and frame.zuiHealthHasSmall == true and sb.shown)
    else
        if frame.zuiHealthReadout then
            fs:SetTextColor(D.color("text"))
        end
        -- the text lies on the bar: its letters stay inside the box of the recipe (the font is cut to the height of the box)
        D.font(fs, "number", ns.Identity.FitSize("small", vb.h), "theme")
        small:Hide()
    end
    frame.zuiHealthReadout = readout
    fs:SetShown(show)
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
        -- the small text of a readout (family with an identity); always made, shown only there
        frame.zuiHealthSmall = D.text(UF.TextLayer(frame), "number", "tiny", "theme")
        frame.zuiHealthSmall:SetWordWrap(false)
        frame.zuiHealthSmall:Hide()
    end,

    Style = function(frame, cfg)
        local h = cfg.health
        frame.zuiHealthMode = h.color
        frame.zuiGradient = h.color == "gradient"
        frame.zuiHealthRender = renderFor(frame, h.text)
        frame.zuiHealthBig, frame.zuiHealthSmallRender = Text.Split(h.text)
        if h.text == PERCENT_SECOND then
            -- the readout shows the percentage big, the absolute value small
            frame.zuiHealthBig, frame.zuiHealthSmallRender = frame.zuiHealthSmallRender, frame.zuiHealthBig
        end
        frame.zuiHealthHasSmall = h.text == "current-percent" or h.text == "current-max"
        frame.zuiHealthShowText = h.text ~= "none" and Text.available == true
        frame.zuiHealthText:SetShown(frame.zuiHealthShowText)
        frame.zuiHr = nil
        curve = nil
        -- the damage trail: lost health stays visible for a moment (the group frames have no such setting)
        local trail = cfg.damageTrail
        if type(trail) == "table" then
            local on = trail.enabled == true
            local color = nil
            if on and trail.color == "red" then
                color = { D.color("danger") }
            end
            D.barTrail(frame.zuiHealth, on, trail.hold, color)
        end
    end,

    Layout = function(frame)
        local geo, fs, hb = frame.zuiGeo, frame.zuiHealthText, frame.zuiHealth
        if geo.identity then
            layoutIdentity(frame)
            return
        end
        frame.zuiIdValueCut, frame.zuiIdValueCheck = nil, nil
        if frame.zuiHealthPercentOnly then
            frame.zuiHealthPercentOnly = nil
            frame.zuiHealthRender = renderFor(frame, frame.zuiCfg.health.text)
        end
        if frame.zuiHealthSized then
            -- the box of a family with an identity gave the text a size and a font: back to the standard text
            frame.zuiHealthSized, frame.zuiHealthReadout = nil, nil
            fs:SetSize(0, 0)
            D.font(fs, "number", "small", "theme")
            fs:SetTextColor(D.color("text"))
            frame.zuiHealthSmall:Hide()
        end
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
            elseif frame.zuiHealthReadout then
                local big, small = Text.PlainSplit(cfg.text, fake.health, 50000)
                if cfg.text == PERCENT_SECOND then
                    big, small = small, big
                end
                fs:SetText(big)
                frame.zuiHealthSmall:SetAlpha(1)
                frame.zuiHealthSmall:SetText(small)
            else
                fs:SetText(Text.Plain(frame.zuiHealthPercentOnly and cfg.text ~= "none" and "percent" or cfg.text,
                    fake.health, 50000))
            end
        end
    end,
})
