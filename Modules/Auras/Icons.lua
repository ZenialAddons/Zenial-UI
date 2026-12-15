local ADDON, ns = ...

local C, D, Auras, Pixel = ns.C, ns.D, ns.Auras, ns.Pixel

local px = Pixel.px
local type, tostring = type, tostring
local GetTime = GetTime

-- One aura icon of the own-icons path (path B), plus the helpers around it: the dispel colour curve, tooltips,
-- cancelling and the plain preview fill. Everything the client hands over about an aura is treated as secret:
-- it only goes to sinks (SetTexture, SetText, SetCooldownFromDurationObject, SetVertexColor) and is never read.

local READ, COLOR, TIP, CANCEL, BINDING = "auras.read", "auras.dispelColor", "auras.tooltip", "auras.cancel",
    "auras.binding"
local FORMAT = "auras.timeFormat"

-- Time formatter -------------------------------------------------------------------------------------------------

-- The client's default aura formatter writes the localized unit ("50 min" in German), which is wider than a small
-- icon. This one writes "45" below a minute, then "9m", "1h", "2d": at most three characters in every language.
-- Numeric rule formatter: C_StringUtil.CreateNumericRuleFormatter (NumericRuleFormatterSharedDocumentation.lua).
local function ruleFormatter()
    local make = type(C_StringUtil) == "table" and C_StringUtil.CreateNumericRuleFormatter
    if type(make) ~= "function" then
        return nil
    end
    local rounding = type(Enum) == "table" and type(Enum.NumericRuleFormatRounding) == "table"
        and Enum.NumericRuleFormatRounding.Down or 2
    local function unit(threshold, format, divisor)
        return { threshold = threshold, format = format, rounding = rounding, step = 1,
            components = { { div = divisor, step = 1, rounding = rounding } } }
    end
    local formatter = make()
    formatter:SetBreakpoints({
        { threshold = 0, step = 1, rounding = rounding, format = "%d" },
        unit(60, "%dm", 60),
        unit(3600, "%dh", 3600),
        unit(86400, "%dd", 86400),
    })
    return formatter
end

-- Fallback: the client's seconds formatter with one-letter units and without the space, a locale may still
-- write more than one letter.
local function secondsFormatter()
    local make = type(C_StringUtil) == "table" and C_StringUtil.CreateSecondsFormatter
    local enum = type(Enum) == "table" and Enum
    if type(make) ~= "function" or not enum or type(enum.SecondsFormatterAbbreviation) ~= "table" then
        return nil
    end
    local formatter = make()
    formatter:SetDefaultAbbreviation(enum.SecondsFormatterAbbreviation.OneLetter)
    if type(enum.SecondsFormatterIntervalWhitespace) == "table" then
        formatter:SetStripIntervalWhitespace(enum.SecondsFormatterIntervalWhitespace.StripIgnoreLocale)
    end
    if type(enum.SecondsFormatterRounding) == "table" then
        formatter:SetRounding(enum.SecondsFormatterRounding.Truncate)
    end
    formatter:SetDesiredUnitCount(1)
    return formatter
end

local formatter, formatterBuilt

