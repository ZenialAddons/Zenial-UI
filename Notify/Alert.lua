local ADDON, ns = ...

-- Notifications: Notify.Fire, flood protection and quiet times (N-01).
local C, E, Notify, FX, Sound = ns.C, ns.E, ns.Notify, ns.FX, ns.Sound

local pcall = pcall

local FLOOD = 1.5 -- the same kind for the same spell at most once per 1.5 s
local WORLD_QUIET = 2 -- seconds of quiet after PLAYER_ENTERING_WORLD (login, loading screens)

local quietUntil = 0
local lastFire = {} -- kind -> spellID (0 = none) -> time

-- No notifications for `seconds` from now (a longer quiet time that is already running stays).
function Notify.Quiet(seconds)
    if type(seconds) ~= "number" or seconds <= 0 then
        return
    end
    local untilTime = GetTime() + seconds
    if untilTime > quietUntil then
        quietUntil = untilTime
    end
end

local function playerDown()
    local ok, dead = pcall(UnitIsDeadOrGhost, "player")
    return ok and C.plain(dead) == true
end

-- Fires a notification: effect on `target` (a frame, optional) and the sound of the kind. Returns true when
-- something was played. info = { spellID =, silent = } (both optional).
function Notify.Fire(kind, target, info)
    local spellID = info and info.spellID
    if not Notify.On(kind, spellID) then
        return false
    end
    local now = GetTime()
    if now < quietUntil or playerDown() then
        return false
    end
    local byKind = lastFire[kind]
    if not byKind then
        byKind = {}
        lastFire[kind] = byKind
    end
    local id = type(spellID) == "number" and spellID or 0
    local last = byKind[id]
    if last and now - last < FLOOD then
        return false
    end
    byKind[id] = now
    local played = false
    if target and FX.PlayRecipe(target, kind) then
        played = true
    end
    if not (info and info.silent) then
        local key = Notify.SoundFor(kind)
        if key and Sound.Play(key) then
            played = true
        end
    end
    return played
end

-- The settings preview: recipe and sound of the kind, regardless of quiet time, death and flood protection.
-- Returns true when something was played.
function Notify.Preview(kind, target)
    local played = false
    if target and FX.PlayRecipe(target, kind) then
        played = true
    end
    local key = Notify.SoundFor(kind)
    if key and Sound.Test(key) then
        played = true
    end
    return played
end

E.On("PLAYER_ENTERING_WORLD", function()
    Notify.Quiet(WORLD_QUIET)
end, "notify")
