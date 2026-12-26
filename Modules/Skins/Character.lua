local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall

-- Area "character": the character window (CharacterFrame, PaperDollFrame in Blizzard_UIPanels_Game, the Camelot version of the
-- client) in the ZenialUI look, built from the shared window engine (SK.Window in Defaults.lua): a plate with a drop shadow and a
-- foot (Window.Shell), two sunk wells on it (the equipment column and the stats column, a groove between them; with the stats
-- column collapsed the left well takes the whole width, both are prepared and only shown or hidden), the model with a soft dark
-- edge only, the tabs as tiles, the equipment slots as flat fields (SK.Window.Slot: edge in the quality colour, item level exactly
-- as the bags show it on a small dark field, an empty slot muted, the form of the family), the top and the side tabs as one
-- navigation, the model tools as small tiles, design fonts on the title, the level lines and the stats list. The head of the plate
-- is the identity head of Signature (CharacterHead.lua); every other design keeps the compact title bar and the wells start under
-- it. The stats list itself (categories, values, colours) stays Blizzard's: only the fonts, a calmer label colour, a fine line
-- under a category and the band behind a row change, and a row is styled when the ScrollBox has initialised it (its
-- OnInitializedFrame event), so a reused row is styled again and nothing stacks. The arrow that collapses the right column stays
-- the client's button (its art replaced by the design arrow); the area never opens or closes the column, the player's choice stays.
-- The client's frames are never moved, resized, hidden or scripted; own frames are made out of combat (the engine waits for the
-- end of it); in combat only text, alpha, texture and font calls happen. Switching the area off gives everything back.
local AREA = "character"
local Window = SK.Window
local M = Window.METRICS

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
local SIDEBAR_TABS = 4
local DIVIDER_ATLAS = "common-framedivider"
local LINE_INSET = 6
local FOOT = M.foot                 -- the wells end this far above the lower edge of the plate
local EDGE = 8                      -- the wells keep this distance from the sides of the plate
local HALF = M.gap / 2              -- half of the groove between the two wells
local PLATE_TOP = M.head + 4        -- the left well starts under the identity head
local RIGHT_TOP = 20                -- measured: the right column starts this far below the top of the window (fallback)
local HEAD_LINE_GAP = 4             -- the head line of the stats column lies this far under the lower edge of its tabs
local HEAD_LINE_INSET = 8
local VIGNETTE_SIZE, VIGNETTE_ALPHA = 28, 0.5
local MODEL_BUTTONS = {             -- glyph and the keys the client may use for the tool buttons of the model (a guess, see ControlFrame)
    { "plus", { "zoomInButton", "ZoomInButton", "ZoomIn" } },
    { "minus", { "zoomOutButton", "ZoomOutButton", "ZoomOut" } },
    { "undo", { "rotateLeftButton", "RotateLeftButton", "RotateLeft" } },
    { "redo", { "rotateRightButton", "RotateRightButton", "RotateRight" } },
    { "reset", { "resetButton", "ResetButton", "rotateResetButton", "RotateResetButton" } },
}

