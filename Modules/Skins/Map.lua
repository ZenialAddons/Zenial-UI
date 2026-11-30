local ADDON, ns = ...

local C, E = ns.C, ns.E
local D, Kit, SK = ns.D, ns.Kit, ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- The world map window (WorldMapFrame, Blizzard_WorldMap) for the area "misc", built from the shared window engine (SK.Window in
-- Defaults.lua): a surface and a slim title bar behind the window with a flat close button instead of the frame art, the portrait
-- and the nine-slice gone, the breadcrumb bar flat (its art gone, its anchors and widths the client's: moving crumbs throws their
-- text off the window), the quest panes (list, details, campaigns, events, map legend) on dark surfaces with flat scroll bars,
-- search box and push buttons, the three side tabs as flat squares with the accent edge on the shown one. The map itself, its
-- pins and buttons, the maximise / minimise button and the pooled quest rows stay the client's. The client's frames are never
-- moved, hidden or scripted (alpha, texture and font calls and post-hooks only); own frames are made out of combat (the engine
-- and this file wait for its end). Misc.lua calls Style whenever the area applies and Restore when it is switched off.
local AREA = "misc"
local Window = SK.Window
local Map = {}
SK.Map = Map

local NAV_ART = { "InsetBorderBottomLeft", "InsetBorderBottomRight", "InsetBorderBottom", "InsetBorderLeft", "InsetBorderRight",
    "InsetBorderTop", "InsetBorderTopLeft", "InsetBorderTopRight" }
local CRUMB_KEEP = { "homeIcon", "HomeIcon", "Icon", "icon" }              -- a symbol on a crumb is content, not art
local STATE_GETTERS = { "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture" }   -- the highlight stays the client's (kept)
local SIDE_TABS = { "QuestsTab", "EventsTab", "MapLegendTab" }
local DETAIL_BUTTONS = { "AbandonButton", "ShareButton", "TrackButton" }
local TAB_PAD = 4                                                           -- the side tab square around its symbol

local state = {
    tabs = setmetatable({}, { __mode = "k" }),     -- side tab -> { host, panel, on }
    texts = setmetatable({}, { __mode = "k" }),    -- font string -> true (the area gave it the design font)
    hooked = setmetatable({}, { __mode = "k" }),   -- object -> { name = true }
}

local function isFrame(object)
    return type(object) == "table" and type(object.SetAlpha) == "function"
end

local function mapFrame()
    local frame = _G.WorldMapFrame
    return isFrame(frame) and frame or nil
end

local function once(object, name)
    local set = state.hooked[object]
    if not set then
        set = {}
        state.hooked[object] = set
    end
    if set[name] then
        return false
    end
    set[name] = true
    return true
end

local function font(text)
    if type(text) == "table" and Kit.SetFont(text, "strong") then
        state.texts[text] = true
    end
end

-- Shell ---------------------------------------------------------------------------------------------------------------------

local function styleShell(frame)
    local border = frame.BorderFrame
    local container = isFrame(border) and border.TitleContainer or nil
    Window.Shell(frame, { globals = { "WorldMapFramePortrait" }, title = type(container) == "table" and container.TitleText or nil })
    if isFrame(border) then
        Window.Fade(border.PortraitContainer, true, frame)
    end
end

-- Breadcrumbs -----------------------------------------------------------------------------------------------------------------

-- The art of a crumb button (arrow shaped backgrounds, hover): faded. Its text, its symbol and its position stay.
local function styleCrumb(button, frame)
    if not isFrame(button) then
        return
    end
    local keep = {}
    for _, key in ipairs(CRUMB_KEEP) do
        if type(button[key]) == "table" then
            keep[button[key]] = true
        end
    end
    if type(button.GetHighlightTexture) == "function" then
        local highlight = button:GetHighlightTexture()
        if highlight then
            keep[highlight] = true
        end
    end
    if type(button.GetRegions) == "function" then
        for _, region in ipairs({ button:GetRegions() }) do
            if not keep[region] and type(region) == "table" and type(region.GetObjectType) == "function"
                and region:GetObjectType() == "Texture" then
                Window.Fade(region, false, frame)
            end
        end
    end
    for _, getter in ipairs(STATE_GETTERS) do
        if type(button[getter]) == "function" then
            local texture = button[getter](button)
            if texture and not keep[texture] then
                Window.Fade(texture, false, frame)
            end
        end
    end
