local ADDON, ns = ...

local D, L, Config = ns.D, ns.L, ns.Config
local Kit = Config.Kit

-- What only system pages have: stat cards, list rows, button bars, forms and tables. These are cards with a border
-- (readouts, list entries, tables); a single setting is never one, see Kit.Setting in PageKitInputs.lua.

local max, min = math.max, math.min

-- Note, card ---------------------------------------------------------------------------------------------------------

local Note = {}
Note.__index = Note

-- Sets the text and returns the height the slot needs at `width`.
function Note:Set(text, colorKey, width)
    Kit.SetColor(self.frame, colorKey or "muted")
    self.frame:SetText(text or "")
    local height = Kit.TextHeight(text, width or 600, 15)
    self.frame:SetHeight(height)
    return height
end

function Kit.Note(parent, size)
    local fs = Kit.Text(parent, "body", size or "small", "muted")
    fs:SetJustifyV("TOP")
    return setmetatable({ frame = fs }, Note)
end

local Card = {}
Card.__index = Card

function Card:Set(title, value, sub, valueColor)
    self.title:SetText(title or "")
    Kit.SetColor(self.value, valueColor or "text")
    self.value:SetText(value or "")
    self.sub:SetText(sub or "")
end

function Card:Select(width)
    if not self.select then
        self.select = Kit.Select(self.frame, width or 150)
        self.select.frame:SetPoint("BOTTOMLEFT", self.frame, "BOTTOMLEFT", 14, 12)
    end
    self.select.frame:Show()
    return self.select
end

function Card:HideSelect()
    if self.select then
        self.select.frame:Hide()
    end
end

function Kit.Card(parent)
    local c = setmetatable({}, Card)
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    c.frame = f
    c.title = Kit.Text(f, "body", "small", "muted")
    c.title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -12)
    c.title:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -12)
    c.title:SetWordWrap(false)
    c.value = Kit.Text(f, "strong", "title", "text")
    c.value:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -30)
    c.value:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -30)
    c.value:SetWordWrap(false)
    c.sub = Kit.Text(f, "body", "small", "muted")
    c.sub:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -54)
    c.sub:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -54)
    c.sub:SetWordWrap(false)
    return c
end

-- List row: title, optional tag, one or two lines of explanation and buttons at the right.
local Row = {}
Row.__index = Row

-- def: title, tag, tagColor, sub, subColor, current (accent border), buttons ({ Button defs }).
function Row:Set(def)
    local f = self.frame
    self.title:SetText(def.title or "")
    if def.tag then
        self.tag:SetText(def.tag)
        Kit.SetColor(self.tag, def.tagColor or "accent")
        self.tag:ClearAllPoints()
        self.tag:SetPoint("LEFT", self.title, "LEFT", (self.title:GetStringWidth() or 0) + 10, 0)
        self.tag:Show()
    else
        self.tag:SetText("")
        self.tag:Hide()
    end
    self.sub:SetText(def.sub or "")
    Kit.SetColor(self.sub, def.subColor or "muted")
    local used = 0
    local list = def.buttons or {}
    for i = 1, max(#list, #self.buttons) do
        local b = self.buttons[i]
        if i <= #list then
            if not b then
                b = Kit.Button(f)
                self.buttons[i] = b
            end
            b:Configure(list[i])
            b.frame:Show()
        elseif b then
            b.frame:Hide()
        end
    end
    local x = 14
    for i = #list, 1, -1 do
        local b = self.buttons[i]
        b.frame:ClearAllPoints()
        b.frame:SetPoint("RIGHT", f, "RIGHT", -x, 0)
        x = x + (b.frame:GetWidth() or 90) + 8
    end
    if #list > 0 then
        used = x
    end
    self.title:ClearAllPoints()
    self.title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -11)
    self.title:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(used + 12), -11)
    self.sub:ClearAllPoints()
    self.sub:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -31)
    self.sub:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(used + 12), -31)
    local panel = f.zuiPanel
    if def.current then
        panel:SetBorderColor(D.color("accent"))
    else
        panel:SetBorderColor(nil)
    end
end

