local ADDON, ns = ...

local C, E, DB, Dots = ns.C, ns.E, ns.DB, ns.Dots

local type = type
local GetTime = GetTime
local max, min = math.max, math.min
local plain, call = C.plain, C.call

-- "Renewing pays off" for the own DoTs on the target. A new cast replaces the remaining time of a running dot, so a refresh
-- wastes time until the earliest moment the next cast can land is at or after the end of the dot:
--   free = max(now, end of the own cast or channel, end of the global cooldown); lands = free + max(cast time, 1.5 s)
-- The remaining time comes from the forecast (Tracker.lua), not from auras. Every client value may be missing or secret and
-- is then left out of the sum. One timer points at the next switch; it is made again when anything it depends on changes.
-- The displays are the action buttons of the spell (Modules/ActionBars/Display.lua, AB.UpdateRefresh).
local Refresh = {}
Dots.Refresh = Refresh

local KEY_TIMER, KEY_EVAL = "dots.refresh", "dots.refresh.eval"
local GCD_SPELL = 61304
local MIN_WINDOW, MAX_WINDOW = 1.5, 10
local MIN_DELAY = 0.05
local CAST_EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_DELAYED", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_CHANNEL_START",
    "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_CHANNEL_STOP" }

-- ids: dot spell id -> true; names: name of the dot spell -> true (the ranks of one spell share it); key: what the set was made of
local state = { running = false, frame = nil, ids = {}, names = {}, key = "", any = false, timer = false }

local function number(v)
    v = plain(v)
    if type(v) == "number" and v == v and v > -1e9 and v < 1e9 then
        return v
    end
end

function Refresh.Wanted()
    return DB.Get("modules.dots.refresh") == true
end

function Refresh.Any()
    return state.any
end

-- Does a button with this spell show the hint? Same id, or the same name (another rank): two names the client handed out.
function Refresh.Matches(spellID)
    if not state.any or type(spellID) ~= "number" or C.secret(spellID) then
        return false
    end
    if state.ids[spellID] then
        return true
    end
    local name = type(C_Spell) == "table" and C_Spell.GetSpellName and call(C_Spell.GetSpellName, spellID) or nil
    return type(name) == "string" and not C.secret(name) and state.names[name] == true
end

-- Window of the next cast: its cast time (milliseconds, 0 when unreadable) but at least the global cooldown.
local function window(spellID)
    local ms = 0
    local info = type(C_Spell) == "table" and C_Spell.GetSpellInfo and call(C_Spell.GetSpellInfo, spellID) or nil
    if type(info) == "table" and not C.secret(info) then
        ms = number(info.castTime) or 0
    end
    return max(MIN_WINDOW, min(MAX_WINDOW, ms / 1000))
end

-- The end of the own cast or channel in client time, or nil.
local function castEnd()
    local ending
    if type(UnitCastingInfo) == "function" then
        local _, _, _, _, stop = C.guard("dots.refresh.cast", UnitCastingInfo, "player")
        stop = number(stop)
        if stop then
            ending = stop / 1000
        end
    end
    if type(UnitChannelInfo) == "function" then
        local _, _, _, _, stop = C.guard("dots.refresh.channel", UnitChannelInfo, "player")
        stop = number(stop)
        if stop and (not ending or stop / 1000 > ending) then
            ending = stop / 1000
        end
    end
    return ending
end

-- The end of the global cooldown in client time, or nil (also when the answer is secret: then "free now").
local function gcdEnd()
    if type(C_Spell) ~= "table" or type(C_Spell.GetSpellCooldown) ~= "function" then
        return nil
    end
    local info, duration = C.guard("dots.refresh.gcd", C_Spell.GetSpellCooldown, GCD_SPELL)
    local start
    if type(info) == "table" and not C.secret(info) then
        start, duration = number(info.startTime), number(info.duration)
    else
        start, duration = number(info), number(duration)
    end
    if start and duration and duration > 0 then
        return start + duration
    end
