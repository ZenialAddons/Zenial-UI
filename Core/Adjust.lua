local ADDON, ns = ...

local E, DB, L = ns.E, ns.DB, ns.L
local U = DB.util
local deepCopy, deepEqual, split, getIn, setIn = U.deepCopy, U.deepEqual, U.split, U.getIn, U.setIn

-- Adjustments: single settings that differ per role and per situation, without a second profile.
--   saved in the profile:  adjust = { roles = { TANK = { [path] = value }, ... }, situations = { solo = { ... }, ... } }
-- DB.profile always holds the effective values: the default, the setting of the profile, the adjustments of the
-- current situation and above them those of the current role (the role wins). The dungeon builds on the party: in a
-- dungeon the party lane applies first, then the dungeon lane, then the role. The modules keep reading DB.profile;
-- DB.Set and DB.Reset still change the setting of the profile (DB.Base), whatever a lane overrides.
local Adjust = {}
DB.Adjust = Adjust

local KINDS = {
    roles = { TANK = true, HEALER = true, DAMAGER = true },
    situations = { solo = true, party = true, dungeon = true, raid = true, pvp = true },
}
local KIND_ORDER = { { "roles", { "TANK", "HEALER", "DAMAGER" } }, { "situations", { "solo", "party", "dungeon", "raid", "pvp" } } }
local MAX_ENTRIES = 300
-- Whole parts of the profile that never differ per lane: the adjustments, the layouts and their mapping.
local FORBIDDEN = { adjust = true, layouts = true, auto = true, activeLayout = true }

-- state.situation / state.role: the lanes applied last; state.map: path -> value of the adjustments in force
local state = { map = {} }
local live = false -- set by Adjust.Start once Situation has its first values; before that nothing is announced

DB.RegisterOpen("adjust", function(value)
    return Adjust.Clean(value)
end)

-- Settings a module keeps in step with the layout (the size of a frame: the layout item holds it, a resize of the item is
-- written back to the setting). An adjustment there would end up in the layout and then in the setting of the profile, so
-- the module names its paths: a pattern in which `*` stands for exactly one segment ("modules.unitframes.*.width").
local denied = {}