function Kit.ListRow(parent)
    local r = setmetatable({ buttons = {} }, Row)
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    r.frame = f
    r.title = Kit.Text(f, "strong", "label", "text")
    r.title:SetWordWrap(false)
    r.tag = Kit.Text(f, "strong", "small", "accent")
    r.tag:SetWordWrap(false)
    r.sub = Kit.Text(f, "body", "small", "muted")
    r.sub:SetJustifyV("TOP")
    r.sub:SetHeight(28)
    if r.sub.SetMaxLines then
        r.sub:SetMaxLines(2)
    end
    return r
end

-- Bar: a row of buttons at their natural width.
local Bar = {}
Bar.__index = Bar

function Bar:Set(list)
    local x = 0
    for i = 1, max(#list, #self.buttons) do
        local b = self.buttons[i]
        if i <= #list then
            if not b then
                b = Kit.Button(self.frame)
                self.buttons[i] = b
            end
            b:Configure(list[i])
            b.frame:ClearAllPoints()
            b.frame:SetPoint("LEFT", self.frame, "LEFT", x, 0)
            b.frame:Show()
            x = x + b.frame:GetWidth() + 8
        elseif b then
            b.frame:Hide()
        end
    end
end

function Kit.Bar(parent)
    local b = setmetatable({ buttons = {} }, Bar)
    b.frame = CreateFrame("Frame", nil, parent)
    return b
end

-- Form: a name field, an optional select, confirm and cancel, and one line for an error.
local Form = {}
Form.__index = Form

-- def: title, placeholder, text, okLabel, onOk(text), onCancel, onChange(text), error, select ({ values, current,
-- onPick }). Returns the height of the form at `width`.
function Form:Set(def, width)
    self.def = def
    self.title:SetText(def.title or "")
    self.edit.placeholder:SetText(def.placeholder or "")
    if self.edit:GetText() ~= (def.text or "") then
        self.edit:SetText(def.text or "")
    end
    self.edit.onChange = def.onChange
    self.edit.onEnter = function()
        def.onOk(self.edit:GetText())
    end
    if def.select then
        self.select.frame:Show()
        self.select:Configure(def.select)
    else
        self.select.frame:Hide()
    end
    self.ok:Configure({ label = def.okLabel, primary = true, run = function()
        def.onOk(self.edit:GetText())
    end })
    self.cancel:Configure({ label = L("Abbrechen", "Cancel"), run = def.onCancel })
    self.cancel.frame:ClearAllPoints()
    self.cancel.frame:SetPoint("LEFT", self.ok.frame, "RIGHT", 8, 0)
    local height = 112
    if def.error and def.error ~= "" then
        height = height + self.error:Set(def.error, "danger", width - 28)
    else
        self.error:Set("", "danger", width - 28)
    end
    return height
end

function Kit.Form(parent)
    local f = setmetatable({}, Form)
    local frame = CreateFrame("Frame", nil, parent)
    D.panel(frame, { surface = "raised", shadow = false })
    f.frame = frame
    f.title = Kit.Text(frame, "strong", "label", "text")
    f.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -12)
    f.title:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -14, -12)
    f.title:SetWordWrap(false)
    f.edit = Kit.Edit(frame, 220, "")
    f.edit.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -38)
    f.select = Kit.Select(frame, 170)
    f.select.frame:SetPoint("LEFT", f.edit.frame, "RIGHT", 10, 0)
    f.ok = Kit.Button(frame)
    f.ok.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -74)
    f.cancel = Kit.Button(frame)
    f.error = Kit.Note(frame)
    f.error.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -112)
    f.error.frame:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -14, -112)
    return f
end

-- Table ----------------------------------------------------------------------------------------------------------------------

local Table = {}
Table.__index = Table

local TABLE_ROW_H = 24

local function cellText(cell)
    if type(cell) == "table" then
        return cell[1], cell[2]
    end
    return cell, nil
end

