local ADDON, ns = ...

local C, D, E, NP = ns.C, ns.D, ns.E, ns.NP

local L = ns.L
local Widgets = NP.Widgets
local secret = C.secret
local ALPHA_ON, ALPHA_OFF = C.ALPHA_ON, C.ALPHA_OFF

-- The widget kinds of combat and resources: threat, who holds the unit, the target of the unit, focus, range, power and absorbs.
-- A kind of this file is made lazily when a plate first acquires it (never in NP.NewPlate), stays on the plate for the pooled
-- reuse and is put at its rect like the generic core kinds. What the client says about a unit is only used in Lua when
-- C.secret says it is plain; a secret value goes to a sink or the element shows nothing. The client functions are looked up when
-- they are called, so a client without one shows nothing and no error is raised. Bind, Unbind and Update run inside the guard of
-- the kind (Update.lua), so a call that raises switches this kind off and no other. No OnUpdate: the kinds that cannot be told by
-- an event (the target of the unit, the range) share ONE ticker that runs only while a bound plate shows one of them.

local KEY = "zui_plates_combat_tick"
local TICK = 0.5
local LEVEL_FILL, LEVEL_POWER, LEVEL_VEIL, LEVEL_MARK = 3, 4, 11, 13
local THREAT_EVENTS = { "UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE" }

local SIZES = { type = "number", default = 10, min = 6, max = 32 }
local JUSTIFY = { type = "string", default = "CENTER", values = { "LEFT", "CENTER", "RIGHT" } }

-- Helpers ------------------------------------------------------------------------------------------------------------------------

-- A plain truth: the answer is not secret and is neither nil nor false.
local function yes(v)
    return not secret(v) and v ~= nil and v ~= false
end

local function number(v)
    return not secret(v) and type(v) == "number"
end

-- A frame of the plate that takes no mouse and shows nothing until the plan places it.
local function newFrame(P, level, kind)
    local el = CreateFrame(kind or "Frame", nil, P)
    el:SetFrameLevel(P:GetFrameLevel() + level)
    el:EnableMouse(false)
    el.zOn = true
    el:Hide()
    return el
end

local function newText(el, justify)
    local fs = D.text(el, "number", 10, "theme")
    fs:SetWordWrap(false)
    fs:SetAllPoints(el)
    fs:SetJustifyH(justify or "CENTER")
    return fs
end

local function newIcon(el, name, token)
    local tex = el:CreateTexture(nil, "OVERLAY")
    tex:SetAllPoints(el)
    D.setIcon(tex, name)
    if token then
        tex:SetVertexColor(D.color(token))
    end
    tex:Hide()
    return tex
end

local function styleText(el, o)
    D.font(el.text, "number", o.fontSize, "theme")
    if o.justify then
        el.text:SetJustifyH(o.justify)
    end
    el.zTone = nil
end

local function tone(el, token)
    if el.zTone ~= token then
        el.zTone = token
        el.text:SetTextColor(D.color(token))
    end
end

-- The token of the target of a unit (built once per unit: no string is made on an event).
local function targetOf(el, unit)
    if el.zTokenUnit ~= unit then
        el.zToken, el.zTokenUnit = unit .. "target", unit
    end
    return el.zToken
end

local function show(el)
    if el.zPlaced and el.zOn then
        el:Show()
    else
        el:Hide()
    end
end

-- The number shortener and the abbreviation options of the health text (UnitFrames/Format.lua), looked up when used.
local function short(n)
    local Text = ns.UF and ns.UF.Text
    return Text and Text.Short and Text.Short(n) or ""
end

-- The whole number of a percentage, for a "%d%%" format.
local function whole(v)
    local n = v + 0.5
    return n - n % 1
end

-- Writes a number (plain or secret) into a font string; nothing when the client cannot abbreviate.
local function writeNumber(fs, value)
    local abbreviate = AbbreviateNumbers
    local Text = ns.UF and ns.UF.Text
    if type(abbreviate) ~= "function" or not (Text and Text.Options) then
        fs:SetText("")
        return false
    end
    fs:SetText(abbreviate(value, Text.Options))
    return true
