local ADDON, ns = ...

local C, D, E, DB, Auras = ns.C, ns.D, ns.E, ns.DB, ns.Auras

local type, pairs, pcall, next, tostring = type, pairs, pcall, next, tostring
local GetTime = GetTime
local min = math.min

-- Auras: expiry warning and missing buffs (N-05, NOTIFICATIONS-PLAN.md).
--
-- 1. Expiry warning: the remaining-time text of an aura icon turns the theme's warning colour at or below
--    notify.expireAt seconds and the danger colour for the last seconds. Nothing in Lua compares a remaining time: the
--    client's duration text binding evaluates a colour curve on the remaining duration itself, also in combat and for
--    secret auras (DurationTextBinding:SetTextColorCurve(curve, property) of Blizzard_APIDocumentationGenerated/
--    DurationTextBindingObjectAPIDocumentation.lua:305; on the container path the same through the textColor option of
--    SetDurationText, AuraContainerUtilDocumentation.lua:328 and Blizzard_CustomAuraButton.lua:205). The API offers no
--    animation or alpha that follows a remaining time (the pandemic animations follow the refresh window, not a
--    threshold), so the colour is the whole warning; there is no pulse and no per-frame work.
-- 2. Missing long-term buffs, out of combat only: the addon learns which long self-buffs the player casts and
--    reminds in the alert row of the cooldown module when one is missing.

local Warn = {}
Auras.Warn = Warn

local KEY_CURVE, KEY_EXPIRY, KEY_READ, KEY_HINT = "auras.warn.curve", "auras.warn.expiry", "auras.warn.read",
    "auras.warn.hint"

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

-- Does the warning apply: all four settings levels (notify.enabled, notify.auras.mode, notify.kinds.expire.on) are in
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

-- Missing long-term buffs ------------------------------------------------------------------------------------------------

local KIND = "missing"
local MAX_LEARNED = 12
local MIN_DURATION = 300 -- seconds: a long-term buff has a finite duration of at least five minutes (forms, stances, stealth and mounts last "forever" and are no reminders)
local LEARN_WINDOW = 1 -- seconds after the cast in which its aura must show up
local CHECK_GAP = 0.5 -- at most one check per half second
local TICK = "zui_warn_check"
local EVENTS = { "UNIT_AURA", "UNIT_SPELLCAST_SUCCEEDED" }

local module, frame
local running = false
local pending = {} -- spellID -> time until which an own cast waits for its aura
local held = {} -- spellID -> true: the alert row shows it
local fired = {} -- spellID -> true: the message of this missing period was sent
local lastCheck, timerOn = -1000, false

local function classToken()
    local ok, _, class = pcall(UnitClass, "player")
    class = ok and C.plain(class) or nil
    if type(class) ~= "string" or class == "" then
        class = ns.Situation and ns.Situation.class
    end
    if type(class) == "string" and class ~= "" then
        return class
    end
end

-- The learned buffs of a class: DB.global.notify.buffs[class] = { [spellID] = true } (account wide); nil when none.
local function learned(class, create)
    local g = DB.global
    if type(g) ~= "table" or not class then
        return nil
    end
    local notify = g.notify
    if type(notify) ~= "table" then
        if not create then
            return nil
        end
        notify = {}
        g.notify = notify
    end
    local all = notify.buffs
    if type(all) ~= "table" then
        if not create then
            return nil
        end
        all = {}
        notify.buffs = all
    end
    local list = all[class]
    if type(list) ~= "table" and create then
        list = {}
        all[class] = list
    end
    return list
end

-- Is it fine to read and judge the player's auras: out of combat, auras not secret.
local function readable()
    return not C.fighting() and not C.inCombat() and not Auras.Restricted()
end

-- The player's auras of a filter; nil when the client has no reader or it raised (logged three times at most).
local function helpful(filter)
    local get = type(C_UnitAuras) == "table" and C_UnitAuras.GetUnitAuras
    if type(get) ~= "function" then
        return nil
    end
    local ok, auras = pcall(get, "player", filter)
    if not ok then
        noteFailure(KEY_READ, auras)
        return nil
    end
    return auras
end

local function plainNumber(v)
    v = C.plain(v)
    return type(v) == "number" and v or nil
end

local function fieldOf(record, key)
    return record[key]
end

-- One field of an aura record as a plain number; nil when the record raises or the value is secret.
local function numberField(record, key)
    local ok, value = pcall(fieldOf, record, key)
    if not ok then
        return nil
    end
    return plainNumber(value)
