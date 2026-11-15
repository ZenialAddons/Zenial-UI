local ADDON, ns = ...

local C, E, CD = ns.C, ns.E, ns.CD

local type, pairs, abs, max = type, pairs, math.abs, math.max

-- Cooldowns: early reset and ready notifications (N-02), hung into the module's one pass over a cooldown event.
--
-- What it may read: SpellCooldownInfo.isActive / isOnGCD and SpellChargeInfo.maxCharges / isActive are documented
-- NeverSecret; startTime, duration and currentCharges are secret in combat and never compared or calculated with. The
-- only time base is the addon's own clock (GetTime) and the cast of the player, which is readable.
--
--   state per tracked spell     { active, t0 = own clock at the cast that started the cooldown, ... }
--   arming                      an own cast, then the next pass sees the cooldown active and not on the global cooldown:
--                               t0 is the cast time. A cooldown nobody here started (login, reload, effects of other
--                               spells) is seen but never armed. A cast while the cooldown still shows active and its
--                               start is more than two seconds old means the old one ended unseen: it is closed as
--                               unknown (no observation, no report) and a new period starts at the cast.
--   observation                 own-clock time from the arming cast to the end of the cooldown (at least 4 s), or a plain
--                               (not secret) duration reading of at least 4 s. A record keeps the last three. The
--                               duration is CONFIRMED when three exist and the two longest lie within max(5 %, 0.75 s)
--                               of each other; it is their mean.
--   reset                       only with a confirmed duration d: an end e with 2 s <= e < 0.85 d - 1 is short. The first
--                               short end is a reset. A short end right after another short end (without a normal end in
--                               between) is no reset: the duration changed (haste, a new talent, cooldown reduction); the
--                               confirmation goes, the two ends that agree start the next record, one change is counted.
--                               Two changes make the spell variable: no reset reports for it any more.
--   ready                       a spell with charges that stops recharging is ready like any cooldown that ends.
--
-- The records live per character and talent tree (Watch.lua). Nothing here raises into the pass and nothing switches the
-- module off.

local A = {}
CD.Alerts = A

-- Counters for the probe (P-35), plain integers per session, no spell ids: periods armed by an own cast, ends seen, ends
-- closed as unknown by a recast, observations taken, short ends, reports, short ends taken for a changed duration.
local STATS = { armed = 0, ends = 0, unknownEnds = 0, observations = 0, shortEnds = 0, resets = 0, swallowed = 0 }
A.stats = STATS

local MIN_LEARN = CD.Watch.MIN_LEARN
local ARM_WINDOW = 1.5          -- an own cast arms a cooldown that shows up within this time
local MAX_CANDIDATES = 8        -- unwatched spells followed at a time to find out whether they have a real cooldown
local SHORT_FACTOR, SHORT_MARGIN = 0.85, 1.0
local MIN_ELAPSED = 2.0         -- an end sooner after the cast cannot be told from the global cooldown
local SILENT_SECONDS = 1.5      -- the ready effect after a reported reset stays quiet this long
local TICK = 0.5                -- ends of armed cooldowns are looked at this often (the client may not announce them)
local KEY_TICK = "zui_cooldowns_alerts"

local states = {}               -- spell id -> state of a tracked spell
local casts = {}                -- spell id -> own clock of the last own cast
local rejected = {}             -- spell id -> cast time that is neither watched nor a candidate
local resetAt = {}              -- spell id -> own clock of the last reported reset
local shortened = {}            -- spell id -> ends in a row that were shorter than the confirmed duration, but no reset
local candidates = 0
local dirty = true
local on = false
local ticking = false
local armed = 0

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

local function tolerance(x)
    return max(x * 0.05, 0.75)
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
    STATS.resets = STATS.resets + 1
    resetAt[id] = GetTime()
    local icon = (CD.Hint and CD.Hint(id, "reset")) or CD.ShownIcon(id)
    CD.NotifyFire("reset", icon, id, false)
end

-- Records ----------------------------------------------------------------------------------------------------------------------

