local ADDON, ns = ...

local C, E = ns.C, ns.E
local SK = ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- Area "trade": the merchant window (MerchantFrame, with the buyback tab), the mail windows (MailFrame with the inbox and the send
-- page, OpenMailFrame; both in Blizzard_MailFrame) and the trade window (TradeFrame) in the ZenialUI look, built from the shared
-- window engine (SK.Window in Defaults.lua): a surface and a slim title bar behind each window with a flat close button instead of
-- the frame art, the tabs flat with the accent line on the shown one, flat buttons, the vendor and trade tiles and the inbox rows as
-- flat cards and every item field as a Window.Slot (dark square, edge in the quality colour, item level of weapons and armour as the
-- bags show it), design fonts on names and titles. Prices, money, the letter's stationery (the parchment and the dark text written on
-- it, also on the send page) and every colour of a text stay Blizzard's. The client's frames are never moved, hidden or scripted
-- (alpha, texture coordinate, colour and font calls and post-hooks only); own frames are made out of combat (the engine waits for its
-- end). Everything the area changed is taken back when it is switched off.
local AREA = "trade"
local Window = SK.Window

local MERCHANT_TILES = 12                 -- ten items on the sell page, up to twelve on the buyback page
local MAIL_ROWS = 7
local MAIL_ATTACHMENTS = 16
local TRADE_SLOTS = 7
local INBOX_PAGE = 7                      -- rows of one inbox page (INBOXITEMS_TO_DISPLAY)

local S
local styled = setmetatable({}, { __mode = "k" })           -- frame -> true (cards and slots the area made; given back on switch off)
local slots = setmetatable({}, { __mode = "k" })            -- item button -> true (painted again when item data arrives)
local listening = false

local function isFrame(object)
    return type(object) == "table" and type(object.SetAlpha) == "function"
end

-- What a link stands for: item id, link and quality (nil while the client has no data; a secret link is no link). `quality` is
-- what the client call that gave the link already says; it is used when the item data does not give one.
local function itemOf(link, quality)
    link = C.plain(link)
    if type(link) ~= "string" or link == "" then
        return nil
    end
    local items = _G.C_Item
    local itemID = items and type(items.GetItemInfoInstant) == "function" and C.plain((items.GetItemInfoInstant(link))) or nil
    if itemID == nil then
        return nil
    end
    local known = items and type(items.GetItemQualityByID) == "function" and C.plain(items.GetItemQualityByID(link)) or nil
    if type(known) ~= "number" then
        known = C.plain(quality)
    end
    return itemID, link, type(known) == "number" and known or nil
end

local function call(name, ...)
    local fn = _G[name]
    if type(fn) == "function" then
        return fn(...)
    end
end

-- the title of a window whose client frame has no title container of its own
local function titleOf(frame, name)
    local border = type(frame.BorderFrame) == "table" and frame.BorderFrame or nil
    if frame.TitleContainer or (border and border.TitleContainer) or frame.TitleText then
        return nil
    end
    return _G[name]
end

local function shell(frame, globals, titleName)
    Window.Shell(frame, { globals = globals, title = titleName and titleOf(frame, titleName) or nil })
end

local function fadeAll(frame, names)
    for _, name in ipairs(names) do
        Window.Fade(_G[name], false, frame)
    end
end

