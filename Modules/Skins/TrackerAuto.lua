local ADDON, ns = ...

local C, E, DB = ns.C, ns.E, ns.DB
local SK = ns.Skins

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall

-- Tracking the quests of the area by itself (area "tracker", setting trackerAuto, on by default since 2026-12-11). The quests of the quest log that
-- belong to the player's map (SK.Hint.AreaQuests: the map id and C_QuestLog.GetQuestsOnMap, no text of the game's language) are
-- tracked while there is room, and the ones this module tracked are untracked again when the player leaves the area. Three filters
-- (finished, too low, repeatable) leave quests out.
-- What the player does is never taken back. The module compares the watch list with the one it saw last: a quest that appeared
-- without the module's own edit is the player's (it is never untracked by the module), a quest the player took off, an automatic one
-- or any other, is remembered as "off" and not tracked again by the module until it leaves the quest log. A quest the client
-- tracks by itself when it is accepted (the game's own automatic tracking) counts as automatic too, so it is untracked again when
-- the area is left. On the first look of a character (data.adopted unset) every tracked quest but the super-tracked one counts as
-- automatic once, which clears the list the game filled before (owner's choice 2026-12-11: "Aufräumen + grob sortiert"). The two sets are kept per
-- character (DB.Char().trackerAuto = { auto = { [quest id] = true }, off = { [quest id] = true } }). A quest that is super-tracked
-- when the area is left stays tracked (the player picked it). Turning the setting off changes nothing in the watch list and
-- listens to nothing.
-- Together with the order "area first" (TrackerSort.lua): all edits of the watch list of both parts run between SK.BeginOwnEdit and
-- SK.EndOwnEdit, a watch event of such an edit is not read as the player's, and the comparison looks at the set of tracked quests,
-- so the moves of the order (which end with the same set) are no change. After its own edits this part asks the order for a pass;
-- that pass edits only the order, so neither starts the other in a loop.
-- No pass: in combat (after it), during an encounter (after it), with the world map open (after it closes), while the player is
-- restricted by the new player experience, while the quest log is not loaded. A pass edits the watch list once per zone event or
-- accepted quest; no edit follows from a watch event alone (only the comparison does).
local AREA = "tracker"
local KEY = "zui_skins_tracker_auto"
local GUARD = "skins." .. AREA .. ".auto"

local Auto = {}
SK.Auto = Auto

local active = false     -- the events are listened to
local owed = false       -- the area has to be looked at (zone, accepted quest, start)
local pending = false
local known = nil        -- set of the tracked quest ids after the last pass; nil until the first one
local accepted = {}      -- quest ids accepted since the last comparison (QUEST_ACCEPTED); their new watch is the client's
local leaving = false    -- a zone event or the start asked for the pass: automatic quests of another area are untracked
                         -- (not after accepting a quest alone, so a quest just accepted for another area stays until the area changes)
local mapHooked = false
local short = false      -- the pass stopped for the shared watch budget (TrackerSort.lua): the rest follows when the window is over

local function plain(v)
    return type(v) == "number" and not C.secret(v)
end

local function questLog()
    local QL = _G.C_QuestLog
    if type(QL) == "table" and type(QL.GetNumQuestWatches) == "function" and type(QL.GetQuestIDForQuestWatchIndex) == "function"
        and type(QL.AddQuestWatch) == "function" and type(QL.RemoveQuestWatch) == "function"
        and type(QL.GetLogIndexForQuestID) == "function" and type(QL.GetInfo) == "function" then
        return QL
    end
end

-- The tracked quest ids in their order; nil when one cannot be read.
local function readWatches(QL)
    local total = C.call(QL.GetNumQuestWatches)
    if not plain(total) then
        return nil
    end
    local ids = {}
    for i = 1, total do
        local id = C.call(QL.GetQuestIDForQuestWatchIndex, i)
        if not plain(id) then
            return nil
        end
        ids[#ids + 1] = id
    end
    return ids
end

local function setOf(ids)
    local set = {}
    for _, id in ipairs(ids) do
        set[id] = true
    end
    return set
end

-- The two sets of this character (made when first needed).
local function store()
    local char = DB.Char()
    local data = char.trackerAuto
    if type(data) ~= "table" then
        data = {}
        char.trackerAuto = data
    end
    if type(data.auto) ~= "table" then
        data.auto = {}
    end
    if type(data.off) ~= "table" then
        data.off = {}
    end
    return data
end

local function maxWatches()
    local K = _G.Constants
    local limit = type(K) == "table" and type(K.QuestWatchConsts) == "table" and K.QuestWatchConsts.MAX_QUEST_WATCHES
    if plain(limit) then
        return limit
    end
    if plain(_G.MAX_WATCHABLE_QUESTS) then
        return _G.MAX_WATCHABLE_QUESTS
    end
end

local function superTracked()
    local api = _G.C_SuperTrack
    if type(api) ~= "table" or type(api.GetSuperTrackedQuestID) ~= "function" then
        return nil
    end
    local id = C.call(api.GetSuperTrackedQuestID)
    if plain(id) and id > 0 then
        return id
    end
end

-- The setting while the area is on and its breaker is closed.
local function settings()
    local c = SK.Active(AREA)
    if c ~= nil and c.trackerAuto == true then
        return c
    end
end

local request

-- What the player changed since the last pass ----------------------------------------------------------------------------------

local function compare(data, ids)
    local now = setOf(ids)
    if known == nil then
        -- the first look (start, reload): an automatic quest that is not tracked any more was taken off while the module was away
        for id in pairs(data.auto) do
            if not now[id] then
                data.auto[id] = nil
            end
        end
        if not data.adopted then
            local super = superTracked()
            for id in pairs(now) do
                if id ~= super and not data.off[id] then
                    data.auto[id] = true
                end
            end
            data.adopted = true
        end
    else
        for id in pairs(now) do
            if not known[id] then
                if accepted[id] then
                    data.auto[id], data.off[id] = true, nil -- tracked by the client on accepting
                else
                    data.auto[id], data.off[id] = nil, nil -- tracked by the player
                end
            end
        end
        for id in pairs(known) do
            if not now[id] then
                data.auto[id] = nil
                data.off[id] = true -- taken off by the player
            end
        end
    end
    known = now
    accepted = {}
end

-- Quests that left the quest log (abandoned, turned in) leave both sets.
local function prune(QL, data)
    for _, set in ipairs({ data.auto, data.off }) do
        for id in pairs(set) do
            local index = C.call(QL.GetLogIndexForQuestID, id)
            if index == nil or (plain(index) and not (index > 0)) then
                set[id] = nil
            end
        end
    end
end

-- The filters ------------------------------------------------------------------------------------------------------------------

local function skipped(QL, c, id, info)
    if type(QL.IsQuestDisabledForSession) == "function" and C.call(QL.IsQuestDisabledForSession, id) == true then
        return true
    end
    if c.trackerAutoSkipDone == true and type(QL.IsComplete) == "function" and C.call(QL.IsComplete, id) == true then
        return true
    end
    if c.trackerAutoSkipLow == true and type(QL.IsQuestTrivial) == "function" and C.call(QL.IsQuestTrivial, id) == true then
        return true
    end
    if c.trackerAutoSkipRepeat == true then
        local again
        if type(QL.IsRepeatableQuest) == "function" then
            again = C.call(QL.IsRepeatableQuest, id)
        end
        if again == nil or C.secret(again) then
            local frequency = type(info) == "table" and info.frequency
            again = plain(frequency) and frequency > 0
        end
        if again == true then
            return true
        end
    end
    return false
end

-- The pass ----------------------------------------------------------------------------------------------------------------------

-- Untracks the automatic quests that are not of the area any more. Returns the number of edits.
local function release(QL, data, area, ids)
    local edits = 0
    local super = superTracked()
    local now = setOf(ids)
    for id in pairs(data.auto) do
        if not now[id] then
            data.auto[id] = nil
        elseif not area[id] then
            if id == super then
                data.auto[id] = nil -- the player picked it
            elseif SK.WatchCombat() then
                return edits -- combat: the pass asks again after it
            elseif not SK.WatchRoom(1) then
                short = true
                return edits
            else
                SK.WatchSpend(1)
                C.call(QL.RemoveQuestWatch, id)
                data.auto[id] = nil
                known[id] = nil
                edits = edits + 1
            end
        end
    end
    return edits
end

local function track(QL, c, data, area, kept)
    local limit = maxWatches()
    local tracked = setOf(kept)
    local count = #kept
    local list = {}
    for id in pairs(area) do
        local index = C.call(QL.GetLogIndexForQuestID, id)
        if plain(index) and index > 0 and not tracked[id] and not data.off[id] then
            list[#list + 1] = { id = id, index = index }
        end
    end
    table.sort(list, function(a, b)
        return a.index < b.index
    end)
    local edits = 0
    for _, entry in ipairs(list) do
        if limit and count >= limit then
            break
        end
        local info = C.call(QL.GetInfo, entry.index)
        if not skipped(QL, c, entry.id, info) then
            if SK.WatchCombat() then
                break -- combat: the pass asks again after it
            end
            if not SK.WatchRoom(1) then
                short = true
                break
            end
            SK.WatchSpend(1)
            C.call(QL.AddQuestWatch, entry.id)
            local now = readWatches(QL)
            if not (now and setOf(now)[entry.id]) then
                break -- the client does not take it (no room): stop, no further try in this pass
            end
            data.auto[entry.id] = true
            known[entry.id] = true
            count = count + 1
            edits = edits + 1
        end
    end
    return edits
end

local function mapHook()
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
            if active and owed then
                request()
            end
        end)
        return true
    end)
end

local function pass()
    pending = false
    local c = active and settings()
    if not c then
        return
    end
    if C.inCombat() then
        E.AfterCombat(KEY, request)
        return
    end
    local blocked = SK.WatchBlocked()
    if blocked == "encounter" then
        return -- ENCOUNTER_END asks again
    elseif blocked == "map" then
        return mapHook() -- closing the map asks again
    elseif blocked == "restricted" then
        owed = false
        return
    end
    local QL = questLog()
    local Hint = SK.Hint
    if not QL or type(Hint) ~= "table" then
        owed = false
        return
    end
    local ids = readWatches(QL)
    if not ids then
        return
    end
    local data = store()
    compare(data, ids)
    local entries = type(QL.GetNumQuestLogEntries) == "function" and C.call(QL.GetNumQuestLogEntries)
    if plain(entries) and entries > 0 then
        prune(QL, data) -- only while the quest log is loaded
    end
    if not owed then
        return
    end
    local area = Hint.AreaQuests()
    if area == nil or entries == 0 then
        return -- not ready (a loading screen): the next quest log event asks again
    end
    owed, short = false, false
    local untrack = leaving
    leaving = false
    local editsBefore = SK.WatchEdits()
    SK.BeginOwnEdit()
    local ok, edits = pcall(function()
        local n = untrack and release(QL, data, area, ids) or 0
        local kept = readWatches(QL) or ids
        return n + track(QL, c, data, area, kept)
    end)
    SK.EndOwnEdit()
    if SK.WatchEdits() ~= editsBefore then
        SK.RedrawTracker() -- the tracker is laid out once now, not by the next (tainted) pass of its own
    end
    if SK.TakeCombatCut() then
        -- combat began: the same pass runs after it
        owed, leaving = true, untrack
        E.AfterCombat(KEY, request)
    end
    if short then
        -- out of watch budget: the same pass again when the window is over
        owed, leaving = true, untrack
        SK.WatchLater(KEY, function()
            if active then
                request()
            end
        end)
    end
    if not ok then
        error(edits, 0)
    end
    if edits > 0 and SK.Sort then
        SK.Sort.Request(true) -- the order of the area first follows (it edits only the order)
    end
end

local function run()
    C.guard(GUARD, pass)
end

function request()
    if pending then
        return
    end
    pending = true
    E.NextFrame(KEY, run)
end

-- Events ------------------------------------------------------------------------------------------------------------------------

local function onArea()
    owed, leaving = true, true
    request()
end

-- QUEST_ACCEPTED: (questID) or (questLogIndex, questID) depending on the client; every plain number is remembered.
local function onAccepted(_, ...)
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if plain(v) then
            accepted[v] = true
        end
    end
    owed = true
    request()
end

local function onWatch()
    if SK.OwnEditing() then
        return -- the module's own edit (this part's or the order's)
    end
    request()
end

local function onLog()
    if owed then
        request()
    end
end

local EVENTS = { { "ZONE_CHANGED", onArea }, { "ZONE_CHANGED_INDOORS", onArea }, { "ZONE_CHANGED_NEW_AREA", onArea },
    { "PLAYER_ENTERING_WORLD", onArea }, { "QUEST_ACCEPTED", onAccepted }, { "QUEST_LOG_UPDATE", onLog },
    { "QUEST_WATCH_LIST_CHANGED", onWatch }, { "ENCOUNTER_END", request } }

local function listen(on)
    for _, entry in ipairs(EVENTS) do
        if on then
            E.On(entry[1], entry[2], "skins")
        else
            E.Off(entry[1], entry[2])
        end
    end
end

-- The area applied its settings: the events are listened to while the setting is on.
function Auto.Sync()
    local c = SK.Switch(AREA)
    if c ~= nil and c.trackerAuto == true then
        if not active then
            active, known, owed, leaving = true, nil, true, true
            listen(true)
            request()
        end
    else
        Auto.Restore()
    end
end

function Auto.Restore()
    if active then
        listen(false)
    end
    active, known, owed, pending, leaving = false, nil, false, false, false
    accepted = {}
end
