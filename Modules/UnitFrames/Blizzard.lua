local ADDON, ns = ...

local C, E, UF = ns.C, ns.E, ns.UF

-- Silences Blizzard's frame for a unit once the replacement exists, through ns.Blizz.Silence (Core/Blizzard.lua:
-- drop all events, re-parent to a hidden frame, hide through HideBase, never through Edit Mode's Hide override).
-- Protected, so out of combat only. Never C_Roleset.ApplyRolesetFilters (global, overwritten, locked in combat).
--
-- Side effect: class resource bars that are parented to PlayerFrame (combo points, totems, runes ...) disappear
-- with it. A later package replaces them; until then the player frame stays on Blizzard's when that matters.

local FRAMES = {
    player = { "PlayerFrame" },
    target = { "TargetFrame" },
    focus = { "FocusFrame" },
    pet = { "PetFrame" },
    boss = { "BossTargetFrameContainer" },
}

-- Children that run their own event handling.
local function children(frame)
    local list = { frame }
    if frame.totFrame then
        list[#list + 1] = frame.totFrame
    end
    return list
end

-- Options per frame (Core/Blizzard.lua). Frames that sit in a layout container inherit a managed-frame template
-- (Blizzard_ManagedFrameSystem/Shared/ManagedFrameSystem.xml) and are never hidden from addon code:
--   PetFrame                   PlayerBottomManagedFrameTemplate (Blizzard_UnitFrame/Mainline/PetFrame.xml:11)
--   BossTargetFrameContainer   RightManagedFrameTemplate, always shown (TargetFrame.xml:614): soft silence for good
--   Boss1..5TargetFrame        no managed template, but their OnHide lays out the container
--                              (BossTargetFrameMixin:BossTarget_OnHide): completed once they are hidden
-- PlayerFrame, TargetFrame and FocusFrame are Edit Mode systems without a layout container.
local OPTIONS = {
    PetFrame = { managed = true },
    BossTargetFrameContainer = { managed = true, keepParent = true },
}
for i = 1, 5 do
    OPTIONS["Boss" .. i .. "TargetFrame"] = { defer = true }
end

-- The frame itself goes through ns.Blizz (events, hidden parent, HideBase); the target-of-target child stays under
-- its parent and loses its events and visibility.
local function silence(name)
    local frame = _G[name]
    if type(frame) ~= "table" then
        return false
    end
    local list = children(frame)
    for i = 2, #list do
        ns.Blizz.Silence(list[i], "uf.blizzard", { keepParent = true, name = name })
    end
    local opts = { name = name }
    local own = OPTIONS[name]
    if own then
        for k, v in pairs(own) do
            opts[k] = v
        end
    end
    ns.Blizz.Silence(frame, "uf.blizzard", opts)
    return true
end

local done = {}

-- Returns true when the frames were silenced now (false: nothing found, already done, or deferred to after
-- combat).
function UF.DisableBlizzard(unitKey)
    if done[unitKey] or not FRAMES[unitKey] then
        return false
    end
    local function run()
        if done[unitKey] then
            return
        end
        done[unitKey] = true
        if unitKey == "player" and _G.PetFrame and type(_G.PetFrame.IsShown) == "function" and _G.PetFrame:IsShown() then
            -- the pet frame hangs below the player frame: it goes first, softly, and is completed after the pet is gone
            silence("PetFrame")
        end
        for i = 1, #FRAMES[unitKey] do
            silence(FRAMES[unitKey][i])
        end
        if unitKey == "boss" then
            for i = 1, _G.MAX_BOSS_FRAMES or 5 do
                silence("Boss" .. i .. "TargetFrame")
            end
        end
    end
    if C.inCombat() then
        E.AfterCombat("zui_uf_blizzard_" .. unitKey, run)
        return false
    end
    run()
    return true
end

function UF.BlizzardDisabled(unitKey)
    return done[unitKey] == true
end
