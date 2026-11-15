local ADDON, ns = ...

local C, E, CD = ns.C, ns.E, ns.CD

local type, pairs = type, pairs

-- Cooldowns: early reset, ready and charge notifications (N-02), hung into the module's one pass over a cooldown event.
--
-- What it may read: SpellCooldownInfo.isActive / isOnGCD and SpellChargeInfo.maxCharges / isActive are documented
-- NeverSecret; startTime, duration and currentCharges are secret in combat and never compared or calculated with. The
-- only time base is the addon's own clock (GetTime) and the cast of the player, which is readable.
--
--   state per tracked spell     { active, t0 = own clock at the cast that started the cooldown, ... }
--   arming                      an own cast, then the next pass sees the cooldown active and not on the global cooldown:
--                               t0 is the cast time. A cooldown nobody here started (login, reload, effects of other
--                               spells) is seen but never armed.
--   duration                    plain reading (not secret): the exact value. Otherwise the own-clock time between the cast
--                               and the end of an armed cooldown is an observation; the learned duration is the largest one.
--                               Below MIN_LEARN seconds nothing is learned (global cooldown, spam abilities).
--   reset                       an armed cooldown ends before 85 % of the learned duration minus one second: early reset.
--                               Without a learned duration there is no reset notification. An end within two seconds of
--                               the cast is the global cooldown: no reset, no lesson. A second early end at the same
--                               time as the previous one (within 0.7 s) is the real duration: adopted, not reported.
--   charges                     a spell with maxCharges > 1 that stops recharging is "ready"; one gained charge is only
--                               reported when it can be attributed without numbers.
--
-- Nothing here raises into the pass and nothing switches the module off.

local A = {}
CD.Alerts = A

local MIN_LEARN = CD.Watch.MIN_LEARN
local ARM_WINDOW = 1.5          -- an own cast arms a cooldown that shows up within this time
local LATE_ARM = 0.5            -- a cast that arrives this late after the cooldown was first seen still arms it
local MAX_CANDIDATES = 8        -- unwatched spells followed at a time to find out whether they have a real cooldown
local RESET_FACTOR, RESET_MARGIN = 0.85, 1.0
local MIN_ELAPSED = 2.0         -- an end sooner after the cast cannot be told from the global cooldown
local SAME_END = 0.7            -- two early ends this close are the real duration
local SILENT_SECONDS = 1.5      -- the ready effect after a reported reset stays quiet this long
local CHARGE_CAST_GAP = 0.5     -- no own cast this long before a gained charge
local CHARGE_REPEAT = 2         -- one gained charge per spell in this time
local TICK = 0.5                -- ends of armed cooldowns are looked at this often (the client may not announce them)
local KEY_TICK = "zui_cooldowns_alerts"

local states = {}               -- spell id -> state of a tracked spell
local casts = {}                -- spell id -> own clock of the last own cast
local rejected = {}             -- spell id -> cast time that is neither watched nor a candidate
local early = {}                -- spell id -> elapsed seconds of the last early end
local resetAt = {}              -- spell id -> own clock of the last reported reset
local chargeAt = {}             -- spell id -> own clock of the last reported charge
local candidates = 0
local lastCast = -1000
local chargeEvent = false
local dirty = true
local on = false
local ticking = false

-- readers, one function each so nothing is allocated per call ---------------------------------------------------------------

local function getInfo(id)
    return C_Spell.GetSpellCooldown(id)
end

local function getCharges(id)
    return C_Spell.GetSpellCharges(id)
end

local function plainBool(v)
    if C.secret(v) or type(v) ~= "boolean" then
        return nil
    end
    return v
end

-- Notifications ----------------------------------------------------------------------------------------------------------

function CD.ResetRecent(id)
    local at = resetAt[id]
    return at ~= nil and GetTime() - at <= SILENT_SECONDS
end

