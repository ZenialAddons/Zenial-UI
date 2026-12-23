local ADDON, ns = ...

local C, D, DB, Auras = ns.C, ns.D, ns.DB, ns.Auras

local type, pcall = type, pcall
local min = math.min

-- Auras: expiry warning (N-05, NOTIFICATIONS-PLAN.md). Missing buffs and weapon enchantments are the reminder module's
-- (Modules/Reminders, REMINDERS-PLAN.md); this file does not depend on it.
--
-- The remaining-time text of an aura icon turns the theme's warning colour at or below
-- notify.expireAt seconds and the danger colour for the last seconds. Nothing in Lua compares a remaining time: the
-- client's duration text binding evaluates a colour curve on the remaining duration itself, also in combat and for
-- secret auras (DurationTextBinding:SetTextColorCurve(curve, property) of Blizzard_APIDocumentationGenerated/
-- DurationTextBindingObjectAPIDocumentation.lua:305; on the container path the same through the textColor option of
-- SetDurationText, AuraContainerUtilDocumentation.lua:328 and Blizzard_CustomAuraButton.lua:205). The API offers no
-- animation or alpha that follows a remaining time (the pandemic animations follow the refresh window, not a
-- threshold), so the colour is the whole warning; there is no pulse and no per-frame work.

local Warn = {}
Auras.Warn = Warn

local KEY_CURVE, KEY_EXPIRY = "auras.warn.curve", "auras.warn.expiry"

-- Quiet failures --------------------------------------------------------------------------------------------------------

local logged = {}

-- At most three logged failures per key; never a breaker (the objects belong to the client).
local function noteFailure(key, err)
    logged[key] = (logged[key] or 0) + 1
    if logged[key] <= 3 then
        C.LogFailure(key, err)
    end
end

-- Expiry colours -----------------------------------------------------------------------------------------------------------

local DEFAULT_AT, DANGER_MAX = 5, 3
-- The step curve changes its value AT a point, so a point sits a hair above the threshold: "at or below" warns.
local EPS, FAR = 0.001, 31536000

-- The warning threshold in seconds (Advanced setting notify.expireAt).
function Warn.ExpireAt()
    local profile = DB.profile
    local value = profile and profile.notify and profile.notify.expireAt
    if type(value) ~= "number" or value ~= value or value < 1 then
        return DEFAULT_AT
    end
    return value
end

-- The remaining time below which the danger colour shows instead of the warning colour.
function Warn.DangerAt()
    return min(DANGER_MAX, Warn.ExpireAt() / 2)
end

-- Does the warning apply: all settings levels (notify.enabled, notify.auras.mode) are in
-- Notify.On. False once the client refused the colour curve (the feature then stays off for the session).
function Warn.Active()
    local Notify = ns.Notify
    if Warn.broken or type(Notify) ~= "table" or type(Notify.On) ~= "function" then
        return false
    end
    return Notify.On("expire") == true
end

-- The colour (r, g, b) the time text has at `seconds` remaining; nil = the normal text colour. The plain model of the
-- curve below, used where the remaining time is a plain number (the settings preview).
function Warn.ColorFor(seconds)
    if type(seconds) ~= "number" or not Warn.Active() then
        return nil
    end
    if seconds <= Warn.DangerAt() then
        return D.color("danger")
    elseif seconds <= Warn.ExpireAt() then
        return D.color("warning")
    end
    return nil
end

local curves, signature = {}, nil

-- A stepped colour curve over the remaining duration: danger, then warning, then the normal text colour. flat = only the
-- normal colour (undoes a warning that was applied before).
local function build(flat)
    local make = type(C_CurveUtil) == "table" and C_CurveUtil.CreateColorCurve
    if type(make) ~= "function" or type(Enum) ~= "table" or type(Enum.LuaCurveType) ~= "table" then
        return nil
    end
    local curve = make()
    curve:SetType(Enum.LuaCurveType.Step)
    local tr, tg, tb = D.color("text")
    local normal = CreateColor(tr, tg, tb, 1)
    if flat then
        curve:AddPoint(0, normal)
    else
        local wr, wg, wb = D.color("warning")
        local dr, dg, db = D.color("danger")
        curve:AddPoint(0, CreateColor(dr, dg, db, 1))
        curve:AddPoint(Warn.DangerAt() + EPS, CreateColor(wr, wg, wb, 1))
        curve:AddPoint(Warn.ExpireAt() + EPS, normal)
    end
    curve:AddPoint(FAR, normal)
    return curve