end

-- Learning: an own cast whose aura (same spell id, cast by the player) lasts at least five minutes or forever.
local function learn(class, id)
    local list = learned(class, true)
    if not list or list[id] then
        return
    end
    local n = 0
    for _ in pairs(list) do
        n = n + 1
    end
    if n >= MAX_LEARNED then
        return
    end
    list[id] = true
    E.Fire("ZUI_WARN_BUFFS_CHANGED")
end

local function learnPass()
    local now = GetTime()
    for id, untilTime in pairs(pending) do
        if untilTime < now then
            pending[id] = nil
        end
    end
    if next(pending) == nil then
        return
    end
    local auras = helpful("HELPFUL|PLAYER")
    if type(auras) ~= "table" then
        return
    end
    local class = classToken()
    if not class then
        return
    end
    for i = 1, #auras do
        local aura = auras[i]
        local id = numberField(aura, "spellId")
        if id and pending[id] then
            local duration = numberField(aura, "duration")
            if duration and duration >= MIN_DURATION then
                pending[id] = nil
                learn(class, id)
            end
        end
    end
end

-- Names and icons ------------------------------------------------------------------------------------------------------

local function spellName(id)
    local CD = ns.CD
    if type(CD) == "table" and type(CD.Name) == "function" then
        local ok, name = pcall(CD.Name, id)
        if ok and type(name) == "string" and name ~= "" then
            return name
        end
    end
    return tostring(id)
end

local function spellIcon(id)
    local CD = ns.CD
    if type(CD) == "table" and type(CD.Texture) == "function" then
        local ok, icon = pcall(CD.Texture, id)
        if ok then
            return icon
        end
    end
end

