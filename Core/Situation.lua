local ADDON, ns = ...

local C, E, DB = ns.C, ns.E, ns.DB

local Situation = { current = "solo", role = "DAMAGER", source = "default", class = nil }
ns.Situation = Situation

local ROLES = { TANK = true, HEALER = true, DAMAGER = true }
local started = false
local announced = { current = nil, role = nil, tree = nil, treeClass = nil }

-- Classic tree roles, unverified for Forever. The three trees of a class are identified by the skill line id the
-- trait API reports per tree group (TraitGroupDisplayInfo.skillLineID), never by the localized name. The ids are the
-- classic skill lines, live-confirmed in ZenialClassFrames for WARRIOR Protection, PRIEST Shadow, SHAMAN Restoration
-- and DRUID Feral only; the others stay unconfirmed. An unknown id makes the whole read return nil.
-- The role "FERAL" is a marker, not a role: undecided here, the heuristic chooses between tank and damage.
local TREES = {
    WARRIOR = { [26] = { "arms", "DAMAGER" }, [256] = { "fury", "DAMAGER" }, [257] = { "protection", "TANK" } },
    PALADIN = { [594] = { "holy", "HEALER" }, [267] = { "protection", "TANK" }, [184] = { "retribution", "DAMAGER" } },
    PRIEST = { [613] = { "discipline", "HEALER" }, [56] = { "holy", "HEALER" }, [78] = { "shadow", "DAMAGER" } },
    SHAMAN = { [375] = { "elemental", "DAMAGER" }, [373] = { "enhancement", "DAMAGER" }, [374] = { "restoration", "HEALER" } },
    DRUID = { [574] = { "balance", "DAMAGER" }, [134] = { "feral", "FERAL" }, [573] = { "restoration", "HEALER" } },
}
-- Classes that can neither tank nor heal: any spent point means damage, the tree does not matter.
local DAMAGE_ONLY = { ROGUE = true, MAGE = true, WARLOCK = true, HUNTER = true }

local DEFENSIVE_STANCE = 18 -- shapeshift form id of the defensive stance (unverified for Forever)
local RAGE, ENERGY = 1, 3 -- Enum.PowerType values, also compared by token below
local ROLE_GAP = 10 -- seconds between two announced role changes

-- Tree order of the classic talent window (name of the tree in TREES). The trait API lists the groups in an order
-- that is not guaranteed, so a tree with a known skill line id is placed by this table; for the other classes the
-- API order is used (unverified).
local TREE_ORDER = {
    WARRIOR = { "arms", "fury", "protection" }, PALADIN = { "holy", "protection", "retribution" },
    PRIEST = { "discipline", "holy", "shadow" }, SHAMAN = { "elemental", "enhancement", "restoration" },
    DRUID = { "balance", "feral", "restoration" },
}

local mainTree -- index (1..3) of the tree with the most points at the last talent read, nil when unknown
local talentState = "none" -- last read: "decided", "feral", "tie" or "none" (no points, API absent or unreadable)
local talentCache, talentDirty = nil, true
local lastRoleAt, roleTimer, forceRole

local function number(v)
    v = C.plain(v)
    if type(v) == "number" and v == v then
        return v
    end
    return nil
end

local function plainTable(v)
    v = C.plain(v)
    if type(v) == "table" then
        return v
    end
    return nil
end

local function playerClass()
    local _, class = C.guard("role.class", UnitClass, "player")
    class = C.plain(class)
    if type(class) == "string" then
        return class
    end
    return Situation.class
end

-- Spent points per tree group of the player's active talent group, in the order the API lists the groups, and the
-- skill line id of each group.
local function readGroupPoints()
    local info, traits = C_SpecializationInfo, C_Traits
    if not (info and traits and info.GetActiveSpecGroup and info.GetCombatConfigIDForSpecGroup and traits.GetConfigInfo
        and traits.GetGroupDisplayInfoByTreeID and traits.GetGroupCurrencyInfo) then
        return nil
    end
    local group = number(C.guard("role.talents", info.GetActiveSpecGroup))
    local configID = group and number(C.guard("role.talents", info.GetCombatConfigIDForSpecGroup, group))
    local config = configID and plainTable(C.guard("role.talents", traits.GetConfigInfo, configID))
    local treeIDs = config and plainTable(config.treeIDs)
    local treeID = treeIDs and #treeIDs == 1 and number(treeIDs[1])
    local headers = treeID and treeID > 0 and plainTable(C.guard("role.talents", traits.GetGroupDisplayInfoByTreeID, treeID))
    if not headers or #headers == 0 then
        return nil
    end
    local ids, skills = {}, {}
    for i = 1, #headers do
        local header = plainTable(headers[i])
        local id = header and number(header.groupID)
        if not id then
            return nil
        end
        ids[i], skills[i] = id, number(header.skillLineID)
    end
    local rows = plainTable(C.guard("role.talents", traits.GetGroupCurrencyInfo, configID, ids))
    if not rows then
        return nil
    end
    local points = {}
    for i = 1, #ids do
        points[i] = 0 -- a group without a currency row shows zero, as in the native talent frame
        for r = 1, #rows do
            local row = plainTable(rows[r])
            if row and number(row.traitNodeGroupID) == ids[i] then
                local currencies = plainTable(row.currencyInfos)
                if currencies and currencies[1] ~= nil then
                    local entry = plainTable(currencies[1])
                    local spent = entry and number(entry.spent)
                    if not spent or spent < 0 then
                        return nil
                    end
                    points[i] = spent
                end
            end
        end
    end
    return points, skills
