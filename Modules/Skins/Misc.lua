local ADDON, ns = ...

local C, E = ns.C, ns.E
local D, SK = ns.D, ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- Area "misc": four windows in the ZenialUI look. The world map (WorldMapFrame, Blizzard_WorldMap): only its frame, the map itself
-- stays as it is. The inspection (InspectFrame, Blizzard_InspectUI): the frame, the tabs and the equipment slots as flat fields with
-- an edge in the quality colour, and the item level of the piece the inspected player wears as a small number on every slot (only
-- what the client lets the addon read). The auction house (AuctionHouseFrame, Blizzard_AuctionHouseUI): only its frame, the
-- panels inside stay Blizzard's. The game menu (GameMenuFrame): a panel instead of the frame art and flat buttons. The windows are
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
local MIN_TINT = 2                                            -- Enum.ItemQuality.Uncommon: grey and white keep the line colour

local S
local labels = setmetatable({}, { __mode = "k" })           -- slot -> { overlay, label }
local listening = false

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

-- The edge colour of a slot: the quality of what the inspected player wears (nil for grey, white and an empty slot).
local function slotColor(slot)
    local unit = inspectUnit()
    local slotID = type(slot.GetID) == "function" and slot:GetID() or nil
    if not unit or type(slotID) ~= "number" then
        return nil
    end
    local quality = inventory("GetInventoryItemQuality", unit, slotID)
    local items = _G.C_Item
    if type(quality) == "number" and quality >= MIN_TINT and type(items) == "table" and type(items.GetItemQualityColor) == "function" then
        local r, g, b = items.GetItemQualityColor(quality)
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then
            return r, g, b
        end
    end
    return nil
end

-- The item level of one slot from what the inspected player wears now (the slot frames are used again for every target).
local function paintLevel(slot, rec)
    local unit = inspectUnit()
    local slotID = type(slot.GetID) == "function" and slot:GetID() or nil
    local level
    if unit and type(slotID) == "number" then
        level = C.ItemLevelOf(inventory("GetInventoryItemID", unit, slotID), inventory("GetInventoryItemLink", unit, slotID))
    end
    rec.label:SetText(level and tostring(level) or "")
end

local function styleLevel(slot)
    local rec = labels[slot]
    if not rec then
        if C.inCombat() then
            return S.defer()
        end
        rec = {}
        rec.overlay = CreateFrame("Frame", nil, slot)
        rec.overlay:EnableMouse(false)
        rec.overlay:SetAllPoints(slot)
        rec.overlay:SetFrameLevel(slot:GetFrameLevel() + 5)
        rec.label = D.text(rec.overlay, "strong", "small", true)
        rec.label:SetPoint("TOPLEFT", rec.overlay, "TOPLEFT", 3, -3)
        labels[slot] = rec
    end
    rec.overlay:Show()
    paintLevel(slot, rec)
end

local function paintLevels()
    for slot, rec in pairs(labels) do
        paintLevel(slot, rec)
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

local function styleSlot(slot)
    S.item(slot, slotColor)
    styleLevel(slot)
end

-- After the client's own update of a slot: the symbol it set again is cropped again, the item level read again.
local function onSlotUpdate(slot)
    if type(slot) == "table" and type(slot.GetName) == "function" and SLOT_SET[slot:GetName() or ""] then
        styleSlot(slot)
    end
end

local function styleInspect(_, frame)
    S.window(frame, { globals = { "InspectFrameBg" }, insets = { "InspectFrameInset" }, title = { "InspectFrameTitleText" } })
    for i = 1, INSPECT_TABS do
        S.tab(_G["InspectFrameTab" .. i])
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

local function onInspectReady()
    if SK.Active(AREA) and shownWindow() then
        SK.Run(AREA, repaintSlots)
    end
end

local function onInventory(_, unit)
    if unit ~= "player" then
        onInspectReady()
    end
end

-- Other windows -----------------------------------------------------------------------------------------------------------------

local function styleMap(_, frame)
    S.window(frame, { owner = type(frame.BorderFrame) == "table" and frame.BorderFrame or frame, globals = { "WorldMapFramePortrait" } })
end

-- the panels inside the auction house stay Blizzard's: only the frame around them changes
local function styleAuction(_, frame)
    S.window(frame, { globals = { "AuctionHouseFrameBg" } })
end

local function menuButtons()
    local frame = S.frame("GameMenuFrame")
    local pool = frame and frame.buttonPool
    if type(pool) == "table" and type(pool.EnumerateActive) == "function" then
        for button in pool:EnumerateActive() do
            S.button(button)
        end
    end
end

local function styleMenu(_, frame)
    if not S.host(frame, { surface = "panel" }) then
        return
    end
    S.hideKeys(frame, { "NineSlice", "Border", "Bg" })
    S.hideRegions(frame)
    local header = frame.Header
    if type(header) == "table" then
        S.hideRegions(header)
        S.font(header.Text, "strong")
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
    for _, rec in pairs(labels) do
        rec.overlay:Hide()
        rec.label:SetText("")
    end
end

S = SK.Windows(AREA, {
    { name = "WorldMapFrame", style = styleMap },
    { name = "InspectFrame", style = styleInspect },
    { name = "AuctionHouseFrame", style = styleAuction },
    { name = "GameMenuFrame", style = styleMenu },
}, { install = install, restore = restore })