local state = {
    slots = setmetatable({}, { __mode = "k" }),   -- slot -> true (the slots the area styled)
    boxes = setmetatable({}, { __mode = "k" }),   -- stats list -> { registered }
    rows = setmetatable({}, { __mode = "k" }),    -- stats row -> true
    owner = {},
    wells = nil,                                  -- { left, right } the handles of the two wells
    vignette = nil,                               -- own frame with the dark soft edge of the model
    mode = nil,                                   -- the head of the last paint: "B" (identity head, plate) or "A" (compact)
    window = nil,                                 -- the window the area is painted on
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
        Window.Slot(slot, equipped, { quiet = true, contrast = true, shape = true })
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

-- The list pages (CharacterLists.lua) tone their labels the same way.
SK.CharacterLabel = { Mute = muteLabel, Unmute = unmuteLabel }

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
    local owner = state.window or row
    Window.Font(row.Title, "section", owner)
    Window.Font(row.Label, "row", owner)
    Window.Font(row.Value, "value", owner)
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

local function styleBox(box, frame)
    if type(box) ~= "table" then
        return
    end
    Window.Fade(box, false, frame) -- no surface of its own: the well of the column lies behind it
    if type(box.ScrollBar) == "table" then
        Window.Scroll(box.ScrollBar, { narrow = true })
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

local function tabList(prefix, max)
    local list = {}
    for i = 1, max do
        local tab = _G[prefix .. i]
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

-- Tiles: the symbol cropped, the accent edge on the side of the window, the gold corner of the family on the inner top. Only the
-- tabs in the client's list are touched; a tab another addon hangs on the same frame is not in it.
local function styleTabs(frame)
    Window.Tabs(tabList("CharacterFrameTab", MAX_TABS), frame, { edge = "BOTTOM" })
    local modes = frame.ModeTabs
    if type(modes) == "table" and type(modes.Tabs) == "table" then
        Window.Tabs(modes.Tabs, frame, {
            texture = "SelectedTexture", dim = "Icon", sweep = false, tile = { notch = "TOPLEFT" },
            art = { "Background", "SelectedTexture", "HighlightTexture" },
            follow = { { frame, "UpdateTabLayout" } },
            edge = function(tab)
                local tabX, frameX = centerX(tab), centerX(frame)
                return tabX and frameX and tabX < frameX and "RIGHT" or "LEFT"
            end,
        })
    end
end

-- The three or four icon tabs above the stats column (PaperDollSidebarTab1..4, check buttons): the same look as the side tabs, the
-- choice read from the check mark. Their symbol and mask stay; the frame art and the checked texture go; the client's dimming of a
-- disabled tab stays.
local function styleSidebarTabs(frame)
    local list = tabList("PaperDollSidebarTab", SIDEBAR_TABS)
    if #list > 0 then
        Window.Tabs(list, frame, { checked = true, edge = "BOTTOM", tile = { notch = "TOPRIGHT" },
            globals = { "PaperDollFrame_UpdateSidebarTabs" } })
    end
end

-- The client's bar between the columns: a child of the right column without a key (the column does not name it), whose regions
-- are all textures of the divider atlas. Nothing else is taken for it.
local function atlasOf(region)
    if type(region) ~= "table" or type(region.GetObjectType) ~= "function" or region:GetObjectType() ~= "Texture"
        or type(region.GetAtlas) ~= "function" then
        return nil
    end
    local ok, atlas = pcall(region.GetAtlas, region)
    atlas = ok and C.plain(atlas) or nil
    return type(atlas) == "string" and atlas or nil
end

local function dividerArt(host)
    local found = {}
    if type(host.GetChildren) ~= "function" then
        return found
    end
    local keyed = {}
    for _, value in pairs(host) do
        if type(value) == "table" then
            keyed[value] = true
        end
    end
    for _, child in ipairs({ host:GetChildren() }) do
        local regions = type(child) == "table" and type(child.GetRegions) == "function" and { child:GetRegions() } or {}
        local all = #regions > 0 and not keyed[child]
        for _, region in ipairs(regions) do
            all = all and atlasOf(region) == DIVIDER_ATLAS
        end
        if all then
            for _, region in ipairs(regions) do
                found[#found + 1] = region
            end
        end
    end
    return found
end

-- The decoration of the right column: the frames it carries under a key (a head stone, the bar) give up their texture regions. A
-- list (it has a scroll box or bar), a button, a frame with text and every frame in `keep` stay, as does anything that is not a
-- child of the column.
local ORNAMENT_SKIP = { Button = true, CheckButton = true, EditBox = true, Slider = true, ScrollFrame = true, StatusBar = true }

local function hasText(frame)
    if type(frame.GetRegions) == "function" then
        for _, region in ipairs({ frame:GetRegions() }) do
            if type(region) == "table" and type(region.GetObjectType) == "function" and region:GetObjectType() == "FontString" then
                return true
            end
        end
    end
    return false
end

local function fadeOrnament(frame, host, keep)
    for _, value in pairs(host) do
        if type(value) == "table" and type(value.SetAlpha) == "function" and value ~= host and not keep[value]
            and type(value.GetObjectType) == "function" and not ORNAMENT_SKIP[value:GetObjectType()]
            and type(value.GetParent) == "function" and value:GetParent() == host
            and value.ScrollBox == nil and value.ScrollBar == nil and value.ScrollTarget == nil and not hasText(value) then
            Window.Fade(value, false, frame)
        end
    end
end

-- The client's bar between the columns goes by alpha (Restore gives it back); the groove between the two wells takes its place.
local function fadeDivider(frame)
    local right = frame.RightPaneHost
    if type(right) ~= "table" then
        return
    end
    for _, region in ipairs(dividerArt(right)) do
        Window.Fade(region, false, frame)
    end
end

-- Measures from the client's frames: an edge of one minus an edge of another, nil unless both are known.
local function edge(object, method)
    local fn = type(object) == "table" and object[method]
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, object)
    value = ok and C.plain(value) or nil
    return type(value) == "number" and value or nil
end

local function span(a, aMethod, b, bMethod)
    local x, y = edge(a, aMethod), edge(b, bMethod)
    return x and y and (x - y) or nil
end

local function repaintLater(name)
    E.AfterCombat(name, function()
        local f = characterFrame()
        if f and SK.Active(AREA) then
            SK.CharacterHeadChanged()
        end
    end)
end

-- The two wells of the window. The anchors are made once (the frames stay): the open and the collapsed form of the left well, the
-- form under the compact title bar of every other design, and the right well that belongs to the column.
local function makeWells(frame, right)
    local flat = -Kit.HEAD.height
    local top = span(frame, "GetTop", right, "GetTop")
    top = top and top >= 0 and top or RIGHT_TOP
    local rightFlat = -math.max(Kit.HEAD.height - top, 0)
    local bottom = span(right, "GetBottom", frame, "GetBottom")
    bottom = bottom and bottom >= 0 and bottom or 0
    local variants = {
        wide = { tl = { frame, "TOPLEFT", EDGE, -PLATE_TOP }, br = { frame, "BOTTOMRIGHT", -EDGE, FOOT } },
        wideFlat = { tl = { frame, "TOPLEFT", EDGE, flat }, br = { frame, "BOTTOMRIGHT", -EDGE, FOOT } },
    }
    if right then
        variants.open = { tl = { frame, "TOPLEFT", EDGE, -PLATE_TOP }, br = { right, "BOTTOMLEFT", -HALF, FOOT - bottom } }
        variants.openFlat = { tl = { frame, "TOPLEFT", EDGE, flat }, br = { right, "BOTTOMLEFT", -HALF, FOOT - bottom } }
    end
    local left = Window.Well(frame, { key = "left", level = 0, variants = variants })
    local column = right and Window.Well(frame, { key = "right", parent = right, level = -1, variants = {
        plate = { tl = { right, "TOPLEFT", HALF, 0 }, br = { frame, "BOTTOMRIGHT", -EDGE, FOOT } },
        flat = { tl = { right, "TOPLEFT", HALF, rightFlat }, br = { frame, "BOTTOMRIGHT", -EDGE, FOOT } },
    } }) or nil
    if not left or (right and not column) then
        if C.inCombat() then
            repaintLater("zui_skins_character_wells")
        end
        return nil
    end
    return { left = left, right = column or false }
end

-- The model keeps only a dark soft edge (no surface, no border): four gradient strips on an own frame under the model.
local VIGNETTE_EDGES = {
    { "HORIZONTAL", "TOPLEFT", "BOTTOMLEFT", true, true },
    { "HORIZONTAL", "TOPRIGHT", "BOTTOMRIGHT", true, false },
    { "VERTICAL", "TOPLEFT", "TOPRIGHT", false, false },
    { "VERTICAL", "BOTTOMLEFT", "BOTTOMRIGHT", false, true },
}

local function styleVignette(scene)
    local own = state.vignette
    if not own then
        if C.inCombat() then
            repaintLater("zui_skins_character_vignette")
            return
        end
        if type(_G.CreateColor) ~= "function" or type(scene.GetFrameLevel) ~= "function" then
            return
        end
        local host = CreateFrame("Frame", nil, scene)
        host:EnableMouse(false)
        host:SetAllPoints(scene)
        host:SetFrameLevel(math.max(scene:GetFrameLevel() - 1, 0))
        Kit.Follow(host, scene)
        local parts = {}
        local size = Kit.Px(host, VIGNETTE_SIZE)
        local dark, clear = _G.CreateColor(0, 0, 0, VIGNETTE_ALPHA), _G.CreateColor(0, 0, 0, 0)
        for _, e in ipairs(VIGNETTE_EDGES) do
            local t = host:CreateTexture(nil, "ARTWORK")
            if type(t.SetGradient) ~= "function" then
                break
            end
            t:SetPoint(e[2], host, e[2], 0, 0)
            t:SetPoint(e[3], host, e[3], 0, 0)
            if e[1] == "HORIZONTAL" then
                t:SetWidth(size)
            else
                t:SetHeight(size)
            end
            t:SetColorTexture(1, 1, 1, 1)
            t:SetGradient(e[1], e[5] and dark or clear, e[5] and clear or dark)
            parts[#parts + 1] = t
        end
        own = { host = host, parts = parts }
        state.vignette = own
    end
    own.host:Show()
end

local function stylePanes(frame, mode)
    local left = frame.LeftPaneHost
    if type(left) == "table" then
        Window.Fade(left, false, frame)
    end
    local right = frame.RightPaneHost
    if type(right) == "table" then
        local keep = {}
        for _, name in ipairs(STAT_BOXES) do
            if type(_G[name]) == "table" then
                keep[_G[name]] = true
            end
        end
        Window.Fade(right, false, frame)
        Window.Fade(right.StoneBg, true, frame)
        fadeOrnament(frame, right, keep)
    end
    fadeDivider(frame)
    local doll = _G.PaperDollFrame
    if type(doll) == "table" and type(doll.TopBackgroundStripHost) == "table" then
        Window.Fade(doll.TopBackgroundStripHost, true, frame)
    end
    local scene = _G.CharacterModelScene
    if type(scene) == "table" then
        Window.Fade(scene, false, frame)
        for _, key in ipairs(SCENE_ART) do
            Window.Fade(scene[key], true, frame)
        end
        styleVignette(scene)
    end
    state.wells = makeWells(frame, type(right) == "table" and right or nil) or state.wells
end

-- Is the stats column collapsed? The client's own answer; a client without it: the column is hidden.
local function collapsed(frame)
    if type(frame.IsRightPaneCollapsed) == "function" then
        local ok, value = pcall(frame.IsRightPaneCollapsed, frame)
        if ok then
            return C.plain(value) == true
        end
    end
    local right = frame.RightPaneHost
    return type(right) == "table" and type(right.IsShown) == "function" and right:IsShown() == false
end

-- Shows the prepared form of the wells and of the head line that fits the state of the column: only Show and Hide, so it works in
-- combat too. It never opens or closes the column.
local function syncColumns()
    local frame, wells = state.window, state.wells
    if not frame or not wells or not SK.Active(AREA) then
        return
    end
    local wide, flat = collapsed(frame), state.mode ~= "B"
    wells.left.Use((wide or not frame.RightPaneHost) and (flat and "wideFlat" or "wide") or (flat and "openFlat" or "open"))
    if wells.right then
        wells.right.Use(flat and "flat" or "plate")
    end
    if SK.CharacterHead then
        SK.CharacterHead.Columns(wide)
    end
end

-- The head line of the stats column: one pixel under the lower edge of the icon tabs (measured), over the whole column but its
-- inner space. It lies on the column, so it goes with it. Nothing is made without a measured tab.
local function styleColumnHead(frame)
    local right = frame.RightPaneHost
    if type(right) ~= "table" then
        return
    end
    local drop
    for _, tab in ipairs(tabList("PaperDollSidebarTab", SIDEBAR_TABS)) do
        local d = span(right, "GetTop", tab, "GetBottom")
        if d and (type(tab.IsShown) ~= "function" or tab:IsShown()) then
            drop = math.max(drop or d, d)
        end
    end
    if not drop then
        return
    end
    local y = -(drop + HEAD_LINE_GAP)
    Window.Rule(frame, { key = "columnhead", kind = "line", parent = right, level = 0, inset = HEAD_LINE_INSET,
        from = { right, "TOPLEFT", 0, y }, to = { right, "TOPRIGHT", 0, y } })
end

-- The tool buttons of the model (zoom, turn, reset): small tiles with a symbol. The keys of the client's frame are a guess; a
-- frame or button that is not there is skipped.
local function styleModelButtons(frame)
    local scene = _G.CharacterModelScene
    local control = type(scene) == "table" and (scene.ControlFrame or scene.controlFrame) or nil
    if type(control) ~= "table" then
        return
    end
    for _, entry in ipairs(MODEL_BUTTONS) do
        for _, key in ipairs(entry[2]) do
            local button = control[key]
            if type(button) == "table" and type(button.SetAlpha) == "function" then
                Window.IconButton(button, { icon = entry[1], owner = frame })
                break
            end
        end
    end
end

local function paint(frame)
    -- every part under its own breaker key: an error in one part leaves the others styled
    local key = SK.Key(AREA)
    local mode = SK.CharacterHead and SK.CharacterHead.Mode() or "A"
    if state.mode and state.mode ~= mode then
        Window.Restore(frame) -- the head changes: the engine's parts of the other head are given back, then all is painted again
    end
    state.mode, state.window = mode, frame
    C.guard(key .. ".shell", Window.Shell, frame, { art = { "NineSlice", "Bg" }, globals = { "CharacterFramePortrait" },
        head = mode == "B" and "plate" or "compact", shadow = true, foot = FOOT })
    C.guard(key .. ".panes", stylePanes, frame, mode)
    C.guard(key .. ".toggle", styleToggle, frame)
    C.guard(key .. ".tabs", styleTabs, frame)
    C.guard(key .. ".sidebartabs", styleSidebarTabs, frame)
    C.guard(key .. ".columnhead", styleColumnHead, frame)
    C.guard(key .. ".model", styleModelButtons, frame)
    for _, name in ipairs(SLOTS) do
        C.guard(key .. "." .. name, styleSlot, _G[name])
    end
    for _, name in ipairs(STAT_BOXES) do
        C.guard(key .. "." .. name, styleBox, _G[name], frame)
    end
    if SK.CharacterLists then
        C.guard(key .. ".lists", SK.CharacterLists.Paint, frame)
    end
    if SK.CharacterHead then
        local wells = state.wells and state.wells.left
        C.guard(key .. ".head", SK.CharacterHead.Paint, frame, wells and { open = wells.Frame("open") or wells.Frame("wide"),
            wide = wells.Frame("wide") } or nil) -- variant A: nothing added (Core/ProbeHead.lua picks the variant)
    end
    C.guard(key .. ".columns", syncColumns)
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
        if SK.CharacterHead then
            SK.CharacterHead.Listen(true)
        end
    else
        E.Off("PLAYER_EQUIPMENT_CHANGED", onEquipment)
        E.Off("UNIT_INVENTORY_CHANGED", onInventory)
        E.Off("GET_ITEM_INFO_RECEIVED", onItemInfo)
        if SK.CharacterHead then
            SK.CharacterHead.Listen(false)
        end
    end
end

-- Area ------------------------------------------------------------------------------------------------------------------

local function Apply()
    local frame = characterFrame()
    if not frame then
        return
    end
    paint(frame)
    if not state.followed and type(frame.UpdateRightPaneToggleButton) == "function" then
        state.followed = true
        SK.Hook(AREA, frame, "UpdateRightPaneToggleButton", syncColumns) -- the player opened or closed the column
    end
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

-- The choice of the head variant changed (the probe window of Core/ProbeHead.lua): paint the window again, at once.
function SK.CharacterHeadChanged()
    local frame = characterFrame()
    if frame and SK.Active(AREA) then
        SK.Run(AREA, paint, frame)
    end
end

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
    if SK.CharacterHead then
        SK.CharacterHead.Restore()
    end
    local frame = characterFrame()
    if frame then
        Window.Restore(frame)
    end
    if state.vignette then
        state.vignette.host:Hide()
    end
    state.mode = nil
    if SK.CharacterLists then
        SK.CharacterLists.Restore()
    end
    Kit.RestoreFont(_G.CharacterLevelText)
    Kit.RestoreFont(_G.PetCharacterLevelText)
    for row, rec in pairs(state.rows) do
        restoreRow(row, rec)
    end
end

SK.Register(AREA, { Install = install, Apply = Apply, Restore = restore })
