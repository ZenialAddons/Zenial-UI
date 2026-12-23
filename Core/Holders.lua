local ADDON, ns = ...

local C, E = ns.C, ns.E

-- Who holds an enemy, found through the group: the target of an enemy is usually secret inside group content, but the threat
-- state between a group member and the enemy is readable (0 to 3, 2 holds insecurely, 3 holds securely). The state of a member
-- without an enemy (UnitThreatSituation(unit)) is the highest state of that member on any enemy, so the members with a state of
-- 2 or more are the candidates; only they are asked about the enemy. A pure read helper: no frame, no output and no timer of its
-- own. A secret value is never compared, calculated with, used as a table key or put into a string: it only decides
-- "not fully readable".

local H = {}
ns.Holders = H

local UnitExists, UnitIsUnit, UnitThreatSituation = UnitExists, UnitIsUnit, UnitThreatSituation
local UnitGroupRolesAssigned, IsInGroup, IsInRaid, GetNumGroupMembers = UnitGroupRolesAssigned, IsInGroup, IsInRaid, GetNumGroupMembers
local GetTime = GetTime
local secret = C.secret

local KEY_READ, KEY_ROLE = "holders.read", "holders.role"
local MAX_CANDIDATES = 8 -- candidates asked about one enemy per run; the rest counts as "not fully readable"
local READ_INTERVAL = 0.25 -- the candidate list is read at most this often, the answer for one enemy is kept as long
local MEMBERS_TTL = 2 -- the list of members is kept at most this long
local EVENTS = { "GROUP_ROSTER_UPDATE", "UNIT_PET", "PLAYER_ENTERING_WORLD" }

-- Tokens made once (no string is made while reading).
local PARTY, PARTY_PET, RAID, RAID_PET, IS_PET = {}, {}, {}, {}, { pet = true }
for i = 1, 4 do
    PARTY[i], PARTY_PET[i] = "party" .. i, "partypet" .. i
    IS_PET[PARTY_PET[i]] = true
end
for i = 1, 40 do
    RAID[i], RAID_PET[i] = "raid" .. i, "raidpet" .. i
    IS_PET[RAID_PET[i]] = true
end

local membersBuf, membersN, membersAt = { "player" }, 1, -math.huge
local candidates, candidatesN, candidatesAt, candidatesPartial = {}, 0, -math.huge, false
local results = {} -- mob token -> { kind, unit, at, gen }
local gen = 0 -- raised whenever the group changes: every kept answer is dropped
local registered = false

local function cut(list, from, to)
    for i = from, to do
        list[i] = nil
    end
end

local function invalidate()
    gen = gen + 1
    membersAt, candidatesAt = -math.huge, -math.huge
end

-- A new target or focus is another enemy behind the same token: only that token's kept answer is dropped. The frames update
-- in the next frame (UF.Queue), so they read the new enemy whatever order the handlers of the event run in.
local function forget(token)
    local entry = results[token]
    if entry then
        entry.at = -math.huge
    end
end

local function onTargetChanged()
    forget("target")
end

local function onFocusChanged()
    forget("focus")
end

-- The events that drop the kept answers are registered with the first read, not at load.
local function ensure()
    if registered then
        return
    end
    registered = true
    for i = 1, #EVENTS do
        E.On(EVENTS[i], invalidate, "holders")
    end
    E.On("PLAYER_TARGET_CHANGED", onTargetChanged, "holders")
    E.On("PLAYER_FOCUS_CHANGED", onFocusChanged, "holders")
end

local function exists(unit)
    local ok = UnitExists(unit)
    return not secret(ok) and ok == true
end

local function add(unit, n)
    n = n + 1
    membersBuf[n] = unit
    return n
end