-- The short time formatter, built once; nil when the client offers neither kind (the client's default text stays).
function Auras.TimeFormatter()
    if not formatterBuilt then
        formatterBuilt = true
        formatter = C.guard(FORMAT, ruleFormatter) or C.guard(FORMAT, secondsFormatter)
    end
    return formatter
end

-- Options of SetDurationText (container path).
function Auras.TimeTextOptions()
    local f = Auras.TimeFormatter()
    if f then
        return { textFormatter = f }
    end
    return {}
end

-- Dispel colour curve ----------------------------------------------------------------------------------------

-- Dispel type ids as the client numbers them. Enum.SpellDispelType is used when the client has it; the numbers
-- are the Retail ones and unverified for Forever (probe P-03).
local DISPEL_IDS = { None = 0, Magic = 1, Curse = 2, Disease = 3, Poison = 4, Bleed = 11 }
local DISPEL_KEYS = { Magic = "magic", Curse = "curse", Disease = "disease", Poison = "poison", Bleed = "bleed" }

local curve

local function buildCurve()
    local made = C_CurveUtil.CreateColorCurve()
    made:SetType(Enum.LuaCurveType.Step)
    local ids = type(Enum) == "table" and type(Enum.SpellDispelType) == "table" and Enum.SpellDispelType or DISPEL_IDS
    made:AddPoint(ids.None or DISPEL_IDS.None, CreateColor(0, 0, 0, 0))
    for name, key in pairs(DISPEL_KEYS) do
        local r, g, b = D.color(key)
        made:AddPoint(ids[name] or DISPEL_IDS[name], CreateColor(r, g, b, 1))
    end
    return made
end

-- The curve, built on first use; nil when the client cannot build one (the border then stays neutral).
function Auras.DispelCurve()
    if not curve then
        curve = C.guard("auras.curve", buildCurve)
    end
    return curve
end

-- The theme colours changed.
function Auras.InvalidateCurve()
    curve = nil
end

-- The colours per dispel name for the container path (plain RGB, "None" included).
function Auras.DispelColorMap()
    local map = {}
    for name, key in pairs(DISPEL_KEYS) do
        local r, g, b = D.color(key)
        map[name] = { r = r, g = g, b = b }
    end
    local r, g, b = D.color("line")
    map.None = { r = r, g = g, b = b }
    return map
end

-- Expiry display ----------------------------------------------------------------------------------------------------

-- The dark layer over a running aura. Moderate alpha, black: it darkens the artwork without hiding it.
local EXPIRY_ALPHA = 0.55

-- Clock: Cooldown:SetReverse(true). The default swipe is dark at the start and uncovers the icon as time runs out;
-- reversed it is the other way round (the client's own aura cooldowns, CooldownViewer.xml, set reverse="true" for the
-- same reason): a full aura is bright and the dark sector grows with the time that has passed. Verified from the
-- source only (the direction is a render result): see the needs-the-game list.
function Auras.StyleCooldown(cd)
    if cd.SetReverse then
        cd:SetReverse(true)
    end
    if cd.SetDrawSwipe then
        cd:SetDrawSwipe(true)
    end
    if cd.SetSwipeColor then
        cd:SetSwipeColor(0, 0, 0, EXPIRY_ALPHA)
    end
    if cd.SetDrawEdge then
        cd:SetDrawEdge(false)
    end
    if cd.SetHideCountdownNumbers then
        cd:SetHideCountdownNumbers(true)
    end
end

-- Top to bottom: a dark vertical status bar over the icon, driven by the aura's duration object.
--   * ElapsedTime: the value is the share of the duration that has passed (0 at the start, 1 at expiry), so the bar
--     is empty at full duration and full at expiry (the cast bars use the same enum the other way for channels).
--   * VERTICAL orientation fills from the bottom up; reverse fill turns it round, so the dark area GROWS from the top
--     edge downwards and covers the whole icon at expiry.
-- If the game fills the other way, flipping TOP_DOWN_REVERSE is the only change needed.
local TOP_DOWN_REVERSE = true

function Auras.NewExpiryBar(parent)
    local bar = CreateFrame("StatusBar", nil, parent)
    bar:SetFrameLevel(parent:GetFrameLevel())
    bar:SetStatusBarTexture(D.tex.Flat)
    bar:SetStatusBarColor(0, 0, 0, EXPIRY_ALPHA)
    bar:SetOrientation("VERTICAL")
    if bar.SetReverseFill then
        bar:SetReverseFill(TOP_DOWN_REVERSE)
    end
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    bar:Hide()
    return bar
end

-- Options of SetDurationBar (container path); the same values the icon path hands to SetTimerDuration.
function Auras.ExpiryBarOptions()
    local interpolation = type(Enum) == "table" and Enum.StatusBarInterpolation
    local direction = type(Enum) == "table" and Enum.StatusBarTimerDirection
    return { interpolation = interpolation and interpolation.Immediate or 0,
        direction = direction and direction.ElapsedTime or 0 }
end

-- The same values once for the icon path (read only there; the container gets a table of its own per button).
local iconBarOptions
local function barOptionsOnce()
    if not iconBarOptions then
        iconBarOptions = Auras.ExpiryBarOptions()
    end
    return iconBarOptions
end

-- Icon -------------------------------------------------------------------------------------------------------------

-- Time below the icon (outside, centred, in the strip the flow reserves) or inside at the bottom edge; the stack
-- count stays at the bottom right and moves to the top right when the time sits inside.
function Auras.PlaceTexts(icon)
    icon.time:ClearAllPoints()
    icon.count:ClearAllPoints()
    if icon.zuiTimeBelow then
        icon.time:SetPoint("TOP", icon, "BOTTOM", 0, -px(1))
    else
        icon.time:SetPoint("BOTTOM", icon, "BOTTOM", 0, px(2))
    end
    if icon.zuiTimeInside then
        icon.count:SetPoint("TOPRIGHT", icon, "TOPRIGHT", -px(2), -px(2))
    else
        icon.count:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", -px(2), px(2))
    end
end

-- The icon frame of the visual design family (Design/VisualDesigns.lua): the compact plate of the family (edge and inner line in
-- the material, no fill) on a child frame of the icon without a click area. It lies just outside the icon, one level below it,
-- so swipe, count and duration stay above it and nothing of the icon is covered. No view (legacy, raid): the frame goes and
-- nothing is left. Shared with the cooldown icons (Auras.FamilyIconFrame).
function Auras.FamilyIconFrame(icon)
    local VD = ns.VisualDesigns
    local view = VD and VD.ViewFor()
    local spec = view and VD.Style(view, "borderCompact", "normal")
    local frame = icon.zuiFamilyFrame
    if not spec or type(spec.plate) ~= "table" then
        if frame then
            frame.zuiPanel:SetFamilyPlate(nil)
            frame:Hide()
        end
        if view then
            D.FamilyIconFrame(icon) -- a family without a plate keeps the material edge of the icon frame
        end
        return
    end
    if not frame then
        frame = CreateFrame("Frame", nil, icon)
        frame:EnableMouse(false)
        D.panel(frame, { surface = "bg", shadow = false })
        icon.zuiFamilyFrame = frame
    end
    local pad = px(math.max(1, spec.edgeWidth or 1))
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", icon, "TOPLEFT", -pad, pad)
    frame:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", pad, -pad)
    frame:SetFrameLevel(math.max(0, icon:GetFrameLevel() - 1))
    frame.zuiPanel:SetBackgroundAlpha(0)
    frame.zuiPanel:SetFamilyPlate(spec, {})
    frame:Show()
end

local function familyFrame(icon)
    Auras.FamilyIconFrame(icon)
end

local function restyleAux(aux)
    local icon = aux.icon
    familyFrame(icon)
    local t = px(1)
    local ring = icon.dispel
    ring:ClearAllPoints()
    ring:SetPoint("TOPLEFT", icon, "TOPLEFT", -t, t)
    ring:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", t, -t)
    Auras.PlaceTexts(icon)
end

local function setAuraTip(icon)
    GameTooltip:SetUnitAuraByAuraInstanceID(icon.zuiUnit, icon.zuiId)
    return true
end

local function onEnter(self)
    local id = self.zuiId
    -- Verified (TooltipDataHandler.lua, TooltipInfoDocumentation.lua): the aura tooltip accessor takes secret
    -- arguments from untainted code only, so with a secret id there is no tooltip.
    if id == nil or C.secret(id) or not self.zuiUnit then
        return
    end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
    if C.guard(TIP, setAuraTip, self) == nil then
        GameTooltip:Hide()
        return
    end
    GameTooltip:Show()
end

local function onLeave()
    GameTooltip:Hide()
end

local function cancelAura(icon)
    C_UnitAuras.CancelAuraByInstanceID(icon.zuiUnit, icon.zuiId)
    return true
end

local function onMouseUp(self, button)
    if button ~= "RightButton" or not self.zuiCancel then
        return
    end
    local id = self.zuiId
    -- Cancelling is not marked as a protected function (UnitAuraDocumentation.lua) but carries restrictions;
    -- so: out of combat, with a readable id, and guarded.
    if id == nil or C.secret(id) or C.inCombat() or not self.zuiUnit then
        return
    end
    C.guard(CANCEL, cancelAura, self)
end

local function initBinding(icon)
    local make = type(C_DurationUtil) == "table" and C_DurationUtil.CreateDurationTextBinding
    if type(make) ~= "function" then
        return
    end
    local binding = C.guard(BINDING, make)
    if not binding then
        return
    end
    C.guard(BINDING, binding.SetFontString, binding, icon.time)
    local inbound = _G.AuraContainerInbound
    local short = Auras.TimeFormatter()
    if not short and type(inbound) == "table" and type(inbound.GetDefaultAuraDurationFormatter) == "function" then
        short = C.guard(BINDING, inbound.GetDefaultAuraDurationFormatter)
    end
    if short then
        C.guard(BINDING, binding.SetFormatter, binding, short)
    end
    C.guard(BINDING, binding.SetEnabled, binding, false)
    icon.binding = binding
end

function Auras.NewIcon(parent, size)
    local icon = D.icon(parent, size)
    if icon.cd.SetHideCountdownNumbers then
        -- the remaining time is written by the duration text binding, not by the cooldown's own numbers
        icon.cd:SetHideCountdownNumbers(true)
    end
    icon.bar = Auras.NewExpiryBar(icon)
    icon.bar:SetAllPoints(icon.tex)
    local ring = icon:CreateTexture(nil, "BACKGROUND", nil, 2) -- between the lines and the artwork of D.icon
    ring:SetColorTexture(1, 1, 1, 1)
    ring:SetAlpha(0)
    icon.dispel = ring
    icon.time = D.text(icon, "number", "small", "theme")
    icon.time:SetJustifyH("CENTER")
    icon.time:Hide()
    initBinding(icon)
    local aux = { icon = icon }
    icon.zuiAux = aux -- the registry holds its keys weakly: the icon keeps the restyle object alive
    D.register(aux, restyleAux)
    restyleAux(aux)
    icon:SetScript("OnEnter", onEnter)
    icon:SetScript("OnLeave", onLeave)
    icon:SetScript("OnMouseUp", onMouseUp)
    icon:Hide()
    return icon
end

-- Applies the display settings to one icon. `size` is the size of its group.
function Auras.StyleIcon(icon, spec, size)
    icon:SetSize2(size)
    icon.zuiTimeBelow, icon.zuiTimeInside = spec.timeBelow == true, spec.showTime and not spec.timeBelow
    local font = Auras.TimeFont(size)
    D.font(icon.time, "number", font, "theme")
    D.font(icon.count, "number", font, "theme")
    Auras.PlaceTexts(icon)
    if spec.expiry == "clock" then
        Auras.StyleCooldown(icon.cd)
        icon.cd:Show()
    else
        icon.cd:Hide()
    end
    icon.bar:SetShown(spec.expiry == "top")
    if not spec.showStacks then
        icon.count:SetText("")
    end
    local timed = spec.showTime and icon.binding ~= nil
    icon.time:SetShown(timed)
    if icon.binding then
        C.guard(BINDING, icon.binding.SetEnabled, icon.binding, timed)
    end
    if not spec.dispelBorder then
        icon.dispel:SetAlpha(0)
    end
    icon.zuiCancel = spec.cancelable
    icon:EnableMouse(spec.tooltips or spec.cancelable)
    -- the expiry warning: a colour curve on the remaining duration of the time text (Warn.lua)
    if Auras.Warn then
        Auras.Warn.StyleIcon(icon)
    end
end

-- Aura fill (secret-safe) ----------------------------------------------------------------------------------------------

local function applyDispel(icon, unit, id)
    local dispelCurve = Auras.DispelCurve()
    if not dispelCurve then
        return nil
    end
    local color = C_UnitAuras.GetAuraDispelTypeColor(unit, id, dispelCurve)
    if C.secret(color) then
        -- the whole colour is one opaque value: nothing to unpack, the border stays neutral
        return nil
    end
    icon.dispel:SetVertexColor(color:GetRGBA())
    icon.dispel:SetAlpha(1)
    return true
end

-- Fills one icon from one aura record. Runs inside the "auras.read" guard of the display: any error here (a
-- record or id the client refuses to hand over) trips the whole display.
function Auras.FillIcon(icon, unit, aura, spec)
    local id = aura.auraInstanceID
    icon.tex:SetTexture(aura.icon)
    local binding = spec.showTime and icon.binding
    if spec.showDuration or binding then
        local duration = C_UnitAuras.GetAuraDuration(unit, id)
        if spec.expiry == "clock" then
            icon.cd:SetCooldownFromDurationObject(duration, true)
        elseif spec.expiry == "top" then
            local options = barOptionsOnce()
            icon.bar:SetTimerDuration(duration, options.interpolation, options.direction)
        end
        if binding then
            binding:SetDuration(duration)
        end
    end
    if spec.showStacks then
        icon.count:SetText(C_UnitAuras.GetAuraApplicationDisplayCount(unit, id, 2))
    end
    if spec.dispelBorder and C.guard(COLOR, applyDispel, icon, unit, id) == nil then
        icon.dispel:SetAlpha(0)
    end
    icon.zuiId, icon.zuiUnit = id, unit
    return true
end

-- Empties an icon that is about to be hidden: no stale id stays behind.
function Auras.ClearIcon(icon)
    icon.zuiId = nil
    icon:Hide()
end

-- Preview (plain data) ----------------------------------------------------------------------------------------------------

-- item = { icon, duration, count, dispel, harmful, own }, every value plain. Its own code path: no client
-- aura API is involved.
function Auras.FillPreview(icon, item, spec)
    icon.tex:SetTexture(item.icon)
    local duration = type(item.duration) == "number" and item.duration or 0
    if spec.expiry == "clock" and duration > 0 then
        icon.cd:SetCooldown(GetTime(), duration)
    elseif icon.cd.Clear then
        icon.cd:Clear()
    end
    if spec.expiry == "top" then
        -- the preview is a still picture: a third of the time has passed
        icon.bar:SetMinMaxValues(0, 1)
        icon.bar:SetValue(duration > 0 and 0.35 or 0)
    end
    local count = type(item.count) == "number" and item.count or 1
    icon.count:SetText((spec.showStacks and count > 1) and tostring(count) or "")
    -- the duration text binding is for client duration objects; the preview writes its own text
    if icon.binding then
        C.guard(BINDING, icon.binding.SetEnabled, icon.binding, false)
    end
    if spec.showTime and duration > 0 then
        -- the same short form as the formatter writes: "45", "9m", "1h", "2d"
        local text
        if duration >= 86400 then
            text = math.floor(duration / 86400) .. "d"
        elseif duration >= 3600 then
            text = math.floor(duration / 3600) .. "h"
        elseif duration >= 60 then
            text = math.floor(duration / 60) .. "m"
        else
            text = tostring(math.floor(duration))
        end
        icon.time:SetText(text)
        if Auras.Warn then
            Auras.Warn.PreviewColor(icon, duration)
        end
        icon.time:Show()
    else
        icon.time:SetText("")
        icon.time:SetShown(false)
    end
    local key = DISPEL_KEYS[item.dispel]
    if spec.dispelBorder and key then
        local r, g, b = D.color(key)
        icon.dispel:SetVertexColor(r, g, b, 1)
        icon.dispel:SetAlpha(1)
    else
        icon.dispel:SetAlpha(0)
    end
    icon.zuiId = nil
    icon:Show()
end

-- Back from the preview: the next real fill sets the time binding again.
function Auras.EndPreview(icon, spec)
    icon.time:SetText("")
    if Auras.Warn then
        Auras.Warn.PreviewColor(icon, nil)
    end
    icon.time:SetShown(spec.showTime and icon.binding ~= nil)
    if icon.binding then
        C.guard(BINDING, icon.binding.SetEnabled, icon.binding, spec.showTime)
    end
end

Auras.KEYS = { READ = READ, COLOR = COLOR }
