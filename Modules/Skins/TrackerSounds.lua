local ADDON, ns = ...

local C, E = ns.C, ns.E
local SK = ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- Sounds of the quest tracker (area "tracker"): one when an objective becomes finished (setting trackerSoundObjectiveKey) and one when a
-- quest becomes complete (trackerSoundQuestKey), both "none" (off) by default and each with a sound of the notification list (ns.Sound.LIST).
-- Nothing is listened to while both are off. The state of every quest of the quest log (complete, finished objectives) is kept in
-- a table and compared after QUEST_WATCH_UPDATE and QUEST_LOG_UPDATE, one pass per frame: a sound plays only when an objective that
-- was known unfinished is finished now or a quest that was known incomplete is complete now. A quest the table does not know yet
-- (just accepted, or the first pass after login, a reload or a loading screen) and an objective it did not know are only
-- recorded, so there is no sound at login and none for a new quest. A value that is secret leaves the record as it was. At most one
-- sound per half second; a quest that completes with its last objective plays the quest sound (the objective sound when that one is
-- off). The sound is played through ns.Sound.Test, which has no switch of the notifications and no throttle of its own.
local AREA = "tracker"
local KEY = "zui_skins_tracker_sounds"
local GUARD = "skins." .. AREA .. ".sounds"
local MIN_GAP = 0.5

local Sounds = {}
SK.Sounds = Sounds

local known = {}        -- quest id -> { done = bool, objectives = { [index] = finished bool } }
local primed = false    -- the first pass after (re)start only records
local pending = false
local installed = false -- the events are listened to
local lastPlayed = -1000

local function plain(v)
    return (type(v) == "number" or type(v) == "boolean") and not C.secret(v)
end

local function cfg()
    return SK.Active(AREA)
end

-- A sound plays when its choice is not "none" (the saved switches "trackerSoundObjective" and "trackerSoundQuest" are not read).
local function wantObjective(c)
    return c ~= nil and type(c.trackerSoundObjectiveKey) == "string" and c.trackerSoundObjectiveKey ~= "none"
end

local function wantQuest(c)
    return c ~= nil and type(c.trackerSoundQuestKey) == "string" and c.trackerSoundQuestKey ~= "none"
end

-- Which of the two sounds are wanted by the settings `c` (objective, quest).
function Sounds.Wants(c)
    return wantObjective(c), wantQuest(c)
end

local function questLog()
    local QL = _G.C_QuestLog
    if type(QL) == "table" and type(QL.GetNumQuestLogEntries) == "function" and type(QL.GetInfo) == "function"
        and type(QL.GetQuestObjectives) == "function" then
        return QL
    end
end

-- The state of one quest: complete flag and the finished flags by objective index; nil when it cannot be told. Fields that are
-- secret are left out (nil), so the record keeps what it had.
local function stateOf(QL, id)
    local list = C.call(QL.GetQuestObjectives, id)
    local state = { objectives = {} }
    if type(list) == "table" and not C.secret(list) then
        for index, objective in ipairs(list) do
            local finished = type(objective) == "table" and objective.finished
            if plain(finished) then
                state.objectives[index] = finished == true
            end
        end
    end
    if type(QL.IsComplete) == "function" then
        local done = C.call(QL.IsComplete, id)
        if plain(done) then
            state.done = done == true
        end
    end
    return state
end

local function play(key)
    local now = GetTime()
    if now - lastPlayed < MIN_GAP then
        return false
    end
    local Sound = ns.Sound
    if type(key) ~= "string" or key == "none" or type(Sound) ~= "table" or type(Sound.Test) ~= "function" then
        return false
    end
    if Sound.Test(key) then
        lastPlayed = now
        return true
    end
    return false
end

-- Compares the quest log with the table; plays at most one sound.
local function pass()
    pending = false
    local c = cfg()
    if not installed or c == nil or not (wantObjective(c) or wantQuest(c)) then
        return
    end
    local QL = questLog()
    if not QL then
        return
    end
    local total = C.call(QL.GetNumQuestLogEntries)
    if not plain(total) then
        return
    end
    local first = not primed
    primed = true
    local objectiveDone, questDone = false, false
    local seen = {}
    for index = 1, total do
        local info = C.call(QL.GetInfo, index)
        local id = type(info) == "table" and info.isHeader ~= true and info.isHidden ~= true and info.isTask ~= true and info.questID
        if type(id) == "number" and not C.secret(id) then
            seen[id] = true
            local now = stateOf(QL, id)
            local before = known[id]
            if before == nil then
                known[id] = now -- new quest: recorded only
            else
                for objective, finished in pairs(now.objectives) do
                    if finished and before.objectives[objective] == false then
                        objectiveDone = true
                    end
                    before.objectives[objective] = finished
                end
                if now.done ~= nil then
                    if now.done and before.done == false then
                        questDone = true
                    end
                    before.done = now.done
                end
            end
        end
    end
    -- quests that left the log are forgotten (a log that is not loaded yet, with no entry at all, keeps the table)
    if total > 0 then
        for id in pairs(known) do
            if not seen[id] then
                known[id] = nil
            end
        end
    end
    if first then
        return
    end
    if questDone and wantQuest(c) then
        play(c.trackerSoundQuestKey)
    elseif (objectiveDone or questDone) and wantObjective(c) then
        play(c.trackerSoundObjectiveKey)
    end
end

local function run()
    C.guard(GUARD, pass)
end

local function request()
    if pending then
        return
    end
    pending = true
    E.NextFrame(KEY, run)
end

-- A loading screen: what is known may be stale and the log may be half loaded, so the next pass only records again.
local function onEnter()
    known, primed = {}, false
    request()
end

local EVENTS = { { "QUEST_WATCH_UPDATE", request }, { "QUEST_LOG_UPDATE", request }, { "QUEST_ACCEPTED", request },
    { "PLAYER_ENTERING_WORLD", onEnter } }

local function listen(on)
    if on == installed then
        return
    end
    installed = on
    for _, entry in ipairs(EVENTS) do
        if on then
            E.On(entry[1], entry[2], "skins")
        else
            E.Off(entry[1], entry[2])
        end
    end
end

-- The area applied its settings: the events are listened to while one of the two sounds is on. The first pass after that records only.
function Sounds.Sync()
    local c = SK.Switch(AREA)
    local on = c ~= nil and (wantObjective(c) or wantQuest(c))
    if on and not installed then
        known, primed = {}, false
        listen(true)
        request()
    elseif not on then
        listen(false)
        known, primed, pending = {}, false, false
    end
end

function Sounds.Restore()
    listen(false)
    known, primed, pending = {}, false, false
end