end

local function styleNav(frame)
    local nav = frame.NavBar
    if not isFrame(nav) then
        return
    end
    Window.Pane(nav, { surface = "raised" })
    for _, key in ipairs(NAV_ART) do
        Window.Fade(nav[key], false, frame)
    end
    if isFrame(nav.overlay) then
        Window.Fade(nav.overlay, false, frame)
    end
    styleCrumb(nav.homeButton, frame)
    styleCrumb(nav.overflowButton, frame)
    if type(nav.navList) == "table" then
        for _, crumb in ipairs(nav.navList) do
            styleCrumb(crumb, frame)
        end
    end
end

-- Side tabs -------------------------------------------------------------------------------------------------------------------

local function tabShown(tab)
    if type(tab.GetChecked) == "function" then
        local checked = C.plain(tab:GetChecked())
        if checked ~= nil then
            return checked == true or checked == 1
        end
    end
    local selected = tab.SelectedTexture
    return type(selected) == "table" and type(selected.IsShown) == "function" and selected:IsShown() == true
end

local function paintTab(tab)
    local rec = state.tabs[tab]
    if not rec or not rec.on then
        return
    end
    if tabShown(tab) then
        rec.panel:SetBorderColor(D.color("accent"))
    else
        rec.panel:SetBorderColor(nil)
    end
end

local function styleSideTab(S, tab, frame)
    if not isFrame(tab) then
        return
    end
    Window.Fade(tab.Background, false, frame)
    Window.Fade(tab.SelectedTexture, false, frame)
    local rec = state.tabs[tab]
    if not rec then
        if C.inCombat() then
            return S.defer()
        end
        rec = {}
        local icon = tab.Icon
        rec.host, rec.panel = Kit.Host(tab, {
            surface = "bg",
            pad = Kit.Px(tab, TAB_PAD),
            relative = type(icon) == "table" and icon or nil,
        })
        state.tabs[tab] = rec
    end
    rec.on = true
    rec.host:Show()
    if type(tab.SetChecked) == "function" and once(tab, "SetChecked") then
        SK.Hook(AREA, tab, "SetChecked", paintTab)
    end
    paintTab(tab)
end

-- Quest panes -----------------------------------------------------------------------------------------------------------------

local function scrollOf(owner)
    if type(owner) ~= "table" then
        return
    end
    Window.Scroll(owner.ScrollBar)
    if type(owner.ScrollBox) == "table" and owner.ScrollBox.ScrollBar ~= owner.ScrollBar then
        Window.Scroll(owner.ScrollBox.ScrollBar)
    end
end

-- The quest info texts the client colours for the parchment sit on the dark pane of the details here: lifted only while they are
-- inside the quest map frame; the client fills them late, so a second pass runs next frame.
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

local function liftDetails()
    local qm = _G.QuestMapFrame
    if not isFrame(qm) then
        return
    end
    for _, name in ipairs(SK.QUEST_TEXTS) do
        local text = _G[name]
        if type(text) == "table" and type(text.GetParent) == "function" and within(text:GetParent(), qm) then
            Window.Lift(text, AREA)
        end
    end
    for _, name in ipairs(SK.QUEST_FRAMES) do
        local box = _G[name]
        if isFrame(box) and within(box, qm) then
            Window.LiftIn(box, AREA, 4)
        end
    end
end

local function onQuestInfo()
    if not SK.Active(AREA) then
        return
    end
    liftDetails()
    E.NextFrame("zui_skins_map_quest", function()
        if SK.Active(AREA) then
            SK.Run(AREA, liftDetails)
        end
    end)
end

local function styleDetails(details, frame)
    if not isFrame(details) then
        return
    end
    Window.Pane(details, { surface = "bg", art = { "BorderFrame", "SealMaterialBG" } })
    if isFrame(details.BackFrame) then
        Window.Fade(details.BackFrame, false, frame)
        Window.Button(details.BackFrame.BackButton)
    end
    for _, key in ipairs(DETAIL_BUTTONS) do
        Window.Button(details[key])
    end
end