end

-- Tree with the most spent points -> role. nil: API absent or unreadable, no points, tie, unknown tree, or Feral.
function Situation.InferFromTalents()
    talentState = "none"
    mainTree = nil
    local class = playerClass()
    if not class or not (TREES[class] or DAMAGE_ONLY[class]) then
        return nil
    end
    local points, skills = readGroupPoints()
    if not points then
        return nil
    end
    local total, best, bestIndex, tie = 0, -1, nil, false
    for i = 1, #points do
        total = total + points[i]
        if points[i] > best then
            best, bestIndex, tie = points[i], i, false
        elseif points[i] == best then
            tie = true
        end
    end
    if total <= 0 then
        return nil
    end
    if not tie then
        mainTree = bestIndex
        local order, known = TREE_ORDER[class], TREES[class] and skills[bestIndex] and TREES[class][skills[bestIndex]]
        if order and known then
            for i = 1, #order do
                if order[i] == known[1] then
                    mainTree = i
                end
            end
        end
    end
    if DAMAGE_ONLY[class] then
        talentState = "decided"
        return "DAMAGER"
    end
    if tie then
        talentState = "tie"
        return nil
    end
    for i = 1, #points do
        if not (skills[i] and TREES[class][skills[i]]) then
            return nil
        end
    end
    local tree = TREES[class][skills[bestIndex]]
    if tree[2] == "FERAL" then
        talentState = "feral"
        return nil
    end
    talentState = "decided"
    return tree[2]
end

