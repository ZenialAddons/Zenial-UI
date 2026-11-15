local ADDON, ns = ...

local C, E, NP = ns.C, ns.E, ns.NP

local type, pairs = type, pairs

-- The click area and the stacking of the plates (FrameAPINamePlateDocumentation.lua).
--
-- The client decides what a click hits from a set of "hit-test points" on its plate. Blizzard's unit frame sets them
-- from ITS health bar or name (NamePlateUnitFrameMixin:UpdateHitTestArea), which is invisible while a ZenialUI plate is
-- drawn over it with its own size and scale. So the points are handed to ZenialUI's region instead: P.hit, a plain
-- frame without mouse input that spans the name and the bar and nothing else (not the aura rows, not the cast bar).
--   * Tainted code may change the points out of combat and on the tick a unit is first assigned
--     (plate:CanChangeHitTestPoints()). bind() runs on that tick; a refused call is tried again after combat.
--   * The region is anchored to the plate frame, so a changed size or scale moves the click area by itself; the
--     points are still set again after a restyle, as long as the client allows it.
--   * When Blizzard's unit frame sets its own points again (UpdateHitTestArea, hooked per unit frame in Module.lua),
--     ours follow at once.
--   * On unbind the points Blizzard had (plate:GetHitTestPoints(), read before they were replaced) are given back, so
--     plates ZenialUI does not style behave as before. A call refused in combat waits for its end.
-- Mouse input is never enabled on any ZenialUI plate frame.

local KEY, KEY_BOUNDS, KEY_STACK = "plates.hit", "plates.bounds", "plates.stacking"
local RESTORE_KEY, RETRY_KEY = "zui_plates_hit_restore", "zui_plates_hit_retry"

-- Per client plate: { ours = our points are set, saved = the points Blizzard had, pending = give them back later }.
local state = setmetatable({}, { __mode = "k" })

local function stateOf(plate)
    local st = state[plate]
    if not st then
        st = {}
        state[plate] = st
    end
    return st
end

local function canChange(plate)
    return plate:CanChangeHitTestPoints()
end

local function getPoints(plate)
    return plate:GetHitTestPoints()
end

local function setAll(plate, region)
    plate:SetAllHitTestPoints(region)
    return true
end

local function setPoints(plate, points)
    plate:SetHitTestPoints(points)
    return true
end

local function setBounds(plate, frame)
    plate:SetStackingBoundsFrame(frame)
    return true
end

local function supported(plate)
    return type(plate.CanChangeHitTestPoints) == "function" and type(plate.SetAllHitTestPoints) == "function"
end

local function retry()
    for _, P in pairs(NP.M.bound) do
        if P.hitWait then
            NP.ApplyHit(P, true)
        end
    end
end