local function readMembers()
    local n = 1
    membersBuf[1] = "player"
    if IsInGroup() then
        if IsInRaid() == true then
            local count = math.min(GetNumGroupMembers(), 40)
            for i = 1, count do
                local unit = RAID[i]
                if exists(unit) and UnitIsUnit(unit, "player") ~= true then
                    n = add(unit, n)
                end
                local pet = RAID_PET[i]
                if exists(pet) and UnitIsUnit(pet, "pet") ~= true then
                    n = add(pet, n)
                end
            end
        else
            local count = math.min(GetNumGroupMembers() - 1, 4)
            for i = 1, count do
                if exists(PARTY[i]) then
                    n = add(PARTY[i], n)
                end
                if exists(PARTY_PET[i]) then
                    n = add(PARTY_PET[i], n)
                end
            end
        end
    end
    if exists("pet") then
        n = add("pet", n)
    end
    cut(membersBuf, n + 1, membersN)
    membersN = n
end

-- The tokens of the group: "player", the members and the companions that exist. The list is reused (valid until the next call).
function H.Members()
    ensure()
    local now = GetTime()
    if now - membersAt >= MEMBERS_TTL or now < membersAt then
        membersAt = now
        C.guard(KEY_READ, readMembers)
    end
    return membersBuf, membersN
end

local function isTank(unit)
    local role = UnitGroupRolesAssigned(unit)
    if not secret(role) and role == "TANK" then
        return true
    end
    if type(GetPartyAssignment) == "function" then
        local assigned = GetPartyAssignment("MAINTANK", unit)
        if not secret(assigned) and (assigned == true or assigned == 1) then
            return true
        end
    end
    return false
end

-- The unit has the tank role or the main tank assignment, readable. Anything unreadable is false.
function H.IsTank(unit)
    if type(unit) ~= "string" then
        return false
    end
    return C.guard(KEY_ROLE, isTank, unit) == true
end

-- The members whose highest state on any enemy is 2 or more (a secret state counts as a candidate and makes the list partial).
local function readCandidates(now)
    candidatesAt = now
    candidatesPartial = false
    local members, count = H.Members()
    local n = 0
    for i = 2, count do
        local unit = members[i]
        local state = UnitThreatSituation(unit)
        local isSecret = secret(state)
        if isSecret or (type(state) == "number" and state >= 2) then
            if n >= MAX_CANDIDATES then
                candidatesPartial = true
                break
            end
            if isSecret then
                candidatesPartial = true
            end
            n = n + 1
            candidates[n] = unit
        end
    end
    cut(candidates, n + 1, candidatesN)
    candidatesN = n
end

local function kindOf(unit)
    if IS_PET[unit] then
        return "pet"
    end
    return H.IsTank(unit) and "tank" or "other"
end

local function resolve(mob, now)
    if not exists(mob) then
        return nil
    end
    local own = UnitThreatSituation("player", mob)
    if secret(own) then
        return nil
    end
    if type(own) == "number" and own >= 2 then
        return "me", "player"
    end
    if now - candidatesAt >= READ_INTERVAL or now < candidatesAt then
        readCandidates(now)
    end
    local partial = candidatesPartial
    local second
    for i = 1, candidatesN do
        local unit = candidates[i]
        local state = UnitThreatSituation(unit, mob)
        if secret(state) then
            partial = true
        elseif type(state) == "number" then
            if state >= 3 then
                return kindOf(unit), unit
            elseif state >= 2 and not second then
                second = unit
            end
        end
    end
    if second then
        return kindOf(second), second
    end
    if partial then
        return nil
    end
    return "none"
end

-- Who holds the enemy `mob` (a unit token): kind, unit.
--   "me"                       the player holds it (state 2 or 3)
--   "tank" / "other" / "pet"   another member holds it (`unit` is its token); "tank" has the tank role or main tank assignment
--   "none"                     everything needed was readable and no member holds it
--   nil                        not to be told: something needed was secret or unreadable, or the unit does not exist
-- The answer for one token is kept for 0.25 s, until the group changes and, for "target" and "focus", until that unit changes.
function H.Of(mob)
    if type(mob) ~= "string" then
        return nil
    end
    ensure()
    local now = GetTime()
    local entry = results[mob]
    if entry and entry.gen == gen and now >= entry.at and now - entry.at < READ_INTERVAL then
        return entry.kind, entry.unit
    end
    local kind, unit = C.guard(KEY_READ, resolve, mob, now)
    if not entry then
        entry = {}
        results[mob] = entry
    end
    entry.kind, entry.unit, entry.at, entry.gen = kind, unit, now, gen
    return kind, unit
end
