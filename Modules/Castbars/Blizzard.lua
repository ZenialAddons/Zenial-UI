local ADDON, ns = ...

local C, E, CB, Cast = ns.C, ns.E, ns.CB, ns.Cast

-- Silences Blizzard's player castbar once the own one exists and its native timer path has worked at least once for
-- an own cast (Cast.ownTimerWorked; until then both bars may show, otherwise the player would see no cast at all). Same technique as Modules/UnitFrames/Blizzard.lua: drop all events, hide, and
-- re-parent to a hidden frame so an unexpected Show() stays invisible. Out of combat only, every step guarded.
-- The target and focus spell bars belong to Blizzard's target and focus frames and are left alone. The pet has no
-- castbar frame of its own in this client (PetCastingBarFrame does not exist in the unpacked UI).
-- OverlayPlayerCastingBarFrame (talent commit casts) and GamepadPlayerCastingBarFrame stay untouched.
local FRAMES = { "PlayerCastingBarFrame" }

local function silence(name)
    local frame = _G[name]
    if type(frame) ~= "table" then
        return false
    end
    return ns.Blizz.Silence(frame, "cb.blizzard", { name = name })
end

local done = false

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
        for i = 1, #FRAMES do
            silence(FRAMES[i])
        end
    end
    if C.inCombat() then
        E.AfterCombat("zui_cb_blizzard", run)
        return false
    end
    run()
    return done
end

function CB.BlizzardDisabled()
    return done
end
