local ADDON, ns = ...

local C, E = ns.C, ns.E
local SK = ns.Skins

local type, ipairs = type, ipairs

-- Area "social": the friends window (FriendsFrame, the legacy window of the Camelot client with the ignore list in
-- FriendsFrame.IgnoreListWindow), the NPC dialog (GossipFrame) and the quest window (QuestFrame) in the ZenialUI look, built from the
-- shared window engine (SK.Window in Defaults.lua): a surface and a slim title bar behind each window with a flat close button, the
-- tabs flat with the accent line on the shown one, flat buttons, search and status fields and list scroll bars, design fonts on
-- titles and list rows. The parchment of the dialogs (gossip scene, quest panels and their scroll frames) is replaced by a dark
-- pane and the text the client colours for the parchment is lifted to the design text colour (the engine's shared lift: gold, red and
-- the like stay). The lists, their icons and the quest rewards are the client's; the gossip rows keep the client's font (it measures
-- them). The hover texture of a row is never touched. The guild window is not part of this area. The client's frames are never moved,
-- hidden or scripted (alpha, colour, texture and font calls and post-hooks only); own frames are made out of combat (the engine
-- waits for its end). Switching the area off gives everything back.
local AREA = "social"
local Window = SK.Window

local FRIEND_TABS = 4
local QUEST_BUTTONS = { "QuestFrameAcceptButton", "QuestFrameDeclineButton", "QuestFrameCompleteButton",
    "QuestFrameGoodbyeButton", "QuestFrameCompleteQuestButton", "QuestFrameCancelButton", "QuestFrameGreetingGoodbyeButton" }
local QUEST_PANELS = { "QuestFrameDetailPanel", "QuestFrameProgressPanel", "QuestFrameRewardPanel", "QuestFrameGreetingPanel" }
local QUEST_SCROLLS = { "QuestDetailScrollFrame", "QuestProgressScrollFrame", "QuestRewardScrollFrame", "QuestGreetingScrollFrame",
    "QuestDetailScrollChildFrame", "QuestRewardScrollChildFrame" }
-- the texts and frames of the quest info the client colours for the parchment: SK.QUEST_TEXTS / SK.QUEST_FRAMES (Defaults.lua; the
-- quest info frames are shared with the map: lifted only where they sit inside the quest window)
local QUEST_TEXTS, QUEST_FRAMES = SK.QUEST_TEXTS, SK.QUEST_FRAMES
local BLACK = "|[cC][fF][fF]000000"                              -- the colour code the client writes into quest titles (any case)

local S
local replaced = setmetatable({}, { __mode = "k" })           -- font string -> { was, now } (a text the area rewrote)

local function isFrame(object)
    return type(object) == "table" and type(object.SetAlpha) == "function"
end

-- true when `node` is `frame` or lies inside it
local function within(node, frame)
    for _ = 1, 40 do
        if node == frame then
            return true
        end
        node = type(node) == "table" and type(node.GetParent) == "function" and node:GetParent() or nil
        if not node then
            return false
        end
    end
    return false
end

-- the scroll bars of a list or a scroll frame (the bar of the owner, the bar of its scroll box)
local function scrollOf(owner)
    if type(owner) ~= "table" then
        return
    end
    Window.Scroll(owner.ScrollBar)
    if type(owner.ScrollBox) == "table" and owner.ScrollBox.ScrollBar ~= owner.ScrollBar then
        Window.Scroll(owner.ScrollBox.ScrollBar)
    end
end

