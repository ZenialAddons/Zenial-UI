local ADDON, ns = ...

local C, E, DB = ns.C, ns.E, ns.DB
local SK = ns.Skins

local type, ipairs, tostring = type, ipairs, tostring

-- The order "area first" of the quest tracker (area "tracker", setting trackerZoneFirst, on by default): tracked quests of the
-- player's area come first, the other tracked quests after them. The tracker lists the watch list in its order, so only that order
-- is changed, never which quests are tracked, and Blizzard's frames and blocks are not touched. The way is chosen at run time:
--
-- A. The client has the CVar trackQuestSorting (Blizzard's "sort quests by proximity"; its values were "top" and "proximity"): it is
--    set to "proximity" and the client sorts by itself. The value it had before is kept per character (DB.Char().questSortOriginal)
--    and put back when the setting or the area goes off, or at the next login while they are off (the module switched off takes a
--    reload, so that is where it comes back). A value of "proximity" the player already had is neither kept nor changed.
-- B. Without the CVar: on a change of the player's map (and when the setting goes on) the watch list is put in order: the tracked
--    quests of the area (SK.Hint.AreaQuests, the same test as the hint line) first, each part in the order it had. A quest is moved
--    by RemoveQuestWatch and AddQuestWatch with the watch type it had, all within one call; a quest of the list that is not tracked
--    after it is tracked again at once. Where the client puts an added quest (top or end) is found by the first move and kept.
--    The pass waits for the next frame (the quest log is not in the middle of an update), for the end of combat, of an encounter
--    and for the world map to close (the client's watch events run its tracker and map pins inside the call). It changes nothing
--    when the order is right, the player's own changes of the watch list are left as they are until the next change of the map,
--    and its own edits start no pass (it listens to no watch event, and a pass inside a pass returns at once). When the client
--    does not take the order the same quests stay tracked and there is no new try on the same map.
local AREA = "tracker"
local CVAR, PROXIMITY = "trackQuestSorting", "proximity"
local KEY = "zui_skins_tracker_sort"

local Sort = {}
SK.Sort = Sort

local mode = "off"       -- "proximity" (A), "reorder" (B), "off"
local lastMap = nil      -- the map of the last finished pass of B
local owed = false       -- a pass of B is owed (a zone event, the setting on, a wait that ended)
local force = false      -- the next pass runs on the same map too (the setting went on)
local pending = false
local busy = false
local insertAt = nil     -- where AddQuestWatch puts a quest: "top", "end"; "unknown" when neither
local mapHooked = false
local runPass

local function plain(v)
    return (type(v) == "number" or type(v) == "string") and not C.secret(v)
end

-- The CVar ------------------------------------------------------------------------------------------------------------------

local function getCVar()
    local api = _G.C_CVar
    local fn = type(api) == "table" and api.GetCVar or _G.GetCVar
    if type(fn) ~= "function" then
        return nil
    end
    local value = C.call(fn, CVAR)
    if value == nil or C.secret(value) then
        return nil
    end
    return tostring(value)
end

local function setCVar(value)
    local api = _G.C_CVar
    local fn = type(api) == "table" and api.SetCVar or _G.SetCVar
    if type(fn) ~= "function" then
        return false
    end
    local ok, result = pcall(fn, CVAR, value)
    if not ok then
        C.LogFailure(SK.Key(AREA) .. ".sort.cvar", result)
        return false
    end
    return result ~= false
end

local function proximityNow()
    local current = getCVar()
    if current == nil or current == PROXIMITY then
        return
    end
    local char = DB.Char()
    if type(char.questSortOriginal) ~= "string" then
        char.questSortOriginal = current
    end
    setCVar(PROXIMITY)
end

local function restoreNow()
    local char = DB.Char()
    local saved = char.questSortOriginal
    if type(saved) ~= "string" then
        return
    end
    local current = getCVar()
    if current == nil or current == saved or setCVar(saved) then
        char.questSortOriginal = nil
    end
end

local function restoreCVar()
    E.AfterCombat(KEY .. "_cvar", function()
        C.guard(SK.Key(AREA) .. ".sort", restoreNow)
    end)
end

-- The watch list (B) -------------------------------------------------------------------------------------------------------------

local function questLog()
    local QL = _G.C_QuestLog
    if type(QL) == "table" and type(QL.GetNumQuestWatches) == "function" and type(QL.GetQuestIDForQuestWatchIndex) == "function"
        and type(QL.AddQuestWatch) == "function" and type(QL.RemoveQuestWatch) == "function" then
        return QL
    end
end

-- The tracked quest ids in their order; nil when one cannot be read.
local function readWatches(QL)
    local total = C.call(QL.GetNumQuestWatches)
    if type(total) ~= "number" or C.secret(total) then
        return nil
    end
    local ids = {}
    for i = 1, total do
        local id = C.call(QL.GetQuestIDForQuestWatchIndex, i)
        if type(id) ~= "number" or C.secret(id) then
            return nil
        end
        ids[#ids + 1] = id
    end
    return ids
end

local function same(a, b)
    if #a ~= #b then
        return false
    end
    for i = 1, #a do
        if a[i] ~= b[i] then
            return false
        end
    end
    return true
end

local function positionOf(ids, id)
    for i = 1, #ids do
        if ids[i] == id then
            return i
        end
    end
end

-- Removes and adds one quest with the watch type it had.
local function move(QL, id, kinds)
    C.call(QL.RemoveQuestWatch, id)
    if kinds[id] ~= nil then
        C.call(QL.AddQuestWatch, id, kinds[id])
    else
        C.call(QL.AddQuestWatch, id)
    end
end

-- Moves quests until the list is `want` (an order of the same quests), for a client that adds at `where`.
local function arrange(QL, want, kinds, where)
    local now = readWatches(QL)
    if not now or #now ~= #want then
        return
    end
    if where == "top" then
        local last
        for i = #want, 1, -1 do
            if now[i] ~= want[i] then
                last = i
                break
            end
        end
        for i = last or 0, 1, -1 do
            move(QL, want[i], kinds)
        end
    else
        local first
        for i = 1, #want do
            if now[i] ~= want[i] then
                first = i
                break
            end
        end
        if first then
            for i = first, #want do
                move(QL, want[i], kinds)
            end
        end
    end
end

-- Every quest of `ids` that is not tracked any more is tracked again.
local function keepSet(QL, ids, kinds)
    local now = readWatches(QL) or {}
    local tracked = {}
    for _, id in ipairs(now) do
        tracked[id] = true
    end
    for _, id in ipairs(ids) do
        if not tracked[id] then
            if kinds[id] ~= nil then
                C.call(QL.AddQuestWatch, id, kinds[id])
            else
                C.call(QL.AddQuestWatch, id)
            end
        end
    end
end

local function reorder(QL, ids, want)
    local kinds = {}
    if type(QL.GetQuestWatchType) == "function" then
        for _, id in ipairs(ids) do
            local kind = C.call(QL.GetQuestWatchType, id)
            if type(kind) == "number" and not C.secret(kind) then
                kinds[id] = kind
            end
        end
    end
    if insertAt == nil then
        -- the first move tells where the client adds: the last quest out of place of the order "top" goes to the top or the end
        local last
        for i = #want, 1, -1 do
            if ids[i] ~= want[i] then
                last = i
                break
            end
        end
        move(QL, want[last], kinds)
        local now = readWatches(QL)
        local at = now and positionOf(now, want[last])
        if at == 1 and #now > 1 then
            insertAt = "top"
        elseif at ~= nil and at == #now then
            insertAt = "end"
        else
            insertAt = "unknown"
        end
    end
    if insertAt == "top" or insertAt == "end" then
        arrange(QL, want, kinds, insertAt)
    end
    keepSet(QL, ids, kinds)
end

local function mapOpen()
    local map = _G.WorldMapFrame
    return type(map) == "table" and type(map.IsShown) == "function" and map:IsShown() == true
end

local function encounter()
    local api = _G.C_InstanceEncounter
    return type(api) == "table" and type(api.IsEncounterInProgress) == "function" and C.call(api.IsEncounterInProgress) == true
end

local function hookMap()
    if mapHooked then
        return
    end
    local map = _G.WorldMapFrame
    if type(map) ~= "table" or type(map.HookScript) ~= "function" then
        return
    end
    mapHooked = true
    C.guard(SK.Key(AREA) .. ".sort.map", function()
        map:HookScript("OnHide", function()
            if owed then
                Sort.Request()
            end
        end)
        return true
    end)
end

local function pass()
    pending = false
    if mode ~= "reorder" or busy or not owed then
        return
    end
    if C.inCombat() then
        E.AfterCombat(KEY, function() Sort.Request() end)
        return
    end
    if encounter() then
        return -- ENCOUNTER_END asks again
    end
    if mapOpen() then
        return hookMap() -- closing the map asks again
    end
    local QL = questLog()
    local Hint = SK.Hint
    if not QL or type(Hint) ~= "table" then
        owed = false
        return
    end
    local area, _, mapID = Hint.AreaQuests()
    local entries = type(QL.GetNumQuestLogEntries) == "function" and C.call(QL.GetNumQuestLogEntries)
    if area == nil or not plain(mapID) or entries == 0 then
        return -- not ready (a loading screen): the next quest log or zone event asks again
    end
    if mapID == lastMap and not force then
        owed = false
        return
    end
    local ids = readWatches(QL)
    if not ids then
        return
    end
    owed, force, lastMap = false, false, mapID
    local want = {}
    for _, id in ipairs(ids) do
        if area[id] then
            want[#want + 1] = id
        end
    end
    for _, id in ipairs(ids) do
        if not area[id] then
            want[#want + 1] = id
        end
    end
    if same(ids, want) then
        return
    end
    busy = true
    local ok, err = pcall(reorder, QL, ids, want)
    busy = false
    if not ok then
        error(err, 0)
    end
end

function runPass()
    C.guard("skins." .. AREA .. ".sort", pass)
end

-- One pass in the next frame, however many events came. `again` makes it run on the same map too.
function Sort.Request(again)
    if mode ~= "reorder" then
        return
    end
    owed = true
    if again == true then
        force = true
    end
    if pending or busy then
        return
    end
    pending = true
    E.NextFrame(KEY, runPass)
end

-- Switching -----------------------------------------------------------------------------------------------------------------------

-- The settings of the area while it is on and the order is wanted. Sync runs from the area's own apply, which also runs while the
-- module starts (before SK.Active is true); the check at a loading screen asks whether the module runs.
local function wanted(running)
    local cfg
    if running then
        cfg = SK.Active(AREA)
    else
        cfg = SK.Switch(AREA)
    end
    return cfg ~= nil and cfg.trackerZoneFirst ~= false
end

-- The area applied its settings (start, a setting, the profile): the way follows them.
function Sort.Sync()
    if not wanted(false) then
        return Sort.Restore()
    end
    if getCVar() ~= nil then
        mode = "proximity"
        E.AfterCombat(KEY .. "_cvar", function()
            C.guard(SK.Key(AREA) .. ".sort", proximityNow)
        end)
        return
    end
    if mode ~= "reorder" then
        mode = "reorder"
        Sort.Request(true)
    end
end

-- The setting or the area went off: no more passes, the CVar's old value back.
function Sort.Restore()
    mode, owed, force, lastMap = "off", false, false, nil
    restoreCVar()
end

local ZONE_EVENTS = { "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD", "ENCOUNTER_END" }
local installed = false
function Sort.Install()
    if installed then
        return
    end
    installed = true
    for _, event in ipairs(ZONE_EVENTS) do
        E.On(event, function() Sort.Request() end, "skins")
    end
    -- a pass that found the quest log empty (a loading screen) is still owed
    E.On("QUEST_LOG_UPDATE", function()
        if owed and not pending then
            Sort.Request()
        end
    end, "skins")
end

-- At every loading screen while the order is off (also with the module off): a value kept from before goes back.
-- (Fixed functions and keys: nothing is made per event.)
local GUARD, LOGIN = "skins." .. AREA .. ".sort", KEY .. "_login"
local function loginCheck()
    if not wanted(true) then
        C.guard(GUARD, restoreNow)
    end
end
E.On("PLAYER_ENTERING_WORLD", function()
    E.NextFrame(LOGIN, loginCheck)
end, "skins_sort")

-- For the probe: the way that runs, the CVar ("<kept>/<current>", "missing" without it), where the client adds a watch.
function Sort.State()
    local current = getCVar()
    local cvar = "missing"
    if current ~= nil then
        local saved = DB.Char().questSortOriginal
        cvar = type(saved) == "string" and (saved .. "/" .. current) or current
    end
    return mode, cvar, insertAt
end