end

-- The shared ticker ------------------------------------------------------------------------------------------------------------

-- element -> plate, for every bound element of a kind that follows a ticker. A kind that raises is switched off like anywhere else.
local ticking, ticks = {}, 0

local stopTick

local function tickPass()
    for el, P in pairs(ticking) do
        local key = el.zKey
        if not (P.bound and P.unit) then
            -- the plate let go without Unbind (the breaker of the kind was open then): the entry is stale
            stopTick(el)
        elseif not C.broken[key] then
            C.guard(key, el.zUpdate, P, el, el.zInst, "TICK")
            if C.broken[key] and NP.KindTripped then
                NP.KindTripped()
            end
        end
    end
end

local function startTick(el, P)
    if ticking[el] == nil then
        ticks = ticks + 1
        if ticks == 1 then
            E.Every(KEY, TICK, tickPass)
        end
    end
    ticking[el] = P
end

function stopTick(el)
    if ticking[el] ~= nil then
        ticking[el] = nil
        ticks = ticks - 1
        if ticks == 0 then
            E.Cancel(KEY)
        end
    end
end

-- Registration -------------------------------------------------------------------------------------------------------------------

-- def: title, defaults, schema, events / globalEvents / messages, make(P) -> element, style(P, el, inst), update(P, el, inst, event),
-- clear(el) (shows nothing of any unit), preview(P, el, inst, sample), ticks (bool), minDetail.
local function define(kind, def)
    local key = "plates.kind." .. kind
    local function acquire(P, inst)
        local zc = P.zc
        if not zc then
            zc = {}
            P.zc = zc
        end
        local el = zc[kind]
        if not el then
            el = def.make(P)
            el.zKey, el.zUpdate = key, def.update
            zc[kind] = el
        end
        el.zInst = inst
        def.style(P, el, inst)
        return el
    end
    local function place(P, el, inst, rect, env)
        local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
        el:ClearAllPoints()
        el:SetSize(rect.w, rect.h)
        el:SetPoint(point, P, relPoint, x, y)
    end
    Widgets.Register(kind, {
        title = def.title,
        minDetail = def.minDetail or 2,
        defaults = def.defaults,
        schema = def.schema,
        capabilities = { "secretSafe" },
        events = def.events,
        globalEvents = def.globalEvents,
        messages = def.messages,
        -- the element is made inside the guard of the kind: one that cannot be made leaves the kind off on this plate
        Acquire = function(P, inst)
            return C.guard(key, acquire, P, inst)
        end,
        Apply = function(P, el, inst, rect, env)
            if el then
                el.zPlaced = true
                place(P, el, inst, rect, env)
                show(el)
            end
        end,
        Park = function(P, _, inst, rect, env)
            local el = P.zc and P.zc[kind]
            if el then
                el.zPlaced = false
                place(P, el, inst, rect, env)
                el:Hide()
            end
        end,
        Bind = function(P, el, inst)
            el.zInst = inst
            if def.ticks then
                startTick(el, P)
            end
        end,
        Unbind = function(_, el)
            stopTick(el)
            def.clear(el)
        end,
        Update = def.update,
        Release = function(P)
            local el = P.zc and P.zc[kind]
            if el then
                stopTick(el)
                def.clear(el)
                el.zPlaced = false
                el:Hide()
            end
        end,
        Preview = function(P, el, inst, sample)
            if el then
                def.preview(P, el, inst, sample)
            end
        end,
    })
end

-- Threat state -----------------------------------------------------------------------------------------------------------------

local NONE, AGGRO, GAINING, LOSING, LOOSE, TAUNT = 0, 1, 2, 3, 4, 5
local STATES = {
    [AGGRO] = { token = "threatAggro", icon = "shielded", text = L("Aggro", "Aggro") },
    [GAINING] = { token = "threatHigh", icon = "up", text = L("Gewinnt", "Gaining") },
    [LOSING] = { token = "threatUnsafe", icon = "down", text = L("Verliert", "Losing") },
    [LOOSE] = { token = "danger", icon = "warning", text = L("Lose", "Loose") },
    [TAUNT] = { token = "warning", icon = "tank", text = L("Spotten", "Taunt") },
}
local STATE_OF = { aggro = AGGRO, gaining = GAINING, losing = LOSING, loose = LOOSE, taunt = TAUNT }

