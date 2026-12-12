local ADDON, ns = ...

local L, C = ns.L, ns.C
local DM = ns.DM

-- Data adapter of the damage meter: the only place that talks to C_DamageMeter. In combat amounts, names, GUIDs and icons are
-- secret: they are never compared, summed, sorted or used as keys here, only handed on. Every call is guarded; a missing
-- function answers nil.
local Data = {}
DM.Data = Data

local MAX_FIGHTS = 20

local TYPES = {
    { key = "DamageDone", label = L("Schaden", "Damage done") },
    { key = "Dps", label = L("Schaden pro Sekunde", "Damage per second") },
    { key = "HealingDone", label = L("Heilung", "Healing done") },
    { key = "Hps", label = L("Heilung pro Sekunde", "Healing per second") },
    { key = "Absorbs", label = L("Absorbiert", "Absorbs") },
    { key = "DamageTaken", label = L("Erlittener Schaden", "Damage taken") },
    { key = "AvoidableDamageTaken", label = L("Vermeidbarer Schaden", "Avoidable damage taken") },
    { key = "EnemyDamageTaken", label = L("Schaden an Gegnern", "Enemy damage taken") },
    { key = "Interrupts", label = L("Unterbrechungen", "Interrupts") },
    { key = "Dispels", label = L("Bannungen", "Dispels") },
    { key = "Deaths", label = L("Tode", "Deaths") },
}
Data.TYPES = TYPES

-- Number text of the meter (window, tip, detail). The client's default table abbreviates only from 1000 on and hands smaller
-- values back unrounded, so a per-second amount showed all its decimals. The last breakpoint cuts those to whole numbers.
-- Secret-safe: the value goes only through AbbreviateNumbers.
local ABBREVIATION = {
    locale = GetLocale(),
    breakpointData = {
        { breakpoint = 1000000000, abbreviation = "B", significandDivisor = 100000000, fractionDivisor = 10,
            abbreviationIsGlobal = false },
        { breakpoint = 1000000, abbreviation = "M", significandDivisor = 100000, fractionDivisor = 10,
            abbreviationIsGlobal = false },
        { breakpoint = 1000, abbreviation = "K", significandDivisor = 100, fractionDivisor = 10,
            abbreviationIsGlobal = false },
        { breakpoint = 0, abbreviation = "", significandDivisor = 1, fractionDivisor = 1, abbreviationIsGlobal = false },
    },
}

function Data.Abbr(v)
    return AbbreviateNumbers(v, ABBREVIATION)
end

local function api(name)
    local meter = C_DamageMeter
    return meter and meter[name]
end

local function call(name, ...)
    local fn = api(name)
    if not fn then
        return nil
    end
    return C.guard("damagemeter." .. name, fn, ...)
end

-- The lookups of one fight or one source fail on single entries (a source gone, an argument the client refuses); they answer nil
-- then, without the breaker of C.guard, which would switch them off until the next load.
local function lookup(name, ...)
    local fn = api(name)
    if not fn then
        return nil
    end
    local ok, result = pcall(fn, ...)
    if ok then
        return result
    end
    return nil
end

local function typeValue(key)
    local enum = Enum and Enum.DamageMeterType
    return enum and enum[key]
end

local function sessionTypeValue(view)
    local enum = Enum and Enum.DamageMeterSessionType
    if not enum then
        return nil
    end
    if view and view.kind == "overall" then
        return enum.Overall
    end
    return enum.Current
end