end

local function currentSignature()
    local parts = { Warn.ExpireAt() }
    for _, key in ipairs({ "text", "warning", "danger" }) do
        local r, g, b = D.color(key)
        parts[#parts + 1] = r + g * 7 + b * 49
    end
    return table.concat(parts, ":")
end

-- The curve for the current thresholds and theme colours, rebuilt when they change; nil when the client has none.
function Warn.Curve(flat)
    local sig = currentSignature()
    if sig ~= signature then
        signature = sig
        curves[1], curves[2] = nil, nil
    end
    local slot = flat and 2 or 1
    if not curves[slot] then
        -- client calls: a failure is logged (three times at most) and tried again at the next styling, never a breaker
        local ok, made = pcall(build, flat == true)
        if ok then
            curves[slot] = made
        else
            noteFailure(KEY_CURVE, made)
        end
    end
    return curves[slot]
end

local function property()
    local enum = type(Enum) == "table" and Enum.DurationTextBindingProperty
    return type(enum) == "table" and enum.RemainingDuration or nil
end

-- The colour curve of one text: warning curve when active, the flat curve when a warning was applied before, else nil.
-- Returns the textColor option table ({ curve, property }) and whether a warning (not the flat one) is meant.
local function colorOption(warned)
    local prop = property()
    if prop == nil or Warn.broken then
        return nil
    end
    local on = Warn.Active()
    if not on and not warned then
        return nil
    end
    local curve = Warn.Curve(not on)
    if not curve then
        return nil
    end
    return { curve = curve, property = prop }
end

-- Container path: SetDurationText of one button with the colour curve added. `parts` is the module's record of the
-- button (parts.warned = a colour curve was handed over before). Runs inside the creation callback or when the button may
-- be touched. A failure of the call WITH the curve and success WITHOUT it is the curve's fault: it is logged and the
-- feature stays off. A failure of both is the button's (it refused addon code) and goes on as before.
function Warn.SetDurationText(btn, fontString, options, parts)
    local textColor = colorOption(parts.warned)
    if not textColor then
        return btn:SetDurationText(fontString, options)
    end
    options.textColor = textColor
    local ok, err = pcall(btn.SetDurationText, btn, fontString, options)
    if ok then
        parts.warned = true
        return
    end
    options.textColor = nil
    local ok2, err2 = pcall(btn.SetDurationText, btn, fontString, options)
    if not ok2 then
        error(err2, 0)
    end
    Warn.broken = true
    noteFailure(KEY_EXPIRY, err)
end

-- Own icon path: the same curve on the icon's own duration text binding. Called from Auras.StyleIcon.
function Warn.StyleIcon(icon)
    local binding = icon.binding
    if not binding then
        return
    end
    -- the binding is our own: switching off clears the curve instead of handing over a flat one
    local textColor = Warn.Active() and colorOption(false) or nil
    if textColor then
        local set = binding.SetTextColorCurve
        if type(set) ~= "function" then
            Warn.broken = true -- this client's binding has no colour curve: the warning stays off, quietly
        else
            local ok, err = pcall(set, binding, textColor.curve, textColor.property)
            if ok then
                icon.zuiWarned = true
            else
                Warn.broken = true
                noteFailure(KEY_EXPIRY, err)
            end
        end
    end
    if not textColor and icon.zuiWarned and not Warn.broken then
        local clear = binding.ClearTextColorCurve
        local ok, err = pcall(clear, binding)
        if not ok then
            noteFailure(KEY_EXPIRY, err)
        end
        icon.zuiWarned = nil
        icon.time:SetTextColor(D.color("text"))
    end
end

-- Settings preview (plain remaining time): the time text in the colour the curve gives at `seconds`.
function Warn.PreviewColor(icon, seconds)
    local r, g, b = Warn.ColorFor(seconds)
    if r then
        icon.time:SetTextColor(r, g, b)
    else
        icon.time:SetTextColor(D.color("text"))
    end
end

-- Settings -----------------------------------------------------------------------------------------------------------------

-- A setting that changes the expiry look: every display is styled again (waits while auras are restricted).
local function onSetting(_, path)
    if path == "notify.expireAt" or path == "notify.enabled" or path == "notify.auras.mode" then
        Auras.RestyleAll()
    end
end

-- Called by the module's OnEnable (the message handler belongs to the module through its id).
function Warn.Enable(m)
    m:On("ZUI_SETTING_CHANGED", onSetting)
end