local function drawState(el, state)
    if state == el.zState then
        return
    end
    el.zState = state
    local def = STATES[state]
    if not def then
        el.text:SetText("")
        el.text:Hide()
        el.icon:Hide()
        return
    end
    local r, g, b = D.color(def.token)
    if el.zStyle == "icon" then
        D.setIcon(el.icon, def.icon)
        el.icon:SetVertexColor(r, g, b)
        el.icon:Show()
        el.text:Hide()
    else
        el.text:SetText(def.text)
        el.text:SetTextColor(r, g, b)
        el.text:Show()
        el.icon:Hide()
    end
end

-- The unit is plainly held by somebody else: LOOSE and TAUNT need this evidence. Anything secret or unreadable shows nothing.
local function threatOf(P, el, unit)
    local fn = UnitThreatSituation
    if type(fn) ~= "function" then
        return NONE
    end
    local status = fn("player", unit)
    if secret(status) or status == nil then
        return NONE
    end
    if status >= 3 then
        return AGGRO
    end
    if NP.TankRole() then
        if status >= 2 then
            return LOSING
        end
        -- a member that holds it, found through the group (works where the target of the enemy is secret): TAUNT. Without an
        -- answer from the group ("none" or nil) the target of the enemy decides, as before.
        local kind = ns.Holders and ns.Holders.Of(unit)
        local fighting = UnitAffectingCombat and UnitAffectingCombat(unit)
        if kind == "other" or kind == "pet" then
            if yes(fighting) then
                return TAUNT
            end
        elseif kind ~= "tank" and kind ~= "me" and NP.Holder(P, unit) == "other" then
            if yes(fighting) then
                local token = targetOf(el, unit)
                local party, raid = UnitInParty, UnitInRaid
                local member = (party ~= nil and yes(party(token))) or (raid ~= nil and yes(raid(token)))
                return member and TAUNT or LOOSE
            end
        end
        return status >= 1 and GAINING or NONE
    end
    return status >= 1 and GAINING or NONE
end

define("threatState", {
    title = L("Bedrohungsstatus", "Threat state"),
    defaults = { width = 44, height = 12, placement = { mode = "fixed" }, bounds = {} },
    schema = {
        style = { type = "string", default = "label", values = { "label", "icon" } },
        fontSize = SIZES,
    },
    events = THREAT_EVENTS,
    messages = { "ZUI_ROLE_CHANGED" },
    make = function(P)
        local el = newFrame(P, LEVEL_MARK)
        el.text = newText(el, "CENTER")
        el.text:Hide()
        el.icon = newIcon(el, "warning")
        return el
    end,
    style = function(P, el, inst)
        styleText(el, inst.options)
        el.zStyle = inst.options.style
        el.zState = nil
        drawState(el, NONE)
    end,
    update = function(P, el)
        drawState(el, threatOf(P, el, P.unit))
    end,
    clear = function(el)
        drawState(el, NONE)
    end,
    preview = function(P, el, inst, sample)
        drawState(el, sample and STATE_OF[sample.threat] or NONE)
    end,
})

-- Threat value -----------------------------------------------------------------------------------------------------------------

