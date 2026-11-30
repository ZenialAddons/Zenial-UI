local ADDON, ns = ...

local C, E = ns.C, ns.E
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- Area "character": the character window (CharacterFrame, PaperDollFrame in Blizzard_UIPanels_Game, the Camelot version of the
-- client) in the ZenialUI look, built from the shared window engine (SK.Window in Defaults.lua): a surface and a slim title bar
-- behind the window, a surface on each pane (equipment column, stats column, the model behind the character), the tabs flat, the
-- equipment slots as flat fields (SK.Window.Slot: edge in the quality colour, item level exactly as the bags show it), design fonts
-- on the title, the level lines and the stats list. The stats list itself (categories, values, colours) stays Blizzard's: only the
-- fonts and the band behind a row change, and a row is styled when the ScrollBox has initialised it (its OnInitializedFrame event),
-- so a reused row is styled again and nothing stacks. The arrow that collapses the right column goes and the column stays open.
-- The client's frames are never moved, resized, hidden or scripted; own frames are made out of combat (the engine waits for the
-- end of it); in combat only text, alpha, texture and font calls happen. Switching the area off gives everything back.
local AREA = "character"
local Window = SK.Window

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

local SCENE_ART = { "BackgroundOverlay", "BackgroundTopLeft", "BackgroundTopRight", "BackgroundBotLeft", "BackgroundBotRight" }
local STAT_BOXES = { "CharacterStatsPaneScrollBox", "CharacterStatsPanePetScrollBox" }
local MAX_TABS = 8
local RIGHT_INSET = 4

local state = {
    slots = setmetatable({}, { __mode = "k" }),   -- slot -> true (the slots the area styled)
    boxes = setmetatable({}, { __mode = "k" }),   -- stats list -> { registered }
    rows = setmetatable({}, { __mode = "k" }),    -- stats row -> true
    owner = {},
}

local function characterFrame()
    local frame = _G.CharacterFrame
    return type(frame) == "table" and type(frame.SetAlpha) == "function" and frame or nil
end

-- Item slots ------------------------------------------------------------------------------------------------------------

local function inventory(name, slotID)
    local fn = _G[name]
    if type(fn) ~= "function" then
        return nil
    end
    return C.plain((fn("player", slotID)))
end

-- What the player has equipped in a slot now: item id, link, quality (never from an old state: an event that arrives late
-- reads the slot again).
-- The character window always shows the item level (owner priority), independent of the bags' "show item level" switch.
local function equipped(slot)
    local slotID = slot:GetID()
    local itemID = inventory("GetInventoryItemID", slotID)
    return itemID, inventory("GetInventoryItemLink", slotID), itemID ~= nil and inventory("GetInventoryItemQuality", slotID) or nil
end

local function styleSlot(slot)
    if type(slot) == "table" then
        Window.Slot(slot, equipped)
        state.slots[slot] = true
    end
end

local function paintSlots()
    for slot in pairs(state.slots) do
        Window.PaintSlot(slot)
    end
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
    Window.Pane(box, { surface = "bg" })
    if type(box.ScrollBar) == "table" then
        Window.Scroll(box.ScrollBar)
    end
    local rec = state.boxes[box]
    if not rec then
        rec = {}
        state.boxes[box] = rec
    end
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

-- With the arrow gone a column that was collapsed in an earlier session could never be opened again: it is opened here (and put
-- back when the area is switched off).
local openRightPane, closeRightPane
function openRightPane(frame)
    if type(frame.IsRightPaneCollapsed) == "function" and type(frame.SetRightPaneCollapsed) == "function"
        and frame:IsRightPaneCollapsed() == true then
        if C.inCombat() then
            E.AfterCombat("zui_skins_character_pane", function()
                local window = characterFrame()
                if window and SK.Active(AREA) then
                    openRightPane(window)
                end
            end)
            return
        end
        state.forcedOpen = true
        frame:SetRightPaneCollapsed(false)
    end
end