-- The texture regions of a row except its hover texture (the click feedback of a row stays the client's).
local function fadeRow(row)
    if type(row.GetRegions) ~= "function" then
        return
    end
    local highlight = type(row.GetHighlightTexture) == "function" and row:GetHighlightTexture() or nil
    for _, region in ipairs({ row:GetRegions() }) do
        if region ~= highlight and type(region) == "table" and type(region.GetObjectType) == "function"
            and region:GetObjectType() == "Texture" then
            S.hide(region)
        end
    end
end

-- Friends ---------------------------------------------------------------------------------------------------------------------

-- A row of the friends list or the ignore list: the font on its texts; a category header loses its art (colours and icons stay the
-- client's).
local function friendRow(row)
    if type(row) ~= "table" then
        return
    end
    if row.Title then
        fadeRow(row)
    end
    S.font(row.Title, "strong")
    S.font(row.name, "body")
    S.font(row.info, "body")
end

local function styleBattlenet(frame, header)
    local bn = header.BattlenetFrame or _G.FriendsFrameBattlenetFrame
    if not isFrame(bn) then
        return
    end
    Window.Fade(bn, false, frame)
    S.font(bn.Tag, "body")
    S.font(bn.UnavailableLabel, "body")
    local broadcast = bn.BroadcastFrame
    if isFrame(broadcast) then
        Window.Pane(broadcast, { surface = "raised", art = { "Border" } })
        Window.Search(broadcast.EditBox)
        Window.Button(broadcast.UpdateButton)
        Window.Button(broadcast.CancelButton)
    end
end

local function styleFriends(_, frame)
    Window.Shell(frame, { globals = { "FriendsFrameBg", "FriendsFrameIcon" }, title = _G.FriendsFrameTitleText })
    local tabs = {}
    for i = 1, FRIEND_TABS do
        local tab = _G["FriendsFrameTab" .. i]
        if isFrame(tab) then
            tabs[#tabs + 1] = tab
        end
    end
    if #tabs > 0 then
        Window.Tabs(tabs, frame)
    end
    local header = frame.FriendsTabHeader
    if type(header) == "table" then
        if isFrame(header.TabSystem) then
            Window.Tabs(header.TabSystem, frame)
        end
        styleBattlenet(frame, header)
        Window.Dropdown(header.StatusDropdown or _G.FriendsFrameStatusDropdown)
    end
    Window.Button(_G.FriendsFrameAddFriendButton)
    Window.Button(_G.FriendsFrameSendMessageButton)
    local list = _G.FriendsListFrame
    if type(list) == "table" then
        S.font(list.FriendsDisabledText, "body")
        if isFrame(list.ScrollBox) then
            Window.Pane(list.ScrollBox, { surface = "bg" })
        end
        scrollOf(list)
        S.list(list.ScrollBox, friendRow)
    end
    local ignore = frame.IgnoreListWindow
    if isFrame(ignore) then
        Window.Shell(ignore, {})
        Window.Button(ignore.UnignorePlayerButton)
        if isFrame(ignore.ScrollBox) then
            Window.Pane(ignore.ScrollBox, { surface = "bg" })
        end
        scrollOf(ignore)
        S.list(ignore.ScrollBox, friendRow)
    end
end

-- Gossip (the greeting and the options keep the client's font: the rows are measured by it) ------------------------------------

-- the colour code of the design text colour (|cffRRGGBB, from the token)
local function lightColorCode()
    local r, g, b = ns.D.color("text")
    local function hex(v)
        return math.floor(math.min(math.max(C.plain(v) or 1, 0), 1) * 255 + 0.5)
    end
    return ("|cff%02x%02x%02x"):format(hex(r), hex(g), hex(b))
end

-- A quest title carries a black colour code that no text colour overrides: written out light, the original given back when the area
-- is switched off (only while the text still is the rewritten one). A secret text is left alone.
local function lightCode(text)
    if type(text) ~= "table" or type(text.GetText) ~= "function" or type(text.SetText) ~= "function" then
        return
    end
    local value = C.plain(text:GetText())
    if type(value) == "string" and value:find(BLACK) then
        local now = value:gsub(BLACK, lightColorCode())
        replaced[text] = { was = value, now = now }
        text:SetText(now)
    end
end

-- the text of a row the client colours for the parchment is lifted, nothing else
local function gossipRow(row)
    if type(row) ~= "table" then
        return
    end
    Window.LiftIn(row, AREA, 2)
    if type(row.GetFontString) == "function" then
        local text = row:GetFontString()
        Window.Lift(text, AREA)
        lightCode(text)
    end
end

local function liftGossip()
    local frame = S.frame("GossipFrame")
    local greeting = frame and frame.GreetingPanel
    local box = type(greeting) == "table" and greeting.ScrollBox or nil
    if type(box) == "table" and type(box.ForEachFrame) == "function" then
        box:ForEachFrame(gossipRow)
    end
end

-- The client may colour a row for the parchment after it is initialised: a second pass once it has finished.
local function onGossip()
    E.NextFrame("zui_skins_social_gossip", function()
        if SK.Active(AREA) then
            SK.Run(AREA, liftGossip)
        end
    end)
end

local function gossipRowNow(row)
    gossipRow(row)
    onGossip()
end

local function styleGossip(_, frame)
    Window.Shell(frame, { globals = { "GossipFrameBg", "GossipFrameInset" }, title = _G.GossipFrameTitleText })
    Window.Fade(frame.Background, false, frame)         -- the scene behind the text
    local greeting = frame.GreetingPanel
    if type(greeting) == "table" then
        if isFrame(greeting) then
            -- the client's greeting panel is 384 x 512, wider and taller than the window: the surface lies on the window's edges
            Window.Pane(greeting, { surface = "bg", relative = frame })
        end
        Window.Button(greeting.GoodbyeButton)
        scrollOf(greeting)
        S.list(greeting.ScrollBox, gossipRowNow)
    end
    S.hookMethod(frame, "Update", onGossip)
    onGossip()
end

-- Quests ------------------------------------------------------------------------------------------------------------------------

local function lightTitle(button)
    if type(button) ~= "table" or type(button.GetFontString) ~= "function" then
        return
    end
    local text = button:GetFontString()
    Window.Lift(text, AREA)
    lightCode(text)
end

local function liftQuest(frame)
    for _, name in ipairs(QUEST_TEXTS) do
        local text = _G[name]
        if type(text) == "table" and type(text.GetParent) == "function" and within(text:GetParent(), frame) then
            Window.Lift(text, AREA)
        end
    end
    for _, name in ipairs(QUEST_FRAMES) do
        local box = _G[name]
        if isFrame(box) and within(box, frame) then
            Window.LiftIn(box, AREA, 4)
        end
    end
    local greeting = _G.QuestFrameGreetingPanel
    local pool = type(greeting) == "table" and greeting.titleButtonPool or nil
    if type(pool) == "table" and type(pool.EnumerateActive) == "function" then
        for button in pool:EnumerateActive() do
            lightTitle(button)
        end
    end
end

local function questFrame()
    return S.frame("QuestFrame")
end

-- The client colours the texts again with every display; the second pass runs after it has finished.
local function onQuestText()
    local frame = questFrame()
    if frame then
        liftQuest(frame)
        E.NextFrame("zui_skins_social_quest", function()
            local again = questFrame()
            if again and SK.Active(AREA) then
                SK.Run(AREA, liftQuest, again)
            end
        end)
    end
end

local function styleQuest(_, frame)
    Window.Shell(frame, { globals = { "QuestFrameBg" }, title = _G.QuestFrameTitleText })
    S.font(_G.QuestFrameNpcNameText, "strong")
    for _, name in ipairs(QUEST_PANELS) do
        local panel = _G[name]
        if isFrame(panel) then
            Window.Pane(panel, { surface = "bg", art = { "NineSlice", "Bg" } })
        end
    end
    for _, name in ipairs(QUEST_SCROLLS) do
        local scroll = _G[name]
        if isFrame(scroll) then
            Window.Fade(scroll, false, frame)
            Window.Scroll(scroll.ScrollBar)
        end
    end
    for _, name in ipairs(QUEST_BUTTONS) do
        Window.Button(_G[name])
    end
    liftQuest(frame)
end

-- Area ----------------------------------------------------------------------------------------------------------------------------

local function install()
    S.hookGlobal("QuestInfo_Display", onQuestText)
    S.hookGlobal("QuestFrameGreetingPanel_OnShow", onQuestText)
    S.hookGlobal("QuestFrameProgressItems_Update", onQuestText)
end

local function restore()
    for _, name in ipairs({ "FriendsFrame", "GossipFrame", "QuestFrame" }) do
        local frame = S.frame(name)
        if frame then
            Window.Restore(frame)
        end
    end
    Window.Unlift(AREA)
    for text, change in pairs(replaced) do
        if type(text.GetText) == "function" and C.plain(text:GetText()) == change.now then
            text:SetText(change.was)
        end
    end
    replaced = setmetatable({}, { __mode = "k" })
end

S = SK.Windows(AREA, {
    { name = "FriendsFrame", style = styleFriends },
    { name = "GossipFrame", style = styleGossip },
    { name = "QuestFrame", style = styleQuest },
}, { install = install, restore = restore })