define("threatValue", {
    title = L("Bedrohungswert", "Threat value"),
    defaults = { width = 36, height = 12, placement = { mode = "fixed" }, bounds = {} },
    schema = {
        format = { type = "string", default = "percent", values = { "percent", "value" } },
        fontSize = SIZES,
        justify = JUSTIFY,
    },
    events = THREAT_EVENTS,
    make = function(P)
        local el = newFrame(P, LEVEL_MARK)
        el.text = newText(el, "CENTER")
        return el
    end,
    style = function(P, el, inst)
        styleText(el, inst.options)
        el.text:SetText("")
    end,
    -- the third return is the scaled percent, the fifth the threat value: only a plain one is shown
    update = function(P, el, inst)
        local text = el.text
        local fn = UnitDetailedThreatSituation
        if type(fn) ~= "function" then
            text:SetText("")
            return
        end
        local _, _, scaled, _, value = fn("player", P.unit)
        if inst.options.format == "value" then
            if number(value) then
                writeNumber(text, value)
            else
                text:SetText("")
            end
        elseif number(scaled) then
            text:SetFormattedText("%d%%", whole(scaled))
        else
            text:SetText("")
        end
    end,
    clear = function(el)
        el.text:SetText("")
    end,
    preview = function(P, el, inst, sample)
        local text = el.text
        if sample and inst.options.format == "value" and number(sample.threatValue) then
            text:SetText(short(sample.threatValue))
        elseif sample and inst.options.format ~= "value" and number(sample.threatPercent) then
            text:SetFormattedText("%d%%", whole(sample.threatPercent))
        else
            text:SetText("")
        end
    end,
})

-- Tank marker ------------------------------------------------------------------------------------------------------------------

-- Another tank holds the unit. The player's own hold ends it: a tank with the status of a holder is never "the other tank".
define("tankMarker", {
    title = L("Tank-Markierung", "Tank marker"),
    defaults = { width = 14, height = 14, placement = { mode = "fixed" }, bounds = {} },
    schema = { always = { type = "boolean", default = false } },
    events = THREAT_EVENTS,
    messages = { "ZUI_ROLE_CHANGED" },
    make = function(P)
        local el = newFrame(P, LEVEL_MARK)
        el.icon = newIcon(el, "tank", "TANK")
        return el
    end,
    style = function(P, el)
        el.icon:SetVertexColor(D.color("TANK"))
        el.icon:Hide()
    end,
    update = function(P, el, inst)
        local on = false
        local fn = UnitThreatSituation
        if (inst.options.always or NP.TankRole()) and type(fn) == "function" then
            local status = fn("player", P.unit)
            if not secret(status) and (status == nil or status < 2) then
                on = NP.OtherTankHolds(P, P.unit)
            end
        end
        el.icon:SetShown(on)
    end,
    clear = function(el)
        el.icon:Hide()
    end,
    preview = function(P, el, inst, sample)
        el.icon:SetShown(sample ~= nil and sample.otherTank == true)
    end,
})

-- Target of target -------------------------------------------------------------------------------------------------------------

local function drawTarget(P, el, inst)
    local text = el.text
    local token = targetOf(el, P.unit)
    local exists = UnitExists and UnitExists(token)
    if not secret(exists) and not exists then
        text:SetText("")
        return
    end
    C.SetUnitName(text, token)
    local color = "muted"
    if inst.options.emphasize then
        local me = UnitIsUnit and UnitIsUnit(token, "player")
        if yes(me) and me == true then
            color = "warning"
        end
    end
    tone(el, color)
end

define("targetOfTarget", {
    title = L("Ziel des Ziels", "Target of target"),
    defaults = { width = 80, height = 12, placement = { mode = "fixed" }, bounds = {} },
    schema = {
        fontSize = SIZES,
        justify = JUSTIFY,
        emphasize = { type = "boolean", default = true },
    },
    events = THREAT_EVENTS,
    ticks = true,
    make = function(P)
        local el = newFrame(P, LEVEL_MARK)
        el.text = newText(el, "CENTER")
        return el
    end,
    style = function(P, el, inst)
        styleText(el, inst.options)
        el.text:SetText("")
        tone(el, "muted")
    end,
    update = drawTarget,
    clear = function(el)
        el.text:SetText("")
        tone(el, "muted")
    end,
    preview = function(P, el, inst, sample)
        local name = sample and sample.targetOfTarget
        if type(name) ~= "string" then
            el.text:SetText("")
            return
        end
        el.text:SetText(name)
        tone(el, (inst.options.emphasize and sample.targetIsPlayer == true) and "warning" or "muted")
    end,
})

