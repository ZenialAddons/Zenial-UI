local ADDON, ns = ...

local C, Dots = ns.C, ns.Dots

local type = type
local floor = math.floor
local GetTime = GetTime
local UnitExists, UnitCanAttack, UnitIsDeadOrGhost = UnitExists, UnitCanAttack, UnitIsDeadOrGhost
local UnitName, UnitIsPlayer = UnitName, UnitIsPlayer
local UnitChannelInfo, GetComboPoints = UnitChannelInfo, GetComboPoints
local plain, call = C.plain, C.call

-- The own casts (DOT-FORECAST.md 5): which enemy a cast was aimed at, the dot it makes, channels, and the short window after
-- a cast in which UNIT_COMBAT can take the dot back. Entries and dots live in Tracker.lua.
local Cast = {}
Dots.Cast = Cast

local STATS = Dots.stats
local Spells = Dots.Spells
local Tracker = Dots.Tracker

local SLOT_STALE, SLOT_FALLBACK = 5, 1.5
local CANDIDATES = { "target", "focus", "mouseover", "softenemy" }
local AVOID_SPELL = { RESIST = true, IMMUNE = true, EVADE = true, REFLECT = true, MISS = true }
-- with an unreadable school a melee miss of someone else must not take a spell dot back
local AVOID_UNKNOWN_SCHOOL = { RESIST = true, IMMUNE = true, EVADE = true, REFLECT = true }
local AVOID_PHYSICAL = { RESIST = true, IMMUNE = true, EVADE = true, REFLECT = true, MISS = true, DODGE = true, PARRY = true }

-- The remembered target of a cast: a ring of four slots, filled in place.
local slots, slotNext = {}, 1
for i = 1, 4 do
    slots[i] = { cast = false, spell = 0, unit = false, guid = false, plate = false, cp = 0, isPlayer = false,
        time = -100, used = false, pending = false }
end

-- A slot without readable guid is a pending use of unit tokens until its cast ends: the token events are registered meanwhile.
local nPending = 0

local function setPending(slot, on)
    if slot.pending ~= on then
        slot.pending = on
        nPending = nPending + (on and 1 or -1)
        Tracker.SetPending(nPending)
    end
end

-- A token stopped meaning its unit (target or focus changed, a plate was removed or reused): no pending cast may use it.
function Cast.ClearToken(token)
    if nPending == 0 then
        return
    end
    for i = 1, 4 do
        local s = slots[i]
        if s.pending then
            if s.unit == token then
                s.unit = false
            end
            if s.plate == token then
                s.plate = false
            end
            if not s.unit and not s.plate then
                setPending(s, false)
            end
        end
    end
end

local function sweep(now)
    for i = 1, 4 do
        local s = slots[i]
        if s.pending and now - s.time > SLOT_STALE then
            setPending(s, false)
        end
    end
end

-- Avoid window ---------------------------------------------------------------------------------------------------------

local avoidFrame, avoidOn

-- UNIT_COMBAT for the tokens of the newest cast target, until no dot is unconfirmed.
function Cast.Watch(slot)
    local first = slot.unit or slot.plate
    if avoidFrame and first and C.unitEvent(avoidFrame, "UNIT_COMBAT", first, slot.unit and slot.plate or nil) then
        avoidOn = true
    end
end

function Cast.Unwatch()
    if avoidOn and avoidFrame then
        avoidFrame:UnregisterEvent("UNIT_COMBAT")
    end
    avoidOn = false
end

function Cast.Attach(frame)
    avoidFrame = frame
    frame:SetScript("OnEvent", Cast.OnCombat)
end

function Cast.Detach()
    if avoidFrame then
        avoidFrame:UnregisterEvent("UNIT_COMBAT")
        avoidFrame:SetScript("OnEvent", nil)
    end
    avoidOn, avoidFrame = false, nil
end

-- UNIT_COMBAT of the watched units (frame, event, unit, action, descriptor, amount, school).
function Cast.OnCombat(_, _, unit, action, _, _, school)
    STATS.combat = STATS.combat + 1
    if C.secret(school) then
        STATS.combatSchoolSecret = STATS.combatSchoolSecret + 1
        school = nil
    end
    action = plain(action)
    if action == nil then
        STATS.combatActionSecret = STATS.combatActionSecret + 1
        return
    end
    if not AVOID_PHYSICAL[action] then
        return
    end
    unit = plain(unit)
    if type(unit) ~= "string" then
        return
    end
    local e = Dots.For(unit)
    if not e then
        return
    end
    local now = GetTime()
    local spellAvoid = AVOID_SPELL[action]
    local unknownAvoid = AVOID_UNKNOWN_SCHOOL[action]
    for i = e.n, 1, -1 do
        local d = e.dots[i]
        local match
        if school == nil then
            match = d.school == 1 or unknownAvoid
        else
            match = school == d.school and (spellAvoid or d.school == 1)
        end
        if now < d.confirmAt and match then
            STATS.avoided = STATS.avoided + 1
            Tracker.Revert(e, i, now)
            return
        end
    end
end

-- Casts ----------------------------------------------------------------------------------------------------------------

local function candidate(unit, sentName)
    if plain(UnitExists(unit)) ~= true or plain(UnitCanAttack("player", unit)) ~= true then
        return false
    end
    if plain(UnitIsDeadOrGhost(unit)) == true then
        return false
    end
    if type(sentName) == "string" and sentName ~= "" then
        local name = plain(UnitName(unit))
        if type(name) == "string" and name ~= sentName and C.FullName(unit) ~= sentName then
            return false
        end
    end
    return true
