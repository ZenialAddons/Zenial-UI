local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall

-- Area "character": the character window (CharacterFrame, PaperDollFrame in Blizzard_UIPanels_Game, the Camelot version of the
-- client) in the ZenialUI look, built from the shared window engine (SK.Window in Defaults.lua): a surface and a slim title bar
-- behind the window, a surface on each pane (equipment column, stats column, the model behind the character), the tabs flat, the
-- equipment slots as flat fields (SK.Window.Slot: edge in the quality colour, item level exactly as the bags show it on a small dark
-- field, an empty slot muted), the top and the side tabs as one navigation, design fonts on the title, the level lines and the stats
-- list. The stats list itself (categories, values, colours) stays Blizzard's: only the fonts, a calmer label colour, a fine line
-- under a category and the band behind a row change, and a row is styled when the ScrollBox has initialised it (its
-- OnInitializedFrame event), so a reused row is styled again and nothing stacks. The arrow that collapses the right column stays
-- the client's button (its art replaced by the design arrow); the area never opens or closes the column, the player's choice stays.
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
local LINE_INSET = 6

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
        Window.Slot(slot, equipped, { quiet = true, contrast = true })
        state.slots[slot] = true
    end
end

local function paintSlots()
    for slot in pairs(state.slots) do
        Window.PaintSlot(slot)
    end
end

-- Stats list: fonts, label colour, category line and band ------------------------------------------------------------------

local function near(a, b)
    return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 0.02
end

-- The colours the client gives a label that has no meaning of its own (white, the normal gold); another colour is a meaning and stays.
local function plainLabel(r, g, b)
    return (near(r, 1) and near(g, 1) and near(b, 1)) or (near(r, 1) and near(g, 0.82) and near(b, 0))
end

local function muteLabel(rec, label)
    if type(label) ~= "table" or type(label.GetTextColor) ~= "function" or type(label.SetTextColor) ~= "function" then
        return
    end
    local r, g, b, a = label:GetTextColor()
    r, g, b, a = C.plain(r), C.plain(g), C.plain(b), C.plain(a)
    if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
        return
    end
    local mine = rec.mine
    if mine and near(r, mine[1]) and near(g, mine[2]) and near(b, mine[3]) then
        return -- still the colour the area gave it
    end
    if plainLabel(r, g, b) then
        local mr, mg, mb = D.color("muted")
        rec.orig, rec.mine = { r, g, b, type(a) == "number" and a or 1 }, { mr, mg, mb }
        label:SetTextColor(mr, mg, mb, 1)
    else
        rec.orig, rec.mine = nil, nil -- the client gave it a colour with a meaning
    end
end

local function unmuteLabel(rec, label)
    local mine, orig = rec.mine, rec.orig
    rec.mine, rec.orig = nil, nil
    if mine and orig and type(label) == "table" and type(label.GetTextColor) == "function" then
        local r, g, b = label:GetTextColor()
        r, g, b = C.plain(r), C.plain(g), C.plain(b)
        if near(r, mine[1]) and near(g, mine[2]) and near(b, mine[3]) then
            label:SetTextColor(orig[1], orig[2], orig[3], orig[4])
        end
    end
end

-- A category row (its element data says header, otherwise it shows a title) gets a fine line on its lower edge; a row that is
-- reused for a stat loses it.
local function isCategory(row, data)
    if type(data) == "table" and data.isHeader ~= nil then
        return data.isHeader == true
    end
    local title = row.Title
    if type(title) == "table" and type(title.GetText) == "function" then
        local text = C.plain(title:GetText())
        return type(text) == "string" and text ~= ""
    end
    return false
end

local function placeLine(row)
    return function(texture, px)
        texture:ClearAllPoints()
        texture:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", LINE_INSET, px * 2)
        texture:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -LINE_INSET, px * 2)
        texture:SetHeight(px)
    end
end

local function styleRow(row, data)
    if type(row) ~= "table" then
        return
    end
    local rec = state.rows[row]
    if not rec then
        rec = {}
        state.rows[row] = rec
    end
    if type(row.Background) == "table" then
        Kit.HideArt(row.Background)
    end
    Kit.SetFont(row.Title, "strong")
    Kit.SetFont(row.Label, "body")
    Kit.SetFont(row.Value, "strong")
    muteLabel(rec, row.Label)
    local category = isCategory(row, data)
    if category and not rec.line and type(row.CreateTexture) == "function" then
        rec.line = Kit.Line(row, "ARTWORK", 1, placeLine(row))
    end
    if rec.line then
        rec.line:SetShown(category)
    end
