local ADDON, ns = ...

local C, E = ns.C, ns.E
local D, Kit, SK = ns.D, ns.Kit, ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- Area "character": the character window (CharacterFrame, PaperDollFrame in Blizzard_UIPanels_Game, the Camelot
-- version of the client): a ZenialUI panel behind the window instead of Blizzard's frame art, the tabs as flat fields, the
-- equipment slots as flat fields with an edge in the quality colour and the item level of the equipped piece as a small number,
-- design fonts on the title and the stats list. The stats list itself (categories, values, colours) stays Blizzard's: only the
-- font and the band behind a row change, and a row is styled when the ScrollBox has initialised it (its OnInitializedFrame
-- event), so a reused row is styled again and nothing stacks. The client's frames are never moved, resized, re-parented, shown or
-- hidden, no script of a slot is set; own frames are children of the frame they decorate and are made out of combat (a protected
-- slot cannot get a child in combat); in combat only text, alpha, texture and font calls happen. Everything the area changed is
-- taken back when it is switched off.
local AREA = "character"

local SLOTS = {
    "CharacterHeadSlot", "CharacterNeckSlot", "CharacterShoulderSlot", "CharacterBackSlot",
    "CharacterChestSlot", "CharacterShirtSlot", "CharacterTabardSlot", "CharacterWristSlot",
    "CharacterHandsSlot", "CharacterWaistSlot", "CharacterLegsSlot", "CharacterFeetSlot",
    "CharacterFinger0Slot", "CharacterFinger1Slot", "CharacterTrinket0Slot", "CharacterTrinket1Slot",
    "CharacterMainHandSlot", "CharacterSecondaryHandSlot", "CharacterRangedSlot", "CharacterAmmoSlot",
}
local SLOT_SET = {}
for _, name in ipairs(SLOTS) do
    SLOT_SET[name] = true
end

local FRAME_ART = { "NineSlice", "Bg" }                       -- the frame's border and background
local INSET_ART = { "NineSlice", "Bg" }                       -- the inset behind the model (InsetFrameTemplate)
local TAB_ART = { "Left", "Middle", "Right", "LeftActive", "MiddleActive", "RightActive", "ActiveLeft", "ActiveMiddle",
    "ActiveRight" }                                           -- PanelTabButtonTemplate
local STAT_BOXES = { "CharacterStatsPaneScrollBox", "CharacterStatsPanePetScrollBox" }
local MAX_TABS = 8
local CROP = { 0.08, 0.92, 0.08, 0.92 }                       -- the crop of ZenialUI's action buttons
local MIN_TINT = 2                                            -- Enum.ItemQuality.Uncommon: grey and white keep the line colour

local state = {
    slots = setmetatable({}, { __mode = "k" }),   -- slot -> { host, panel, overlay, label, cropped }
    tabs = setmetatable({}, { __mode = "k" }),    -- tab -> { host, panel, art }
    boxes = setmetatable({}, { __mode = "k" }),   -- stats list -> { host, registered }
    rows = setmetatable({}, { __mode = "k" }),    -- stats row -> true
    owner = {},
}

local function characterFrame()
    local frame = _G.CharacterFrame
    return type(frame) == "table" and type(frame.SetAlpha) == "function" and frame or nil
end

local function isTexture(region)
    return type(region) == "table" and type(region.GetObjectType) == "function" and region:GetObjectType() == "Texture"
end

local function defer()
    E.AfterCombat("zui_skins_character", function()
        if SK.Switch(AREA) then -- the area may have been switched off while the window waited
            SK.Run(AREA, SK.CharacterApply)
        end
    end)
end

-- Item slots ------------------------------------------------------------------------------------------------------------

local function inventory(name, slotID)
    local fn = _G[name]
    if type(fn) ~= "function" then
        return nil
    end
    return C.plain((fn("player", slotID)))
end

