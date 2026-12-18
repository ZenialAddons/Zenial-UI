local ADDON, ns = ...

local C, E = ns.C, ns.E
local SK = ns.Skins

local type, ipairs, tostring = type, ipairs, tostring

-- The order "area first" of the quest tracker (area "tracker", setting trackerZoneFirst, on by default): tracked quests of the
-- player's area come first, the other tracked quests after them. The tracker lists the watch list in its order, so only that order
-- is changed, never which quests are tracked, and Blizzard's frames and blocks are not touched.
--
-- The client sorts the watch list by distance itself (C_QuestLog.SortQuestWatches on ZONE_CHANGED_NEW_AREA, and on ZONE_CHANGED with
-- a new map); the old CVar trackQuestSorting is not read by the current interface (the probe shows it for information only). So the
-- watch list is put in order one frame after a change of the map, after ZONE_CHANGED_NEW_AREA on the same map too (the client sorted
-- again there) and when the setting goes on: the tracked quests of the area (SK.Hint.AreaQuests, the same test as the hint line)
-- first, each part in the order it had. A quest is moved by RemoveQuestWatch and AddQuestWatch (by quest id), all
-- within one call. After each move the quest must be tracked again; when it is not, it is added once more, the pass stops and no
-- further pass runs this session (failure log "skins.tracker.sort.readd"). Afterwards (outside the protected moves) every quest of
-- the list that is not tracked is tracked again, and the super-tracked quest (the client clears it when its watch is removed:
-- QuestSuperTracking OnQuestWatchChanged) is set again. Where the client puts an added quest (top or end) is learned by the first
-- move; an order the client does not take also stops further passes this session.
-- No pass: in combat (after it), during an encounter (after ENCOUNTER_END), with the world map open (after it closes), while the
-- player is restricted by the new player experience, when a quest that would move is disabled for the session, while the area or
-- the module is off or its breaker is open. A right order is not touched; the player's own changes of the watch list stay until the
-- next map change; the pass's own edits start no pass (no watch event is listened to, a pass inside a pass returns at once).
-- Nearest first (owner's choice 2026-12-11, "Aufräumen + grob sortiert"): within each part the quests are ordered by their distance
-- (C_QuestLog.GetDistanceSqToQuest), in steps of NEAR yards so that neighbouring quests keep their order instead of swapping on
-- every step; a quest without a distance (another continent, no position) keeps its place behind the ones with one. Besides the
-- map change, the order is looked at every LOOK seconds while the player stands still and is not fighting, so moving watches
-- never makes the tracker flicker while walking. Without the distance API the parts keep the order they had.
local AREA = "tracker"
local NEAR = 50
local LOOK = 15
local CVAR = "trackQuestSorting"
local KEY = "zui_skins_tracker_sort"
local LOOK_KEY = "zui_skins_tracker_sort_look"
local GUARD = "skins." .. AREA .. ".sort"

local Sort = {}
SK.Sort = Sort

-- The mark of the module's own edits of the watch list (shared with TrackerAuto.lua): between BeginOwnEdit and EndOwnEdit every
-- watch change and every watch event is the module's own, never the player's. A pass of one part never starts a pass of the other
-- from its own edits: the order only moves quests, the automatic tracking only reads which quests are tracked.
local ownDepth = 0
function SK.BeginOwnEdit()
    ownDepth = ownDepth + 1
end
function SK.EndOwnEdit()
    ownDepth = ownDepth > 0 and ownDepth - 1 or 0
end
function SK.OwnEditing()
    return ownDepth > 0
end

-- Watch edits go to the server, which answers too many requests in a short time with ERR_GENERIC_THROTTLE ("Ihr macht das zu
-- schnell"; 18 adds and removes within one frame on entering Undercity did, ZThrottle 2026-12-13). Both parts share one budget:
-- a new edit (a remove, an add, a move of two) starts only while it fits into WatchLimits.calls per WatchLimits.window seconds; a pass
-- that runs out stops and is asked for again when the window is over. Re-adding a quest a pass took off always runs (spent too),
-- so the budget never costs a tracked quest.
SK.WatchLimits = { calls = 6, window = 2 } -- a table so the tests can widen it
local watchSpent, watchStart = 0, nil

local function watchClock()
    local now = _G.GetTime and _G.GetTime() or 0
    if watchStart == nil or now - watchStart >= SK.WatchLimits.window then
        watchStart, watchSpent = now, 0
    end
    return now
end

-- Whether `n` more watch calls fit into the current window.
function SK.WatchRoom(n)
    watchClock()
    return watchSpent + n <= SK.WatchLimits.calls
end

-- Counts `n` watch calls made.
local watchEdits = 0
function SK.WatchSpend(n)
    watchClock()
    watchSpent = watchSpent + n
    watchEdits = watchEdits + n
end

-- How many watch calls were made in all (a pass compares it before and after to know whether it edited the list).
function SK.WatchEdits()
    return watchEdits
end

-- The module edits the watch list only out of combat: the edit fires QUEST_WATCH_LIST_CHANGED at once, which marks the quest
-- tracker dirty from addon code, and its next layout pass then runs tainted and can break off in combat (protected quest item
-- buttons), leaving blocks at old anchors. True (and the wish is kept for the end of combat) while the player is in combat.
local combatCut = false
function SK.WatchCombat()
    if C.inCombat() then
        combatCut = true
        return true
    end
    return false
end

-- Whether a watch edit was refused for combat since the last call (the pass then asks again after the combat).
function SK.TakeCombatCut()
    local was = combatCut
    combatCut = false
    return was
end

-- Lays the whole quest tracker out once, right after the module's edits of the watch list and still out of combat, so that it is
-- finished before a fight starts. ObjectiveTrackerManager:UpdateAll() calls Update() of every tracker container, which updates all
-- modules and clears their dirty marks (Blizzard_ObjectiveTrackerManager.lua UpdateAll, Blizzard_ObjectiveTrackerContainer.lua
-- Update, Blizzard_ObjectiveTrackerModule.lua Update; the Forever client has the same tracker modules as global frames). Without
-- the function nothing happens.
function SK.RedrawTracker()
    if C.inCombat() then
        return false
    end
    local manager = _G.ObjectiveTrackerManager
    if type(manager) ~= "table" or type(manager.UpdateAll) ~= "function" then
        return false
    end
    return (pcall(manager.UpdateAll, manager))
end

-- Calls `fn` once when the current window is over (one timer per key).
local watchWaits = {}
function SK.WatchLater(key, fn)
    if watchWaits[key] or not (_G.C_Timer and _G.C_Timer.After) then
        return
    end
    watchWaits[key] = true
    local left = SK.WatchLimits.window - (watchClock() - watchStart)
    _G.C_Timer.After(math.max(left, 0.1) + 0.05, function()
        watchWaits[key] = nil
        fn()
    end)
end

local mode = "off"       -- "reorder", "off"
local lastMap = nil      -- the map of the last finished pass
local owed = false       -- a pass is owed (a zone event, the setting on, a wait that ended)
local force = false      -- the next pass runs on the same map too
local pending = false
local busy = false
local insertAt = nil     -- where AddQuestWatch puts a quest: "top", "end"; "unknown" stops the passes
local mapHooked = false
local seenMap = nil      -- the map of the last zone event
local runPass, requestAgain

local function plain(v)
    return (type(v) == "number" or type(v) == "string") and not C.secret(v)
end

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

-- The watch list -----------------------------------------------------------------------------------------------------------------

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

-- The live AddQuestWatch takes only the quest id; the client decides the watch type itself.
local function add(QL, id)
    if SK.WatchCombat() then
        return
    end
    SK.WatchSpend(1)
    return C.call(QL.AddQuestWatch, id)
end

-- Set when a pass stopped for the watch budget: the rest of the order follows when the window is over, heading for the same order
-- (goal) while the map and the tracked quests are the same; a new order from the moved list would turn its rest round each time.
local short = false
local goal = nil -- { map = map id, want = quest ids in order }

-- Removes and adds one quest with the watch type it had. False (and the pass stops, no further pass this session) when the quest
-- is not tracked afterwards; it is then added once more, without a watch type.
local function move(QL, id)
    if SK.WatchCombat() then
        return false -- nothing was edited: the pass stops and asks again after the combat
    end
    SK.WatchSpend(1)
    C.call(QL.RemoveQuestWatch, id)
    add(QL, id)
    local now = readWatches(QL)
    if now and positionOf(now, id) then
        return true
    end
    add(QL, id)
    insertAt = "unknown"
    C.LogFailure(GUARD .. ".readd", "the client did not track quest " .. tostring(id) .. " again")
    return false
end

-- The first and the last position where `now` and `want` differ.
local function bounds(now, want)
    local first, last
    for i = 1, #want do
        if now[i] ~= want[i] then
            first = first or i
            last = i
        end
    end
    return first, last
end

-- How many quests at the start of `want` have to move to the top: the quests after them already stand in `now` in the order of
-- `want` (each move puts one at the top, so the ones not moved keep their order). A pass cut short by the budget left the moved ones
-- at the top in order, so the next pass goes on from there instead of moving them again.
local function toMoveTop(now, want)
    local j, k = #now, #want
    while k >= 1 do
        while j >= 1 and now[j] ~= want[k] do
            j = j - 1
        end
        if j < 1 then
            break
        end
        j, k = j - 1, k - 1
    end
    return k
end

-- The same for a client that adds at the end: how many quests at the start of `want` already stand in `now` in that order.
local function keptAtStart(now, want)
    local j, k = 1, 1
    while k <= #want do
        while j <= #now and now[j] ~= want[k] do
            j = j + 1
        end
        if j > #now then
            break
        end
        j, k = j + 1, k + 1
    end
    return k - 1
end

-- Moves quests until the list is `want` (an order of the same quests), for a client that adds at `where`.
local function arrange(QL, want, where)
    local now = readWatches(QL)
    if not now or #now ~= #want then
        return
    end
    local first = bounds(now, want)
    if not first then
        return
    end
    if where == "top" then
        for i = toMoveTop(now, want), 1, -1 do
            if not SK.WatchRoom(2) then
                short = true
                return
            end
            if not move(QL, want[i]) then
                return
            end
        end
    else
        for i = keptAtStart(now, want) + 1, #want do
            if not SK.WatchRoom(2) then
                short = true
                return
            end
            if not move(QL, want[i]) then
                return
            end
        end
    end
end

-- The quests a pass may remove and add: from the top to the last one out of place (client adds at the top), from the first one out
-- of place to the end (at the end), or all of them while that is not known yet.
local function movable(ids, want)
    local first, last = bounds(ids, want)
    if insertAt == "top" then
        return want, 1, last
    elseif insertAt == "end" then
        return want, first, #want
    end
    return want, 1, #want
end

-- The distance step of a quest (NEAR yards per step), nil without one.
local function distanceStep(QL, id)
    if type(QL.GetDistanceSqToQuest) ~= "function" then
        return nil
    end
    local sq, onContinent = C.call(QL.GetDistanceSqToQuest, id)
    if type(sq) ~= "number" or C.secret(sq) or sq < 0 or onContinent == false then
        return nil
    end
    return math.floor(math.sqrt(sq) / NEAR)
end

-- Sorts one part nearest first; equal steps and quests without a distance keep the order they had.
local function byDistance(QL, part)
    local key = {}
    for i, id in ipairs(part) do
        key[id] = { step = distanceStep(QL, id) or math.huge, at = i }
    end
    table.sort(part, function(a, b)
        local x, y = key[a], key[b]
        if x.step ~= y.step then
            return x.step < y.step
        end
        return x.at < y.at
    end)
    return part
end

local function disabledForSession(QL, ids, want)
    if type(QL.IsQuestDisabledForSession) ~= "function" then
        return false
    end
    local list, from, to = movable(ids, want)
    for i = from, to do
        if C.call(QL.IsQuestDisabledForSession, list[i]) == true then
            return true
        end
    end
    return false
end

local function reorder(QL, ids, want)
    if insertAt == nil then
        -- the first move tells where the client adds: the last quest out of place goes to the top or to the end
        if not SK.WatchRoom(2) then
            short = true
            return
        end
        local _, last = bounds(ids, want)
        if not move(QL, want[last]) then
            return
        end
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
        arrange(QL, want, insertAt)
        local now = readWatches(QL)
        if not short and insertAt ~= "unknown" and not (now and same(now, want)) then
            insertAt = "unknown" -- the client does not take this order: no further pass this session
        end
    end
end

-- Every quest of `ids` that is not tracked any more is tracked again.
local function keepSet(QL, ids)
    local now = readWatches(QL) or {}
    local tracked = {}
    for _, id in ipairs(now) do
        tracked[id] = true
    end
    for _, id in ipairs(ids) do
        if not tracked[id] then
            add(QL, id)
            local after = readWatches(QL)
            if not (after and positionOf(after, id)) then
                add(QL, id)
            end
        end
    end
end

local function superTracked()
    local api = _G.C_SuperTrack
    if type(api) ~= "table" or type(api.GetSuperTrackedQuestID) ~= "function" then
        return nil
    end
    local id = C.call(api.GetSuperTrackedQuestID)
    if type(id) == "number" and not C.secret(id) and id > 0 then
        return id
    end
end

-- The super-tracked quest of before the pass, while it is still tracked and the client cleared it.
local function keepSuperTrack(QL, id)
    local api = _G.C_SuperTrack
    if id == nil or type(api.SetSuperTrackedQuestID) ~= "function" or superTracked() == id then
        return
    end
    local now = readWatches(QL)
    if now and positionOf(now, id) then
        C.call(api.SetSuperTrackedQuestID, id)
    end
end

local function mapOpen()
    local map = _G.WorldMapFrame
    return type(map) == "table" and type(map.IsShown) == "function" and map:IsShown() == true
end

local function encounter()
    local api = _G.C_InstanceEncounter
    return type(api) == "table" and type(api.IsEncounterInProgress) == "function" and C.call(api.IsEncounterInProgress) == true
end

local function restricted()
    local api = _G.C_PlayerInfo
    return type(api) == "table" and type(api.IsPlayerNPERestricted) == "function" and C.call(api.IsPlayerNPERestricted) == true
end

-- Why the watch list is not edited now (shared with TrackerAuto.lua): "encounter", "map" (the world map is open) or "restricted".
function SK.WatchBlocked()
    if encounter() then
        return "encounter"
    elseif mapOpen() then
        return "map"
    elseif restricted() then
        return "restricted"
    end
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
    C.guard(GUARD .. ".map", function()
        map:HookScript("OnHide", function()
            if owed then
                Sort.Request()
            end
        end)
        return true
    end)
end

-- The settings of the area while it is on and the order is wanted. Sync runs from the area's own apply, which also runs while the
-- module starts (before SK.Active is true); a pass asks whether the module runs.
local function wanted(running)
    local cfg
    if running then
        cfg = SK.Active(AREA)
    else
        cfg = SK.Switch(AREA)
    end
    return cfg ~= nil and cfg.trackerZoneFirst ~= false
end

local function pass()
    pending = false
    if mode ~= "reorder" or busy or not owed or insertAt == "unknown" or not wanted(true) then
        return
    end
    if C.inCombat() then
        E.AfterCombat(KEY, requestAgain)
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
    if not QL or type(Hint) ~= "table" or restricted() then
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
    local here, rest = {}, {}
    for _, id in ipairs(ids) do
        if area[id] then
            here[#here + 1] = id
        else
            rest[#rest + 1] = id
        end
    end
    local want = byDistance(QL, here)
    for _, id in ipairs(byDistance(QL, rest)) do
        want[#want + 1] = id
    end
    local aim = goal
    goal = nil
    if aim and aim.map == mapID and #aim.want == #ids then
        local inList = {}
        for _, id in ipairs(ids) do
            inList[id] = true
        end
        local all = true
        for _, id in ipairs(aim.want) do
            all = all and inList[id] == true
        end
        if all then
            want = aim.want
        end
    end
    if same(ids, want) or disabledForSession(QL, ids, want) then
        return
    end
    local super = superTracked()
    busy, short = true, false
    local editsBefore = SK.WatchEdits()
    SK.BeginOwnEdit()
    local ok, err = pcall(reorder, QL, ids, want)
    local kept, keptErr = pcall(keepSet, QL, ids)
    local tracked, trackErr = pcall(keepSuperTrack, QL, super)
    SK.EndOwnEdit()
    busy = false
    if SK.WatchEdits() ~= editsBefore then
        SK.RedrawTracker() -- the tracker is laid out once now, not by the next (tainted) pass of its own
    end
    if SK.TakeCombatCut() then
        -- combat began: the order is owed and runs after it (an own edit raises no event that asks again)
        owed, force, lastMap = true, true, nil
        E.AfterCombat(KEY, requestAgain)
    end
    if short then
        -- out of watch budget: the rest of the order when the window is over
        goal = { map = mapID, want = want }
        SK.WatchLater(KEY, function() Sort.Request(true) end)
    end
    if not ok then
        insertAt = "unknown"
        error(err, 0)
    end
    if not kept then
        error(keptErr, 0)
    end
    if not tracked then
        error(trackErr, 0)
    end
end

function runPass()
    C.guard(GUARD, pass)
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

function requestAgain()
    Sort.Request()
end

-- A zone event: a map other than the last one seen asks for a pass on the same map as the last finished one too (the client sorts on
-- a new map; the way A, B, A in combat leaves the list in the client's order although the map is the one of the last pass).
local function onZone()
    local Map = _G.C_Map
    local mapID = type(Map) == "table" and type(Map.GetBestMapForUnit) == "function" and C.call(Map.GetBestMapForUnit, "player")
    if type(mapID) == "number" and not C.secret(mapID) then
        local before = seenMap or lastMap
        if before ~= nil and mapID ~= before then
            force = true
        end
        seenMap = mapID
    end
    Sort.Request()
end

-- While standing out of combat: a pass on the same map, which edits the list only when the nearest-first order changed.
local function look()
    if mode ~= "reorder" or busy or pending or C.inCombat() then
        return
    end
    local moving = _G.IsPlayerMoving
    if type(moving) == "function" and C.call(moving) == true then
        return
    end
    Sort.Request(true)
end

-- Switching -----------------------------------------------------------------------------------------------------------------------

-- The area applied its settings (start, a setting, the profile): the order follows them.
function Sort.Sync()
    if not wanted(false) then
        return Sort.Restore()
    end
    if mode ~= "reorder" then
        mode = "reorder"
        E.Every(LOOK_KEY, LOOK, look)
        Sort.Request(true)
    end
end

-- The setting or the area went off: no more passes.
function Sort.Restore()
    E.Cancel(LOOK_KEY)
    mode, owed, force, lastMap = "off", false, false, nil
end

local ZONE_EVENTS = { "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "PLAYER_ENTERING_WORLD", "ENCOUNTER_END" }
local installed = false
function Sort.Install()
    if installed then
        return
    end
    installed = true
    for _, event in ipairs(ZONE_EVENTS) do
        E.On(event, (event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS") and onZone or requestAgain, "skins")
    end
    -- the client sorts the list again on a new area, also on the same map
    E.On("ZONE_CHANGED_NEW_AREA", function() Sort.Request(true) end, "skins")
    -- a pass that found the quest log empty (a loading screen) is still owed
    E.On("QUEST_LOG_UPDATE", function()
        if owed and not pending then
            Sort.Request()
        end
    end, "skins")
end

-- For the probe: the order that runs ("reorder", "off"), the old CVar (its value or "missing"; information only), where the client
-- adds a watch.
function Sort.State()
    return mode, getCVar() or "missing", insertAt
end