local function tableRow(t, index)
    local row = t.rows[index]
    if row then
        return row
    end
    local f = CreateFrame("Frame", nil, t.frame)
    f:SetPoint("TOPLEFT", t.frame, "TOPLEFT", 0, -(index) * TABLE_ROW_H)
    f:SetPoint("TOPRIGHT", t.frame, "TOPRIGHT", 0, -(index) * TABLE_ROW_H)
    f:SetHeight(TABLE_ROW_H)
    row = { frame = f, cells = {} }
    local right = 12
    local cols = t.columns
    for k = #cols, 1, -1 do
        local head = index == 0
        local fs = Kit.Text(f, head and "strong" or "body", head and "tiny" or "small", head and "muted" or "text",
            cols[k].align or (k == 1 and "LEFT" or "RIGHT"))
        fs:SetWordWrap(false)
        if k == 1 then
            fs:SetPoint("LEFT", f, "LEFT", 12, 0)
            fs:SetPoint("RIGHT", f, "RIGHT", -right, 0)
        else
            fs:SetPoint("RIGHT", f, "RIGHT", -right, 0)
            fs:SetWidth(cols[k].width)
            right = right + cols[k].width + 8
        end
        row.cells[k] = fs
    end
    row.line = D.line(f)
    row.line:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 8, 0)
    row.line:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, 0)
    t.rows[index] = row
    return row
end

-- headers: { "Name", ... }; rows: { { cell, ... } } where a cell is a string or { text, colorKey }.
-- Returns the height of the table.
function Table:Set(headers, rows)
    local head = tableRow(self, 0)
    head.frame:Show()
    for k = 1, #self.columns do
        head.cells[k]:SetText(headers[k] or "")
    end
    for i = 1, #rows do
        local row = tableRow(self, i)
        row.frame:Show()
        for k = 1, #self.columns do
            local text, key = cellText(rows[i][k])
            Kit.SetColor(row.cells[k], key or "text")
            row.cells[k]:SetText(text or "")
        end
    end
    for i = #rows + 1, #self.rows do
        self.rows[i].frame:Hide()
    end
    self.count = #rows
    return (#rows + 1) * TABLE_ROW_H
end

-- columns: { { width, align }, ... }; the first column takes the remaining width.
function Kit.Table(parent, columns)
    local t = setmetatable({ columns = columns, rows = {}, count = 0 }, Table)
    t.frame = CreateFrame("Frame", nil, parent)
    D.panel(t.frame, { surface = "panel", shadow = false })
    return t
end
-- Section ----------------------------------------------------------------------------------------------------------------------

local Section = {}
Section.__index = Section

local function paintSection(s)
    s.icon:SetVertexColor(D.color(s.hot and "accent" or "muted"))
    Kit.SetColor(s.text, s.hot and "text" or "muted")
    local r, g, b = D.color("raised")
    s.hl:SetColorTexture(r, g, b, 0.55)
end

-- Opens or closes the section and tells the page (onToggle(open)); the page lays the content out again.
function Section:SetOpen(open)
    open = open == true
    if open == self.open then
        return
    end
    self.open = open
    D.setIcon(self.icon, open and "down" or "right")
    if self.onToggle then
        self.onToggle(open)
    end
end

-- A collapsible section: a full-width header button with a chevron and the title, closed at first. The page shows or
-- hides the content that belongs to it according to `section.open`.
function Kit.Section(parent, title, onToggle)
    local s = setmetatable({ open = false, onToggle = onToggle }, Section)
    local f = CreateFrame("Button", nil, parent)
    f.zuiFlat = 36
    s.frame = f
    s.hl = f:CreateTexture(nil, "BACKGROUND")
    s.hl:SetAllPoints(f)
    s.hl:Hide()
    s.icon = f:CreateTexture(nil, "OVERLAY")
    D.setIcon(s.icon, "right")
    s.icon:SetSize(14, 14)
    s.icon:SetPoint("LEFT", f, "LEFT", Kit.PAD, 0)
    s.text = Kit.Text(f, "strong", "body", "muted")
    s.text:SetPoint("LEFT", f, "LEFT", Kit.PAD + 22, 0)
    s.text:SetPoint("RIGHT", f, "RIGHT", -Kit.PAD, 0)
    s.text:SetWordWrap(false)
    s.text:SetText(title or "")
    s.line = D.line(f)
    s.line:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", Kit.PAD, 0)
    s.line:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -Kit.PAD, 0)
    f:RegisterForClicks("LeftButtonUp")
    f:SetScript("OnEnter", function()
        s.hot = true
        s.hl:Show()
        paintSection(s)
    end)
    f:SetScript("OnLeave", function()
        s.hot = false
        s.hl:Hide()
        paintSection(s)
    end)
    f:SetScript("OnClick", function()
        s:SetOpen(not s.open)
    end)
    D.register(s, paintSection)
    paintSection(s)
    return s
end
