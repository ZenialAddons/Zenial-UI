local ADDON, ns = ...

local D, E, L, Config, Schema = ns.D, ns.E, ns.L, ns.Config, ns.Schema
local Kit = Config.Kit
local RS, RA, RX, RK = ns.RadialStore, ns.RadialActions, ns.RadialSecure, ns.RadialKeyField

-- The settings page of the radial menu: a tab per ring, below it the key, the number of slots, the slots as cells and the
-- list of everything that can be put into a slot. A slot is filled by a click on a list entry (it goes into the selected
-- slot) or by dragging something onto the cell; a right click empties it. The module switch sits in the page header next to the title.

Schema.Page({ id = "radial", order = 140, icon = "radial", module = "radial",
    title = L("Radialmenü", "Radial menu"),
    desc = L("Taste halten, mit der Maus zeigen, loslassen.", "Hold the key, point with the mouse, release.") })

local CELL, CELL_GAP = 44, 8
local STAGE_H, STAGE_DIM = ns.RadialView.PREVIEW_SIZE + 16, 0.35
local ROW_H = 26
local MAX_RINGS, MIN_SLOTS, MAX_SLOTS = RS.MAX_RINGS, RS.MIN_SLOTS, RS.MAX_SLOTS

local selected = 1 -- the ring of the tab
local slotOf = {}  -- [ring] = selected slot
local notice       -- one line under the cells (a drag that does not work), gone with the next action

-- The first free visible slot, or `fallback` when all are taken.
local function firstFree(ring, fallback)
    for i = 1, ring.slots do
        if not ring.entries[i] then
            return i
        end
    end
    return fallback
end

local function currentSlot(n, ring)
    local slot = slotOf[n]
    if not slot or slot > ring.slots then
        slot = firstFree(ring, 1)
        slotOf[n] = slot
    end
    return slot
end

-- A ring is pale while it does nothing: no entry in its visible slots, or no key bound.
local function ringIdle(n)
    local ring = RS.Ring(n)
    local filled = false
    for i = 1, ring.slots do
        if ring.entries[i] then
            filled = true
            break
        end
    end
    return not filled or not GetBindingKey(RX.COMMAND .. n)
end

local function paintIcon(tex, info)
    tex:SetTexture(info.icon)
    if info.coords then
        tex:SetTexCoord(info.coords[1], info.coords[2], info.coords[3], info.coords[4])
    else
        tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end
    tex:SetDesaturated(info.missing == true or info.usable == false)
end