function Data.Types()
    local out = {}
    for _, entry in ipairs(TYPES) do
        if typeValue(entry.key) ~= nil then
            out[#out + 1] = entry
        end
    end
    return out
end

function Data.Label(typeKey)
    for _, entry in ipairs(TYPES) do
        if entry.key == typeKey then
            return entry.label
        end
    end
    return typeKey
end

function Data.Session(view, typeKey)
    local meterType = typeValue(typeKey)
    if meterType == nil then
        return nil
    end
    if view and view.kind == "id" then
        if not view.id then
            return nil
        end
        return lookup("GetCombatSessionFromID", view.id, meterType)
    end
    local sessionType = sessionTypeValue(view)
    if sessionType == nil then
        return nil
    end
    return call("GetCombatSessionFromType", sessionType, meterType)
end

function Data.Sources(view, typeKey)
    local session = Data.Session(view, typeKey)
    local sources = session and session.combatSources
    if type(sources) ~= "table" then
        return {}, false
    end
    for i = 1, #sources do
        if C.secret(sources[i].totalAmount) then
            return sources, false
        end
    end
    local sorted = {}
    for i = 1, #sources do
        sorted[i] = { src = sources[i], index = i }
    end
    table.sort(sorted, function(a, b)
        local x, y = a.src.totalAmount or 0, b.src.totalAmount or 0
        if x ~= y then
            return x > y
        end
        return a.index < b.index
    end)
    local out = {}
    for i = 1, #sorted do
        out[i] = sorted[i].src
    end
    return out, true
end

function Data.LocalIndex(list)
    for i = 1, #list do
        local mine = list[i].isLocalPlayer
        if not C.secret(mine) and mine == true then
            return i
        end
    end
    return nil
end

local function sessionList()
    local list = call("GetAvailableCombatSessions")
    if type(list) ~= "table" then
        return {}
    end
    return list
end

function Data.Fights()
    local list = sessionList()
    local ordered = {}
    for i = 1, #list do
        ordered[#ordered + 1] = list[i]
    end
    table.sort(ordered, function(a, b)
        return (a.sessionID or 0) > (b.sessionID or 0)
    end)
    local out = {}
    for i = 1, math.min(#ordered, MAX_FIGHTS) do
        local entry = ordered[i]
        local name = C.plain(entry.name)
        if type(name) ~= "string" or name == "" then
            name = L("Kampf", "Fight")
        end
        local duration = C.plain(entry.durationSeconds)
        if type(duration) ~= "number" then
            duration = nil
        end
        out[#out + 1] = { id = entry.sessionID, name = name, duration = duration }
    end
    return out
end

function Data.HasFight(id)
    if id == nil then
        return false
    end
    for _, entry in ipairs(sessionList()) do
        if entry.sessionID == id then
            return true
        end
    end
    return false
end

function Data.Duration(view)
    local value
    if view and view.kind == "id" then
        for _, entry in ipairs(sessionList()) do
            if entry.sessionID == view.id then
                value = entry.durationSeconds
                break
            end
        end
    else
        local sessionType = sessionTypeValue(view)
        if sessionType ~= nil then
            value = call("GetSessionDurationSeconds", sessionType)
        end
    end
    value = C.plain(value)
    if type(value) ~= "number" then
        return nil
    end
    return value
end

-- The spells of one source, asked for by GUID and creature id (enemies may carry only the creature id). In combat the GUID of
-- another source is secret and cannot be asked for; the own source takes the player GUID, which is plain. Nothing readable:
-- "combat" when a secret was in the way, else "none".
function Data.Spells(view, typeKey, src)
    local meterType = typeValue(typeKey)
    if meterType == nil or type(src) ~= "table" then
        return nil, "none"
    end
    local guid, cid = src.sourceGUID, src.sourceCreatureID
    local hidden = C.secret(guid) or C.secret(cid)
    guid, cid = C.plain(guid), C.plain(cid)
    if type(cid) ~= "number" or cid <= 0 then
        cid = nil
    end
    if guid == nil and hidden then
        local mine = src.isLocalPlayer
        if not C.secret(mine) and mine == true then
            guid = C.plain(UnitGUID("player"))
        end
    end
    if guid == nil and cid == nil then
        return nil, hidden and "combat" or "none"
    end
    local detail
    if view and view.kind == "id" then
        detail = lookup("GetCombatSessionSourceFromID", view.id, meterType, guid, cid)
    else
        local sessionType = sessionTypeValue(view)
        if sessionType ~= nil then
            detail = lookup("GetCombatSessionSourceFromType", sessionType, meterType, guid, cid)
        end
    end
    local spells = detail and detail.combatSpells
    if type(spells) ~= "table" then
        return nil, "none"
    end
    return spells
end

function Data.Reset()
    local fn = api("ResetAllCombatSessions")
    if not fn then
        return false
    end
    C.guard("damagemeter.ResetAllCombatSessions", fn)
    return true
end
