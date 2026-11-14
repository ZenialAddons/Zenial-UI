local ADDON, ns = ...

local C, E, DB = ns.C, ns.E, ns.DB

local Situation = { current = "solo", role = "DAMAGER", class = nil }
ns.Situation = Situation

local ROLES = { TANK = true, HEALER = true, DAMAGER = true }
local started = false
local announced = { current = nil, role = nil }

-- Replaceable hooks. Talent-point inference needs inspect data and arrives later.
Situation.InferFromTalents = function()
    return nil
end
Situation.Heuristic = function()
    return nil
end

local function detectSituation()
    local inInstance, kind = C.guard("situation.instance", IsInInstance)
    local battleground = C.guard("situation.battleground", UnitInBattleground, "player")
    if battleground or (inInstance and (kind == "pvp" or kind == "arena")) then
        return "pvp"
    end
    if C.guard("situation.raid", IsInRaid) then
        return "raid"
    end
    if C.guard("situation.group", IsInGroup) then
        return "party"
    end
    return "solo"
end

local function specializationRole()
    local info = C_SpecializationInfo
    if not info or not info.GetSpecialization or not info.GetSpecializationInfo then
        return nil
    end
    local index = C.guard("situation.spec", info.GetSpecialization)
    if type(index) ~= "number" or index < 1 then
        return nil
    end
    local _, _, _, _, role = C.guard("situation.specInfo", info.GetSpecializationInfo, index)
    return role
end

-- Order: manual setting, assigned group role, own specialization, talent points, heuristic.
local function detectRole()
    local manual = DB.Char().role
    if ROLES[manual] then
        return manual
    end
    local assigned = C.plain(C.guard("situation.assigned", UnitGroupRolesAssigned, "player"))
    if ROLES[assigned] then
        return assigned
    end
    local fromSpec = specializationRole()
    if ROLES[fromSpec] then
        return fromSpec
    end
    local inferred = C.guard("situation.talents", Situation.InferFromTalents)
    if ROLES[inferred] then
        return inferred
    end
    local guess = C.guard("situation.heuristic", Situation.Heuristic)
    if ROLES[guess] then
        return guess
    end
    return "DAMAGER"
end

local function announce()
    if announced.current ~= Situation.current then
        announced.current = Situation.current
        E.Fire("ZUI_SITUATION_CHANGED", Situation.current)
    end
    if announced.role ~= Situation.role then
        announced.role = Situation.role
        E.Fire("ZUI_ROLE_CHANGED", Situation.role)
    end
end

-- Values update immediately; the announcement waits for the end of combat.
function Situation.Refresh()
    local _, class = C.guard("situation.class", UnitClass, "player")
    Situation.class = C.plain(class) or Situation.class
    Situation.current = detectSituation()
    Situation.role = detectRole()
    if announced.current ~= Situation.current or announced.role ~= Situation.role then
        E.AfterCombat("zui_situation", announce)
    end
end

local function scheduleRefresh()
    E.NextFrame("zui_situation_refresh", Situation.Refresh)
end

local EVENTS = { "PLAYER_ENTERING_WORLD", "GROUP_ROSTER_UPDATE", "ZONE_CHANGED_NEW_AREA", "PLAYER_ROLES_ASSIGNED",
    "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_TALENT_UPDATE" }

function Situation.Start()
    Situation.Refresh()
    announced.current, announced.role = Situation.current, Situation.role
    if started then
        return
    end
    started = true
    for i = 1, #EVENTS do
        E.On(EVENTS[i], scheduleRefresh, "situation")
    end
end

-- nil clears the manual choice and returns to automatic detection.
function Situation.SetRole(role)
    if role ~= nil and not ROLES[role] then
        return false
    end
    DB.Char().role = role
    Situation.Refresh()
    return true
end
