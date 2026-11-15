local ADDON, ns = ...

local C, E, CB, Cast = ns.C, ns.E, ns.CB, ns.Cast

-- Silences Blizzard's player castbar once the own one exists and its native timer path has worked at least once for
-- an own cast (Cast.ownTimerWorked; until then both bars may show, otherwise the player would see no cast at all). Same
-- technique as Modules/UnitFrames/Blizzard.lua, through ns.Blizz.Silence. Out of combat only, every step guarded.
-- PlayerCastingBarFrame is a managed frame (BottomManagedFrameTemplate, Blizzard_UIPanels_Game/Mainline/
-- CastingBarFrame.xml:482). The first own cast starts while Blizzard's bar is shown, so it is only silenced softly
-- then (events off, alpha 0, mouse off) and re-parented once it is hidden (CB.RetryBlizzard after a cast ended).
-- PetCastingBarFrame (Blizzard_UnitFrame/Mainline/PetFrame.xml:199) is a plain StatusBar under UIParent: no managed
-- template, no Edit Mode system, so no HideBase; it is silenced the same way once the own pet bar's timer worked.
-- The target and focus spell bars belong to Blizzard's target and focus frames and are left alone.
-- OverlayPlayerCastingBarFrame (talent commit casts) and GamepadPlayerCastingBarFrame stay untouched.
local PLAYER = "PlayerCastingBarFrame"
local PET = "PetCastingBarFrame"

local function silence(name, opts)
    local frame = _G[name]
    if type(frame) ~= "table" then
        return false
    end
    opts.name = name
    return ns.Blizz.Silence(frame, "cb.blizzard", opts)
end

local done, petDone = false, false

-- Returns true when Blizzard's bar was silenced now. In combat the step waits for the end of it and checks the
-- conditions again then.
function CB.DisableBlizzardPlayer()
    if done then
        return false
    end
    local function run()
        if done or not Cast.ownTimerWorked or not Cast.TimerAvailable("player")
            or not (ns.Castbars and ns.Castbars.bars.player) then
            return
        end
        done = true
        silence(PLAYER, { managed = true })
    end
    if C.inCombat() then
        E.AfterCombat("zui_cb_blizzard", run)
        return false
    end
    run()
    return done
end

function CB.DisableBlizzardPet()
    if petDone then
        return false
    end
    local function run()
        local bar = ns.Castbars and ns.Castbars.bars.pet
        if petDone or not Cast.petTimerWorked or not Cast.TimerAvailable("pet") or not bar or bar.zuiSuspended then
            return
        end
        petDone = true
        silence(PET, { defer = true })
    end
    if C.inCombat() then
        E.AfterCombat("zui_cb_blizzard_pet", run)
        return false
    end
    run()
    return petDone
end

function CB.BlizzardDisabled()
    return done
end

function CB.BlizzardPetDisabled()
    return petDone
end

-- A cast of an own bar ended: a soft silence is completed when Blizzard's bar is hidden by now; otherwise one of the
-- other triggers (the next cast end, the end of combat, entering the world, Edit Mode) does it.
function CB.RetryBlizzard()
    if done or petDone then
        ns.Blizz.Retry()
    end
end