-- Focus marker -----------------------------------------------------------------------------------------------------------------

-- The alpha of the marker follows "is the focus": a plain answer sets it, a secret one goes to SetAlphaFromBoolean; without that
-- sink the marker stays hidden. The alpha of the marker is never read.
define("focusMarker", {
    title = L("Fokus-Markierung", "Focus marker"),
    defaults = { width = 12, height = 12, placement = { mode = "fixed" }, bounds = {} },
    schema = {},
    globalEvents = { "PLAYER_FOCUS_CHANGED" },
    make = function(P)
        local el = newFrame(P, LEVEL_MARK)
        el.icon = newIcon(el, "pin", "accent")
        el.icon:Show()
        el:SetAlpha(ALPHA_OFF)
        return el
    end,
    style = function(P, el)
        el.icon:SetVertexColor(D.color("accent"))
        el:SetAlpha(ALPHA_OFF)
    end,
    update = function(P, el)
        local focus = UnitIsUnit and UnitIsUnit(P.unit, "focus")
        if secret(focus) then
            if C.has.alphaFromBoolean then
                el:SetAlphaFromBoolean(focus, ALPHA_ON, ALPHA_OFF)
            else
                el:SetAlpha(ALPHA_OFF)
            end
        else
            el:SetAlpha(focus == true and ALPHA_ON or ALPHA_OFF)
        end
    end,
    clear = function(el)
        el:SetAlpha(ALPHA_OFF)
    end,
    preview = function(P, el, inst, sample)
        el:SetAlpha((sample and sample.focus == true) and ALPHA_ON or ALPHA_OFF)
    end,
})

-- Power bar --------------------------------------------------------------------------------------------------------------------

local function powerText(el, o)
    local Text = ns.UF and ns.UF.Text
    el.zRender = (o.text ~= "none" and Text) and Text.Power(o.text) or nil
    el.text:SetShown(el.zRender ~= nil)
    el.text:SetText("")
end

