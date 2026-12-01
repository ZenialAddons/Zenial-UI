local ADDON, ns = ...

local C, E = ns.C, ns.E

local type, pcall, pairs, math = type, pcall, pairs, math
local GetTime = GetTime

-- Public signals for the texts: crit and heal crit on the target (UNIT_COMBAT) and own or pet kills (PARTY_KILL).
--   ns.CombatEvents.Subscribe(owner, fn)   fn({ kind = "crit" | "heal" | "kill", guid = string|nil, unit = string|nil })
--   ns.CombatEvents.Unsubscribe(owner)
-- The events are registered only while somebody subscribed, and only out of combat (E.AfterCombat). The detection needs
-- public values only: the CRITICAL mark of UNIT_COMBAT is public even when the amount is hidden, so a crit without a
-- readable number counts. A kill counts once per victim within 10 seconds.
local Events = {}
ns.CombatEvents = Events

local KEY = "combatevents"
local KILL_WINDOW, KILL_MAX = 10, 20

local frame
local subs, order = {}, {}
local registered = { combat = false, kill = false }
local recentKills = {}
local logged = 0

local function now()
    return GetTime()
end

local function plainString(v)
    v = C.plain(v)
    if type(v) == "string" and v ~= "" then
        return v
    end
    return nil
end

local function deliver(event)
    local copy = {}
    for i = 1, #order do
        copy[i] = subs[order[i]]
    end
    for i = 1, #copy do
        local ok, err = pcall(copy[i], event)
        if not ok and logged < 3 then
            logged = logged + 1
            pcall(C.LogFailure, KEY .. ".callback", err)
        end
    end
end

local function validNumber(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- A crit mark without a readable amount counts; a readable amount must be sane.
local function sane(amount, school)
    amount, school = C.plain(amount), C.plain(school)
    if amount ~= nil and not (validNumber(amount) and amount > 0) then
        return false
    end
    if school ~= nil and not (validNumber(school) and school >= 0) then
        return false
    end
    return true
end

local function onUnitCombat(unit, action, modifier, amount, school)
    unit, action, modifier = C.plain(unit), C.plain(action), C.plain(modifier)
    if modifier ~= "CRITICAL" or type(unit) ~= "string" then
        return
    end
    if action == "WOUND" and unit == "target" then
        if sane(amount, school) then
            deliver({ kind = "crit", guid = plainString(UnitGUID("target")), unit = "target" })
        end
    elseif action == "HEAL" and (unit == "target" or unit == "player") then
        -- a heal needs readable values (the same rule as ZENIAL Crit's)
        if C.plain(amount) == nil or C.plain(school) == nil or not sane(amount, school) then
            return
        end
        if unit == "player" and UnitIsUnit then
            local ok, same = pcall(UnitIsUnit, "player", "target")
            if ok and C.plain(same) == true then
                return
            end
        end
        deliver({ kind = "heal", guid = plainString(UnitGUID(unit)), unit = unit })
    end
end

local function owned(attacker)
    if attacker == nil then
        return false
    end
    local player, pet = plainString(UnitGUID("player")), plainString(UnitGUID("pet"))
    return (player ~= nil and attacker == player) or (pet ~= nil and attacker == pet)
end

local function allowKill(victim, t)
    local count, oldestGUID, oldestTime = 0, nil, math.huge
    for guid, seenAt in pairs(recentKills) do
        if t - seenAt > KILL_WINDOW then
            recentKills[guid] = nil
        else
            count = count + 1
            if seenAt < oldestTime then
                oldestGUID, oldestTime = guid, seenAt
            end
        end
    end
    if recentKills[victim] then
        return false
    end
    if count >= KILL_MAX and oldestGUID then
        recentKills[oldestGUID] = nil
    end
    recentKills[victim] = t
    return true
end

local function onPartyKill(attackerGUID, victimGUID)
    local attacker, victim = plainString(attackerGUID), plainString(victimGUID)
    if not victim or not owned(attacker) then
        return
    end
    if allowKill(victim, now()) then
        deliver({ kind = "kill", guid = victim })
    end
end

local function onEvent(_, event, ...)
    if event == "UNIT_COMBAT" then
        onUnitCombat(select(1, ...), select(2, ...), select(3, ...), select(4, ...), select(5, ...))
    elseif event == "PARTY_KILL" then
        onPartyKill(...)
    end
end

local function sync()
    local wanted = #order > 0
    if wanted and not frame then
        frame = CreateFrame("Frame")
        frame:SetScript("OnEvent", onEvent)
    end
    if wanted then
        if not registered.combat then
            registered.combat = C.unitEvent(frame, "UNIT_COMBAT", "target", "player")
        end
        if not registered.kill then
            registered.kill = C.event(frame, "PARTY_KILL")
        end
    elseif frame then
        if registered.combat then
            frame:UnregisterEvent("UNIT_COMBAT")
            registered.combat = false
        end
        if registered.kill then
            frame:UnregisterEvent("PARTY_KILL")
            registered.kill = false
        end
    end
    if not wanted then
        recentKills = {}
    end
end

-- Registering waits for the end of combat. Letting go does not: UnregisterEvent on this plain frame is allowed in combat.
local function request()
    if #order == 0 then
        sync()
    else
        E.AfterCombat(KEY .. ".sync", sync)
    end
end

function Events.Subscribe(owner, fn)
    if owner == nil or type(fn) ~= "function" then
        return false
    end
    if subs[owner] == nil then
        order[#order + 1] = owner
    end
    subs[owner] = fn
    request()
    return true
end

function Events.Unsubscribe(owner)
    if subs[owner] == nil then
        return false
    end
    subs[owner] = nil
    for i = 1, #order do
        if order[i] == owner then
            table.remove(order, i)
            break
        end
    end
    request()
    return true
end

-- true while a given event is registered (for tests and the diagnostics)
function Events.Registered()
    return registered.combat, registered.kill
end
