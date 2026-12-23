local ADDON, ns = ...

local C, E = ns.C, ns.E
local D, SK = ns.D, ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- Area "misc": four windows in the ZenialUI look. The world map (WorldMapFrame, Blizzard_WorldMap): its frame, bar and quest panes
-- (Map.lua), the map itself stays as it is. The inspection (InspectFrame, Blizzard_InspectUI): the frame, the tabs and the equipment slots as flat fields with
-- an edge in the quality colour, and the item level of the piece the inspected player wears as a small number on every slot (only
-- what the client lets the addon read). The auction house (AuctionHouseFrame in Blizzard_AuctionHouseUI, or the legacy AuctionFrame): its frame
-- and tabs, the panels inside stay Blizzard's. The game menu (GameMenuFrame): a shell instead of the frame art and flat buttons. The windows are
-- styled by the shared windows engine (SK.Windows in Defaults.lua): post-hooks only, own frames made out of combat, everything taken
-- back when the area is switched off.
local AREA = "misc"

local INSPECT_SLOTS = {
    "InspectHeadSlot", "InspectNeckSlot", "InspectShoulderSlot", "InspectBackSlot", "InspectChestSlot", "InspectShirtSlot",
    "InspectTabardSlot", "InspectWristSlot", "InspectHandsSlot", "InspectWaistSlot", "InspectLegsSlot", "InspectFeetSlot",
    "InspectFinger0Slot", "InspectFinger1Slot", "InspectTrinket0Slot", "InspectTrinket1Slot", "InspectMainHandSlot",
    "InspectSecondaryHandSlot", "InspectRangedSlot",
}
local INSPECT_TABS = 4

local Window = SK.Window

local S
local labels = setmetatable({}, { __mode = "k" })           -- slot -> true (the slots the area styled)
local listening = false

-- the title of a window whose client frame has no title container of its own
local function titleOf(frame, name)
    local border = type(frame.BorderFrame) == "table" and frame.BorderFrame or nil
    if frame.TitleContainer or (border and border.TitleContainer) or frame.TitleText then
        return nil
    end
    return _G[name]
end

-- Inspection ------------------------------------------------------------------------------------------------------------------

local function inspectUnit()
    local frame = _G.InspectFrame
    local unit = type(frame) == "table" and C.plain(frame.unit) or nil
    return type(unit) == "string" and unit or nil
end

local function inventory(name, unit, slotID)
    local fn = _G[name]
    if type(unit) ~= "string" or type(fn) ~= "function" then
        return nil
    end
    return C.plain((fn(unit, slotID)))
end

-- What the inspected player wears in a slot now: item id, link, quality (the slot frames are used again for every target).
local function worn(slot)
    local unit = inspectUnit()
    local slotID = type(slot.GetID) == "function" and slot:GetID() or nil
    if not unit or type(slotID) ~= "number" then
        return nil
    end
    local itemID = inventory("GetInventoryItemID", unit, slotID)
    return itemID, inventory("GetInventoryItemLink", unit, slotID),
        itemID ~= nil and inventory("GetInventoryItemQuality", unit, slotID) or nil
end

local function paintLevels()
    for slot in pairs(labels) do
        SK.Window.PaintSlot(slot)
    end
end

local function repaintSlots()
    S.repaint()
    paintLevels()
end

local SLOT_SET = {}
for _, name in ipairs(INSPECT_SLOTS) do
    SLOT_SET[name] = true
end

-- The slots of the inspection are styled like those of the character window (SK.Window.Slot).
local function styleSlot(slot)
    SK.Window.Slot(slot, worn)
    labels[slot] = true
end

-- After the client's own update of a slot: the symbol it set again is cropped again, the item level read again.
local function onSlotUpdate(slot)
    if type(slot) == "table" and type(slot.GetName) == "function" and SLOT_SET[slot:GetName() or ""] then
        styleSlot(slot)
    end
end

local INSPECT_ART = { "InspectModelFrameBackgroundTopLeft", "InspectModelFrameBackgroundTopRight",
    "InspectModelFrameBackgroundBotLeft", "InspectModelFrameBackgroundBotRight", "InspectModelFrameBackgroundOverlay" }