-- The learned buffs of the player's class, sorted by name: { { spellID, name, icon }, ... }.
function Warn.Buffs()
    local out = {}
    local list = learned(classToken(), false)
    if list then
        for id in pairs(list) do
            out[#out + 1] = { spellID = id, name = spellName(id), icon = spellIcon(id) }
        end
        table.sort(out, function(a, b)
            if a.name ~= b.name then
                return a.name < b.name
            end
            return a.spellID < b.spellID
        end)
    end
    return out
end

-- Alert row (cooldown module) ------------------------------------------------------------------------------------------

-- ns.CD.HintHold / HintRelease are looked up at call time; true when the call went through.
local function hint(name, id)
    local CD = ns.CD
    local fn = type(CD) == "table" and CD[name]
    if type(fn) ~= "function" then
        return false
    end
    local ok, result = pcall(fn, id, KIND)
    if not ok then
        noteFailure(KEY_HINT, result)
        return false
    end
    return result == true
end

local function release(id)
    if held[id] then
        held[id] = nil
        hint("HintRelease", id)
    end
end

local function releaseAll()
    for id in pairs(held) do
        held[id] = nil
        hint("HintRelease", id)
    end
    for id in pairs(fired) do
        fired[id] = nil
    end
end

-- Checking ---------------------------------------------------------------------------------------------------------------

local function known(id)
    local CD = ns.CD
    return type(CD) == "table" and type(CD.Known) == "function" and CD.Known(id) == true
end

local function playerFine()
    local ok, dead = pcall(UnitIsDeadOrGhost, "player")
    if not ok or C.plain(dead) ~= false then
        return false
    end
    if type(IsResting) == "function" and IsResting() == true then
        return false
    end
    if type(UnitOnTaxi) == "function" and UnitOnTaxi("player") == true then
        return false
    end
    return true
end

local present = {}

local function sayMissing(id)
    if held[id] then
        return
    end
    -- only an accepted request counts: otherwise the next check tries again, without a message
    if not hint("HintHold", id) then
        return
    end
    held[id] = true
    if not fired[id] then
        fired[id] = true
        local Notify = ns.Notify
        if type(Notify) == "table" and type(Notify.Fire) == "function" then
            pcall(Notify.Fire, KIND, nil, { spellID = id })
        end
    end
end

local function check()
    lastCheck = GetTime()
    local Notify = ns.Notify
    local list = learned(classToken(), false)
    if not (running and type(Notify) == "table" and type(Notify.On) == "function") or not list
        or not readable() or not playerFine() then
        releaseAll()
        return
    end
    local auras = helpful("HELPFUL")
    if type(auras) ~= "table" then
        releaseAll()
        return
    end
    -- an aura whose spell id is secret may be any of the learned buffs: then nothing can be judged
    local uncertain = false
    for id in pairs(present) do
        present[id] = nil
    end
    for i = 1, #auras do
        local record = auras[i]
        local id = numberField(record, "spellId")
        if id then
            present[id] = numberField(record, "duration") or true
        else
            uncertain = true
        end
    end
    if uncertain then
        releaseAll()
        return
    end
    for id in pairs(list) do
        if present[id] == 0 then
            -- a permanent aura (form, stance, stealth, mount) was learned by an older version: forgotten
            list[id] = nil
            fired[id] = nil
            release(id)
            E.Fire("ZUI_WARN_BUFFS_CHANGED")
        elseif present[id] then
            fired[id] = nil
            release(id)
        elseif known(id) and Notify.On(KIND, id) then
            sayMissing(id)
        else
            release(id)
        end
    end
    -- a buff that is no longer learned (or no longer wanted) leaves the row
    for id in pairs(held) do
        if not list[id] then
            release(id)
        end
    end
end

local function tickCheck()
    E.Cancel(TICK)
    timerOn = false
    check()
end

-- Bundled: a check at once when the last one is half a second old, else one when it is.
local function request()
    if timerOn then
        return
    end
    local wait = CHECK_GAP - (GetTime() - lastCheck)
    if wait <= 0 then
        check()
        return
    end
    timerOn = true
    E.Every(TICK, wait, tickCheck)
end

-- Events -----------------------------------------------------------------------------------------------------------------

local function onUnit(_, event, _, _, spellID)
    if not running or C.fighting() then
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        spellID = C.plain(spellID)
        if type(spellID) == "number" and readable() then
            pending[spellID] = GetTime() + LEARN_WINDOW
        end
        return
    end
    if not readable() then
        return
    end
    if next(pending) ~= nil then
        learnPass()
    end
    request()
end

local function onCombatStart()
    for id in pairs(pending) do
        pending[id] = nil
    end
    releaseAll()
end

local function onRest()
    if type(IsResting) == "function" and IsResting() == true then
        releaseAll()
    else
        request()
    end
end

local function onDeath()
    releaseAll()
end

local function onChange()
    if running then
        request()
    end
end

local function onWorld()
    releaseAll()
    onChange()
end

-- Starts or stops the work with the module's enabled flag (no OnDisable: the module only asks for a reload).
function Warn.Sync()
    local on = module ~= nil and module.enabled == true
    if on == running then
        return
    end
    running = on
    if on then
        request()
    else
        for id in pairs(pending) do
            pending[id] = nil
        end
        releaseAll()
        E.Cancel(TICK)
        timerOn = false
    end
end

-- A setting that changes the expiry look: every display is styled again (waits while auras are restricted).
local function onSetting(_, path)
    if type(path) ~= "string" then
        return
    end
    if path == "modules.auras.enabled" then
        Warn.Sync()
    elseif path:find("^notify%.") then
        if path == "notify.expireAt" or path == "notify.enabled" or path == "notify.auras.mode"
            or path == "notify.kinds.expire.on" then
            Auras.RestyleAll()
        end
        onChange()
    end
end

local function onProfile()
    Warn.Sync()
    onChange()
end

-- Called by the module's OnEnable (the events belong to the module through its id).
function Warn.Enable(m)
    module = m
    if not frame then
        frame = CreateFrame("Frame")
    end
    E.UnitEvents(frame, m.id, "player", EVENTS, onUnit)
    m:On("PLAYER_REGEN_DISABLED", onCombatStart)
    m:On("PLAYER_REGEN_ENABLED", onChange)
    m:On("ADDON_RESTRICTION_STATE_CHANGED", onChange)
    m:On("PLAYER_ENTERING_WORLD", onWorld)
    m:On("PLAYER_UPDATE_RESTING", onRest)
    m:On("PLAYER_DEAD", onDeath)
    m:On("PLAYER_ALIVE", onChange)
    m:On("PLAYER_UNGHOST", onChange)
    m:On("PLAYER_CONTROL_LOST", onChange)
    m:On("PLAYER_CONTROL_GAINED", onChange)
    m:On("ZUI_SETTING_CHANGED", onSetting)
    m:On("ZUI_PROFILE_CHANGED", onProfile)
    running = false
    Warn.Sync()
end

-- Stops everything the missing-buff reminder started: nothing stays in the alert row.
function Warn.Disable()
    running = false
    for id in pairs(pending) do
        pending[id] = nil
    end
    releaseAll()
    E.Cancel(TICK)
    timerOn = false
    if frame then
        E.ReleaseUnitFrame(frame)
    end
end
