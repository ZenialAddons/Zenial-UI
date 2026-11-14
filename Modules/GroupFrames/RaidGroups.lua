local ADDON, ns = ...

local C = ns.C
local GF = ns.GroupFrames

local pcall, type = pcall, type

-- The raid arranged by groups (GF.RaidMode == "groups"): which raid groups have members and in which column each
-- group sits. The headers themselves are made and anchored in Header.lua; the column of a group is arithmetic
-- (Geometry.lua, GF.GroupSlots). Reading the roster touches no frame, so it also runs in combat; anchoring the
-- headers waits for the end of combat (Module.lua).

local MAX = GF.MAX_GROUPS

GF.slots = {}
GF.populated = {}
local scratch = {}
local signature

-- Which raid groups have members, from the plain roster. Out of a raid everyone is in group 1. When the roster cannot
-- be read (an error or a secret value) every group counts as populated: nothing disappears because of a guess.
function GF.ReadPopulated(out)
    for g = 1, MAX do
        out[g] = false
    end
    if type(IsInRaid) ~= "function" or not IsInRaid() or type(GetRaidRosterInfo) ~= "function" then
        out[1] = true
        return out
    end
    local count = GetNumGroupMembers and GetNumGroupMembers() or 0
    for i = 1, count do
        local ok, _, _, subgroup = pcall(GetRaidRosterInfo, i)
        if not ok or C.secret(subgroup) or type(subgroup) ~= "number" or subgroup < 1 or subgroup > MAX then
            for g = 1, MAX do
                out[g] = true
            end
            return out
        end
        out[subgroup] = true
    end
    return out
end

-- Recomputes the columns of the real groups from the roster and the settings; true when they changed. The preview
-- does not use this (it arranges its own fake groups, Preview.lua).
function GF.UpdateSlots()
    local gs = GF.module and GF.module.db and GF.module.db.raid
    if not gs then
        return false
    end
    GF.ReadPopulated(GF.populated)
    local hide = gs.hideEmptyGroups ~= false
    GF.GroupSlots(GF.populated, hide, scratch)
    local sig = hide and "h" or "s"
    for g = 1, MAX do
        sig = sig .. scratch[g]
    end
    if sig == signature then
        return false
    end
    signature = sig
    for g = 1, MAX do
        GF.slots[g] = scratch[g]
    end
    return true
end