end

local function restoreRow(row, rec)
    Kit.RestoreArt(row.Background)
    Kit.RestoreFont(row.Title)
    Kit.RestoreFont(row.Label)
    Kit.RestoreFont(row.Value)
    unmuteLabel(rec, row.Label)
    if rec.line then
        rec.line:Hide()
    end
end

local function onRowInitialized(_, row, data)
    if SK.Active(AREA) then
        SK.Run(AREA, styleRow, row, data)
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

-- The arrow of the right column: the client's button, its art replaced by the design arrow. A client without the two functions that
-- tell and follow the state keeps the whole button as it is. Nothing here ever opens or closes the column.
local function styleToggle(frame)
    local button = frame.RightPaneToggleButton
    if type(button) == "table" and type(frame.IsRightPaneCollapsed) == "function"
        and type(frame.UpdateRightPaneToggleButton) == "function" then
        Window.Arrow(button, { owner = frame, update = "UpdateRightPaneToggleButton", collapsed = function()
            return frame:IsRightPaneCollapsed()
        end })
    end
end

-- Side tabs (the mode tabs): their own symbol and mask stay, the frame art of the tab goes; the accent edge sits on the side of the
-- window.
local function centerX(object)
    if type(object) ~= "table" or type(object.GetCenter) ~= "function" then
        return nil
    end
    local ok, x = pcall(object.GetCenter, object)
    x = ok and C.plain(x) or nil
    return type(x) == "number" and x or nil
end

local function styleTabs(frame)
    Window.Tabs(tabList(), frame, { edge = "BOTTOM" })
    local modes = frame.ModeTabs
    if type(modes) == "table" and type(modes.Tabs) == "table" then
        Window.Tabs(modes.Tabs, frame, {
            texture = "SelectedTexture", dim = "Icon", sweep = false,
            art = { "Background", "SelectedTexture", "HighlightTexture" },
            follow = { { frame, "UpdateTabLayout" } },
            edge = function(tab)
                local tabX, frameX = centerX(tab), centerX(frame)
                return tabX and frameX and tabX < frameX and "RIGHT" or "LEFT"
            end,
        })
    end
end

local function stylePanes(frame)
    if type(frame.LeftPaneHost) == "table" then
        Window.Pane(frame.LeftPaneHost, { surface = "bg" })
    end
    local right = frame.RightPaneHost
    if type(right) == "table" then
        local keep = {}
        for _, name in ipairs(STAT_BOXES) do
            if type(_G[name]) == "table" then
                keep[_G[name]] = true
            end
        end
        Window.Pane(right, { surface = "bg", inset = RIGHT_INSET, art = { "StoneBg" }, ornament = true, keep = keep })
    end
    local doll = _G.PaperDollFrame
    if type(doll) == "table" and type(doll.TopBackgroundStripHost) == "table" then
        Window.Fade(doll.TopBackgroundStripHost, true, frame)
    end
    local scene = _G.CharacterModelScene
    if type(scene) == "table" then
        Window.Pane(scene, { surface = "bg", art = SCENE_ART, level = -1, vignette = true })
    end
end

local function paint(frame)
    -- every part under its own breaker key: an error in one part leaves the others styled
    local key = SK.Key(AREA)
    C.guard(key .. ".shell", Window.Shell, frame, { art = { "NineSlice", "Bg" }, globals = { "CharacterFramePortrait" } })
    C.guard(key .. ".panes", stylePanes, frame)
    C.guard(key .. ".toggle", styleToggle, frame)
    C.guard(key .. ".tabs", styleTabs, frame)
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

local function install()
    hookOnce()
    if not characterFrame() then
        -- the window is not made yet: start when the client has made it (an addon loaded, or the window opens the first time)
        SK.WhenMade(AREA, characterFrame)
    end
end

local function restore()
    listen(false)
    state.rehooked = nil
    local frame = characterFrame()
    if frame then
        Window.Restore(frame)
    end
    Kit.RestoreFont(_G.CharacterLevelText)
    Kit.RestoreFont(_G.PetCharacterLevelText)
    for row, rec in pairs(state.rows) do
        restoreRow(row, rec)
    end
end

SK.Register(AREA, { Install = install, Apply = Apply, Restore = restore })