-- The item level and the edge colour of one slot from what the player has equipped now (never from an old state: an event
-- that arrives late reads the slot again).
local function paintSlot(slot, rec)
    local slotID = slot:GetID()
    local itemID = inventory("GetInventoryItemID", slotID)
    local link = inventory("GetInventoryItemLink", slotID)
    local level = C.ItemLevelOf(itemID, link)
    rec.label:SetText(level and tostring(level) or "")
    local quality = itemID ~= nil and inventory("GetInventoryItemQuality", slotID) or nil
    local items = _G.C_Item
    if type(quality) == "number" and quality >= MIN_TINT and type(items) == "table"
        and type(items.GetItemQualityColor) == "function" then
        local r, g, b = items.GetItemQualityColor(quality)
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then
            rec.panel:SetBorderColor(r, g, b, 1)
            return
        end
    end
    rec.panel:SetBorderColor(nil)
end

local function slotArt(slot)
    if type(slot.BorderFrame) == "table" then
        Kit.HideArt(slot.BorderFrame)
    end
    local normal = slot.NormalTexture
    if not isTexture(normal) and type(slot.GetNormalTexture) == "function" then
        normal = slot:GetNormalTexture()
    end
    if isTexture(normal) then
        Kit.HideArt(normal)
    end
    if isTexture(slot.IconBorder) then
        Kit.HideArt(slot.IconBorder)
    end
    local icon = slot.icon or slot.Icon
    if type(icon) == "table" and type(icon.SetTexCoord) == "function" then
        icon:SetTexCoord(CROP[1], CROP[2], CROP[3], CROP[4])
        state.slots[slot].cropped = true
    end
end

local function styleSlot(slot)
    if type(slot) ~= "table" or type(slot.GetID) ~= "function" then
        return
    end
    local rec = state.slots[slot]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        rec.host, rec.panel = Kit.Host(slot, { surface = "bg", pad = Kit.Px(slot, 1) })
        rec.overlay = CreateFrame("Frame", nil, slot)
        rec.overlay:EnableMouse(false)
        rec.overlay:SetAllPoints(slot)
        rec.overlay:SetFrameLevel(slot:GetFrameLevel() + 5)
        rec.label = D.text(rec.overlay, "strong", "small", true)
        rec.label:SetPoint("TOPLEFT", rec.overlay, "TOPLEFT", 3, -3)
        state.slots[slot] = rec
    end
    rec.host:Show()
    rec.overlay:Show()
    slotArt(slot)
    paintSlot(slot, rec)
end

local function paintSlots()
    for slot, rec in pairs(state.slots) do
        paintSlot(slot, rec)
    end
end

local function restoreSlot(slot, rec)
    rec.host:Hide()
    rec.overlay:Hide()
    rec.label:SetText("")
    rec.panel:SetBorderColor(nil)
    Kit.RestoreArt(slot.BorderFrame)
    local normal = slot.NormalTexture
    if not isTexture(normal) and type(slot.GetNormalTexture) == "function" then
        normal = slot:GetNormalTexture()
    end
    Kit.RestoreArt(normal)
    Kit.RestoreArt(slot.IconBorder)
    local icon = slot.icon or slot.Icon
    if rec.cropped and type(icon) == "table" then
        icon:SetTexCoord(0, 1, 0, 1)
        rec.cropped = nil
    end
end

-- Tabs ------------------------------------------------------------------------------------------------------------------