end

-- The earliest moment a next cast can start: now, or the end of the own cast or channel, or of the global cooldown.
local function freeAt(now)
    local free = now
    local cast, gcd = castEnd(), gcdEnd()
    if cast and cast > free then
        free = cast
    end
    if gcd and gcd > free then
        free = gcd
    end
    return free
end

-- The same sum for other displays (Modules/DotBars): renewing pays off once FreeAt(now) >= expires - Window(spell).
Refresh.FreeAt, Refresh.Window = freeAt, window

local function wipe(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

local function paint()
    local AB = ns.AB
    if AB and AB.UpdateRefreshAll then
        AB.UpdateRefreshAll()
    end
end

local function stopTimer()
    if state.timer then
        state.timer = false
        E.Cancel(KEY_TIMER)
    end
end

local function onTimer()
    stopTimer()
    Refresh.Evaluate()
end

-- Works out which dots of the target should be renewed now and when the answer changes next.
function Refresh.Evaluate()
    stopTimer()
    local ids, names = state.ids, state.names
    local parts, nParts = {}, 0
    local nextAt
    if state.running then
        local entry = Dots.For("target")
        if entry and entry.n > 0 then
            local now = GetTime()
            local free = freeAt(now)
            for i = 1, entry.n do
                local d = entry.dots[i]
                local expires = number(d.expires)
                if expires and expires > now and not d.channel then
                    local from = expires - window(d.spell)
                    if free >= from then
                        nParts = nParts + 1
                        parts[nParts] = d
                        if not nextAt or expires < nextAt then
                            nextAt = expires
                        end
                    elseif not nextAt or from < nextAt then
                        nextAt = from
                    end
                end
            end
            if nextAt then
                state.timer = true
                E.Every(KEY_TIMER, max(MIN_DELAY, nextAt - now), onTimer)
            end
        end
    end
    local key = ""
    for i = 1, nParts do
        key = key .. parts[i].spell .. ","
    end
    if key == state.key then
        return
    end
    state.key = key
    wipe(ids)
    wipe(names)
    for i = 1, nParts do
        local d = parts[i]
        ids[d.spell] = true
        local name = type(C_Spell) == "table" and C_Spell.GetSpellName and call(C_Spell.GetSpellName, d.spell) or d.name
        if type(name) == "string" and not C.secret(name) then
            names[name] = true
        end
    end
    state.any = nParts > 0
    paint()
end

local function onChange()
    E.NextFrame(KEY_EVAL, Refresh.Evaluate)
end

local function onUnit()
    onChange()
end

-- Registers what the hint depends on. Called when the module is enabled or disabled (`active` says which, because Active()
-- only changes after the hook returns) and when a setting changes.
function Refresh.Apply(active)
    if active == nil then
        active = Dots.Active()
    end
    local on = Refresh.Wanted() and active == true
    if on == state.running then
        if on then
            Refresh.Evaluate()
        end
        return
    end
    local owner = Dots.M and Dots.M.id
    if on then
        state.running = true
        if not state.frame then
            state.frame = CreateFrame("Frame")
        end
        E.UnitEvents(state.frame, owner, "player", CAST_EVENTS, onUnit)
        E.On("PLAYER_TARGET_CHANGED", onChange, owner)
        E.On("SPELL_UPDATE_COOLDOWN", onChange, owner)
        E.On("ZUI_DOTS", onChange, owner)
        Refresh.Evaluate()
    else
        state.running = false
        E.Off("PLAYER_TARGET_CHANGED", onChange)
        E.Off("SPELL_UPDATE_COOLDOWN", onChange)
        E.Off("ZUI_DOTS", onChange)
        if state.frame then
            E.ReleaseUnitFrame(state.frame)
        end
        stopTimer()
        state.key = ""
        wipe(state.ids)
        wipe(state.names)
        local had = state.any
        state.any = false
        if had then
            paint()
        end
    end
end

function Refresh.State()
    return state
end