-- An early reset: the spell appears in the alert row. When the row cannot show it (off, full of procs) the icon in a
-- group takes it, and without any icon only the sound plays. Never more than one of them.
local function reportReset(id)
    if not CD.NotifyOn("reset", id) then
        return
    end
    resetAt[id] = GetTime()
    local icon = (CD.Hint and CD.Hint(id, "reset")) or CD.ShownIcon(id)
    CD.NotifyFire("reset", icon, id, false)
end

-- One gained charge: on the icon in a group, otherwise in the alert row.
local function reportCharge(id)
    if not CD.NotifyOn("charge", id) then
        return
    end
    local icon = CD.ShownIcon(id) or (CD.Hint and CD.Hint(id, "charge"))
    if icon then
        chargeAt[id] = GetTime()
        CD.NotifyFire("charge", icon, id, false)
    end
end

-- Learning -------------------------------------------------------------------------------------------------------------------

-- A plain (not secret) reading holds the exact duration of the running cooldown.
local function learnPlain(id, info)
    local d = info.duration
    if C.secret(d) or type(d) ~= "number" then
        return
    end
    if d >= MIN_LEARN then
        CD.Watch.SetLearned(id, d, true)
    end
end

-- An armed cooldown ended: an early reset or an observation of the real duration.
local function ended(id, st, now)
    local t0 = st.t0
    if not t0 then
        return
    end
    local elapsed = now - t0
    if elapsed < MIN_ELAPSED then
        return
    end
    local learned = CD.Watch.Learned(id)
    if learned and elapsed < learned * RESET_FACTOR - RESET_MARGIN then
        local prev = early[id]
        if prev and elapsed - prev <= SAME_END and prev - elapsed <= SAME_END then
            -- the learned duration was too long (a talent shortened the cooldown): this is the real one
            early[id] = nil
            CD.Watch.SetLearned(id, elapsed, true)
        else
            early[id] = elapsed
            reportReset(id)
        end
    else
        early[id] = nil
        if elapsed >= MIN_LEARN then
            CD.Watch.SetLearned(id, elapsed, false)
        end
    end
end

-- Tracking ---------------------------------------------------------------------------------------------------------------------

local function drop(id, st)
    if st.cand then
        candidates = candidates - 1
    end
    states[id] = nil
end

local armed = 0

local function poll(id, st, now)
    local active
    local info = CD.Safe(CD.KEY_ALERTS, getInfo, id)
    if type(info) == "table" then
        active = plainBool(info.isActive)
        -- the global cooldown is no cooldown (isOnGCD is only reliable around SPELL_UPDATE_COOLDOWN, as in the icons)
        if active and plainBool(info.isOnGCD) == true then
            active = false
        end
    end
    if active == nil then
        drop(id, st)
        return
    end
    if active then
        local at = casts[id]
        if not st.active then
            st.active, st.seenAt, st.t0, st.plain = true, now, nil, false
            if at and now - at <= ARM_WINDOW then
                st.t0 = at
                casts[id] = nil
            end
        elseif not st.t0 and at and at >= st.seenAt - 0.05 and at - st.seenAt <= LATE_ARM then
            st.t0 = at
            casts[id] = nil
        end
        if not st.plain and (st.t0 or not st.cand) then
            st.plain = true
            learnPlain(id, info)
        end
        if st.t0 then
            armed = armed + 1
        end
    else
        if st.active then
            ended(id, st, now)
        end
        drop(id, st)
    end
end

local recharging, rechargingId, rechargingWas = 0, nil, nil

local function pollCharges(id, st)
    local ch = CD.Safe(CD.KEY_ALERTS, getCharges, id)
    if type(ch) ~= "table" then
        return
    end
    local max = ch.maxCharges
    if C.secret(max) or type(max) ~= "number" or max <= 1 then
        st.charges = nil
        return
    end
    local now = plainBool(ch.isActive)
    if now == nil then
        return
    end
    local was = st.recharging
    st.recharging = now
    if was == true and not now then
        CD.ReadyForSpell(id)
    end
    if now then
        recharging, rechargingId, rechargingWas = recharging + 1, id, was
    end