function Adjust.Deny(pattern)
    denied[#denied + 1] = split(pattern)
end

local function matches(pattern, keys)
    if #pattern ~= #keys then
        return false
    end
    for i = 1, #pattern do
        if pattern[i] ~= "*" and pattern[i] ~= keys[i] then
            return false
        end
    end
    return true
end

-- True when the path belongs to the layout (see Adjust.Deny).
function Adjust.Denied(path)
    local keys = split(path or "")
    for i = 1, #denied do
        if matches(denied[i], keys) then
            return true
        end
    end
    return false
end

-- Paths and values ---------------------------------------------------------------------------------------------------

-- The path as a list of keys and its default value when the path can differ per lane, else nil and a reason.
local function check(path)
    if type(path) ~= "string" then
        return nil, "path"
    end
    local keys = split(path)
    if #keys == 0 or table.concat(keys, ".") ~= path or FORBIDDEN[keys[1]] then
        return nil, "path"
    end
    if keys[1] == "modules" and #keys == 3 and keys[3] == "enabled" then
        return nil, "path" -- switching a whole module on or off
    end
    if U.openIndex(keys) then
        return nil, "path"
    end
    for i = 1, #denied do
        if matches(denied[i], keys) then
            return nil, "layout"
        end
    end
    local default = U.defaultAt(keys)
    if default == nil then
        return nil, "unknown"
    end
    local kind = type(default)
    if kind == "table" then
        if not (U.isLeaf(default) and U.isColor(default)) then
            return nil, "path"
        end
    elseif kind ~= "number" and kind ~= "boolean" and kind ~= "string" then
        return nil, "path"
    end
    return keys, default
end

-- The value as DB.Set would keep it (numbers clamped), a copy; nil when the type or the range is wrong. A value equal to
-- the default is kept: it overrides a base that differs from the default.
local function cleanValue(path, value, default)
    if type(default) == "table" then
        if type(value) ~= "table" or not U.validArray(value, default, path) then
            return nil
        end
        return deepCopy(value)
    end
    if type(value) ~= type(default) then
        return nil
    end
    if type(value) == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            return nil
        end
        return U.clamp(path, value)
    end
    return value
end

function Adjust.Allowed(path)
    return check(path) ~= nil
end

local function sortedPaths(map)
    local paths = {}
    for path in pairs(map) do
        paths[#paths + 1] = path
    end
    table.sort(paths)
    return paths
end

local function cleanLane(source)
    if type(source) ~= "table" then
        return nil
    end
    local out, n = nil, 0
    local paths = {}
    for path in pairs(source) do
        if type(path) == "string" then
            paths[#paths + 1] = path
        end
    end
    table.sort(paths)
    for i = 1, #paths do
        local path = paths[i]
        local keys, default = check(path)
        if keys and n < MAX_ENTRIES then
            local value = cleanValue(path, source[path], default)
            if value ~= nil then
                out = out or {}
                out[path] = value
                n = n + 1
            end
        end
    end
    return out
end

-- The validator of the open table "adjust" (load, profile import): only the eight known lanes, only paths that may
-- differ, values of the right type and range, at most 300 entries per lane.
function Adjust.Clean(value)
    if type(value) ~= "table" then
        return nil
    end
    local out = {}
    for kind, names in pairs(KINDS) do
        local source = value[kind]
        if type(source) == "table" then
            for name in pairs(names) do
                local lane = cleanLane(source[name])
                if lane then
                    out[kind] = out[kind] or {}
                    out[kind][name] = lane
                end
            end
        end
    end
    return out
end

-- Storage ---------------------------------------------------------------------------------------------------------------

-- The lane table in the saved profile, nil when there is none; with `create` it is made.
local function lane(kind, key, create)
    local root = U.savedRoot()
    if not root then
        return nil
    end
    local adjust = root.adjust
    if not adjust then
        if not create then
            return nil
        end
        adjust = {}
        root.adjust = adjust
        DB.profile.adjust = adjust
    end
    local group = adjust[kind]
    if not group then
        if not create then
            return nil
        end
        group = {}
        adjust[kind] = group
    end
    local map = group[key]
    if not map and create then
        map = {}
        group[key] = map
    end
    return map
end

-- Drops what is empty after a removal, so that a profile without adjustments has no `adjust` key.
local function prune()
    local root = U.savedRoot()
    local adjust = root and root.adjust
    if not adjust then
        return
    end
    for kind, group in pairs(adjust) do
        for key, map in pairs(group) do
            if next(map) == nil then
                group[key] = nil
            end
        end
        if next(group) == nil then
            adjust[kind] = nil
        end
    end
    if next(adjust) == nil then
        root.adjust = nil
        DB.profile.adjust = {}
    end
end

local function validLane(kind, key)
    local names = KINDS[kind]
    if not names then
        return false, "kind"
    end
    if not names[key] then
        return false, "key"
    end
    return true
end

function Adjust.Get(kind, key, path)
    local map = lane(kind, key)
    local value = map and map[path]
    if type(value) == "table" then
        return deepCopy(value)
    end
    return value
end

function Adjust.List(kind, key)
    local map = lane(kind, key)
    return map and sortedPaths(map) or {}
end

function Adjust.Count(kind, key)
    local map = lane(kind, key)
    local n = 0
    for _ in pairs(map or {}) do
        n = n + 1
    end
    return n
end

-- The lanes that hold an adjustment of the path, in the fixed order roles then situations: a list of
-- { kind, key, value } or nil. Nothing is allocated when there is none.
function Adjust.Where(path)
    local out
    for _, group in ipairs(KIND_ORDER) do
        local kind = group[1]
        for _, key in ipairs(group[2]) do
            local map = lane(kind, key)
            local value = map and map[path]
            if value ~= nil then
                out = out or {}
                out[#out + 1] = { kind = kind, key = key, value = deepCopy(value) }
            end
        end
    end
    return out
end

function Adjust.Has(path)
    local root = U.savedRoot()
    local adjust = root and root.adjust
    if not adjust then
        return false
    end
    for _, group in ipairs(KIND_ORDER) do
        local lanes = adjust[group[1]]
        for _, key in ipairs(group[2]) do
            local map = lanes and lanes[key]
            if map and map[path] ~= nil then
                return true
            end
        end
    end
    return false
end

-- True while a lane in force overrides the path.
function Adjust.IsActive(path)
    return state.map[path] ~= nil
end

function Adjust.HasActive()
    return next(state.map) ~= nil
end

-- Switching ---------------------------------------------------------------------------------------------------------------

local function currentLanes()
    local S = ns.Situation
    return S and S.current or "solo", S and S.role or "DAMAGER"
end

-- The lanes applied last, or the ones Situation holds before anything was applied.
function Adjust.Active()
    if state.situation then
        return state.situation, state.role
    end
    return currentLanes()
end

-- The situation lanes in force, lowest first: the base of the situation (the party for a dungeon), then the situation.
local function situationLanes(situation)
    local base = ns.Situation and ns.Situation.Base and ns.Situation.Base(situation) or situation
    if base ~= situation then
        return base, situation
    end
    return situation
end

-- True while the lane of the kind is one of those in force.
function Adjust.InForce(kind, key)
    if kind == "roles" then
        return key == (state.role or select(2, currentLanes()))
    end
    local situation = state.situation or currentLanes()
    local first, second = situationLanes(situation)
    return key == first or key == second
end

-- The adjustments in force: the situation first (the party before the dungeon), the role above it.
local function wanted(situation, role)
    local out = {}
    local first, second = situationLanes(situation)
    for path, value in pairs(lane("situations", first) or {}) do
        out[path] = value
    end
    for path, value in pairs(second and lane("situations", second) or {}) do
        out[path] = value
    end
    local roles = lane("roles", role)
    for path, value in pairs(roles or {}) do
        out[path] = value
    end
    return out
end

-- Brings DB.profile to the values the lanes in force give. Fires ZUI_SETTING_CHANGED once for every path whose value
-- changed (`fire`), and returns how many did.
local function resync(fire)
    local want = wanted(state.situation, state.role)
    local old = state.map
    local changed
    local function consider(path)
        local keys = split(path)
        local target = want[path]
        if target == nil then
            target = DB.Base(path)
        else
            target = deepCopy(target)
        end
        if not deepEqual(getIn(DB.profile, keys), target) then
            setIn(DB.profile, keys, target)
            changed = changed or {}
            changed[#changed + 1] = path
        end
    end
    for path in pairs(want) do
        consider(path)
    end
    for path in pairs(old) do
        if want[path] == nil then
            consider(path)
        end
    end
    state.map = want
    if not changed then
        return 0
    end
    table.sort(changed)
    if fire then
        for i = 1, #changed do
            E.Fire("ZUI_SETTING_CHANGED", changed[i])
        end
    end
    return #changed
end

-- Brings one path in line after its adjustment was written or removed in a lane in force.
local function syncPath(path)
    local role = lane("roles", state.role)
    local first, second = situationLanes(state.situation)
    local value = role and role[path]
    if value == nil and second then
        local map = lane("situations", second)
        value = map and map[path]
    end
    if value == nil then
        local map = lane("situations", first)
        value = map and map[path]
    end
    state.map[path] = value
    -- only a missing value falls back to the setting of the profile: an adjustment `false` is a value of its own (as in
    -- resync)
    local target
    if value == nil then
        target = DB.Base(path)
    else
        target = deepCopy(value)
    end
    local keys = split(path)
    if not deepEqual(getIn(DB.profile, keys), target) then
        setIn(DB.profile, keys, target)
        E.Fire("ZUI_SETTING_CHANGED", path)
    end
end

-- DB.profile was just built from the saved profile: put the lanes in force on top of it (no events, the profile message
-- follows).
function Adjust.Rebuild()
    state.map = {}
    if not state.situation then
        state.situation, state.role = currentLanes()
    end
    local root = U.savedRoot()
    DB.profile.adjust = root and root.adjust or DB.profile.adjust
    resync(false)
end

-- After DB.Set or DB.Reset wrote the setting of the profile: what a lane in force overrides at or below the path keeps its
-- value.
function Adjust.Keep(path)
    local map = state.map
    if next(map) == nil then
        return
    end
    local prefix = path .. "."
    for p, value in pairs(map) do
        if p == path or string.sub(p, 1, #prefix) == prefix then
            setIn(DB.profile, split(p), deepCopy(value))
        end
    end
end

-- Switches to the situation and role Situation holds now.
function Adjust.Apply()
    state.situation, state.role = currentLanes()
    return resync(true)
end

local function roleName(role)
    return ns.Names and ns.Names.Role(role) or tostring(role)
end

local function situationName(situation)
    return ns.Names and ns.Names.Situation(situation) or tostring(situation)
end

local function names(situation, role)
    local out = {}
    if Adjust.Count("roles", role) > 0 then
        out[#out + 1] = roleName(role)
    end
    local first, second = situationLanes(situation)
    if Adjust.Count("situations", first) > 0 then
        out[#out + 1] = situationName(first)
    end
    if second and Adjust.Count("situations", second) > 0 then
        out[#out + 1] = situationName(second)
    end
    return out
end

-- A switch the player can notice: Apply and one line in the chat when a value changed.
function Adjust.Switch()
    local before = #names(state.situation, state.role) > 0
    local changed = Adjust.Apply()
    if changed == 0 then
        return
    end
    local now = names(state.situation, state.role)
    if #now > 0 then
        ns.Print(string.format(L("Anpassungen aktiv: %s", "Adjustments active: %s"), table.concat(now, ", ")))
    elseif before then
        ns.Print(L("Anpassungen aus.", "Adjustments off."))
    end
end

-- Called once after Situation.Start: from here on a change of situation or role is a switch. The first values apply
-- without a message.
function Adjust.Start()
    live = true
    state.situation, state.role = currentLanes()
    resync(true)
end

local function onChange()
    if live then
        E.AfterCombat("zui_adjust", Adjust.Switch)
    end
end
E.On("ZUI_ROLE_CHANGED", onChange, "adjust")
E.On("ZUI_SITUATION_CHANGED", onChange, "adjust")

-- Writing ---------------------------------------------------------------------------------------------------------------------

-- Sets (or with a nil value removes) the adjustment of a path for a role or a situation. Returns true, or false and a
-- reason: kind, key, path, unknown, type, limit, state.
function Adjust.Set(kind, key, path, value)
    local okLane, why = validLane(kind, key)
    if not okLane then
        return false, why
    end
    if not DB.profile then
        return false, "state"
    end
    local keys, default = check(path)
    if not keys then
        return false, default
    end
    local map = lane(kind, key)
    if value == nil then
        if not map or map[path] == nil then
            return true
        end
        map[path] = nil
        prune()
    else
        local clean = cleanValue(path, value, default)
        if clean == nil then
            return false, "type"
        end
        if (not map or map[path] == nil) and Adjust.Count(kind, key) >= MAX_ENTRIES then
            return false, "limit"
        end
        map = lane(kind, key, true)
        map[path] = clean
    end
    if (kind == "roles" and key == state.role) or (kind == "situations" and Adjust.InForce(kind, key)) then
        syncPath(path)
    end
    E.Fire("ZUI_ADJUST_CHANGED", kind, key, path)
    return true
end