local function styleQuests(S, frame)
    local qm = _G.QuestMapFrame
    if not isFrame(qm) then
        return
    end
    local key = SK.Key(AREA) .. ".map."
    Window.Fade(qm, false, frame)
    Window.Fade(qm.Background, false, frame)
    Window.Fade(qm.VerticalSeparator, false, frame)
    local quests = isFrame(qm.QuestsFrame) and qm.QuestsFrame or _G.QuestScrollFrame
    if isFrame(quests) then
        Window.Pane(quests, { surface = "bg", art = { "BorderFrame", "Background", "Edge", "Center" } })
        Window.Search(quests.SearchBox)
        scrollOf(quests)
        local campaigns = quests.CampaignOverview
        if isFrame(campaigns) then
            Window.Pane(campaigns, { surface = "bg", art = { "BorderFrame" } })
            scrollOf(campaigns)
            scrollOf(campaigns.ScrollFrame)
        end
    end
    local details = qm.DetailsFrame or (type(qm.QuestsFrame) == "table" and qm.QuestsFrame.DetailsFrame) or nil
    C.guard(key .. "details", styleDetails, details, frame)
    S.hookGlobal("QuestInfo_Display", onQuestInfo)
    liftDetails()
    local scroll = _G.QuestMapDetailsScrollFrame
    if isFrame(scroll) then
        Window.Fade(scroll, false, frame)
        Window.Scroll(scroll.ScrollBar)
    end
    Window.Fade(qm.QuestSessionManagement, false, frame)
    local events = qm.EventsFrame
    if isFrame(events) then
        Window.Pane(events, { surface = "bg", art = { "BorderFrame" } })
        if type(events.ScrollBox) == "table" then
            Window.Fade(events.ScrollBox.Background, false, frame)
        end
        font(events.TitleText)
        scrollOf(events)
    end
    local legend = qm.MapLegend
    if isFrame(legend) then
        Window.Pane(legend, { surface = "bg", art = { "BorderFrame" } })
        font(legend.TitleText)
        if type(legend.ScrollFrame) == "table" then
            Window.Fade(legend.ScrollFrame.Background, false, frame)
            Window.Fade(legend.ScrollFrame.Center, false, frame)
            scrollOf(legend.ScrollFrame)
        end
    end
    for _, name in ipairs(SIDE_TABS) do
        C.guard(key .. name, styleSideTab, S, qm[name], frame)
    end
end

-- Area ------------------------------------------------------------------------------------------------------------------------

local function again(S)
    if SK.Active(AREA) then
        E.NextFrame("zui_skins_map", function()
            local frame = mapFrame()
            if frame and SK.Active(AREA) then
                SK.Run(AREA, Map.Style, S, frame)
            end
        end)
    end
end

local function hookShow(S, object)
    if isFrame(object) and type(object.HookScript) == "function" and once(object, "OnShow") then
        C.guard(SK.Key(AREA) .. ".map.hook", function()
            object:HookScript("OnShow", function()
                again(S)
            end)
            return true
        end)
    end
end

-- Called with the map window whenever the area applies (the window opens, the area is switched on, combat ends).
function Map.Style(S, frame)
    local key = SK.Key(AREA) .. ".map."
    C.guard(key .. "shell", styleShell, frame)
    C.guard(key .. "nav", styleNav, frame)
    C.guard(key .. "quests", styleQuests, S, frame)
    -- a crumb the client adds, a panel that opens: styled again
    S.hookGlobal("NavBar_AddButton", function(bar)
        local map = mapFrame()
        if map and bar == map.NavBar then
            SK.Run(AREA, styleNav, map)
        end
    end)
    local qm = _G.QuestMapFrame
    if isFrame(qm) then
        hookShow(S, qm)
        hookShow(S, qm.EventsFrame)
        hookShow(S, qm.MapLegend)
        hookShow(S, qm.DetailsFrame)
    end
end

function Map.Restore()
    local frame = mapFrame()
    if frame then
        Window.Restore(frame)
    end
    for _, rec in pairs(state.tabs) do
        rec.on = false
        rec.host:Hide()
        rec.panel:SetBorderColor(nil)
    end
    for text in pairs(state.texts) do
        Kit.RestoreFont(text)
    end
    state.texts = setmetatable({}, { __mode = "k" })
    Window.Unlift(AREA)
end