local function build(content)
    local page = Kit.Page("radial", content)
    local child = page.scroll.child
    local groups -- the picker list, read again each time the page opens

    local tabs = Config.PillRow(child)
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local titles = Kit.Pool(function() return { frame = Kit.Text(child, "strong", "label", "text") } end)
    local slotsRow = Kit.Setting(child)
    local fields = {}

    -- The picture of the selected ring on top: the ring as it shows in the game (Modules/Radial/View.lua), with the selected slot
    -- highlighted. It is a plain frame of this page; a switched-off module dims it. Over it, on a frame of its own: the number of
    -- every empty slot, and while the selected slot is empty its number in the middle and beside the ring what to do next, so an
    -- empty ring says where the first entry goes.
    local stage = CreateFrame("Frame", nil, child)
    D.panel(stage, { surface = "panel", shadow = false })
    stage:SetClipsChildren(true)
    local ringView = ns.RadialView.PreviewRing(stage)
    ringView:SetPoint("CENTER", stage, "CENTER", 0, 0)
    ringView:Show()
    local marks = CreateFrame("Frame", nil, stage)
    marks:SetAllPoints(stage)
    marks:SetFrameLevel(ringView:GetFrameLevel() + 20)
    marks:EnableMouse(false)
    local numbers = {}
    local centre = Kit.Text(marks, "strong", "body", "accent", "CENTER")
    centre:SetPoint("CENTER", ringView, "CENTER", 0, 0)
    local hint = CreateFrame("Frame", nil, marks)
    hint:SetSize(1, 1)
    local hintIcon = hint:CreateTexture(nil, "OVERLAY")
    hintIcon:SetSize(14, 14)
    hintIcon:SetPoint("TOPLEFT", hint, "TOPLEFT", 0, 0)
    D.setIcon(hintIcon, "down")
    local hintText = Kit.Text(hint, "body", "small", "text")
    hintText:SetPoint("TOPLEFT", hint, "TOPLEFT", 20, 0)
    hintText:SetWordWrap(true)
    local function number(i)
        local fs = numbers[i]
        if not fs then
            fs = Kit.Text(marks, "strong", "label", "muted", "CENTER")
            numbers[i] = fs
        end
        return fs
    end
    local function paintStage(ring, slot, width)
        ns.RadialView.PreviewPaint(ringView, ring.slots, ring.entries, slot)
        ringView:SetAlpha(ns.DB.Get("modules.radial.enabled") == true and 1 or STAGE_DIM)
        marks:SetAlpha(ringView:GetAlpha())
        for _, fs in pairs(numbers) do
            fs:Hide()
        end
        for i = 1, ring.slots do
            local f = ringView.entries[i]
            if f and not ring.entries[i] then
                local fs = number(i)
                fs:SetText(i)
                fs:ClearAllPoints()
                fs:SetPoint("CENTER", f, "CENTER", 0, 0)
                Kit.SetColor(fs, i == slot and "accent" or "muted")
                fs:Show()
                if i == slot then
                    f:SetAlpha(1) -- the selected empty slot stands out of the pale others
                end
            end
        end
        local empty = slot and not ring.entries[slot]
        centre:SetText(empty and (L("Platz ", "Slot ") .. slot) or "")
        centre:SetShown(empty == true)
        if empty then
            local room = math.max(80, math.min(220, (width - ns.RadialView.PREVIEW_SIZE) / 2 - 24 - 32)) -- 24 to the ring, 32 to the edge
            local text = L("Unten in der Auswahl anklicken, was auf Platz " .. slot .. " soll.",
                "Pick below what goes into slot " .. slot .. ".")
            local lines = math.max(1, (Kit.WrapLines(hintText, text, room)))
            local height = lines * Kit.LineHeight(hintText)
            hintText:SetSize(room, height)
            hintText:SetText(text)
            hint:SetSize(room + 20, height)
            hint:ClearAllPoints()
            hint:SetPoint("LEFT", ringView, "RIGHT", 24, 0)
            hint:Show()
        else
            hint:Hide()
        end
    end

    -- The key row: a label and the key field of the selected ring.
    local keyRow = CreateFrame("Frame", nil, child)
    local keyLabel = Kit.Text(keyRow, "body", "body", "text")
    keyLabel:SetPoint("LEFT", keyRow, "LEFT", 0, 0)
    keyLabel:SetText(L("Taste", "Key"))

    -- The slots.
    local strip = CreateFrame("Frame", nil, child)
    local cells = {}

    local function refresh()
        page:Refresh()
    end

    -- Something dropped on a cell: the dragged thing goes into the slot. A client that hands out protected values gives
    -- no usable entry; nothing is stored then.
    local function drop(cell)
        local entry, reason = RA.FromCursor()
        if entry then
            if RS.Set(selected, cell.slot, entry) then
                slotOf[selected] = cell.slot
                notice = nil
            end
        elseif reason == "secret" then
            notice = L("Ziehen geht hier nicht, bitte aus der Liste wählen",
                "Dragging does not work here, please pick from the list")
        else
            return
        end
        cell.dropped = true
        if ClearCursor then
            ClearCursor()
        end
        refresh()
    end

    local function newCell(i)
        local f = CreateFrame("Button", nil, strip)
        f:SetSize(CELL, CELL)
        f:SetPoint("LEFT", strip, "LEFT", (i - 1) * (CELL + CELL_GAP), 0)
        f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        local cell = { frame = f, slot = i }
        cell.panel = D.panel(f, { surface = "raised" })
        cell.tex = f:CreateTexture(nil, "ARTWORK")
        cell.tex:SetPoint("TOPLEFT", f, "TOPLEFT", 3, -3)
        cell.tex:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
        cell.num = Kit.Text(f, "body", "tiny", "muted")
        cell.num:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -3)
        cell.num:SetText(i)
        cell.count = D.text(f, "strong", "tiny")
        cell.count:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
        f:SetScript("OnMouseDown", function() cell.dropped = nil end)
        f:SetScript("OnMouseUp", function(_, button)
            if button ~= "RightButton" then
                drop(cell)
            end
        end)
        f:SetScript("OnReceiveDrag", function() drop(cell) end)
        f:SetScript("OnClick", function(_, button)
            if cell.dropped then
                cell.dropped = nil
                return
            end
            if button == "RightButton" then
                RS.Clear(selected, i)
            else
                slotOf[selected] = i
            end
            notice = nil
            refresh()
        end)
        return cell
    end

    -- A click on a list entry puts it into the selected slot; the next free slot is selected then.
    local function place(entry)
        local slot = currentSlot(selected, RS.Ring(selected))
        if RS.Set(selected, slot, entry) then
            slotOf[selected] = firstFree(RS.Ring(selected), slot)
            notice = nil
            refresh()
        end
    end

    local rows = Kit.Pool(function()
        local f = CreateFrame("Button", nil, child)
        f:RegisterForClicks("LeftButtonUp")
        local item = { frame = f }
        item.hl = f:CreateTexture(nil, "BACKGROUND")
        item.hl:SetAllPoints(f)
        item.hl:Hide()
        item.icon = f:CreateTexture(nil, "ARTWORK")
        item.icon:SetSize(ROW_H - 6, ROW_H - 6)
        item.icon:SetPoint("LEFT", f, "LEFT", 4, 0)
        item.label = Kit.Text(f, "body", "body", "text")
        item.label:SetPoint("LEFT", item.icon, "RIGHT", 8, 0)
        item.label:SetPoint("RIGHT", f, "RIGHT", -4, 0)
        item.label:SetWordWrap(false)
        f:SetScript("OnEnter", function()
            item.hl:SetColorTexture(D.color("raised"))
            item.hl:Show()
        end)
        f:SetScript("OnLeave", function() item.hl:Hide() end)
        f:SetScript("OnClick", function()
            if item.entry then
                place(item.entry)
            end
        end)
        return item
    end)

    local function header(text)
        local h = headers:Next()
        h:Set(text)
        page.flow:Row(h.frame, Kit.HEADER_H)
    end

    local function note(text, key)
        local n = notes:Next()
        local height = n:Set(text, key, page.flow.inner)
        page.flow:Row(n.frame, height + 4)
    end

    -- One key field per ring (a field is bound to its ring); only the one of the selected ring is shown.
    local function fieldFor(n)
        local field = fields[n]
        if not field then
            field = RK.Create(child, n)
            field.frame:SetPoint("LEFT", keyRow, "LEFT", 90, 0)
            fields[n] = field
        end
        return field
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        titles:Reset()
        rows:Reset()
        groups = groups or RA.Groups()
        local ring = RS.Ring(selected)
        local slot = currentSlot(selected, ring)

        stage:SetHeight(STAGE_H)
        flow:Row(stage, STAGE_H)
        flow:Gap(8)
        paintStage(ring, slot, flow.inner or 480)

        local list = {}
        for n = 1, MAX_RINGS do
            list[n] = { label = L("Ring ", "Ring ") .. n, selected = n == selected, dim = ringIdle(n), run = function()
                selected = n
                notice = nil
                refresh()
            end }
        end
        tabs:Set(list)
        flow:Row(tabs.frame, Kit.BUTTON_H)
        flow:Gap(8)

        header(L("Ring ", "Ring ") .. selected)
        for n = 1, MAX_RINGS do
            if fields[n] then
                fields[n].frame:SetShown(n == selected)
            end
        end
        local field = fieldFor(selected)
        field.frame:Show()
        field:Refresh()
        flow:Row(keyRow, 30)

        local values = {}
        for count = MIN_SLOTS, MAX_SLOTS do
            values[#values + 1] = { count, tostring(count) }
        end
        slotsRow:Set({ title = L("Plätze", "Slots"), select = { values = values, current = ring.slots,
            onPick = function(value)
                RS.SetSlots(selected, value)
                notice = nil
                refresh()
            end } })
        flow:Row(slotsRow.frame, Kit.ROW_H)

        for i = 1, MAX_SLOTS do
            cells[i] = cells[i] or newCell(i)
            local cell = cells[i]
            local entry = ring.entries[i]
            cell.frame:SetShown(i <= ring.slots)
            if entry then
                local info = RA.Info(entry)
                paintIcon(cell.tex, info)
                cell.tex:Show()
                cell.count:SetText(entry.kind == "item" and info.count or "")
            else
                cell.tex:Hide()
                cell.count:SetText("")
            end
            if i == slot then
                cell.panel:SetBorderColor(D.color("accent"))
            else
                cell.panel:SetBorderColor(nil)
            end
        end
        flow:Gap(4)
        flow:Row(strip, CELL)
        flow:Gap(4)

        local current = ring.entries[slot]
        if notice then
            note(notice, "text")
        elseif current then
            note(RA.Info(current).label .. "  ·  " .. L("Rechtsklick leert den Platz", "Right click empties the slot"), "muted")
        else
            note(L("Platz leer. Unten wählen oder etwas hierher ziehen.", "Slot empty. Pick below or drag something here."), "muted")
        end
        if RX.pending[selected] then
            note(L("Wird nach dem Kampf übernommen", "Applied after combat"), "muted")
        end
        flow:Gap(10)

        header(L("Auswahl", "Choose"))
        for g = 1, #groups do
            local group = groups[g]
            if #group.entries > 0 then
                local title = titles:Next()
                title.frame:SetText(group.label)
                flow:Row(title.frame, 24)
                for i = 1, #group.entries do
                    local item = rows:Next()
                    item.entry = group.entries[i]
                    local info = RA.Info(item.entry)
                    paintIcon(item.icon, info)
                    item.label:SetText(info.label)
                    Kit.SetColor(item.label, info.missing and "muted" or "text")
                    flow:Row(item.frame, ROW_H)
                end
                flow:Gap(6)
            end
        end
    end

    page.onShow = function(p)
        groups = nil
        p:Listen({ "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "UPDATE_BINDINGS" }, function()
            E.NextFrame("zui_radial_page", function()
                if p.shown then
                    p:Refresh()
                end
            end)
        end)
    end

    -- A hidden page lets go of the key fields' events (the next build shows the one of the selected ring again).
    page.onHide = function()
        for n = 1, MAX_RINGS do
            if fields[n] then
                fields[n].frame:Hide()
            end
        end
    end

    page.ui = { tabs = tabs, headers = headers, notes = notes, slotsRow = slotsRow, cells = cells, rows = rows,
        fields = fields, keyRow = keyRow, stage = stage, ringView = ringView, numbers = numbers, centre = centre, hint = hint,
        hintText = hintText,
        selected = function() return selected end,
        slot = function() return slotOf[selected] end }
    return page
end

Config.RegisterCustomPage("radial", build, { static = true })

-- The example of the page while the module is off (the view of a switched-off module takes it from the preview of the page; the
-- page itself has its own stage and no preview strip): the ring of the game with six target markers, the first one chosen with
-- its name in the middle. The entries are a fixed table of this file, drawn into a ring of the example only: nothing is stored,
-- no ring of the profile is read and nothing moves.
local SAMPLE, SAMPLE_MARGIN = {}, 8
for n = 1, 6 do
    SAMPLE[n] = { kind = "raidtarget", marker = n }
end

Schema.Preview("radial", {
    height = ns.RadialView.PREVIEW_SIZE + 2 * SAMPLE_MARGIN,
    build = function(stage)
        stage.ring = ns.RadialView.PreviewRing(stage.canvas)
        stage.ring:SetPoint("CENTER", stage.canvas, "CENTER", 0, 0)
    end,
    update = function(stage)
        local size = ns.RadialView.PREVIEW_SIZE + 2 * SAMPLE_MARGIN -- room for the contour of the chosen slot
        stage:Fit(size, size)
        ns.RadialView.PreviewPaint(stage.ring, #SAMPLE, SAMPLE, 1)
        stage.ring:Show()
    end,
})