local function tabList()
    local list = {}
    for i = 1, MAX_TABS do
        local tab = _G["CharacterFrameTab" .. i]
        if type(tab) == "table" and type(tab.SetAlpha) == "function" then
            list[#list + 1] = tab
        end
    end
    return list
end

local function tabText(tab)
    if type(tab.GetFontString) == "function" then
        return tab:GetFontString()
    end
    return tab.Text
end

-- The client disables the tab of the page that is shown (PanelTemplates_SelectTab): that tab gets the accent edge.
local function paintTab(tab, rec)
    local selected = type(tab.IsEnabled) == "function" and tab:IsEnabled() == false
    if selected then
        local r, g, b = D.color("accent")
        rec.panel:SetBorderColor(r, g, b, 1)
    else
        rec.panel:SetBorderColor(nil)
    end
end

local function styleTab(tab)
    local rec = state.tabs[tab]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        rec.host, rec.panel = Kit.Host(tab, { surface = "bg" })
        state.tabs[tab] = rec
    end
    rec.host:Show()
    for _, key in ipairs(TAB_ART) do
        if tab[key] ~= nil then
            Kit.HideArt(tab[key])
        end
    end
    local text = tabText(tab)
    if type(text) == "table" then
        Kit.SetFont(text, "strong")
    end
    paintTab(tab, rec)
end

local function restoreTab(tab, rec)
    rec.host:Hide()
    rec.panel:SetBorderColor(nil)
    for _, key in ipairs(TAB_ART) do
        Kit.RestoreArt(tab[key])
    end
    Kit.RestoreFont(tabText(tab))
end

-- Stats list: font and band only ------------------------------------------------------------------------------------------

local function styleRow(row)
    if type(row) ~= "table" then
        return
    end
    state.rows[row] = true
    if type(row.Background) == "table" then
        Kit.HideArt(row.Background)
    end
    Kit.SetFont(row.Title, "strong")
    Kit.SetFont(row.Label, "body")
    Kit.SetFont(row.Value, "strong")
end

local function restoreRow(row)
    Kit.RestoreArt(row.Background)
    Kit.RestoreFont(row.Title)
    Kit.RestoreFont(row.Label)
    Kit.RestoreFont(row.Value)
end

local function onRowInitialized(_, row)
    if SK.Active(AREA) then
        SK.Run(AREA, styleRow, row)
    end
end

local function styleBox(box)
    if type(box) ~= "table" then
        return
    end
    local rec = state.boxes[box]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        rec.host = Kit.Host(box, { surface = "bg" })
        state.boxes[box] = rec
    end
    rec.host:Show()
    local list = box.ScrollBox
    if type(list) == "table" and type(list.RegisterCallback) == "function" and not rec.registered then
        rec.registered = true
        local events = _G.ScrollBoxListMixin and _G.ScrollBoxListMixin.Event
        list:RegisterCallback(events and events.OnInitializedFrame or "OnInitializedFrame", onRowInitialized, state.owner)
    end
    if type(list) == "table" and type(list.ForEachFrame) == "function" then
        list:ForEachFrame(styleRow)
    end
end

-- The window ------------------------------------------------------------------------------------------------------------

local function stylePanel(frame)
    if not state.host then
        if C.inCombat() then
            return defer()
        end
        state.host = Kit.Host(frame, { surface = "panel" })
    end
    state.host:Show()
    for _, key in ipairs(FRAME_ART) do
        Kit.HideArt(frame[key])
    end
    local inset = frame.Inset
    if type(inset) == "table" then
        for _, key in ipairs(INSET_ART) do
            Kit.HideArt(inset[key])
        end
    end
    local right = frame.RightPaneHost
    if type(right) == "table" and isTexture(right.StoneBg) then
        Kit.HideArt(right.StoneBg)
    end
    local title = frame.TitleContainer
    if type(title) == "table" and type(title.TitleText) == "table" then
        Kit.SetFont(title.TitleText, "strong")
    end
    Kit.SetFont(_G.CharacterLevelText, "body")
    Kit.SetFont(_G.PetCharacterLevelText, "body")
end

local function restorePanel(frame)
    if state.host then
        state.host:Hide()
    end
    if not frame then
        return
    end
    for _, key in ipairs(FRAME_ART) do
        Kit.RestoreArt(frame[key])
    end
    if type(frame.Inset) == "table" then
        for _, key in ipairs(INSET_ART) do
            Kit.RestoreArt(frame.Inset[key])
        end
    end
    if type(frame.RightPaneHost) == "table" then
        Kit.RestoreArt(frame.RightPaneHost.StoneBg)
    end
    if type(frame.TitleContainer) == "table" then
        Kit.RestoreFont(frame.TitleContainer.TitleText)
    end
    Kit.RestoreFont(_G.CharacterLevelText)
    Kit.RestoreFont(_G.PetCharacterLevelText)
end

-- Events (registered while the area is on) -------------------------------------------------------------------------------

-- A closed window is painted when it opens (its OnShow), so the item events repaint only a shown one.
local function shownWindow()
    local frame = characterFrame()
    return frame ~= nil and type(frame.IsShown) == "function" and frame:IsShown()
end

local function onEquipment()
    if SK.Active(AREA) and shownWindow() then
        SK.Run(AREA, paintSlots)
    end
end

local function onInventory(_, unit)
    if unit == "player" then
        onEquipment()
    end
end

-- The item data of the client arrives in bursts: one repaint of the next frame for all of them.
local function onItemInfo()
    if SK.Active(AREA) and shownWindow() then
        E.NextFrame("zui_skins_character_items", function()
            if SK.Active(AREA) then
                SK.Run(AREA, paintSlots)
            end
        end)
    end
end

local function listen(on)
    if on then
        E.On("PLAYER_EQUIPMENT_CHANGED", onEquipment, "skins")
        E.On("UNIT_INVENTORY_CHANGED", onInventory, "skins")
        E.On("GET_ITEM_INFO_RECEIVED", onItemInfo, "skins")
    else
        E.Off("PLAYER_EQUIPMENT_CHANGED", onEquipment)
        E.Off("UNIT_INVENTORY_CHANGED", onInventory)
        E.Off("GET_ITEM_INFO_RECEIVED", onItemInfo)
    end
end

-- Area ------------------------------------------------------------------------------------------------------------------

function SK.CharacterApply()
    local frame = characterFrame()
    if not frame then
        return
    end
    -- every part under its own breaker key: an error in one part leaves the others styled
    local key = SK.Key(AREA)
    C.guard(key .. ".panel", stylePanel, frame)
    for _, name in ipairs(SLOTS) do
        C.guard(key .. "." .. name, styleSlot, _G[name])
    end
    for _, tab in ipairs(tabList()) do
        C.guard(key .. ".tabs", styleTab, tab)
    end
    for _, name in ipairs(STAT_BOXES) do
        C.guard(key .. "." .. name, styleBox, _G[name])
    end
    listen(true)
end

-- After the client's own update of a slot: the art it brought back and the crop it reset are set again.
local function onSlotUpdate(slot)
    if type(slot) == "table" and type(slot.GetName) == "function" and SLOT_SET[slot:GetName() or ""] then
        styleSlot(slot)
    end
end

local function onTab(tab)
    local rec = state.tabs[tab]
    if rec then
        paintTab(tab, rec)
    end
end

local function hookOnce(frame)
    if state.hooked then
        return
    end
    state.hooked = true
    if type(_G.PaperDollItemSlotButton_Update) == "function" then
        SK.Hook(AREA, nil, "PaperDollItemSlotButton_Update", onSlotUpdate)
    end
    for _, name in ipairs({ "PanelTemplates_SelectTab", "PanelTemplates_DeselectTab" }) do
        if type(_G[name]) == "function" then
            SK.Hook(AREA, nil, name, onTab)
        end
    end
    if type(frame.HookScript) == "function" then
        C.guard(SK.Key(AREA) .. ".hook.OnShow", function()
            frame:HookScript("OnShow", function()
                if SK.Active(AREA) then
                    defer()
                end
            end)
            return true
        end)
    end
end

local function onAddonLoaded()
    if not state.hooked and characterFrame() and SK.Active(AREA) then
        SK.Refresh(AREA)
    end
end

local function install()
    local frame = characterFrame()
    if not frame then
        -- the window is not made yet: start when the client has loaded it
        E.On("ADDON_LOADED", onAddonLoaded, "skins")
        return
    end
    hookOnce(frame)
end

local function restore()
    listen(false)
    restorePanel(characterFrame())
    for slot, rec in pairs(state.slots) do
        restoreSlot(slot, rec)
    end
    for tab, rec in pairs(state.tabs) do
        restoreTab(tab, rec)
    end
    for _, rec in pairs(state.boxes) do
        rec.host:Hide()
    end
    for row in pairs(state.rows) do
        restoreRow(row)
    end
end

SK.Register(AREA, { Install = install, Apply = defer, Restore = restore })
