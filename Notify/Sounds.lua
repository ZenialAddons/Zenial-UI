local ADDON, ns = ...

-- Notifications: the sound selection, throttling and test (N-01).
local DB, L = ns.DB, ns.L

local Sound = {}
ns.Sound = Sound

local SAME_KEY = 0.5 -- the same sound at most every half second
local WINDOW = 1.0 -- at most MAX_PER_WINDOW sounds per window in total
local MAX_PER_WINDOW = 4

-- Calm sounds from the client's own cooldown alert list (SoundKit ids of CooldownViewerSoundAlertData). Tested in the
-- game (2026-11-15): the "Short" group of that list (353387 to 353428) is silent on Forever, all six that were here;
-- the two from the Instruments and War3 groups (chime, shimmer) play. The others below come from those groups and the
-- War2 group and are not heard yet. How they sound can only be judged in the game.
Sound.LIST = {
    { key = "none", label = L("Kein Ton", "No sound") },
    { key = "chime", label = L("Klang", "Chime"), kit = 316447 }, -- InstrumentsChimeAscending
    { key = "bell", label = L("Glocke", "Bell"), kit = 316773 }, -- War3Bell
    { key = "bells", label = L("Glockenspiel", "Chimes"), kit = 316736 }, -- War2MagicChimes
    { key = "trill", label = L("Glockentriller", "Bell trill"), kit = 316712 }, -- InstrumentsBellTrill
    { key = "ring", label = L("Klingel", "Ring"), kit = 316493 }, -- InstrumentsBellRing
    { key = "shimmerbell", label = L("Schimmerglocke", "Shimmer bell"), kit = 316779 }, -- War3ShimmerBell
    { key = "shimmer", label = L("Schimmern", "Shimmer"), kit = 316778 }, -- War3MagicShimmer
    { key = "note", label = L("Pfeifton", "Pipe note"), kit = 316501 }, -- InstrumentsPitchPipeNote
}

local BY_KEY = {}
for i = 1, #Sound.LIST do
    BY_KEY[Sound.LIST[i].key] = Sound.LIST[i]
end
-- keys of the silent sounds a profile may still hold
BY_KEY.kalimba, BY_KEY.drop, BY_KEY.triangle, BY_KEY.blip = BY_KEY.trill, BY_KEY.ring, BY_KEY.shimmerbell, BY_KEY.note

local lastByKey = {}
local recent = { 0, 0, 0, 0 } -- start times of the last MAX_PER_WINDOW sounds, oldest overwritten first
local nextSlot = 1

local function kitOf(key)
    local entry = type(key) == "string" and BY_KEY[key]
    return entry and entry.kit or nil
end

-- PlaySound may be missing or raise: never an error, just "not played".
local function play(kit)
    local fn = PlaySound
    if type(fn) ~= "function" then
        return false
    end
    local ok, played = pcall(fn, kit, "SFX")
    return ok and played ~= false
end

-- Plays the sound of `key` unless it is "none", notifications are off, or a throttle holds it back.
function Sound.Play(key)
    local kit = kitOf(key)
    local db = DB.profile and DB.profile.notify
    if not kit or not db or db.enabled ~= true then
        return false
    end
    local now = GetTime()
    local last = lastByKey[key]
    if last and now - last < SAME_KEY then
        return false
    end
    -- the slot about to be overwritten holds the start of the fourth-last sound
    if now - recent[nextSlot] < WINDOW then
        return false
    end
    if not play(kit) then
        return false
    end
    lastByKey[key] = now
    recent[nextSlot] = now
    nextSlot = nextSlot % MAX_PER_WINDOW + 1
    return true
end

-- For the settings page: plays whatever is asked for. No throttle, no effect on the throttles of Play.
function Sound.Test(key)
    local kit = kitOf(key)
    if not kit then
        return false
    end
    return play(kit)
end

-- Forgets the throttle state (tests, profile change).
function Sound.Reset()
    for key in pairs(lastByKey) do
        lastByKey[key] = nil
    end
    for i = 1, MAX_PER_WINDOW do
        recent[i] = 0
    end
    nextSlot = 1
end