-- A new observation. isEnd: it comes from the end of a cooldown (that also clears the remembered short end).
local function observe(id, rec, seconds, isEnd)
    local obs = rec.obs
    STATS.observations = STATS.observations + 1
    obs[#obs + 1] = seconds
    while #obs > 3 do
        table.remove(obs, 1)
    end
    if rec.conf and abs(seconds - rec.conf) > tolerance(rec.conf) then
        rec.conf = nil
    end
    if not rec.conf and #obs == 3 then
        -- the two longest of the last three have to agree; the third may be shorter. Seen in the game: effects that
        -- shorten a single run (6.9 s between two of 7.9 s) kept three measurements from ever agreeing, and anything
        -- that disturbs a run makes it shorter, never longer.
        local low, mid, high = obs[1], obs[2], obs[3]
        if low > mid then
            low, mid = mid, low
        end
        if mid > high then
            mid, high = high, mid
        end
        if low > mid then
            low, mid = mid, low
        end
        if high - mid <= tolerance(high) then
            rec.conf = (mid + high) / 2
        end
    end
    if isEnd then
        rec.short = nil
    end
    CD.Watch.Mark(id)
end

-- One measured run of `seconds`. A run that something shortened without resetting it is no measurement of the normal
-- duration: with a confirmed duration, a shorter run leaves the confirmation alone. Three in a row mean the duration
-- itself is shorter now, and it is learned anew.
local function measure(id, rec, seconds, isEnd)
    local d = rec.conf
    if d and seconds < d - tolerance(d) then
        local n = (shortened[id] or 0) + 1
        if n < 3 then
            shortened[id] = n
            if isEnd then
                rec.short = nil
            end
            return
        end
        rec.conf, rec.obs = nil, {}
    end
    shortened[id] = nil
    observe(id, rec, seconds, isEnd)
end

-- A plain reading of the running cooldown.
local function learnPlain(id, info)
    local d = info.duration
    if C.secret(d) or type(d) ~= "number" or d < MIN_LEARN then
        return false
    end
    local rec = CD.Watch.Record(id, true)
    if not rec then
        return false
    end
    measure(id, rec, d, false)
    return true
end

-- An armed cooldown ended after e seconds.
local function ended(id, st, now)
    local t0 = st.t0
    if not t0 then
        return
    end
    local e = now - t0
    if e < MIN_ELAPSED then
        return
    end
    STATS.ends = STATS.ends + 1
    local rec = CD.Watch.Record(id, e >= MIN_LEARN)
    if not rec or rec.variable then
        return
    end
    local d = rec.conf
    if d and e < d * SHORT_FACTOR - SHORT_MARGIN then
        local prev = rec.short
        STATS.shortEnds = STATS.shortEnds + 1
        if prev then
            STATS.swallowed = STATS.swallowed + 1
            -- two short ends in a row are no resets: the duration itself changed
            rec.changes = rec.changes + 1
            rec.conf, rec.short, rec.obs = nil, nil, {}
            if abs(e - prev) <= tolerance(e) and prev >= MIN_LEARN and e >= MIN_LEARN then
                rec.obs = { prev, e }
            end
            if rec.changes >= 2 then
                rec.variable = true
            end
        else
            rec.short = e
            reportReset(id)
        end
    else
        rec.short = nil
        if e >= MIN_LEARN and not st.plainObs then
            measure(id, rec, e, true)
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

-- A new period starts at the cast `at`.
local function arm(st, at, now)
    st.t0, st.seenAt, st.plain, st.plainObs = at, now, false, false
    STATS.armed = STATS.armed + 1
    casts[st.id] = nil
end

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
            st.active, st.seenAt, st.t0, st.plain, st.plainObs = true, now, nil, false, false
            if at and now - at <= ARM_WINDOW then
                arm(st, at, now)
            end
        elseif at then
            if st.t0 then
                if at - st.t0 > MIN_ELAPSED then
                    -- the old cooldown ended unseen and this is the next one: nothing is reported or learned from it
                    STATS.unknownEnds = STATS.unknownEnds + 1
                    arm(st, at, now)
                end
            elseif at >= st.seenAt - 0.05 then
                -- a cast right after the cooldown was first seen started it; a later one means it ended unseen
                arm(st, at, now)
            end
        end
        if not st.plain and (st.t0 or not st.cand) then
            st.plain = true
            if learnPlain(id, info) then
                st.plainObs = true
            end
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

local function pollCharges(id, st)
    local ch = CD.Safe(CD.KEY_ALERTS, getCharges, id)
    if type(ch) ~= "table" then
        return
    end
    local maxCharges = ch.maxCharges
    if C.secret(maxCharges) or type(maxCharges) ~= "number" or maxCharges <= 1 then
        st.charges = nil
        return
    end
    local recharging = plainBool(ch.isActive)
    if recharging == nil then
        return
    end
    local was = st.recharging
    st.recharging = recharging
    if was == true and not recharging then
        CD.ReadyForSpell(id)
    end
end

local function newState(id, cand)
    return { id = id, active = false, cand = cand }
end

-- The watched spells that have charges: found once per change of the watch list. A candidate that joined the list this
-- way no longer counts against the candidate limit.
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
            local maxCharges = ch.maxCharges
            if not C.secret(maxCharges) and type(maxCharges) == "number" and maxCharges > 1 then
                local st = states[id]
                if not st then
                    st = newState(id, false)
                    states[id] = st
                end
                if st.cand then
                    st.cand = false
                    candidates = candidates - 1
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
                states[id] = newState(id, false)
            elseif candidates < MAX_CANDIDATES and CD.Known(id) then
                states[id] = newState(id, true)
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
    if dirty then
        scanCharges()
    end
    adopt(now)
    armed = 0
    for id, st in pairs(states) do
        if st.charges then
            pollCharges(id, st)
        else
            poll(id, st, now)
        end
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
    casts[spellID] = GetTime()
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
    wipe(shortened)
    wipe(rejected)
    candidates, dirty, armed = 0, true, 0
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
end
