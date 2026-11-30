local ADDON, ns = ...

local SK = ns.Skins

local ipairs = ipairs

-- Area "trade": the merchant window (MerchantFrame, with the buyback tab), the mail windows (MailFrame with the inbox and the
-- send page, OpenMailFrame; both in Blizzard_MailFrame) and the trade window (TradeFrame) in the ZenialUI look: a panel behind
-- each window instead of Blizzard's frame art, the tabs as flat fields with the accent edge on the shown one, the vendor and trade
-- tiles, the inbox rows and the item slots as flat fields with an edge in the quality colour and cropped symbols, design fonts on
-- titles and names. Prices, money, attachments, the letter's parchment and every colour of a text stay Blizzard's. The windows are
-- styled by the shared windows engine (SK.Windows in Defaults.lua): post-hooks only, own frames made out of combat, everything
-- taken back when the area is switched off.
local AREA = "trade"

local MERCHANT_TILES = 12                 -- ten items on the sell page, up to twelve on the buyback page
local MAIL_ROWS = 7
local MAIL_ATTACHMENTS = 16
local TRADE_SLOTS = 7

local S

-- Merchant ------------------------------------------------------------------------------------------------------------------

local function merchantTiles()
    for i = 1, MERCHANT_TILES do
        S.tile(_G["MerchantItem" .. i])
    end
    S.tile(_G.MerchantBuyBackItem)
end

local function styleMerchant(_, frame)
    S.window(frame, { globals = { "MerchantFrameBg" }, title = { "MerchantNameText" } })
    S.tab(_G.MerchantFrameTab1)
    S.tab(_G.MerchantFrameTab2)
    for _, name in ipairs({ "MerchantMoneyInset", "MerchantExtraCurrencyInset", "MerchantMoneyBg", "MerchantExtraCurrencyBg" }) do
        S.clear(_G[name])
    end
    merchantTiles()
end

-- Mail --------------------------------------------------------------------------------------------------------------------------

local function mailRow(row)
    if type(row) ~= "table" or type(row.GetName) ~= "function" then
        return
    end
    local name = row:GetName()
    S.hideRegions(row)
    S.host(row, { surface = "bg" })
    S.item(row.Button or _G[name .. "Button"])
    S.font(_G[name .. "Sender"], "body")
    S.font(_G[name .. "Subject"], "body")
end

local function mailRows()
    for i = 1, MAIL_ROWS do
        mailRow(_G["MailItem" .. i])
    end
end

local function styleMail(_, frame)
    S.window(frame, { globals = { "MailFrameBg", "InboxFrameBg" }, title = { "MailFrameTitleText" } })
    S.tab(_G.MailFrameTab1)
    S.tab(_G.MailFrameTab2)
    mailRows()
    S.button(_G.OpenAllMail)
    S.button(_G.SendMailMailButton)
    S.button(_G.SendMailCancelButton)
    for i = 1, MAIL_ATTACHMENTS do
        S.item(_G["SendMailAttachment" .. i])
    end
    S.clear(_G.SendMailMoneyInset)
    S.clear(_G.SendMailMoneyBg)
end

-- the letter keeps its stationery: its text is dark, written for that parchment
local function openMailItems()
    S.item(_G.OpenMailLetterButton)
    for i = 1, MAIL_ATTACHMENTS do
        S.item(_G["OpenMailAttachmentButton" .. i])
    end
end

local function styleOpenMail(_, frame)
    S.window(frame, { globals = { "OpenMailFrameBg" }, title = { "OpenMailFrameTitleText" } })
    for _, name in ipairs({ "OpenMailReplyButton", "OpenMailDeleteButton", "OpenMailCancelButton", "OpenMailReportSpamButton" }) do
        S.button(_G[name])
    end
    openMailItems()
end

-- Trade -------------------------------------------------------------------------------------------------------------------------

local TRADE_ART = { "TradeFrameBg", "TradeRecipientBG", "TradeRecipientLeftBorder", "TradeRecipientBotLeftCorner" }
local TRADE_INSETS = { "TradeFrameInset", "TradeRecipientItemsInset", "TradeRecipientEnchantInset", "TradePlayerItemsInset",
    "TradePlayerEnchantInset", "TradePlayerInputMoneyInset", "TradeRecipientMoneyInset", "TradeRecipientMoneyBg" }

local function tradeSlots()
    for i = 1, TRADE_SLOTS do
        S.tile(_G["TradePlayerItem" .. i])
        S.tile(_G["TradeRecipientItem" .. i])
    end
end

local function styleTrade(_, frame)
    S.window(frame, { globals = TRADE_ART, insets = TRADE_INSETS, title = { "TradeFrameTitleText" } })
    local overlay = frame.RecipientOverlay
    S.hideKeys(overlay, { "portrait", "portraitFrame" })
    S.font(_G.TradeFramePlayerNameText, "body")
    S.font(_G.TradeFrameRecipientNameText, "body")
    S.button(_G.TradeFrameTradeButton)
    S.button(_G.TradeFrameCancelButton)
    tradeSlots()
end

-- Area --------------------------------------------------------------------------------------------------------------------------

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

local function install()
    -- the client repaints the tiles, the rows and the slots with every page, every update of the inbox and every item
    S.hookGlobal("MerchantFrame_Update", onMerchantUpdate)
    S.hookGlobal("InboxFrame_Update", onMailUpdate)
    S.hookMethod(_G.InboxFrame, "Update", onMailUpdate)       -- the inbox is a mixin on this client
    S.hookGlobal("OpenMail_Update", onOpenMailUpdate)
    S.hookGlobal("TradeFrame_UpdatePlayerItem", onTradeUpdate)
    S.hookGlobal("TradeFrame_UpdateTargetItem", onTradeUpdate)
end

S = SK.Windows(AREA, {
    { name = "MerchantFrame", style = styleMerchant },
    { name = "MailFrame", style = styleMail },
    { name = "OpenMailFrame", style = styleOpenMail },
    { name = "TradeFrame", style = styleTrade },
}, { install = install })
