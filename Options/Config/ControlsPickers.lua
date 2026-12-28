local ADDON, ns = ...

local C, E, D, L = ns.C, ns.E, ns.D, ns.L
local Controls = ns.Controls
local PAD = Controls.PAD
local Read = Controls.Read

-- The list popup of select boxes (the boxes themselves are in ControlsWidgets.lua) and colour.

local ceil, floor, max, min = math.ceil, math.floor, math.max, math.min

-- List popup ----------------------------------------------------------------------------------------------------------
-- A list whose entries carry a hint shows label and hint as a block of its own: the list is as wide as its longest line needs
-- (HINT_MIN_W .. HINT_MAX_W, never wider than the room left of the box), so a hint stays on one line where it can; where it cannot,
-- every row is high enough for two lines. A fine rule separates the rows. Without that a wrapped hint ran into the next label.

local MAX_VISIBLE, ITEM_H = 8, 26
local HINT_VISIBLE, HINT_H, HINT_H2 = 6, 44, 58 -- rows shown; the row with a hint of one line and of two lines
local HINT_MIN_W, HINT_MAX_W = 300, 460
local LABEL_L, LABEL_R = 10, 28 -- the room left of the texts and right of them (the check mark)

local Popup = { items = {}, active = 0, offset = 0, values = {} }
Controls.Popup = Popup

local function restylePopup()
    local frame = Popup.frame
    if not frame then
        return
    end
    for i = 1, #Popup.items do
        local item = Popup.items[i]
        item.label:SetTextColor(D.color("text"))
        item.hint:SetTextColor(D.color("muted"))
        item.check:SetVertexColor(D.color("accent"))
        local r, g, b = D.color("accent")
        item.active:SetColorTexture(r, g, b, 0.16)
        r, g, b = D.color("lineStrong")
        item.rule:SetColorTexture(r, g, b, 0.6)
    end
    Popup.bar:SetColorTexture(D.color("lineStrong"))
end

local function getItem(i)
    local item = Popup.items[i]
    if item then
        return item
    end
    item = CreateFrame("Button", nil, Popup.frame)
    item:SetHeight(Popup.itemH)
    item.active = item:CreateTexture(nil, "BACKGROUND")
    item.active:SetAllPoints(item)
    item.label = D.text(item, "body", "body")
    item.label:SetJustifyH("LEFT")
    item.hint = D.text(item, "body", "small")
    item.hint:SetJustifyH("LEFT")
    item.hint:SetJustifyV("TOP")
    item.label:SetWordWrap(false)
    if item.hint.SetMaxLines then
        item.hint:SetMaxLines(2)
    end
    item.rule = item:CreateTexture(nil, "BORDER")
    item.rule:SetHeight(1)
    item.rule:SetPoint("TOPLEFT", item, "TOPLEFT", LABEL_L, 0)
    item.rule:SetPoint("TOPRIGHT", item, "TOPRIGHT", -LABEL_L, 0)
    item.check = Controls.Icon(item, "check", 14, "accent")
    item.check:SetPoint("RIGHT", item, "RIGHT", -8, 0)
    item:SetScript("OnEnter", function()
        Popup.SetActive(item.index)
    end)
    item:SetScript("OnClick", function()
        Popup.Pick(item.index)
    end)
    Popup.items[i] = item
    restylePopup()
    return item
end

-- Items 1..visible are shown, the rest hidden; an item that stays visible is never hidden and shown again (the
-- client ends the pressed state of a button that is hidden under the cursor) and is only re-anchored when its
-- position or height changed.
local function layout()
    local frame, values = Popup.frame, Popup.values
    local n, visible = #values, Popup.visible
    for i = visible + 1, #Popup.items do
        if Popup.items[i]:IsShown() then
            Popup.items[i]:Hide()
        end
    end
    local inset = n > visible and 10 or 4
    for i = 1, visible do
        local item = getItem(i)
        local index = Popup.offset + i
        local entry = values[index]
        item.index = index
        local hint = entry[3] ~= nil
        if item.laidH ~= Popup.itemH or item.laidInset ~= inset or item.laidHint ~= hint then
            item.laidH, item.laidInset, item.laidHint = Popup.itemH, inset, hint
            item:SetHeight(Popup.itemH)
            item:ClearAllPoints()
            item:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, -4 - (i - 1) * Popup.itemH)
            item:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -inset, -4 - (i - 1) * Popup.itemH)
            item.label:ClearAllPoints()
            item.hint:ClearAllPoints()
            if hint then
                item.label:SetPoint("TOPLEFT", item, "TOPLEFT", LABEL_L, -7)
                item.label:SetPoint("RIGHT", item, "RIGHT", -LABEL_R, 0)
                item.hint:SetPoint("TOPLEFT", item, "TOPLEFT", LABEL_L, -25)
                item.hint:SetPoint("RIGHT", item, "RIGHT", -LABEL_R, 0)
            else
                item.label:SetPoint("LEFT", item, "LEFT", LABEL_L, 0)
                item.label:SetPoint("RIGHT", item, "RIGHT", -LABEL_R, 0)
            end
        end
        item.rule:SetShown(Popup.hinted and i > 1)
        if hint then
            item.hint:SetText(entry[3])
            item.hint:Show()
        else
            item.hint:SetText("")
            item.hint:Hide()
        end
        item.label:SetText(entry[2])
        item.check:SetShown(Controls.Same(entry[1], Popup.current))
        item.active:SetShown(index == Popup.active)
        if not item:IsShown() then
            item:Show()
        end
    end
    if n > visible then
        local travel = Popup.height - 8
        local size = max(16, travel * visible / n)
        Popup.bar:ClearAllPoints()
        Popup.bar:SetSize(2, size)
        Popup.bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -3, -4 - (travel - size) * Popup.offset / (n - visible))
        Popup.bar:Show()
    else
        Popup.bar:Hide()
    end
