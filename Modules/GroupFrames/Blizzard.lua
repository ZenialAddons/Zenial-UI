local ADDON, ns = ...

local C, E = ns.C, ns.E
local GF = ns.GroupFrames

-- Silences Blizzard's party and raid frames once the ZenialUI header that replaces them exists. Technique as in
-- Modules/UnitFrames/Blizzard.lua (oUF blizzard.lua): drop all events, hide, re-parent to a hidden frame so an
-- unexpected Show() stays invisible. Protected, so out of combat only. No compact-raid-frame function is called and
-- no CVar changes.
--   party   PartyFrame (the party frames; CompactPartyFrame is its child, created by CompactPartyFrame_Generate)
--           and CompactPartyFrame when it exists
--   raid    CompactRaidFrameManager and CompactRaidFrameContainer

local FRAMES = {
    party = { "PartyFrame", "CompactPartyFrame" },
    raid = { "CompactRaidFrameManager", "CompactRaidFrameContainer" },
}

local hidden

local function hiddenParent()
    if not hidden then
        hidden = CreateFrame("Frame", "ZenialUIGroupHiddenParent")
        hidden:Hide()
    end
    return hidden
end

local function silence(name)
    local frame = _G[name]
    if type(frame) ~= "table" then
        return false
    end
    C.guard("gf.blizzard.events." .. name, frame.UnregisterAllEvents, frame)
    C.guard("gf.blizzard.hide." .. name, frame.Hide, frame)
    C.guard("gf.blizzard.parent." .. name, frame.SetParent, frame, hiddenParent())
    return true
end

local done = {}

-- Returns true when the frames of this kind were silenced now (false: not created, already done, or deferred to
-- the end of combat).
function GF.DisableBlizzard(kind)
    if done[kind] or not FRAMES[kind] or not GF.HasHeader(kind) then
        return false
    end
    local function run()
        if done[kind] then
            return
        end
        done[kind] = true
        for i = 1, #FRAMES[kind] do
            silence(FRAMES[kind][i])
        end
    end
    if C.inCombat() then
        E.AfterCombat("zui_gf_blizzard_" .. kind, run)
        return false
    end
    run()
    return true
end

function GF.BlizzardDisabled(kind)
    return done[kind] == true
end