local function stylePanes(frame)
    if type(frame.LeftPaneHost) == "table" then
        Window.Pane(frame.LeftPaneHost, { surface = "bg" })
    end
    local right = frame.RightPaneHost
    if type(right) == "table" then
        Window.Pane(right, { surface = "bg", inset = RIGHT_INSET, art = { "StoneBg" } })
    end
    if type(frame.RightPaneToggleButton) == "table" then
        Window.Fade(frame.RightPaneToggleButton, true, frame)
    end
    openRightPane(frame)
    local doll = _G.PaperDollFrame
    if type(doll) == "table" and type(doll.TopBackgroundStripHost) == "table" then
        Window.Fade(doll.TopBackgroundStripHost, true, frame)
    end
    local scene = _G.CharacterModelScene
    if type(scene) == "table" then
        Window.Pane(scene, { surface = "bg", art = SCENE_ART, level = -1 })
    end
end

local function paint(frame)
    -- every part under its own breaker key: an error in one part leaves the others styled
    local key = SK.Key(AREA)
    C.guard(key .. ".shell", Window.Shell, frame, { art = { "NineSlice", "Bg" }, globals = { "CharacterFramePortrait" } })
    C.guard(key .. ".panes", stylePanes, frame)
    C.guard(key .. ".tabs", Window.Tabs, tabList(), frame)
    for _, name in ipairs(SLOTS) do
        C.guard(key .. "." .. name, styleSlot, _G[name])
    end
    for _, name in ipairs(STAT_BOXES) do
        C.guard(key .. "." .. name, styleBox, _G[name])
    end
    Kit.SetFont(_G.CharacterLevelText, "body")
    Kit.SetFont(_G.PetCharacterLevelText, "body")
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

local function Apply()
    local frame = characterFrame()
    if not frame then
        return
    end
    paint(frame)
    if not state.rehooked then
        state.rehooked = true
        Window.Rehook(frame, function()
            if SK.Active(AREA) then
                SK.Run(AREA, paint, frame)
            end
        end)
    end
    listen(true)
end
SK.CharacterApply = Apply

-- After the client's own update of a slot: the art it brought back and the crop it reset are set again.
local function onSlotUpdate(slot)
    if SK.Active(AREA) and type(slot) == "table" and type(slot.GetName) == "function" and SLOT_SET[slot:GetName() or ""] then
        SK.Run(AREA, styleSlot, slot)
    end
end

local function hookOnce()
    if not state.hooked and type(_G.PaperDollItemSlotButton_Update) == "function" then
        state.hooked = true
        SK.Hook(AREA, nil, "PaperDollItemSlotButton_Update", onSlotUpdate)
    end
end

local function onAddonLoaded()
    if characterFrame() and SK.Active(AREA) and not state.rehooked then
        SK.Refresh(AREA)
    end
end

local function install()
    hookOnce()
    if not characterFrame() then
        -- the window is not made yet: start when the client has loaded it
        E.On("ADDON_LOADED", onAddonLoaded, "skins")
    end
end

-- Puts the column back as found (collapsed) when the area opened it; in combat after the fight.
function closeRightPane()
    local frame = characterFrame()
    if not state.forcedOpen or not frame or type(frame.SetRightPaneCollapsed) ~= "function" then
        state.forcedOpen = nil
        return
    end
    if C.inCombat() then
        E.AfterCombat("zui_skins_character_pane_close", function()
            if not SK.Active(AREA) then
                closeRightPane()
            end
        end)
        return
    end
    state.forcedOpen = nil
    frame:SetRightPaneCollapsed(true)
end

local function restore()
    listen(false)
    state.rehooked = nil
    local frame = characterFrame()
    if frame then
        Window.Restore(frame)
        closeRightPane()
    end
    Kit.RestoreFont(_G.CharacterLevelText)
    Kit.RestoreFont(_G.PetCharacterLevelText)
    for row in pairs(state.rows) do
        restoreRow(row)
    end
end

SK.Register(AREA, { Install = install, Apply = Apply, Restore = restore })
