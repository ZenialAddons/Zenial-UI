local ADDON, ns = ...

local SK = ns.Skins

local ipairs = ipairs

-- Area "social": the friends window (FriendsFrame, the legacy window of the Camelot client with the ignore list in
-- FriendsFrame.IgnoreListWindow), the NPC dialog (GossipFrame) and the quest window (QuestFrame) in the ZenialUI look: a panel behind
-- each window instead of Blizzard's frame art, the tabs as flat fields with the accent edge on the shown one, flat buttons, design
-- fonts on titles and list rows. The lists, their colours and icons, the quest panels with their parchment and the text on it stay
-- Blizzard's (the text there is dark, written for the parchment: only the frame around it changes). The guild window is not part of
-- this area. The windows are styled by the shared windows engine (SK.Windows in Defaults.lua): post-hooks only, own frames made out
-- of combat, everything taken back when the area is switched off.
local AREA = "social"

local FRIEND_TABS = 4
local QUEST_BUTTONS = { "QuestFrameAcceptButton", "QuestFrameDeclineButton", "QuestFrameCompleteButton",
    "QuestFrameGoodbyeButton", "QuestFrameCompleteQuestButton", "QuestFrameCancelButton", "QuestFrameGreetingGoodbyeButton" }

local S

-- Friends ---------------------------------------------------------------------------------------------------------------------

-- A row of the friends list or the ignore list: the font on its texts, nothing else (colours and icons stay the client's).
local function friendRow(row)
    if type(row) ~= "table" then
        return
    end
    S.font(row.Title, "strong")
    S.font(row.name, "body")
    S.font(row.info, "body")
end

local function styleFriends(_, frame)
    S.window(frame, { globals = { "FriendsFrameBg", "FriendsFrameIcon" }, title = { "FriendsFrameTitleText" } })
    for i = 1, FRIEND_TABS do
        S.tab(_G["FriendsFrameTab" .. i])
    end
    local header = frame.FriendsTabHeader
    if type(header) == "table" then
        S.tabSystem(header.TabSystem)
    end
    S.button(_G.FriendsFrameAddFriendButton)
    S.button(_G.FriendsFrameSendMessageButton)
    local list = _G.FriendsListFrame
    if type(list) == "table" then
        S.list(list.ScrollBox, friendRow)
    end
    local ignore = frame.IgnoreListWindow
    if type(ignore) == "table" and type(ignore.SetAlpha) == "function" then
        S.window(ignore)
        S.button(ignore.UnignorePlayerButton)
        S.list(ignore.ScrollBox, friendRow)
    end
end

-- Gossip (the greeting and the options keep the client's font: the rows are measured by it) ------------------------------------

local function styleGossip(_, frame)
    S.window(frame, { globals = { "GossipFrameBg" }, insets = { "GossipFrameInset" }, title = { "GossipFrameTitleText" } })
    local greeting = frame.GreetingPanel
    if type(greeting) == "table" then
        S.button(greeting.GoodbyeButton)
    end
end

-- Quests ------------------------------------------------------------------------------------------------------------------------

local function styleQuest(_, frame)
    S.window(frame, { globals = { "QuestFrameBg" }, title = { "QuestFrameTitleText" } })
    S.font(_G.QuestFrameNpcNameText, "strong")
    for _, name in ipairs(QUEST_BUTTONS) do
        S.button(_G[name])
    end
end

-- Area ----------------------------------------------------------------------------------------------------------------------------

S = SK.Windows(AREA, {
    { name = "FriendsFrame", style = styleFriends },
    { name = "GossipFrame", style = styleGossip },
    { name = "QuestFrame", style = styleQuest },
})