end

function Popup.SetActive(index)
    local n, visible = #Popup.values, Popup.visible
    index = max(1, min(n, index))
    if index == Popup.active then
        return
    end
    local before = Popup.offset
    Popup.active = index
    if index <= Popup.offset then
        Popup.offset = index - 1
    elseif index > Popup.offset + visible then
        Popup.offset = index - visible
    end
    if Popup.offset ~= before then
        layout()
        return
    end
    -- only the highlight moves
    for i = 1, visible do
        local item = Popup.items[i]
        if item then
            item.active:SetShown(item.index == index)
        end
    end
end

function Popup.Close()
    if Popup.frame and Popup.frame:IsShown() then
        Popup.frame:Hide()
    end
    Popup.owner = nil
end

function Popup.Pick(index)
    local entry, onPick = Popup.values[index], Popup.onPick
    Popup.Close()
    if entry and onPick then
        onPick(entry[1])
    end
end

local function create()
    if Popup.frame then
        return
    end
    local catcher = CreateFrame("Button", "ZenialUIConfigCatcher", ns.Root)
    catcher:SetAllPoints(ns.Root)
    catcher:SetFrameStrata("FULLSCREEN_DIALOG")
    catcher:SetFrameLevel(1)
    catcher:EnableMouse(true)
    catcher:Hide()
    catcher:SetScript("OnMouseDown", function()
        Popup.Close()
    end)
    local frame = CreateFrame("Frame", "ZenialUIConfigPopup", ns.Root)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(20)
    frame:EnableMouse(true)
    frame:EnableMouseWheel(true)
    frame:EnableKeyboard(true)
    frame:Hide()
    D.panel(frame, { surface = "raised" })
    Popup.catcher, Popup.frame = catcher, frame
    Popup.bar = frame:CreateTexture(nil, "OVERLAY")
    Popup.itemH = ITEM_H
    -- two texts without a width, never shown: they measure a label and a hint in the font of the rows
    Popup.measureLabel, Popup.measureHint = D.text(frame, "body", "body"), D.text(frame, "body", "small")
    Popup.measureLabel:Hide()
    Popup.measureHint:Hide()
    frame:SetScript("OnHide", function()
        catcher:Hide()
        local owner = Popup.owner
        Popup.owner = nil
        if owner and owner.input then
            Controls.StyleField(owner.input, nil)
        end
    end)
    frame:SetScript("OnMouseWheel", function(_, delta)
        local n, visible = #Popup.values, Popup.visible
        if n > visible then
            Popup.offset = max(0, min(n - visible, Popup.offset - (delta > 0 and 1 or -1)))
            layout()
        end
    end)
    frame:SetScript("OnKeyDown", function(self, key)
        local handled = true
        if key == "UP" then
            Popup.SetActive(Popup.active - 1)
        elseif key == "DOWN" then
            Popup.SetActive(Popup.active + 1)
        elseif key == "HOME" then
            Popup.SetActive(1)
        elseif key == "END" then
            Popup.SetActive(#Popup.values)
        elseif key == "ENTER" or key == "NUMPADENTER" then
            Popup.Pick(Popup.active)
        elseif key == "ESCAPE" then
            Popup.Close()
        else
            handled = false
        end
        E.PropagateKeys(self, not handled)
    end)
    E.PropagateKeys(frame, true)
    D.register(Popup, restylePopup)
end

local function textWidth(fs, text)
    fs:SetText(text)
    local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
    return type(w) == "number" and w or 0
end

-- values: { { value, label, hint }, ... }. Anchored below `anchor`, above it when there is no room.
function Popup.Open(owner, anchor, values, current, onPick, width)
    create()
    local frame = Popup.frame
    local n, hasHint = #values, false
    for i = 1, n do
        if values[i][3] then
            hasHint = true
        end
    end
    Popup.owner, Popup.values, Popup.current, Popup.onPick = owner, values, current, onPick
    Popup.hinted = hasHint
    Popup.visible = min(n, hasHint and HINT_VISIBLE or MAX_VISIBLE)
    width = width or 0
    Popup.itemH = ITEM_H
    if hasHint then
        local need = 0
        for i = 1, n do
            need = max(need, textWidth(Popup.measureLabel, values[i][2]))
            if values[i][3] then
                need = max(need, textWidth(Popup.measureHint, values[i][3]))
            end
        end
        need = ceil(need) + 4 + LABEL_L + LABEL_R + (n > Popup.visible and 10 or 4)
        local most = HINT_MAX_W
        local right = anchor:GetRight()
        if right and right - 8 < most then
            most = right - 8 -- the list grows to the left of the box and stays on the screen
        end
        width = max(width, HINT_MIN_W, min(most, need))
        Popup.itemH = need > width and HINT_H2 or HINT_H
    end
    Popup.height = Popup.visible * Popup.itemH + 8
    local active = 1
    for i = 1, n do
        if Controls.Same(values[i][1], current) then
            active = i
        end
    end
    Popup.active = active
    Popup.offset = max(0, min(n - Popup.visible, active - 1 - floor(Popup.visible / 2)))
    frame:SetSize(width, Popup.height)
    frame:ClearAllPoints()
    local bottom = anchor:GetBottom()
    if bottom and bottom - Popup.height - 8 < 0 then
        frame:SetPoint("BOTTOMRIGHT", anchor, "TOPRIGHT", 0, 2)
        Popup.above = true
    else
        frame:SetPoint("TOPRIGHT", anchor, "BOTTOMRIGHT", 0, -2)
        Popup.above = false
    end
    layout()
    Popup.catcher:Show()
    frame:Show()
end

function Controls.CloseAll()
    if Popup.frame and Popup.frame:IsShown() then
        Popup.Close()
    end
end

-- Colour -----------------------------------------------------------------------------------------------------------------------

local SW_W, SW_H = 44, 26
local CELL = 10

local function colorOf(def)
    local v = Read(def)
    if type(v) ~= "table" then
        return 1, 1, 1, 1
    end
    return v[1] or 1, v[2] or 1, v[3] or 1, v[4] or 1
end

local function sameColor(a, b)
    return Controls.Same(a, b)
end

local function makeColor(def, r, g, b, a)
    local cur = Read(def)
    local out = { r, g, b }
    if def.alpha then
        out[4] = a or 1
    elseif type(cur) == "table" and cur[4] ~= nil then
        out[4] = cur[4]
    end
    return out
end

local function flushColor(c)
    local pending = c.pendingColor
    c.pendingColor = nil
    local def = c.def
    if not pending or not def then
        return
    end
    local value = makeColor(def, pending[1], pending[2], pending[3], pending[4])
    if not sameColor(value, Read(def)) then
        Controls.Write(def, value)
    end
    c:Refresh()
end

local function onPicker(c, token)
    if c.pickerToken ~= token or c.pickerOpening or not c.def then
        return
    end
    local r, g, b, a
    C.guard("config.colorpicker.read", function()
        local picker = _G.ColorPickerFrame
        r, g, b = picker:GetColorRGB()
        if c.def.alpha and picker.GetColorAlpha then
            a = picker:GetColorAlpha()
        end
    end)
    if type(r) ~= "number" then
        return
    end
    c.pendingColor = { r, g, b, a }
    E.NextFrame(c.key, function()
        flushColor(c)
    end)
end

-- A definition with `pickerDone(confirmed)` is told how the picker ended: true when it was closed with its changes kept (found by
-- looking at the picker every frame; the changes were written before that), false when it was cancelled (the previous value is NOT
-- written again then: the owner of the definition puts it back itself). While the picker is open the control has `picking` set.
local function watchPicker(c, token)
    E.NextFrame(tostring(c.key) .. ":picker", function()
        if c.pickerToken ~= token or not c.picking or not c.def then
            return
        end
        local picker = _G.ColorPickerFrame
        if not (picker and picker.IsShown) then
            c.picking = false -- a picker that cannot tell is not watched
            return
        end
        if picker:IsShown() then
            watchPicker(c, token)
            return
        end
        flushColor(c)
        c.picking = false
        local def = c.def
        if def and def.pickerDone then
            def.pickerDone(true)
        end
    end)
end

-- The row whose session the picker holds now. Opening another row replaces the callbacks of the picker, so the session of
-- the previous row is over (as if cancelled): its owner is told, and its watcher stops.
local sessionOwner

local function endReplacedSession(c)
    local old = sessionOwner
    sessionOwner = c
    if old and old ~= c and old.picking then
        old.picking = false
        old.pendingColor = nil
        old.pickerToken = (old.pickerToken or 0) + 1
        local oldDef = old.def
        if oldDef and oldDef.pickerDone then
            oldDef.pickerDone(false)
        end
    end
end

local function openPicker(c)
    local def = c.def
    if not def or c.disabled then
        return
    end
    local r, g, b, a = colorOf(def)
    local previous = Read(def)
    previous = type(previous) == "table" and { previous[1], previous[2], previous[3], previous[4] } or nil
    c.pickerToken = (c.pickerToken or 0) + 1
    local token = c.pickerToken
    local info = {
        r = r, g = g, b = b, hasOpacity = def.alpha == true, opacity = a,
        swatchFunc = function()
            onPicker(c, token)
        end,
        opacityFunc = function()
            onPicker(c, token)
        end,
        cancelFunc = function()
            if c.pickerToken ~= token then
                return
            end
            c.pendingColor = nil
            if c.def and c.def.pickerDone then
                c.picking = false
                c.def.pickerDone(false)
                return
            end
            if previous and c.def then
                c:Commit(previous)
            end
        end,
    }
    local done = false
    c.pickerOpening = true
    C.guard("config.colorpicker", function()
        local picker = _G.ColorPickerFrame
        picker:SetupColorPickerAndShow(info)
        done = true
    end)
    c.pickerOpening = false
    if done then
        endReplacedSession(c)
    end
    if done and def.pickerDone then
        c.picking = true
        watchPicker(c, token)
    end
    if not done then
        c.pickerToken = nil
        ns.Print(L("Der Farbwähler ist nicht verfügbar.", "The colour picker is not available."))
    end
end

-- A colour field that is no row (a swatch next to a row, RowExtras.lua) opens the picker with the same code: `owner` has def, key,
-- disabled, Commit(value) and Refresh() like a control.
Controls.OpenPicker = openPicker
Controls.ColorOf = colorOf

local function cancelPicker(c)
    c.pickerToken, c.pendingColor = nil, nil
    if c.picking then
        c.picking = false
        local def = c.def
        if def and def.pickerDone then
            def.pickerDone(false)
        end
    end
end
Controls.CancelPicker = cancelPicker

Controls.Class("color", {
    inputWidth = SW_W,
    cell = 58,
    stack = true,
    create = function(c)
        local btn = CreateFrame("Button", nil, c.frame)
        btn:SetSize(SW_W, SW_H)
        btn:SetPoint("RIGHT", c.frame, "RIGHT", -PAD, 0)
        c.input = btn
        Controls.Field(btn)
        c.checker = {}
        c.checkBase = btn:CreateTexture(nil, "ARTWORK", nil, -1)
        c.checkBase:SetPoint("TOPLEFT", btn, "TOPLEFT", 2, -2)
        c.checkBase:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
        for row = 0, 1 do
            for col = 0, 3 do
                if (row + col) % 2 == 0 then
                    local cell = btn:CreateTexture(nil, "ARTWORK", nil, 0)
                    cell:SetSize(CELL, CELL + 1)
                    cell:SetPoint("TOPLEFT", btn, "TOPLEFT", 2 + col * CELL, -2 - row * (CELL + 1))
                    c.checker[#c.checker + 1] = cell
                end
            end
        end
        c.swatch = btn:CreateTexture(nil, "ARTWORK", nil, 2)
        c.swatch:SetPoint("TOPLEFT", btn, "TOPLEFT", 2, -2)
        c.swatch:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
        btn:SetScript("OnEnter", function()
            Controls.StyleField(btn, "hover")
        end)
        btn:SetScript("OnLeave", function()
            Controls.StyleField(btn, nil)
        end)
        btn:SetScript("OnClick", function()
            openPicker(c)
        end)
    end,
    refresh = function(c)
        local r, g, b, a = colorOf(c.def)
        c.swatch:SetColorTexture(r, g, b, c.def.alpha and a or 1)
        local alpha = c.def.alpha == true
        c.checkBase:SetShown(alpha)
        for i = 1, #c.checker do
            c.checker[i]:SetShown(alpha)
        end
        c.class.restyle(c)
    end,
    restyle = function(c)
        local base, light = 0.22, 0.45
        c.checkBase:SetColorTexture(base, base, base + 0.02, 1)
        for i = 1, #c.checker do
            c.checker[i]:SetColorTexture(light, light, light + 0.03, 1)
        end
    end,
    cancel = cancelPicker,
})
