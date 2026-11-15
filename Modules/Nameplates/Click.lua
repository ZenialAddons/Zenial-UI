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
--     (plate:CanChangeHitTestPoints()). bind() runs on that tick; a call refused in combat is tried again after combat. A
--     call refused out of combat is not scheduled again: the next bind, restyle or Blizzard's own call tries.
--   * The region is anchored to the plate frame, so a changed size or scale moves the click area by itself; the
--     points are still set again after a restyle, as long as the client allows it.
--   * When Blizzard's unit frame sets its own points again (UpdateHitTestArea, hooked per unit frame in Module.lua),
--     ours follow at once.
--   * On unbind Blizzard's unit frame sets its points again (uf:UpdateHitTestArea(NamePlateSetupOptions)); the points are
--     never read back (plate:GetHitTestPoints() is refused for addon code). A call refused in combat waits for its end.
--   * The calls on the client's plate are plain pcalls without a session breaker; at most 3 failures are logged, and
--     nothing here raises into the binding of a plate.
-- Mouse input is never enabled on any ZenialUI plate frame.

local KEY_STACK = "plates.stacking"
local LOG_KEY, LOG_LIMIT = "plates.hit", 3
local RESTORE_KEY, RETRY_KEY = "zui_plates_hit_restore", "zui_plates_hit_retry"

-- Per client plate: { ours = our points are set, uf = its unit frame when they were set, pending = give them back later }.
local state = setmetatable({}, { __mode = "k" })
local logged, retrying, releasing = 0, false, false

-- Counters for the probe (P-34), plain integers per session: the answers of CanChangeHitTestPoints split by combat, the
-- results of SetAllHitTestPoints, the points given back through the unit frame, the retries after combat.
local STATS = { canAllowedCombat = 0, canAllowedRest = 0, canRefusedCombat = 0, canRefusedRest = 0, setOk = 0,
    setFailed = 0, restored = 0, retries = 0 }
NP.hitStats = STATS

local function stateOf(plate)
    local st = state[plate]
    if not st then
        st = {}
        state[plate] = st
    end
    return st
end

-- Calls on the client's plate and unit frame: a plain pcall, no session breaker (a refused call is normal while the client
-- locks the points, and must never switch the module off). At most LOG_LIMIT failures are logged for this file.
local function try(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then
        return true, a
    end
    if logged < LOG_LIMIT then
        logged = logged + 1
        C.LogFailure(LOG_KEY, a)
    end
    return false
end

local function canChange(plate)
    local ok, allowed = try(plate.CanChangeHitTestPoints, plate)
    local yes = ok and allowed == true
    if C.inCombat() then
        if yes then
            STATS.canAllowedCombat = STATS.canAllowedCombat + 1
        else
            STATS.canRefusedCombat = STATS.canRefusedCombat + 1
        end
    elseif yes then
        STATS.canAllowedRest = STATS.canAllowedRest + 1
    else
        STATS.canRefusedRest = STATS.canRefusedRest + 1
    end
    return yes
end

local function setBounds(plate, frame)
    if type(plate.SetStackingBoundsFrame) == "function" and frame then
        try(plate.SetStackingBoundsFrame, plate, frame)
    end
end

local function supported(plate)
    return type(plate.CanChangeHitTestPoints) == "function" and type(plate.SetAllHitTestPoints) == "function"
end

-- Runs after combat for the plates that were refused during it. Never re-enters itself.
local function retry()
    if retrying then
        return
    end
    retrying = true
    for _, P in pairs(NP.M.bound) do
        if P.hitWait then
            STATS.retries = STATS.retries + 1
            NP.ApplyHit(P, true)
        end
    end
    retrying = false
end

-- Hands the click area and the stacking bounds of a plate to ZenialUI's regions. `force`: also when they were set
-- before (a restyle, Blizzard's own points came back). Never raises.
function NP.ApplyHit(P, force)
    local plate = P.plate
    if not plate or not P.hit or not supported(plate) then
        return
    end
    local st = stateOf(plate)
    if st.ours and not force then
        return
    end
    if not canChange(plate) then
        -- refused: nothing is touched. A plate we already own keeps its points, which follow the region, but only while it
        -- is the same region: a plate that went to another frame of ours waits. The end of combat is awaited only in
        -- combat; otherwise the next bind, restyle or Blizzard's own call tries again.
        if not st.ours or st.region ~= P.hit then
            P.hitWait = true
            if C.inCombat() then
                E.AfterCombat(RETRY_KEY, retry)
            end
        end
        return
    end
    if not st.ours then
        -- the unit frame the points belong to: giving them back is only valid while the plate keeps it
        st.uf = plate.UnitFrame
    end
    if try(plate.SetAllHitTestPoints, plate, P.hit) then
        STATS.setOk = STATS.setOk + 1
        st.ours, st.pending, P.hitWait, st.region = true, nil, nil, P.hit
    else
        STATS.setFailed = STATS.setFailed + 1
        P.hitWait = true
        return
    end
    if P.extent then
        setBounds(plate, P.extent)
    end
end

-- Blizzard set its own points again (its UpdateHitTestArea ran): they replaced ours, ours go back on top.
function NP.OnBlizzardHit(P)
    local plate = P.plate
    if not plate or releasing then
        return
    end
    stateOf(plate).ours = false
    NP.ApplyHit(P, true)
end

-- Lets Blizzard's unit frame set its own points again (NamePlateUnitFrameMixin:UpdateHitTestArea) and resets the stacking
-- bounds. Strict (after combat): only while the plate still has the unit frame the points were set for; the client sets fresh
-- points for every unit it adds, and a frame may belong to another unit by now.
local function restore(plate, st, strict)
    local uf = plate.UnitFrame
    if strict and (st.uf == nil or uf ~= st.uf) then
        state[plate] = nil
        return true
    end
    if not canChange(plate) then
        return false
    end
    if type(uf) == "table" and type(uf.UpdateHitTestArea) == "function" and type(NamePlateSetupOptions) == "table" then
        releasing = true
        try(uf.UpdateHitTestArea, uf, NamePlateSetupOptions)
        releasing = false
        STATS.restored = STATS.restored + 1
    end
    setBounds(plate, plate)
    st.ours, st.pending, st.uf, st.region = false, nil, nil, nil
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

-- The plate lets go of its unit (or of its frame): Blizzard's points come back. Never raises.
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
