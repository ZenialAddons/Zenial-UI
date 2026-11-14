local ADDON, ns = ...

local C, E = ns.C, ns.E
local DBars = ns.DBars

-- Silences Blizzard's status tracking bars (experience, reputation, honor ...) once an own bar that replaces them
-- exists and read its data without error. StatusTrackingBarManager (Blizzard_StatusTrackingBar/Mainline/
-- StatusTrackingBar.xml) is the one parent of both bar containers, so it is the single frame to deal with. These
-- bars are part of Edit Mode's bottom stack (MainStatusTrackingBarContainer and SecondaryStatusTrackingBarContainer
-- are Edit Mode systems anchored to the manager): the manager is therefore NOT re-parented or moved, only stripped of
-- its events and hidden, so the Edit Mode anchors stay valid. The camelot pet experience bar is a template used by the
-- pet window and the paper doll only (it has no HUD frame), so there is nothing to silence for it.
-- Out of combat only, every step guarded; Restore brings the manager back when no own bar is left to replace it.
local Blizzard = { silenced = false }
DBars.Blizzard = Blizzard

local MANAGER = "StatusTrackingBarManager"

local function manager()
    local frame = _G[MANAGER]
    if type(frame) == "table" and type(frame.Hide) == "function" then
        return frame
    end
end

local function silence()
    local frame = manager()
    if not frame or Blizzard.silenced then
        return
    end
    Blizzard.silenced = true
    C.guard("databars.blizzard.events", frame.UnregisterAllEvents, frame)
    C.guard("databars.blizzard.hide", frame.Hide, frame)
    C.guard("databars.blizzard.alpha", frame.SetAlpha, frame, 0)
end

local function restore()
    local frame = manager()
    if not frame or not Blizzard.silenced then
        return
    end
    Blizzard.silenced = false
    -- RegisterEvents and UpdateBarsShown are methods of StatusTrackingManagerMixin (Shared/StatusTrackingManager.lua)
    if type(frame.RegisterEvents) == "function" then
        C.guard("databars.blizzard.register", frame.RegisterEvents, frame)
    end
    C.guard("databars.blizzard.alpha", frame.SetAlpha, frame, 1)
    C.guard("databars.blizzard.show", frame.Show, frame)
    if type(frame.UpdateBarsShown) == "function" then
        C.guard("databars.blizzard.update", frame.UpdateBarsShown, frame)
    end
end

local function run()
    if DBars.Replaced and DBars.Replaced() == true then
        silence()
    else
        restore()
    end
end

-- Brings Blizzard's bars in line with the own ones: silenced while an own experience or reputation bar exists and works,
-- restored otherwise. In combat the step waits for the end of it and decides again then.
function Blizzard.Sync()
    if C.inCombat() then
        E.AfterCombat("zui_databars_blizzard", run)
        return
    end
    run()
end
