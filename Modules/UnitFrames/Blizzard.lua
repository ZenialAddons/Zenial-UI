local ADDON, ns = ...

local C, E, UF = ns.C, ns.E, ns.UF

-- Silences Blizzard's frame for a unit once the replacement exists. Technique (oUF blizzard.lua): drop all
-- events, hide, and re-parent to a hidden frame so an unexpected Show() stays invisible. Protected, so out of
-- combat only. Never C_Roleset.ApplyRolesetFilters (global, overwritten, locked in combat).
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

local hidden

local function hiddenParent()
    if not hidden then
        hidden = CreateFrame("Frame", "ZenialUIHiddenParent")
        hidden:Hide()
    end
    return hidden
end

-- Children that run their own event handling.
local function children(frame)
    local list = { frame }
    if frame.totFrame then
        list[#list + 1] = frame.totFrame
    end
    return list
end

local function silence(name)
    local frame = _G[name]
    if type(frame) ~= "table" then
        return false
    end
    local list = children(frame)
    for i = 1, #list do
        local f = list[i]
        C.guard("uf.blizzard.events." .. name, f.UnregisterAllEvents, f)
        C.guard("uf.blizzard.hide." .. name, f.Hide, f)
    end
    C.guard("uf.blizzard.parent." .. name, frame.SetParent, frame, hiddenParent())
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