-- Hands the click area and the stacking bounds of a plate to ZenialUI's regions. `force`: also when they were set
-- before (a restyle, Blizzard's own points came back).
function NP.ApplyHit(P, force)
    local plate = P.plate
    if not plate or not P.hit or not supported(plate) then
        return
    end
    local st = stateOf(plate)
    if st.ours and not force then
        return
    end
    if C.guard(KEY, canChange, plate) ~= true then
        -- refused (combat): nothing is touched. A plate we already own keeps its points, which follow the region, but only
        -- while it is the same region: a plate that went to another frame of ours waits for the end of combat.
        if not st.ours or st.region ~= P.hit then
            P.hitWait = true
            E.AfterCombat(RETRY_KEY, retry)
        end
        return
    end
    if not st.ours then
        -- Blizzard's points are the ones to give back later, as long as the plate keeps this unit frame
        st.saved = C.guard(KEY, getPoints, plate)
        st.uf = plate.UnitFrame
    end
    if C.guard(KEY, setAll, plate, P.hit) == true then
        st.ours, st.pending, P.hitWait, st.region = true, nil, nil, P.hit
    else
        P.hitWait = true
        return
    end
    if type(plate.SetStackingBoundsFrame) == "function" and P.extent then
        C.guard(KEY_BOUNDS, setBounds, plate, P.extent)
    end
end

-- Blizzard set its own points again (its UpdateHitTestArea ran): they replaced ours, the new ones are the ones to
-- give back later.
function NP.OnBlizzardHit(P)
    local plate = P.plate
    if not plate then
        return
    end
    stateOf(plate).ours = false
    NP.ApplyHit(P, true)
end

-- A plate that was given up in combat and gets its points back later (strict): only while its unit frame is still the one
-- the points were saved from; the client sets fresh points for every unit it adds, and saved ones refer to regions of a
-- frame that may belong to another unit by now.
local function restore(plate, st, strict)
    if strict and (st.uf == nil or plate.UnitFrame ~= st.uf) then
        state[plate] = nil
        return true
    end
    if C.guard(KEY, canChange, plate) ~= true then
        return false
    end
    local saved = st.saved
    if type(saved) == "table" and C.guard(KEY, setPoints, plate, saved) ~= true then
        return false
    end
    if type(plate.SetStackingBoundsFrame) == "function" then
        C.guard(KEY_BOUNDS, setBounds, plate, plate)
    end
    st.ours, st.pending, st.saved = false, nil, nil
    return true
end

local function restorePending()
    local owner = NP.M.byPlate
    for plate, st in pairs(state) do
        if st.pending and not owner[plate] then
            restore(plate, st, true)
        end
    end
end

-- The client added a unit to this plate: its fresh points replace everything we knew.
function NP.ForgetHit(plate)
    state[plate] = nil
end

-- The plate lets go of its unit (or of its frame): Blizzard's points come back.
function NP.ReleaseHit(P)
    P.hitWait = nil
    local plate = P.plate
    if not plate then
        return
    end
    local st = state[plate]
    if not st or not st.ours then
        return
    end
    if not restore(plate, st) then
        st.pending = true
        E.AfterCombat(RESTORE_KEY, restorePending)
    end
end

-- The game option for friendly plates ------------------------------------------------------------------------------------------
-- Which friendly units get a plate at all is decided by the client (the option "Show friendly players", the key binding
-- FRIENDNAMEPLATES, and the CVar nameplateShowFriendlyPlayers behind it; friendly NPCs: nameplateShowFriendlyNpcs).
-- Without a plate there is nothing for ZenialUI to draw on. The switch on the settings page turns the first one on.

local FRIENDLY_CVAR = "nameplateShowFriendlyPlayers"

local function friendlyValue()
    local read = (type(C_CVar) == "table" and C_CVar.GetCVar) or GetCVar
    if type(read) ~= "function" then
        return nil
    end
    return read(FRIENDLY_CVAR)
end

-- The option exists on this client.
function NP.FriendlyOptionAvailable()
    return C.guard("plates.friendlyOption", friendlyValue) ~= nil
end

function NP.FriendlyOptionOn()
    local value = C.guard("plates.friendlyOption", friendlyValue)
    return value == "1" or value == 1 or value == true
end

local function writeFriendly()
    local set = (type(C_CVar) == "table" and C_CVar.SetCVar) or SetCVar
    return set(FRIENDLY_CVAR, "1")
end

-- Out of combat only; returns true when the option is on afterwards.
function NP.EnableFriendlyOption()
    if C.inCombat() or not NP.FriendlyOptionAvailable() then
        return false
    end
    C.guard("plates.friendlyOption", writeFriendly)
    return NP.FriendlyOptionOn()
end

-- Stacking of the enemy plates (the game's own setting) -------------------------------------------------------------------

local CVAR = "nameplateStackingTypes"

local function enemyBit()
    local enum = type(Enum) == "table" and Enum.NamePlateStackType
    return type(enum) == "table" and enum.Enemy or 1
end

local function cvarValue()
    local read = (type(C_CVar) == "table" and C_CVar.GetCVar) or GetCVar
    if type(read) ~= "function" then
        return nil
    end
    return read(CVAR)
end

-- The setting exists on this client (it is hidden otherwise).
function NP.StackingAvailable()
    return type(GetCVarBitfield) == "function" and type(SetCVarBitfield) == "function"
        and C.guard(KEY_STACK, cvarValue) ~= nil
end

local function readEnemy()
    return GetCVarBitfield(CVAR, enemyBit())
end

local function writeEnemy(on)
    return SetCVarBitfield(CVAR, enemyBit(), on)
end

local function applyStacking()
    local mode = NP.M.db.stacking
    if mode ~= "stack" and mode ~= "overlap" then
        return -- as set in the game: nothing is written
    end
    if not NP.StackingAvailable() then
        return
    end
    local want = mode == "stack"
    if C.guard(KEY_STACK, readEnemy) == want then
        return
    end
    C.guard(KEY_STACK, writeEnemy, want)
end

-- Writes the enemy bit of the game's stacking setting when the player chose "stack" or "overlap", out of combat. It
-- is a game setting: it stays as written when the module is switched off.
function NP.ApplyStacking()
    E.AfterCombat("zui_plates_stacking", applyStacking)
end