local function tabs(frame, names)
    local list = {}
    for _, name in ipairs(names) do
        if isFrame(_G[name]) then
            list[#list + 1] = _G[name]
        end
    end
    if #list > 0 then
        Window.Tabs(list, frame)
    end
end

local function buttons(names)
    for _, name in ipairs(names) do
        Window.Button(_G[name])
    end
end

-- An item field: a Window.Slot that reads what it holds now.
local function slot(button, read, normalIcon)
    if isFrame(button) and type(button.GetID) == "function" then
        -- the item level belongs to the character and inspection slots
        Window.Slot(button, read, { level = false, normalIcon = normalIcon })
        styled[button] = true
        slots[button] = true
    end
end

-- A card behind a tile or a row: its art gone, a flat surface.
local function card(frame)
    if isFrame(frame) then
        Window.Pane(frame, { surface = "bg" })
        styled[frame] = true
    end
end

local function buttonOf(frame, name)
    return frame.ItemButton or frame.Button or (name and _G[name .. "ItemButton"]) or (name and _G[name .. "Button"])
end

-- A vendor or trade tile: a flat card, the item button as a slot, the name in the design font (its colour stays the client's).
local function tile(frame, read)
    if not isFrame(frame) then
        return
    end
    local name = type(frame.GetName) == "function" and frame:GetName() or nil
    card(frame)
    slot(buttonOf(frame, name), read)
    S.font(frame.Name or (name and _G[name .. "Name"]), "body")
end

-- Merchant ------------------------------------------------------------------------------------------------------------------

-- the item of a vendor tile (the buyback page lists what the client calls with the same tile id)
local function merchantRead(button)
    local link = C.plain(button.link)
    local quality
    if link == nil then
        local id = C.plain(button:GetID())
        local merchant = _G.MerchantFrame
        if button == _G.MerchantBuyBackItemItemButton then
            local count = call("GetNumBuybackItems")
            link = type(count) == "number" and call("GetBuybackItemLink", count) or nil
        elseif type(id) == "number" and type(merchant) == "table" and merchant.selectedTab == 2 then
            link = call("GetBuybackItemLink", id)
        elseif type(id) == "number" then
            link = call("GetMerchantItemLink", id)
            local api = _G.C_MerchantFrame
            local info = type(api) == "table" and type(api.GetItemInfo) == "function" and api.GetItemInfo(id) or nil
            quality = type(info) == "table" and info.quality or nil
        end
    end
    return itemOf(link, quality)
end

local function merchantTiles()
    for i = 1, MERCHANT_TILES do
        tile(_G["MerchantItem" .. i], merchantRead)
    end
    tile(_G.MerchantBuyBackItem, merchantRead)
end

local function styleMerchant(_, frame)
    shell(frame, { "MerchantFrameBg" }, "MerchantNameText")
    tabs(frame, { "MerchantFrameTab1", "MerchantFrameTab2" })
    fadeAll(frame, { "MerchantMoneyInset", "MerchantExtraCurrencyInset", "MerchantMoneyBg", "MerchantExtraCurrencyBg" })
    merchantTiles()
end

-- Mail ----------------------------------------------------------------------------------------------------------------------

-- the item of an inbox row (the first attachment of the mail the row shows)
local function inboxRead(i)
    return function(button)
        local index = C.plain(button.index)
        if type(index) ~= "number" then
            local inbox = _G.InboxFrame
            local page = type(inbox) == "table" and C.plain(inbox.pageNum) or nil
            index = ((type(page) == "number" and page or 1) - 1) * INBOX_PAGE + i
        end
        local _, _, _, _, quality = call("GetInboxItem", index, 1)
        return itemOf(call("GetInboxItemLink", index, 1), quality)
    end
end

local function mailRow(i)
    local row = _G["MailItem" .. i]
    if not isFrame(row) then
        return
    end
    card(row)
    slot(row.Button or _G["MailItem" .. i .. "Button"], inboxRead(i))
    S.font(_G["MailItem" .. i .. "Sender"], "body")
    S.font(_G["MailItem" .. i .. "Subject"], "body")
end

local function mailRows()
    for i = 1, MAIL_ROWS do
        mailRow(i)
    end
end

local function sendRead(i)
    return function()
        local _, _, _, _, quality = call("GetSendMailItem", i)
        return itemOf(call("GetSendMailItemLink", i), quality)
    end
end

local function sendItems()
    for i = 1, MAIL_ATTACHMENTS do
        slot(_G["SendMailAttachment" .. i], sendRead(i), true) -- the client sets the item as the normal texture
    end
end

-- the send page keeps its stationery as well: its text is dark, written for that parchment
local function styleMail(_, frame)
    shell(frame, { "MailFrameBg", "InboxFrameBg" }, "MailFrameTitleText")
    tabs(frame, { "MailFrameTab1", "MailFrameTab2" })
    mailRows()
    buttons({ "OpenAllMail", "SendMailMailButton", "SendMailCancelButton" })
    sendItems()
    fadeAll(frame, { "SendMailMoneyInset", "SendMailMoneyBg" })
end

local function openRead(i)
    return function()
        local inbox = _G.InboxFrame
        local mail = type(inbox) == "table" and C.plain(inbox.openMailID) or nil
        if type(mail) ~= "number" then
            return nil
        end
        local _, _, _, _, quality = call("GetInboxItem", mail, i)
        return itemOf(call("GetInboxItemLink", mail, i), quality)
    end
end

local function noItem()
    return nil
end

local function openMailItems()
    slot(_G.OpenMailLetterButton, noItem)
    for i = 1, MAIL_ATTACHMENTS do
        slot(_G["OpenMailAttachmentButton" .. i], openRead(i))
    end
end

-- the letter keeps its stationery (the parchment texture) and its text: only the rest of the window is dark
local function styleOpenMail(_, frame)
    shell(frame, { "OpenMailFrameBg" }, "OpenMailFrameTitleText")
    buttons({ "OpenMailReplyButton", "OpenMailDeleteButton", "OpenMailCancelButton", "OpenMailReportSpamButton" })
    openMailItems()
end

-- Trade ---------------------------------------------------------------------------------------------------------------------

local TRADE_ART = { "TradeFrameBg", "TradeRecipientBG", "TradeRecipientLeftBorder", "TradeRecipientBotLeftCorner" }
local TRADE_INSETS = { "TradeFrameInset", "TradeRecipientItemsInset", "TradeRecipientEnchantInset", "TradePlayerItemsInset",
    "TradePlayerEnchantInset", "TradePlayerInputMoneyInset", "TradeRecipientMoneyInset", "TradeRecipientMoneyBg" }

local function tradeRead(getter, info, i)
    return function()
        local _, _, _, quality = call(info, i)
        return itemOf(call(getter, i), quality)
    end
end

local function tradeSlots()
    for i = 1, TRADE_SLOTS do
        tile(_G["TradePlayerItem" .. i], tradeRead("GetTradePlayerItemLink", "GetTradePlayerItemInfo", i))
        tile(_G["TradeRecipientItem" .. i], tradeRead("GetTradeTargetItemLink", "GetTradeTargetItemInfo", i))
    end
end

local function styleTrade(_, frame)
    shell(frame, TRADE_ART, "TradeFrameTitleText")
    fadeAll(frame, TRADE_INSETS)
    local overlay = frame.RecipientOverlay
    if type(overlay) == "table" then
        Window.Fade(overlay.portrait, false, frame)
        Window.Fade(overlay.portraitFrame, false, frame)
    end
    S.font(_G.TradeFramePlayerNameText, "body")
    S.font(_G.TradeFrameRecipientNameText, "body")
    buttons({ "TradeFrameTradeButton", "TradeFrameCancelButton" })
    tradeSlots()
end

-- Area ----------------------------------------------------------------------------------------------------------------------

local function onMerchantUpdate()
    if S.frame("MerchantFrame") then
        merchantTiles()
    end
end

local function onMailUpdate()
    if S.frame("MailFrame") then
        mailRows()
    end
end

local function onSendUpdate()
    if S.frame("MailFrame") then
        sendItems()
    end
end

local function onOpenMailUpdate()
    if S.frame("OpenMailFrame") then
        openMailItems()
    end
end

local function onTradeUpdate()
    if S.frame("TradeFrame") then
        tradeSlots()
    end
end

-- The item data of the client arrives in bursts: one repaint of the next frame for all of them.
local function onItemData()
    if SK.Active(AREA) then
        E.NextFrame("zui_skins_trade_items", function()
            if SK.Active(AREA) then
                SK.Run(AREA, function()
                    for button in pairs(slots) do
                        Window.PaintSlot(button)
                    end
                end)
            end
        end)
    end
end

local function install()
    -- the client repaints the tiles, the rows and the slots with every page, every update of the inbox and every item
    S.hookGlobal("MerchantFrame_Update", onMerchantUpdate)
    S.hookGlobal("MerchantFrame_UpdateMerchantInfo", onMerchantUpdate)
    S.hookGlobal("MerchantFrame_UpdateBuybackInfo", onMerchantUpdate)
    S.hookGlobal("InboxFrame_Update", onMailUpdate)
    S.hookMethod(_G.InboxFrame, "Update", onMailUpdate)       -- the inbox is a mixin on this client
    S.hookGlobal("SendMailFrame_Update", onSendUpdate)
    S.hookGlobal("OpenMail_Update", onOpenMailUpdate)
    S.hookGlobal("TradeFrame_UpdatePlayerItem", onTradeUpdate)
    S.hookGlobal("TradeFrame_UpdateTargetItem", onTradeUpdate)
    if not listening then
        listening = true
        E.On("GET_ITEM_INFO_RECEIVED", onItemData, "skins")
    end
end

local function restore()
    if listening then
        listening = false
        E.Off("GET_ITEM_INFO_RECEIVED", onItemData)
    end
    for _, name in ipairs({ "MerchantFrame", "MailFrame", "OpenMailFrame", "TradeFrame" }) do
        local frame = S.frame(name)
        if frame then
            Window.Restore(frame)
        end
    end
    for object in pairs(styled) do
        Window.Restore(object)
    end
end

S = SK.Windows(AREA, {
    { name = "MerchantFrame", style = styleMerchant },
    { name = "MailFrame", style = styleMail },
    { name = "OpenMailFrame", style = styleOpenMail },
    { name = "TradeFrame", style = styleTrade },
}, { install = install, restore = restore })