end

local function comboPoints(unit)
    local cp = plain(call(GetComboPoints, "player", unit))
    if type(cp) == "number" and cp >= 0 then
        return floor(cp)
    end
    return 0
end

local function onSent(targetName, castGUID, spellID)
    local info = Spells.Info(spellID)
    if not info then
        return
    end
    STATS.sent = STATS.sent + 1
    local sentName = plain(targetName)
    local unit
    for i = 1, #CANDIDATES do
        if candidate(CANDIDATES[i], sentName) then
            unit = CANDIDATES[i]
            break
        end
    end
    if not unit then
        return
    end
    STATS.sentTarget = STATS.sentTarget + 1
    local slot = slots[slotNext]
    slotNext = slotNext % 4 + 1
    setPending(slot, false)
    local guid = Dots.Guid(unit)
    if guid then
        STATS.guidPlain = STATS.guidPlain + 1
    else
        STATS.guidSecret = STATS.guidSecret + 1
    end
    castGUID = plain(castGUID)
    slot.cast = type(castGUID) == "string" and castGUID or false
    slot.spell, slot.unit, slot.guid, slot.used = spellID, unit, guid or false, false
    local resolve = Dots.ResolvePlate
    slot.plate = not guid and resolve and resolve(unit) or false
    slot.cp = info.finisher and comboPoints(unit) or 0
    slot.isPlayer = plain(UnitIsPlayer(unit)) == true
    slot.name, slot.surname = C.NameParts(unit) -- may be secret: only stored and handed to a font string
    slot.time = GetTime()
    if not guid and (unit == "target" or unit == "focus" or slot.plate) then
        setPending(slot, true)
    end
end

local function findSlot(castGUID, spellID, now, includeUsed)
    local best
    for i = 1, 4 do
        local s = slots[i]
        if s.spell == spellID and now - s.time <= SLOT_STALE and (includeUsed or not s.used) then
            if castGUID and s.cast == castGUID then
                return s
            end
            if now - s.time <= SLOT_FALLBACK and (not best or s.time > best.time) then
                best = s
            end
        end
    end
    return best
end

local function channeling(info)
    local name = plain(call(UnitChannelInfo, "player"))
    return type(name) == "string" and info.name ~= nil and name == info.name
end

local function onSucceeded(castGUID, spellID)
    local info = Spells.Info(spellID)
    if not info then
        return
    end
    local now = GetTime()
    local slot = findSlot(plain(castGUID), spellID, now, false)
    if not slot then
        STATS.noTarget = STATS.noTarget + 1
        Dots.Learn.Dirty(spellID)
        return
    end
    if info.channel then
        return
    end
    setPending(slot, false)
    if channeling(info) then
        return
    end
    slot.used = true
    Tracker.Apply(info, slot, now)
end

local function channelTimes(duration, now)
    local _, _, _, startMS, endMS = call(UnitChannelInfo, "player")
    startMS, endMS = plain(startMS), plain(endMS)
    if type(startMS) == "number" and type(endMS) == "number" and endMS > startMS then
        return startMS / 1000, endMS / 1000
    end
    return now, now + duration
end

local function onChannelStart(castGUID, spellID)
    local info = Spells.Info(spellID)
    if not info then
        return
    end
    local now = GetTime()
    local slot = findSlot(plain(castGUID), spellID, now, true)
    if slot then
        setPending(slot, false)
    end
    if info.channel then
        if slot then
            local start, expires = channelTimes(info.duration, now)
            Tracker.ApplyChannel(info, slot, start, expires, now)
        else
            STATS.noTarget = STATS.noTarget + 1
        end
    elseif slot then
        Tracker.DropRecent(slot, spellID, now)
    end
end

local function onChannelUpdate(spellID)
    local info = Spells.Info(spellID)
    if info then
        local now = GetTime()
        local _, expires = channelTimes(info.duration, now)
        Tracker.UpdateChannel(expires, now)
    end
end

local function forget(castGUID, spellID)
    for i = 1, 4 do
        local s = slots[i]
        if s.spell == spellID and not s.used and (not castGUID or s.cast == castGUID) then
            setPending(s, false)
            s.spell, s.time = 0, -100
        end
    end
end

-- Handler of the cast frame (E.UnitEvents): (frame, event, unit, ...). SENT carries the target name first.
function Cast.OnCast(_, event, _, a, b, c)
    if nPending > 0 then
        sweep(GetTime())
    end
    if event == "UNIT_SPELLCAST_SENT" then
        local spellID = plain(c)
        if type(spellID) == "number" then
            onSent(a, b, spellID)
        end
        return
    end
    local spellID = plain(b)
    if type(spellID) ~= "number" then
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        onSucceeded(a, spellID)
    elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
        onChannelStart(a, spellID)
    elseif event == "UNIT_SPELLCAST_CHANNEL_UPDATE" then
        onChannelUpdate(spellID)
    elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
        Tracker.StopChannel(GetTime())
    else
        forget(plain(a), spellID)
    end
end

-- Forgets the remembered casts and the window (the tracker released everything).
function Cast.Reset()
    for i = 1, 4 do
        slots[i].spell, slots[i].time = 0, -100
        setPending(slots[i], false)
    end
    Cast.Unwatch()
end