-- Last resort, only reached when nothing stronger answered. It reads the current form each time it runs.
function Situation.Heuristic()
    local class = playerClass()
    if DAMAGE_ONLY[class] then
        return "DAMAGER"
    end
    if class == "DRUID" and (talentState == "feral" or talentState == "none") then
        local power, token = C.guard("role.heuristic", UnitPowerType, "player")
        power, token = number(power), C.plain(token)
        if power == RAGE or token == "RAGE" then
            return "TANK"
        elseif power == ENERGY or token == "ENERGY" then
            return "DAMAGER"
        end
    elseif class == "WARRIOR" and talentState ~= "decided" and GetShapeshiftFormID then
        if number(C.guard("role.heuristic", GetShapeshiftFormID)) == DEFENSIVE_STANCE then
            return "TANK"
        end
    end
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
    -- an instance for five players ("party" is the game's type of a dungeon): also when the player is alone in it
    if inInstance and kind == "party" then
        return "dungeon"
    end
    if C.guard("situation.group", IsInGroup) then
        return "party"
    end
    return "solo"
end

-- The situation whose settings stand in for `situation` where nothing of its own exists: the dungeon builds on the party,
-- every other situation stands for itself.
function Situation.Base(situation)
    if situation == "dungeon" then
        return "party"
    end
    return situation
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

-- The talent read is cached until a talent, specialization or trait event marks it stale.
local function talentRole()
    if talentDirty then
        talentDirty = false
        talentCache = C.guard("situation.talents", Situation.InferFromTalents)
    end
    return talentCache
end

-- The player's class and the index (1, 2 or 3, order of the talent window) of the tree with the most points; the
-- index is nil when unknown (no points, tie, API absent). Uses the cached talent read; ZUI_TREE_CHANGED fires when
-- the index changes.
function Situation.MainTree()
    if talentDirty then
        talentRole()
    end
    return playerClass(), mainTree
end

-- Order: manual setting, assigned group role, own specialization, talent points, heuristic, default.
local function detectRole()
    local manual = DB.Char().role
    if ROLES[manual] then
        return manual, "pinned"
    end
    local assigned = C.plain(C.guard("situation.assigned", UnitGroupRolesAssigned, "player"))
    if ROLES[assigned] then
        return assigned, "group"
    end
    local fromSpec = specializationRole()
    if ROLES[fromSpec] then
        return fromSpec, "spec"
    end
    local inferred = talentRole()
    if ROLES[inferred] then
        return inferred, "talents"
    end
    local guess = C.guard("situation.heuristic", Situation.Heuristic)
    if ROLES[guess] then
        return guess, "heuristic"
    end
    return "DAMAGER", "default"
end

-- For the dashboard: the active role and the step of the detection order that decided it
-- (pinned, group, spec, talents, heuristic or default).
function Situation.Explain()
    return { role = Situation.role, source = Situation.source }
end

local announce

-- A detected role change is announced at most once per ROLE_GAP seconds; a later change waits for the gap (and for
-- the end of combat), so a stance dance cannot make the layouts rebuild over and over. A change the player pins
-- by hand is a deliberate action: it is announced at once (after combat) and opens no window.
local function announceRole()
    if announced.role == Situation.role then
        return
    end
    local now = GetTime()
    local forced = forceRole
    if not forced and lastRoleAt and now - lastRoleAt < ROLE_GAP and C_Timer and C_Timer.After then
        if not roleTimer then
            roleTimer = true
            C_Timer.After(lastRoleAt + ROLE_GAP - now + 0.05, function()
                roleTimer = false
                E.AfterCombat("zui_situation", announce)
            end)
        end
        return
    end
    if announced.role ~= nil and not forced then
        lastRoleAt = now -- a pinned change and the initial value do not open a window
    end
    forceRole = false
    announced.role = Situation.role
    E.Fire("ZUI_ROLE_CHANGED", Situation.role)
end

announce = function()
    if announced.current ~= Situation.current then
        announced.current = Situation.current
        E.Fire("ZUI_SITUATION_CHANGED", Situation.current)
    end
    announceRole()
end

-- Values update immediately; the announcement waits for the end of combat.
function Situation.Refresh()
    local _, class = C.guard("situation.class", UnitClass, "player")
    Situation.class = C.plain(class) or Situation.class
    Situation.current = detectSituation()
    talentRole() -- keeps the main tree current even when an earlier step decides the role
    Situation.role, Situation.source = detectRole()
    if announced.tree ~= mainTree or announced.treeClass ~= Situation.class then
        announced.tree, announced.treeClass = mainTree, Situation.class
        E.Fire("ZUI_TREE_CHANGED", mainTree)
    end
    if announced.current ~= Situation.current or announced.role ~= Situation.role then
        E.AfterCombat("zui_situation", announce)
    end
end

local function scheduleRefresh()
    E.NextFrame("zui_situation_refresh", Situation.Refresh)
end

local function talentsChanged()
    talentDirty = true
    scheduleRefresh()
end

-- Group and zone events only refresh (the form based heuristic is read again); entering the world and the
-- talent and trait events also mark the cached talent read stale.
local EVENTS = { "GROUP_ROSTER_UPDATE", "ZONE_CHANGED_NEW_AREA", "PLAYER_ROLES_ASSIGNED" }
local TALENT_EVENTS = { "PLAYER_ENTERING_WORLD", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_TALENT_UPDATE",
    "TRAIT_CONFIG_UPDATED", "TRAIT_TREE_CURRENCY_INFO_UPDATED" }

function Situation.Start()
    talentDirty = true
    Situation.Refresh()
    announced.current, announced.role = Situation.current, Situation.role
    if started then
        return
    end
    started = true
    for i = 1, #EVENTS do
        E.On(EVENTS[i], scheduleRefresh, "situation")
    end
    for i = 1, #TALENT_EVENTS do
        E.On(TALENT_EVENTS[i], talentsChanged, "situation")
    end
    -- Only a druid reads the form (power type). A warrior stance is read on every other refresh: the shapeshift
    -- event stays unregistered for classes that have no use for it.
    if Situation.class == "DRUID" then
        E.On("UPDATE_SHAPESHIFT_FORM", scheduleRefresh, "situation")
    end
end

-- The roles a class can take, as a new list in the fixed order TANK, HEALER, DAMAGER (`class` defaults to the
-- player's). A Feral tree counts as tank and damage; an unknown class can take all three.
function Situation.PossibleRoles(class)
    class = class or playerClass()
    local can = {}
    if DAMAGE_ONLY[class] then
        can.DAMAGER = true
    elseif TREES[class] then
        for _, tree in pairs(TREES[class]) do
            if tree[2] == "FERAL" then
                can.TANK, can.DAMAGER = true, true
            else
                can[tree[2]] = true
            end
        end
    else
        can.TANK, can.HEALER, can.DAMAGER = true, true, true
    end
    local out = {}
    for _, role in ipairs({ "TANK", "HEALER", "DAMAGER" }) do
        if can[role] then
            out[#out + 1] = role
        end
    end
    return out
end

-- nil clears the manual choice and returns to automatic detection.
function Situation.SetRole(role)
    if role ~= nil and not ROLES[role] then
        return false
    end
    DB.Char().role = role
    forceRole = true
    Situation.Refresh()
    forceRole = forceRole and announced.role ~= Situation.role
    return true
end