define("powerBar", {
    title = L("Ressourcenbalken", "Resource bar"),
    defaults = { width = 120, height = 3, placement = { mode = "fixed" }, bounds = {} },
    schema = { text = { type = "string", default = "none", values = { "none", "current", "percent" } } },
    events = { "UNIT_POWER_UPDATE", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER" },
    make = function(P)
        local bar = D.bar(P, { kind = "power" })
        bar:SetFrameLevel(P:GetFrameLevel() + LEVEL_POWER)
        bar:EnableMouse(false)
        bar:Hide()
        bar.zOn = false
        bar.text = D.text(bar, "number", "tiny", "theme")
        bar.text:SetWordWrap(false)
        bar.text:SetPoint("CENTER", bar, "CENTER", 0, 0)
        return bar
    end,
    style = function(P, el, inst)
        el.zToken = nil
        el.zOn = false
        powerText(el, inst.options)
    end,
    update = function(P, bar)
        local unit = P.unit
        if type(UnitPowerType) ~= "function" or type(UnitPowerMax) ~= "function" or type(UnitPower) ~= "function" then
            if bar.zOn then
                bar.zOn = false
                show(bar)
            end
            return
        end
        local powerType, token = UnitPowerType(unit)
        local max = UnitPowerMax(unit, powerType)
        -- a plain maximum of 0 hides the bar; a secret one cannot be told and keeps it
        local available = secret(max) or (type(max) == "number" and max > 0)
        if available ~= bar.zOn then
            bar.zOn = available
            show(bar)
        end
        if not available then
            return
        end
        if secret(token) then
            D.barColor(bar, D.powerColor(token))
            bar.zToken = nil
        elseif token ~= bar.zToken then
            bar.zToken = token
            D.barColor(bar, D.powerColor(token))
        end
        D.setBar(bar, UnitPower(unit, powerType), max)
        local render = bar.zRender
        if render then
            render(bar.text, unit, powerType)
            ns.UF.Text.maskZero(bar.text, max)
        end
    end,
    clear = function(bar)
        bar.zOn = false
        bar:Hide()
        bar.text:SetText("")
    end,
    preview = function(P, bar, inst, sample)
        local fraction = sample and sample.power
        if not number(fraction) then
            bar.zOn = false
            show(bar)
            bar.text:SetText("")
            return
        end
        bar.zOn = true
        show(bar)
        D.barColor(bar, D.powerColor(sample.powerToken or "MANA"))
        D.setBar(bar, fraction, 1)
        local Text = ns.UF and ns.UF.Text
        local format = inst.options.text
        bar.text:SetText((format ~= "none" and Text) and Text.Plain(format, fraction, 100) or "")
    end,
})

-- Absorb and range veil ----------------------------------------------------------------------------------------------------------

-- Both are sections of the health bar (Widgets/BarParts.lua), switched by `absorb` and `range` of the `health` part; the kinds absorb
-- and rangeFade are gone. Each owns one frame that lies on the bar (the plate). The veil follows the shared ticker while the section
-- is on and the plate is bound (bind starts it, unbind and clear stop it).
local ABSORB_ALPHA = 0.45
local ABSORB_EVENTS = { "UNIT_ABSORB_AMOUNT_CHANGED", "UNIT_MAXHEALTH" }
local RANGE_EVENTS = { "UNIT_IN_RANGE_UPDATE" }
local RANGE_KEY = "plates.part.range"

local function onBar(P, el)
    el:ClearAllPoints()
    el:SetAllPoints(P)
end

-- Both numbers go straight into the sinks; a missing function or no answer shows nothing.
local function absorbUpdate(P, el)
    local fn = UnitGetTotalAbsorbs
    local unit = P.unit
    local amount
    if type(fn) == "function" and type(UnitHealthMax) == "function" then
        amount = fn(unit)
    end
    if not secret(amount) and amount == nil then
        el.bar:Hide()
        el.text:Hide()
        return
    end
    if el.zStyle == "text" then
        el.bar:Hide()
        local Text = ns.UF and ns.UF.Text
        if Text and writeNumber(el.text, amount) then
            el.text:Show()
            Text.maskZero(el.text, amount)
        else
            el.text:Hide()
        end
        return
    end
    el.text:Hide()
    el.bar:SetMinMaxValues(0, UnitHealthMax(unit))
    el.bar:SetValue(amount)
    el.bar:Show()
end

local function wipeAbsorb(el)
    el.bar:SetValue(0)
    el.bar:Hide()
    el.text:SetText("")
    el.text:Hide()
end

NP.BarParts.Register("absorb", {
    switch = "absorb",
    minDetail = 2, -- the old kind was drawn from detail 2 on
    own = { UNIT_ABSORB_AMOUNT_CHANGED = true, UNIT_MAXHEALTH = true },
    events = function()
        return ABSORB_EVENTS
    end,
    make = function(P)
        local el = newFrame(P, LEVEL_FILL)
        local bar = CreateFrame("StatusBar", nil, el)
        bar:SetAllPoints(el)
        bar:SetMinMaxValues(0, 1)
        bar:SetValue(0)
        bar:Hide()
        el.bar = bar
        el.text = newText(el, "CENTER")
        el.text:Hide()
        return el
    end,
    style = function(P, el, inst)
        local bar = el.bar
        local r, g, b = D.color("info")
        onBar(P, el)
        bar:SetStatusBarTexture(D.tex[ns.Theme.barTexture] or D.tex.BarSoft)
        bar:SetStatusBarColor(r, g, b, ABSORB_ALPHA)
        NP.Cut(P, bar:GetStatusBarTexture())
        bar:SetValue(0)
        bar:Hide()
        el.text:SetText("")
        el.text:Hide()
        el.zStyle = inst.options.absorbStyle
        D.font(el.text, "number", "tiny", "theme")
        el:Show()
    end,
    -- the bar hears the events of all its sections: this one takes its own
    update = function(P, el, _, event)
        if event == nil or event == "UNIT_ABSORB_AMOUNT_CHANGED" or event == "UNIT_MAXHEALTH" then
            absorbUpdate(P, el)
        end
    end,
    -- nothing of the old unit stays
    unbind = function(_, el)
        wipeAbsorb(el)
    end,
    clear = function(_, el)
        wipeAbsorb(el)
        el:Hide()
    end,
    preview = function(_, el, _, sample)
        local amount = sample and sample.absorb
        if not number(amount) then
            el.bar:Hide()
            el.text:Hide()
            return
        end
        if el.zStyle == "text" then
            el.bar:Hide()
            el.text:SetText(short(amount))
            el.text:SetAlpha(1)
            el.text:Show()
            return
        end
        el.text:Hide()
        el.bar:SetMinMaxValues(0, number(sample.healthMax) and sample.healthMax or 100)
        el.bar:SetValue(amount)
        el.bar:Show()
    end,
})

-- The veil has the alpha `rangeStrength` while the unit is out of range and none inside. Like the group frames: a plain "not
-- checked" keeps the veil away, a secret answer goes to SetAlphaFromBoolean. The plate itself is never faded.
local function strengthOf(inst)
    return ALPHA_OFF + (ALPHA_ON - ALPHA_OFF) * inst.options.rangeStrength
end

local function rangeUpdate(P, el, inst)
    local fn = UnitInRange
    if type(fn) ~= "function" then
        el:SetAlpha(ALPHA_OFF)
        return
    end
    local inRange, checked = fn(P.unit)
    local out = strengthOf(inst)
    if not secret(checked) and checked == false then
        el:SetAlpha(ALPHA_OFF)
    elseif secret(inRange) then
        if C.has.alphaFromBoolean then
            el:SetAlphaFromBoolean(inRange, ALPHA_OFF, out)
        else
            el:SetAlpha(ALPHA_OFF)
        end
    elseif inRange == false then
        el:SetAlpha(out)
    else
        el:SetAlpha(ALPHA_OFF)
    end
end

NP.BarParts.Register("range", {
    switch = "range",
    minDetail = 1, -- the old kind was drawn at every detail
    own = { UNIT_IN_RANGE_UPDATE = true },
    events = function()
        return RANGE_EVENTS
    end,
    make = function(P)
        local el = newFrame(P, LEVEL_VEIL)
        local veil = el:CreateTexture(nil, "OVERLAY")
        veil:SetAllPoints(el)
        veil:SetColorTexture(D.color("black"))
        el.veil = veil
        el:SetAlpha(ALPHA_OFF)
        -- what the shared ticker calls (it knows no event: the pass is a full update)
        el.zKey, el.zUpdate = RANGE_KEY, rangeUpdate
        return el
    end,
    style = function(P, el, inst)
        onBar(P, el)
        NP.Cut(P, el.veil)
        el.zInst = inst
        el.veil:SetColorTexture(D.color("black"))
        el:SetAlpha(ALPHA_OFF)
        el:Show()
    end,
    update = function(P, el, inst, event)
        if event == nil or event == "UNIT_IN_RANGE_UPDATE" then
            rangeUpdate(P, el, inst)
        end
    end,
    bind = function(P, el, inst)
        el.zInst = inst
        startTick(el, P)
    end,
    unbind = function(_, el)
        stopTick(el)
        el:SetAlpha(ALPHA_OFF)
    end,
    clear = function(_, el)
        stopTick(el)
        el:SetAlpha(ALPHA_OFF)
        el:Hide()
    end,
    preview = function(_, el, inst, sample)
        el:SetAlpha((sample and sample.inRange == false) and strengthOf(inst) or ALPHA_OFF)
    end,
})

-- The registration helper and the small element builders, for the other widget files (Widgets/Status.lua): one copy of them.
NP.Kit = {
    define = define, yes = yes, newFrame = newFrame, newText = newText, newIcon = newIcon, styleText = styleText, tone = tone,
    SIZES = SIZES, JUSTIFY = JUSTIFY, LEVEL_MARK = LEVEL_MARK,
}
