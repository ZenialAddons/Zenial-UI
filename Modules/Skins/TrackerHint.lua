local ADDON, ns = ...

local C, E, D, L = ns.C, ns.E, ns.D, ns.L
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- The hint line under the quest tracker (area "tracker"): "3 more quests in this area" (quests of the quest log that belong to the
-- player's area and are not tracked) and, when the client did not lay out every tracked quest, "+2 more tracked quests".
-- It is a frame of its own (parent: the ZENIAL root, not Blizzard's frame), anchored to the bottom of the tracker's nine-slice,
-- non-secure, and it takes part in what the tracker occupies (Tracker.lua, occupied adds Hint.Height()), so the column puts the
-- damage meter below it. A click opens the quest log (out of combat). Both counts only read quest ids and flags of the quest log:
-- no text of the game's language is read. Updates come from the quest log, watch and area events and from the end of a layout of
-- a tracker module, coalesced into one pass per frame; there is no OnUpdate.
--
-- "In this area": the map id of the player (C_Map.GetBestMapForUnit("player")) and C_QuestLog.GetQuestsOnMap(mapID), whose
-- entries are quest ids; a quest counts when it has an entry in the quest log (GetLogIndexForQuestID, no header, not hidden, not a
-- task) and is not tracked (GetQuestWatchType, else IsQuestWatched). Without GetQuestsOnMap the quest log's own flag `isOnMap` (of
-- C_QuestLog.GetInfo) is read instead; the probe QT.api names the one that answered.
-- "Not laid out": the ids of the tracked quests (GetQuestIDForQuestWatchIndex) that have no block in any tracker module (usedBlocks
-- is keyed by quest id); the client's layout leaves out what does not fit.
local AREA = "tracker"
local Hint = {}
SK.Hint = Hint

local PAD_X, PAD_Y, GAP = 6, 4, 2
local EVENTS = { "QUEST_LOG_UPDATE", "QUEST_WATCH_LIST_CHANGED", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN",
    "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }

local function plain(v)
    return type(v) == "number" and not C.secret(v)
end

local function call(fn, ...)
    local ok, a, b = pcall(fn, ...)
    if ok then
        return a, b
    end
end

-- Counting ------------------------------------------------------------------------------------------------------------

local function watched(QL, id)
    if type(QL.GetQuestWatchType) == "function" then
        return call(QL.GetQuestWatchType, id) ~= nil
    end
    if type(QL.IsQuestWatched) == "function" then
        return call(QL.IsQuestWatched, id) == true
    end
    return true -- cannot tell: counts as tracked, so it is not offered
end

-- A real quest of the quest log: not a header, not hidden, not a task (bonus objective, world quest).
local function loggedQuest(info)
    return type(info) == "table" and info.isHeader ~= true and info.isHidden ~= true and info.isTask ~= true
end

-- The quests of the player's area that are in the quest log (tracked or not): a set of quest ids (nil when it cannot be told), the
-- API that answered, the map id. Shared with the order "area first" (TrackerSort.lua).
function Hint.AreaQuests()
    local QL, Map = _G.C_QuestLog, _G.C_Map
    if type(QL) ~= "table" or type(Map) ~= "table" or type(Map.GetBestMapForUnit) ~= "function"
        or type(QL.GetInfo) ~= "function" then
        return nil, "none"
    end
    local mapID = call(Map.GetBestMapForUnit, "player")
    if not plain(mapID) then
        return nil, "none"
    end
    local set = {}
    if type(QL.GetQuestsOnMap) == "function" and type(QL.GetLogIndexForQuestID) == "function" then
        local list = call(QL.GetQuestsOnMap, mapID)
        if type(list) ~= "table" then
            return nil, "GetQuestsOnMap", mapID
        end
        for _, entry in pairs(list) do
            local id = type(entry) == "table" and entry.questID
            if plain(id) and not set[id] then
                local index = call(QL.GetLogIndexForQuestID, id)
                if plain(index) and index > 0 and loggedQuest(call(QL.GetInfo, index)) then
                    set[id] = true
                end
            end
        end
        return set, "GetQuestsOnMap", mapID
    end
    if type(QL.GetNumQuestLogEntries) == "function" then
        local entries = call(QL.GetNumQuestLogEntries)
        if not plain(entries) then
            return nil, "none", mapID
        end
        for index = 1, entries do
            local info = call(QL.GetInfo, index)
            if loggedQuest(info) and info.isOnMap == true and plain(info.questID) then
                set[info.questID] = true
            end
        end
        return set, "isOnMap", mapID
    end
    return nil, "none", mapID
end

-- Quests of the player's area that are in the quest log and not tracked: count, the API that answered, the map id.
function Hint.Zone()
    local set, api, mapID = Hint.AreaQuests()
    if set == nil then
        return nil, api, mapID
    end
    local QL = _G.C_QuestLog
    local count = 0
    for id in pairs(set) do
        if not watched(QL, id) then
            count = count + 1
        end
    end
    return count, api, mapID
end

local function hasBlock(list, id)
    for _, module in ipairs(list) do
        if type(module.usedBlocks) == "table" then
            for _, blocks in pairs(module.usedBlocks) do
                if type(blocks) == "table" and blocks[id] ~= nil then
                    return true
                end
            end
        end
    end
    return false
end

-- The modules that hold tracked quests. A collapsed module frees its blocks, so its quests have no block without having been left
-- out for lack of room: while one is collapsed there is no count.
local QUEST_MODULES = { "CampaignQuestObjectiveTracker", "QuestObjectiveTracker", "BonusObjectiveTracker",
    "WorldQuestObjectiveTracker" }

local function collapsedModules()
    local n = 0
    for _, name in ipairs(QUEST_MODULES) do
        local module = _G[name]
        if type(module) == "table" then
            local state = module.isCollapsed
            if type(module.IsCollapsed) == "function" then
                state = call(module.IsCollapsed, module)
            end
            if state == true then
                n = n + 1
            end
        end
    end
    return n
end

-- The client leaves some tracked quests out on purpose: quests disabled for the session and bounties that are not complete
-- (Blizzard_QuestObjectiveTracker). They have no block and are no quest the tracker failed to lay out.
local function leftOut(QL, id)
    if type(QL.IsQuestDisabledForSession) == "function" and call(QL.IsQuestDisabledForSession, id) == true then
        return true
    end
    if type(QL.IsQuestBounty) == "function" and call(QL.IsQuestBounty, id) == true then
        return not (type(QL.IsComplete) == "function" and call(QL.IsComplete, id) == true)
    end
    return false
end

-- Tracked quests without a block in the tracker: count (nil when the client does not tell or a quest module is collapsed),
-- tracked, shown, collapsed quest modules.
function Hint.Missing()
    local QL = _G.C_QuestLog
    if type(QL) ~= "table" or type(QL.GetNumQuestWatches) ~= "function"
        or type(QL.GetQuestIDForQuestWatchIndex) ~= "function" then
        return nil
    end
    local total = call(QL.GetNumQuestWatches)
    if not plain(total) then
        return nil
    end
    local collapsed = collapsedModules()
    local list = SK.TrackerModules and SK.TrackerModules() or {}
    local missing, shown = 0, 0
    for i = 1, total do
        local id = call(QL.GetQuestIDForQuestWatchIndex, i)
        if plain(id) and not leftOut(QL, id) then
            if hasBlock(list, id) then
                shown = shown + 1
            else
                missing = missing + 1
            end
        end
    end
    if collapsed > 0 then
        return nil, total, shown, collapsed
    end
    return missing, total, shown, collapsed
end

-- Texts ---------------------------------------------------------------------------------------------------------------------

function Hint.ZoneText(n)
    if n == 1 then
        return L("1 weitere Quest im Gebiet", "1 more quest in this area")
    end
    return string.format(L("%d weitere Quests im Gebiet", "%d more quests in this area"), n)
end

function Hint.MissingText(n)
    if n == 1 then
        return L("+1 weitere verfolgte Quest", "+1 more tracked quest")
    end
    return string.format(L("+%d weitere verfolgte Quests", "+%d more tracked quests"), n)
end

-- The frame -----------------------------------------------------------------------------------------------------------------

local frame, height = nil, 0
local pending = false
local texts = {}

local function openQuestLog()
    if C.inCombat() then
        return
    end
    C.guard(SK.Key(AREA) .. ".hint.click", function()
        local open = _G.ToggleQuestLog or _G.OpenQuestLog
        if type(open) == "function" then
            open()
        end
        return true
    end)
end

local function lineSize()
    local object = _G.ObjectiveTrackerLineFont
    local size = type(object) == "table" and type(object.GetFont) == "function" and select(2, object:GetFont())
    return type(size) == "number" and size > 0 and size or 12
end

local function colorLines(self, hovered)
    for _, fs in ipairs(self.lines) do
        fs:SetTextColor(D.color(hovered and "text" or "muted"))
    end
end

local function build(container)
    local nine = container.NineSlice
    if type(nine) ~= "table" then
        return nil
    end
    local f = CreateFrame("Button", nil, ns.Root)
    f:EnableMouse(true)
    f:RegisterForClicks("LeftButtonUp")
    f:SetPoint("TOPLEFT", nine, "BOTTOMLEFT", 0, 0)
    f:SetPoint("TOPRIGHT", nine, "BOTTOMRIGHT", 0, 0)
    D.panel(f, { surface = "bg", shadow = false })
    f.lines = {}
    for i = 1, 2 do
        local fs = D.text(f, "body")
        fs:SetJustifyH("LEFT")
        f.lines[i] = fs
    end
    f:SetScript("OnClick", openQuestLog)
    f:SetScript("OnEnter", function(self) colorLines(self, true) end)
    f:SetScript("OnLeave", function(self) colorLines(self, false) end)
    f:Hide()
    return f
end

local function setHeight(h)
    if math.abs(h - height) < 0.01 then
        return
    end
    height = h
    local relayout = SK.trackerSystem and SK.trackerSystem.Relayout
    if relayout then
        if C.inCombat() then
            E.AfterCombat("zui_skins_tracker_hint_layout", relayout)
        else
            relayout()
        end
    end
end

local function wanted(container)
    if not SK.Active(AREA) or type(container) ~= "table" then
        return false
    end
    if type(container.IsShown) == "function" and not container:IsShown() then
        return false
    end
    return not (SK.TrackerCollapsed and SK.TrackerCollapsed(container))
end

local function update()
    pending = false
    local container = _G.ObjectiveTrackerFrame
    for i = #texts, 1, -1 do
        texts[i] = nil
    end
    if wanted(container) then
        local zone = Hint.Zone()
        if plain(zone) and zone > 0 then
            texts[#texts + 1] = Hint.ZoneText(zone)
        end
        local missing = Hint.Missing()
        if plain(missing) and missing > 0 then
            texts[#texts + 1] = Hint.MissingText(missing)
        end
    end
    if #texts == 0 then
        if frame then
            frame:Hide()
        end
        return setHeight(0)
    end
    if not frame then
        if C.inCombat() then
            return Hint.Request(true)
        end
        frame = build(container)
        if not frame then
            return setHeight(0)
        end
    end
    local size = lineSize()
    local rootScale, ownScale = ns.Root:GetEffectiveScale(), container:GetEffectiveScale()
    if plain(rootScale) and plain(ownScale) and rootScale > 0 and ownScale > 0 then
        frame:SetScale(ownScale / rootScale) -- the size of the tracker's own units
    end
    local line = size + 2
    for i, fs in ipairs(frame.lines) do
        local text = texts[i]
        if text then
            Kit.SetFont(fs, "body", size)
            fs:ClearAllPoints()
            fs:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_X, -(PAD_Y + (i - 1) * (line + GAP)))
            fs:SetPoint("RIGHT", frame, "RIGHT", -PAD_X, 0)
            fs:SetText(text)
            fs:SetTextColor(D.color("muted"))
            fs:Show()
        else
            fs:SetText("")
            fs:Hide()
        end
    end
    local h = 2 * PAD_Y + #texts * line + (#texts - 1) * GAP
    frame:SetHeight(h)
    frame:Show()
    setHeight(h)
end

-- One pass in the next frame, however many events came; `later` waits for the end of combat (the frame is made out of it).
function Hint.Request(later)
    if later == true and C.inCombat() then
        E.AfterCombat("zui_skins_tracker_hint", function() Hint.Request() end)
        return
    end
    if pending then
        return
    end
    pending = true
    E.NextFrame("zui_skins_tracker_hint", function()
        pending = false
        SK.Run(AREA, update)
    end)
end

-- What the tracker adds below its content, in the units of the tracker's frame; 0 while the hint is not shown.
function Hint.Height()
    return frame and frame:IsShown() and height or 0
end

local installed = false
function Hint.Install()
    if installed then
        return
    end
    installed = true
    for _, event in ipairs(EVENTS) do
        E.On(event, function() Hint.Request() end, "skins")
    end
end

-- The area was switched off: the line goes, nothing is left that counts.
function Hint.Restore()
    if frame then
        frame:Hide()
    end
    setHeight(0)
end
