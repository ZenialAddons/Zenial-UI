local ADDON, ns = ...

local D, L, Layout = ns.D, ns.L, ns.Layout
local Editor = ns.Editor
local Geo, View = Editor.Geo, Editor.View

local format = string.format

-- The list of all elements of the layout editor: a collapsible panel under the toolbar with a search field. It reaches an
-- element that lies under others or is too small to click, and changes only what the editor shows and chooses: nothing in
-- the layout is written. Built on the first opening.
local List = {}
Editor.List = List

local WIDTH, ROWS, ROW_H, PAD = 260, 10, 24, 10
local TOP = 44 -- the search field and its gap above the first row

local frame, search, count, rows
local isOpen = false
local offset, filter = 0, ""
local matches = {}

local function titleOf(item)
    return item.spec.title or item.id
end

local function collect()
    for i = #matches, 1, -1 do
        matches[i] = nil
    end
    local fold = ns.Names.Fold -- lower case, umlauts written out: "groesse" and "GRÖSSE" find "Größe"
    local needle = fold(filter)
    local items = Layout.Items()
    for i = 1, #items do
        local item = items[i]
        if needle == "" or string.find(fold(titleOf(item)), needle, 1, true)
            or string.find(fold(item.id), needle, 1, true) then
            matches[#matches + 1] = item
        end
    end
end

-- Chooses an element from the list. A bag or the bank is brought back into the view first when the bags are hidden there.
local function pick(id)
    if View.BAGS[id] and View.bagsOff then
        Editor.SetBagsHidden(false)
    end
    if IsShiftKeyDown and IsShiftKeyDown() == true then
        Editor.ToggleSelect(id)
    else
        Editor.Select(id)
    end
end

local function paintRow(row)
    local selected = row.zuiId ~= nil and Editor.IsSelected(row.zuiId)
    if selected then
        row.zuiBg:SetColorTexture(D.color("accent"))
        row.zuiBg:SetAlpha(0.28)
    elseif row.zuiHover then
        row.zuiBg:SetColorTexture(D.color("lineStrong"))
        row.zuiBg:SetAlpha(0.4)
    else
        row.zuiBg:SetAlpha(0)
    end
    local key = selected and "accent" or (row.zuiHidden and "muted" or "text")
    row.zuiText:SetTextColor(D.color(key))
end

local function newRow(index)
    local row = CreateFrame("Button", nil, frame)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -(TOP + (index - 1) * ROW_H))
    row:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -(TOP + (index - 1) * ROW_H))
    row.zuiBg = row:CreateTexture(nil, "BACKGROUND")
    row.zuiBg:SetAllPoints(row)
    row.zuiText = D.text(row, "body", "small")
    row.zuiText:SetJustifyH("LEFT")
    row.zuiText:SetWordWrap(false)
    row.zuiText:SetPoint("LEFT", row, "LEFT", 6, 0)
    row.zuiText:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    row:SetScript("OnClick", function()
        if row.zuiId then
            pick(row.zuiId)
        end
    end)
    row:SetScript("OnEnter", function()
        row.zuiHover = true
        paintRow(row)
    end)
    row:SetScript("OnLeave", function()
        row.zuiHover = false
        paintRow(row)
    end)
    return row
end

local function build()
    if frame then
        return true
    end
    local Kit = ns.Config and ns.Config.Kit
    local stage, bar = View.Stage(), Editor.Toolbar.Bar()
    if not (Kit and Kit.Edit and stage and bar) then
        return false
    end
    frame = CreateFrame("Frame", "ZenialUIEditorList", stage)
    frame:SetSize(WIDTH, TOP + ROWS * ROW_H + 26)
    frame:SetFrameLevel(stage:GetFrameLevel() + View.LEVEL.toolbar + 10)
    frame:SetPoint("TOP", bar, "BOTTOM", 0, -6)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 3
        List.Refresh()
    end)
    frame:Hide()
    D.panel(frame, { surface = "panel" })
    search = Kit.Edit(frame, WIDTH - 2 * PAD, L("Element suchen", "Find element"))
    search.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -PAD)
    search.onChange = function(text)
        filter = text or ""
        offset = 0
        List.Refresh()
    end
    search.onEnter = function()
        if matches[1] then
            pick(matches[1].id)
        end
    end
    count = D.text(frame, "body", "small")
    count:SetTextColor(D.color("muted"))
    count:SetJustifyH("LEFT")
    count:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 8)
    rows = {}
    for i = 1, ROWS do
        rows[i] = newRow(i)
    end
    return true
end

function List.IsOpen()
    return isOpen
end

function List.Refresh()
    if not (isOpen and frame) then
        return
    end
    collect()
    offset = math.max(0, math.min(offset, #matches - ROWS))
    local env = Geo.env()
    for i = 1, ROWS do
        local row, item = rows[i], matches[offset + i]
        if item then
            row.zuiId = item.id
            row.zuiHidden = Layout.State(item.id, env).hidden == true
            row.zuiText:SetText(titleOf(item))
            row:Show()
            paintRow(row)
        else
            row.zuiId = nil
            row:Hide()
        end
    end
    count:SetText(#matches == 0 and L("Nichts gefunden", "Nothing found")
        or format(L("%d von %d", "%d of %d"), #matches, #Layout.Items()))
end

function List.Open()
    if isOpen or not build() then
        return isOpen
    end
    isOpen = true
    frame:Show()
    List.Refresh()
    Editor.Toolbar.Refresh()
    return true
end

-- Closing and ending the editor drop the search; nothing of the list is kept.
function List.Hide()
    isOpen = false
    offset, filter = 0, ""
    if frame then
        search.edit:ClearFocus()
        search.edit:SetText("")
        frame:Hide()
    end
end

function List.Close()
    List.Hide()
    Editor.Toolbar.Refresh()
end

function List.Toggle()
    if isOpen then
        List.Close()
    else
        List.Open()
    end
end

-- For the tests: the rows as shown now.
function List.Rows()
    return rows, matches
end

function List.Frame()
    return frame
end

function List.Search()
    return search
end
