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
-- Out of combat only, every step guarded. Nothing here is undone at runtime: Blizzard's manager is never called to
-- come back (RegisterEvents, UpdateBarsShown and Show are Blizzard's own functions). When no own bar replaces it any
-- more, the module marks itself as needing a reload and the settings page says so.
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
    -- not re-parented: the Edit Mode containers of the status bars are anchored to the manager
    ns.Blizz.Silence(frame, "databars.blizzard", { keepParent = true })
    C.guard("databars.blizzard.alpha", frame.SetAlpha, frame, 0)
end

local function markReload(on)
    local m = ns.Modules.Get("databars")
    if m and m.active then
        m.needsReload = on
    end
end

function Blizzard.NeedsReload()
    local m = ns.Modules.Get("databars")
    return m ~= nil and m.needsReload == true
end

local function run()
    if DBars.Replaced and DBars.Replaced() == true then
        silence()
        markReload(false) -- an own bar replaces Blizzard's again
    elseif Blizzard.silenced then
        markReload(true)
    end
end

-- Silences Blizzard's bars while an own experience or reputation bar exists and works. When it stops working or is
-- switched off afterwards, the module needs a reload. In combat the step waits for the end of it.
function Blizzard.Sync()
    if C.inCombat() then
        E.AfterCombat("zui_databars_blizzard", run)
        return
    end
    run()
end