local function styleInspect(_, frame)
    Window.Shell(frame, { globals = { "InspectFrameBg" }, title = titleOf(frame, "InspectFrameTitleText") })
    Window.Fade(_G.InspectFrameInset, false, frame)
    for _, name in ipairs(INSPECT_ART) do
        Window.Fade(_G[name], false, frame)
    end
    local list = {}
    for i = 1, INSPECT_TABS do
        local tab = _G["InspectFrameTab" .. i]
        if type(tab) == "table" and type(tab.SetAlpha) == "function" then
            list[#list + 1] = tab
        end
    end
    if #list > 0 then
        Window.Tabs(list, frame)
    end
    for _, name in ipairs(INSPECT_SLOTS) do
        local slot = _G[name]
        if type(slot) == "table" and type(slot.GetID) == "function" then
            styleSlot(slot)
        end
    end
end

-- The item data of the client arrives in bursts: one repaint of the next frame for all of them.
-- A closed inspection window is painted when it opens (the windows engine), so these events repaint only a shown one.
local function shownWindow()
    local frame = _G.InspectFrame
    return type(frame) == "table" and type(frame.IsShown) == "function" and frame:IsShown()
end

local function onItemData()
    if SK.Active(AREA) and shownWindow() then
        E.NextFrame("zui_skins_misc_items", function()
            if SK.Active(AREA) then
                SK.Run(AREA, repaintSlots)
            end
        end)
    end
end

-- The client shows the inspection when its data is there (INSPECT_READY): a window made after its ADDON_LOADED is found here at
-- the latest (the engine's other signals: ADDON_LOADED, the opening as a panel).
local function onInspectReady()
    if not SK.Active(AREA) then
        return
    end
    S.discover()
    if shownWindow() then
        SK.Run(AREA, repaintSlots)
    end
end

local function onInventory(_, unit)
    unit = C.plain(unit)
    if type(unit) == "string" and unit == inspectUnit() then
        onInspectReady()
    end
end

-- Other windows -----------------------------------------------------------------------------------------------------------------

local function styleMap(_, frame)
    SK.Map.Style(S, frame)
end

-- The auction house is the retail-style window (AuctionHouseFrame) or the legacy one (AuctionFrame): whichever the client has gets
-- its frame and tabs; the panels inside stay Blizzard's.
local AUCTION_TABS = {
    AuctionHouseFrame = { "AuctionHouseFrameBuyTab", "AuctionHouseFrameSellTab", "AuctionHouseFrameAuctionsTab" },
    AuctionFrame = { "AuctionFrameTab1", "AuctionFrameTab2", "AuctionFrameTab3" },
}

local function styleAuction(_, frame)
    local name = type(frame.GetName) == "function" and frame:GetName() or "AuctionHouseFrame"
    Window.Shell(frame, { globals = { name .. "Bg" }, title = titleOf(frame, name .. "TitleText") })
    local list = {}
    for _, tabName in ipairs(AUCTION_TABS[name] or {}) do
        local tab = _G[tabName]
        if type(tab) == "table" and type(tab.SetAlpha) == "function" then
            list[#list + 1] = tab
        end
    end
    if #list > 0 then
        Window.Tabs(list, frame)
    end
end

local function menuButtons()
    local frame = S.frame("GameMenuFrame")
    local pool = frame and frame.buttonPool
    if type(pool) == "table" and type(pool.EnumerateActive) == "function" then
        for button in pool:EnumerateActive() do
            Window.Button(button)
        end
    end
end

-- the menu frame on a shell (no close button: the menu has none); its header plate is art, its text the title, which sits in our bar
local function styleMenu(_, frame)
    local header = type(frame.Header) == "table" and frame.Header or nil
    Window.Shell(frame, { art = { "Border" }, title = header and header.Text or nil, noClose = true, titleInBar = true, noReach = true })
    if header then
        Window.Fade(header, false, frame)
    end
    menuButtons()
end

-- Area ------------------------------------------------------------------------------------------------------------------------------

local function install()
    S.hookGlobal("InspectPaperDollItemSlotButton_Update", onSlotUpdate)
    S.hookMethod(_G.GameMenuFrame, "InitButtons", menuButtons)    -- the buttons are pooled and made again with every opening
    if not listening then
        listening = true
        E.On("INSPECT_READY", onInspectReady, "skins")
        E.On("UNIT_INVENTORY_CHANGED", onInventory, "skins")
        E.On("GET_ITEM_INFO_RECEIVED", onItemData, "skins")
    end
end

local function restore()
    if listening then
        listening = false
        E.Off("INSPECT_READY", onInspectReady)
        E.Off("UNIT_INVENTORY_CHANGED", onInventory)
        E.Off("GET_ITEM_INFO_RECEIVED", onItemData)
    end
    for _, name in ipairs({ "InspectFrame", "AuctionHouseFrame", "AuctionFrame", "GameMenuFrame" }) do
        local frame = S.frame(name)
        if frame then
            Window.Restore(frame)
        end
    end
    SK.Map.Restore()
end

S = SK.Windows(AREA, {
    { name = "WorldMapFrame", style = styleMap },
    { name = "InspectFrame", style = styleInspect },
    { name = "AuctionHouseFrame", style = styleAuction },
    { name = "AuctionFrame", style = styleAuction },
    { name = "GameMenuFrame", style = styleMenu },
}, { install = install, restore = restore })