end

local function newState(cand)
    return { active = false, cand = cand }
end

-- The watched spells that have charges: found once per change of the watch list.
local function scanCharges()
    dirty = false
    for _, st in pairs(states) do
        st.charges = nil
    end
    local ids = CD.Watch.Ids()
    for i = 1, #ids do
        local id = ids[i]
        local ch = CD.Safe(CD.KEY_ALERTS, getCharges, id)
        if type(ch) == "table" then
            local max = ch.maxCharges
            if not C.secret(max) and type(max) == "number" and max > 1 then
                local st = states[id]
                if not st then
                    st = newState(false)
                    states[id] = st
                end
                st.charges = true
                st.recharging = plainBool(ch.isActive)
            end
        end
    end
end

local function adopt(now)
    for id, at in pairs(casts) do
        if now - at > ARM_WINDOW then
            casts[id], rejected[id] = nil, nil
        elseif not states[id] and rejected[id] ~= at then
            if CD.Watch.Has(id) then
                states[id] = newState(false)
            elseif candidates < MAX_CANDIDATES and CD.Known(id) then
                states[id] = newState(true)
                candidates = candidates + 1
            else
                rejected[id] = at
            end
        end
    end
end

local function tick()
    A.Pass()
end

local function ticker()
    if armed > 0 and not ticking then
        ticking = true
        E.Every(KEY_TICK, TICK, tick)
    elseif armed == 0 and ticking then
        ticking = false
        E.Cancel(KEY_TICK)
    end
end

local function run()
    local now = GetTime()
    local event = chargeEvent
    chargeEvent = false
    if dirty then
        scanCharges()
    end
    adopt(now)
    armed, recharging, rechargingId, rechargingWas = 0, 0, nil, nil
    for id, st in pairs(states) do
        if st.charges then
            pollCharges(id, st)
        else
            poll(id, st, now)
        end
    end
    -- a charge came back while the spell goes on recharging: the only spell that does, no own cast just before, and the
    -- event of the client that says charges changed
    if event and recharging == 1 and rechargingWas == true and now - lastCast > CHARGE_CAST_GAP
        and now - (chargeAt[rechargingId] or -1000) > CHARGE_REPEAT then
        reportCharge(rechargingId)
    end
    ticker()
end

-- The pass: called first in the module's pass over a cooldown event, so a reset is known when the icon reports ready.
function A.Pass()
    if on then
        CD.Safe(CD.KEY_ALERTS, run)
    end
end
CD.AlertsPass = A.Pass

-- Inputs -----------------------------------------------------------------------------------------------------------------------

-- UNIT_SPELLCAST_SUCCEEDED for the player: (frame, event, unit, castGUID, spellID).
function CD.AlertsCast(_, _, unit, _, spellID)
    if not on or C.secret(unit) or unit ~= "player" or C.secret(spellID) or not CD.ValidId(spellID) then
        return
    end
    local now = GetTime()
    casts[spellID] = now
    lastCast = now
end

-- SPELL_UPDATE_CHARGES arrived.
function CD.AlertsChargeEvent()
    chargeEvent = true
end

-- The watch list or the spells changed: the charge spells are looked up again in the next pass.
function CD.AlertsDirty()
    dirty = true
end

local function wipe(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

-- Forgets everything that was running (entering the world: cooldowns may have been reset there).
function CD.AlertsReset()
    wipe(states)
    wipe(casts)
    wipe(rejected)
    wipe(early)
    candidates, chargeEvent, dirty, armed = 0, false, true, 0
    ticker()
end

function CD.AlertsStart()
    on = true
    CD.AlertsReset()
end

function CD.AlertsStop()
    on = false
    CD.AlertsReset()
    wipe(resetAt)
    wipe(chargeAt)
end
