local ADDON, ns = ...

local D, L, Config, Controls = ns.D, ns.L, ns.Config, ns.Controls
local Kit = Config.Kit

-- What only system pages have: stat cards, list rows, button bars, forms and tables. These are cards with a border
-- (readouts, list entries, tables); a single setting is never one, see Kit.Setting in PageKitInputs.lua.

local max, min, floor = math.max, math.min, math.floor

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

-- List row --------------------------------------------------------------------------------------------------------------------
--
-- One entry of a list on a system page (profiles, rules, layouts, the dashboard): a title, an optional status, an optional
-- explanation and actions at the right. The row measures its texts with their own fonts and tells the page the height it needs,
-- so no entry draws into the next one.
--
--   local row = Kit.ListRow(parent)          -- usually from a Kit.Pool
--   row:Set(def)                             -- returns the height at the row's current width (or Set(def, width))
--   flow:Row(row.frame, Kit.ROW_H)           -- the flow asks the row for its height at its real width (frame.zuiFit)
--
-- def: title, status (alias tag), statusColor (alias tagColor, default "accent"), subtitle (alias sub), subColor (default
--      "muted"), current (accent border), actions (alias buttons) = { action, ... }.
-- action: text (alias label), run, enabled (default true), primary (accent look), danger, confirm (second-click label, the
--      pattern of Kit.Button), rare, width.
-- The actions stand at the right in their order; `danger` ones last, DANGER_GAP apart from the others. When the text would get
-- less than its fair share of the row, all `rare` actions (not danger, no confirm) move into the menu "More" (shared list popup);
-- the others always stay visible. When even then the text has too little room, the actions take their own line(s) under it.
-- The title wraps to two lines, the status stands beside it or under it; what is still cut shows its full text as a tooltip over
-- the title. The explanation wraps as far as it needs. Measured again on every Set and every layout pass of the page (window
-- size, font change), never per frame; a reused row is reset completely.
local Row = {}
Row.__index = Row

local ROW_PAD, ROW_TOP, ROW_BOTTOM, ROW_LINE_GAP, STATUS_GAP = 14, 11, 9, 5, 2
local BTN_GAP, DANGER_GAP, TEXT_GAP, ACTION_LINE_GAP = 8, 16, 12, 8
local TEXT_SHARE, TEXT_FAIR, TEXT_MIN = 0.4, 220, 140 -- fair share of the text (part of the row, at least px); below MIN: own line
local MENU_ICON = 12
Kit.ROW_TEXT_MIN = TEXT_MIN

local function textWidth(fs)
    local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
    return type(w) == "number" and w or 0
end

-- Widths of single words, of a space and the height of a line, kept per font string until its font changes. The text of the
-- font string is put back afterwards.
local function wordCache(fs)
    local file, size = fs:GetFont()
    local cache = fs.zuiWords
    if not cache or cache.file ~= file or cache.size ~= size then
        cache = { file = file, size = size, words = {} }
        local keep = fs:GetText()
        fs:SetText("x x")
        local spaced = textWidth(fs)
        fs:SetText("xx")
        cache.space = max(0, spaced - textWidth(fs))
        fs:SetText("Xg")
        local h = fs:GetStringHeight()
        cache.lineH = max(type(h) == "number" and h or 0, math.ceil((tonumber(size) or 12) * 1.2))
        fs:SetText(keep)
        fs.zuiWords = cache
    end
    return cache
end

local function wordWidth(fs, cache, word)
    local w = cache.words[word]
    if not w then
        fs:SetText(word)
        w = textWidth(fs)
        cache.words[word] = w
    end
    return w
end

-- The lines `text` takes in `room` when the client wraps it at spaces (a word wider than the room is broken), and the width of
-- the widest line. Leaves the text of `fs` as it was.
function Kit.WrapLines(fs, text, room)
    if text == nil or text == "" then
        return 0, 0
    end
    local cache = wordCache(fs)
    local keep = fs:GetText()
    local lines, widest = 0, 0
    room = max(1, room - 1) -- the client wraps a little before the sum of the words
    for para in string.gmatch(text .. "\n", "(.-)\n") do
        local lineW = 0
        lines = lines + 1
        for word in string.gmatch(para, "%S+") do
            local w = wordWidth(fs, cache, word)
            if lineW > 0 and lineW + cache.space + w > room then
                widest = max(widest, lineW)
                lines, lineW = lines + 1, w
            else
                lineW = lineW + (lineW > 0 and cache.space or 0) + w
            end
            if lineW > room then -- one word wider than the line
                local extra = math.ceil(lineW / room) - 1
                lines, lineW, widest = lines + extra, lineW - extra * room, room
            end
        end
        widest = max(widest, lineW)
    end
    fs:SetText(keep)
    return lines, min(widest, room + 1)
end
local wrapLines = Kit.WrapLines

-- The height of one line of the font string (at least 1.2 times its font size).
function Kit.LineHeight(fs)
    return wordCache(fs).lineH
end

-- Puts `text` into the font string: `lines` lines, at most `most` (then cut with an ellipsis), `room` wide, its top at `y`.
-- Returns the height it takes and whether it is cut.
local function placeText(f, fs, text, x, y, room, lines, most)
    local shown = max(1, min(lines, most or lines))
    local lineH = wordCache(fs).lineH
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", f, "TOPLEFT", x, -y)
    fs:SetWidth(max(1, room))
    fs:SetHeight(shown * lineH)
    fs:SetWordWrap(shown > 1)
    if fs.SetMaxLines then
        fs:SetMaxLines(shown)
    end
    fs:SetText(text or "")
    fs:Show()
    return shown * lineH, lines > shown
end

local function hideTip()
    local tip = _G.GameTooltip
    if tip and tip.Hide then
        tip:Hide()
    end
end

local function showTip(owner, text, anchor)
    local tip = _G.GameTooltip
    if tip and text and tip.SetOwner and tip.SetText then
        tip:SetOwner(owner, anchor or "ANCHOR_TOPLEFT")
        tip:SetText(text, 1, 1, 1, 1, true)
        tip:Show()
    end
end

-- An action in the shape of Kit.Button (`text` is the short form of `label`).
local function buttonDef(a)
    if a.label ~= nil or a.text == nil then
        return a
    end
    return { label = a.text, run = a.run, enabled = a.enabled, primary = a.primary, danger = a.danger, confirm = a.confirm,
        rare = a.rare, width = a.width }
end

local function canFold(a)
    return a.rare == true and not a.danger and not a.confirm
end

-- The menu button: "More" with a chevron; its list holds the folded actions that can run now.
local function menuButton(r)
    if r.menu then
        return r.menu
    end
    local b = Kit.Button(r.frame)
    b.chevron = Controls.Icon(b.frame, "down", MENU_ICON, "muted")
    b.chevron:SetPoint("RIGHT", b.frame, "RIGHT", -8, 0)
    b.text:ClearAllPoints()
    b.text:SetPoint("LEFT", b.frame, "LEFT", 8, 0)
    b.text:SetPoint("RIGHT", b.frame, "RIGHT", -(10 + MENU_ICON), 0)
    b.frame:HookScript("OnEnter", function(self)
        showTip(self, r.menuTip, "ANCHOR_TOP")
    end)
    b.frame:HookScript("OnLeave", hideTip)
    r.menuOwner = {} -- the owner of the shared list popup while it shows the menu of this row
    r.menu = b
    return b
end

function Row:OpenMenu()
    local Popup = Controls.Popup
    if not Popup or not self.menu then
        return false
    end
    if Popup.owner == self.menuOwner then
        Popup.Close()
        return false
    end
    local values, folded = {}, self.folded or {}
    for i = 1, #folded do
        if folded[i].enabled ~= false then
            values[#values + 1] = { i, folded[i].label or "" }
        end
    end
    if #values == 0 then
        return false
    end
    hideTip()
    Popup.Open(self.menuOwner, self.menu.frame, values, nil, function(i)
        local a = self.folded and self.folded[i]
        if a and a.enabled ~= false and a.run then
            a.run()
        end
    end, max(160, self.menu.frame:GetWidth() or 0))
    return true
end

-- The labels of the actions as the player finds them: the visible buttons, then those in the menu.
function Row:ActionLabels()
    local out = {}
    for i = 1, #self.buttons do
        local b = self.buttons[i]
        if b.frame:IsShown() then
            out[#out + 1] = b.text:GetText()
        end
    end
    for i = 1, #(self.folded or {}) do
        out[#out + 1] = self.folded[i].label
    end
    return out
end

-- The layout at `width`; returns the height the row needs. Set calls it, and the flow once the width is known (frame.zuiFit).
function Row:Fit(width)
    local def, f = self.def, self.frame
    if not def then
        return Kit.ROW_H
    end
    if type(width) ~= "number" or width < 80 then
        width = f:GetWidth()
        if type(width) ~= "number" or width < 80 then
            width = 600
        end
    end
    if Controls.Popup and self.menuOwner and Controls.Popup.owner == self.menuOwner then
        Controls.Popup.Close()
    end
    -- the actions in their order, danger ones last
    local list, ordered = def.actions or def.buttons or {}, {}
    for pass = 1, 2 do
        for i = 1, #list do
            if (list[i].danger == true) == (pass == 2) then
                ordered[#ordered + 1] = buttonDef(list[i])
            end
        end
    end
    for i = 1, max(#ordered, #self.buttons) do
        local b = self.buttons[i]
        if i <= #ordered then
            if not b then
                b = Kit.Button(f)
                self.buttons[i] = b
            end
            b:Configure(ordered[i])
        end
        if b then
            b.frame:Hide()
        end
    end
    local menu, menuW = self.menu, 0
    local folded = {}
    -- the visible sequence: plain actions, the menu, the danger actions; DANGER_GAP before the first danger one
    local function sequence()
        local seq = {}
        for i = 1, #ordered do
            if not ordered[i].danger and not folded[i] then
                seq[#seq + 1] = { frame = self.buttons[i].frame, w = self.buttons[i].frame:GetWidth() }
            end
        end
        if menuW > 0 then
            seq[#seq + 1] = { frame = menu.frame, w = menuW }
        end
        for i = 1, #ordered do
            if ordered[i].danger then
                seq[#seq + 1] = { frame = self.buttons[i].frame, w = self.buttons[i].frame:GetWidth(), danger = true }
            end
        end
        local sum = 0
        for k = 1, #seq do
            local item = seq[k]
            item.gap = k == 1 and 0 or ((item.danger and not seq[k - 1].danger) and DANGER_GAP or BTN_GAP)
            sum = sum + item.gap + item.w
        end
        return seq, sum
    end
    local inner = width - 2 * ROW_PAD
    local fair = max(TEXT_FAIR, floor(width * TEXT_SHARE))
    local seq, used = sequence()
    local room = #seq > 0 and (inner - used - TEXT_GAP) or inner
    -- the rare actions go together (one place to look for them), and only when the text needs the room
    if room < fair then
        for i = 1, #ordered do
            if canFold(ordered[i]) then
                folded[i] = true
            end
        end
        if next(folded) then
            menu = menuButton(self)
            menu:Configure({ label = L("Mehr", "More"), run = function()
                self:OpenMenu()
            end })
            menuW = menu.frame:GetWidth() + MENU_ICON + 2
            menu.frame:SetWidth(menuW)
            seq, used = sequence()
            room = inner - used - TEXT_GAP
        end
    end
    local foldedList = {}
    for i = 1, #ordered do
        if folded[i] then
            foldedList[#foldedList + 1] = ordered[i]
        end
    end
    self.folded = foldedList
    local stacked = #seq > 0 and room < TEXT_MIN
    if stacked then
        room = inner
    end

    -- the texts
    local title, status, sub = def.title or "", def.status or def.tag, def.subtitle or def.sub
    status = status ~= "" and status or nil
    sub = sub ~= "" and sub or nil
    Kit.SetColor(self.tag, def.statusColor or def.tagColor or "accent")
    Kit.SetColor(self.sub, def.subColor or "muted")
    local titleLines, titleW = wrapLines(self.title, title, room)
    titleLines = max(1, titleLines)
    local statusInline, statusLines = false, 0
    if status then
        self.tag:SetText(status)
        statusInline = titleLines == 1 and titleW + 10 + textWidth(self.tag) <= room
        statusLines = statusInline and 1 or wrapLines(self.tag, status, room)
    end
    local subLines = sub and wrapLines(self.sub, sub, room) or 0
    local textH = min(titleLines, 2) * wordCache(self.title).lineH
    if status and not statusInline then
        textH = textH + STATUS_GAP + min(statusLines, 2) * wordCache(self.tag).lineH
    end
    if sub then
        textH = textH + ROW_LINE_GAP + subLines * wordCache(self.sub).lineH
    end

    -- the actions on their own line(s) under the text when the text keeps too little room beside them
    local actionLines = 0
    if stacked then
        local x = 0
        actionLines = 1
        for k = 1, #seq do
            local item = seq[k]
            if x > 0 and x + item.gap + item.w > inner then
                actionLines, x = actionLines + 1, 0
            end
            item.line, item.x = actionLines, x > 0 and (x + item.gap) or 0
            x = item.x + item.w
        end
    end
    local actionsH = actionLines > 0 and (actionLines * Kit.BUTTON_H + (actionLines - 1) * ACTION_LINE_GAP) or 0
    local height, top
    if stacked then
        height = ROW_TOP + textH + ACTION_LINE_GAP + actionsH + ROW_BOTTOM
        top = ROW_TOP
    else
        height = max(Kit.ROW_H, ROW_TOP + textH + ROW_BOTTOM)
        top = max(ROW_TOP, floor((height - textH) / 2)) -- a short entry: the text in the middle, beside the buttons
    end

    local h, cut = placeText(f, self.title, title, ROW_PAD, top, room, titleLines, 2)
    local y = top + h
    if status and statusInline then
        local tag = self.tag
        tag:ClearAllPoints()
        tag:SetPoint("LEFT", self.title, "LEFT", titleW + 10, 0)
        tag:SetWidth(max(1, room - titleW - 10))
        tag:SetHeight(wordCache(tag).lineH)
        tag:SetWordWrap(false)
        if tag.SetMaxLines then
            tag:SetMaxLines(1)
        end
        tag:SetText(status)
        tag:Show()
    elseif status then
        local sh, scut = placeText(f, self.tag, status, ROW_PAD, y + STATUS_GAP, room, statusLines, 2)
        y, cut = y + STATUS_GAP + sh, cut or scut
    else
        self.tag:SetText("")
        self.tag:Hide()
    end
    if sub then
        placeText(f, self.sub, sub, ROW_PAD, y + ROW_LINE_GAP, room, subLines)
    else
        self.sub:SetText("")
        self.sub:Hide()
    end

    -- the actions: at the right edge, vertically centred, or on their lines under the text
    if stacked then
        local lineTop = top + textH + ACTION_LINE_GAP
        for k = 1, #seq do
            local item = seq[k]
            item.frame:ClearAllPoints()
            item.frame:SetPoint("TOPLEFT", f, "TOPLEFT", ROW_PAD + item.x,
                -(lineTop + (item.line - 1) * (Kit.BUTTON_H + ACTION_LINE_GAP)))
            item.frame:Show()
        end
    else
        local x = ROW_PAD
        for k = #seq, 1, -1 do
            local item = seq[k]
            item.frame:ClearAllPoints()
            item.frame:SetPoint("RIGHT", f, "RIGHT", -x, 0)
            item.frame:Show()
            x = x + item.w + item.gap
        end
    end
    if menu then
        menu.frame:SetShown(menuW > 0)
        if menuW > 0 then
            local names, any = {}, false
            for i = 1, #foldedList do
                names[#names + 1] = foldedList[i].label or ""
                any = any or foldedList[i].enabled ~= false
            end
            menu.enabled = any
            menu.frame:SetEnabled(any)
            Controls.Button.Paint(menu)
            menu.chevron:SetAlpha(any and 1 or 0.5)
            self.menuTip = table.concat(names, ", ")
        end
    end

    -- what is cut shows its full text over the title
    if cut then
        self.tipText = status and (title .. "\n" .. status) or title
        self.hit:ClearAllPoints()
        self.hit:SetPoint("TOPLEFT", f, "TOPLEFT", ROW_PAD, -top)
        self.hit:SetSize(max(1, room), max(1, y - top))
        self.hit:Show()
    else
        self.tipText = nil
        self.hit:Hide()
    end
    self.width, self.room, self.stacked, self.height = width, room, stacked, height
    return height
end

function Row:Set(def, width)
    self.def = def
    if def.current then
        self.frame.zuiPanel:SetBorderColor(D.color("accent"))
    else
        self.frame.zuiPanel:SetBorderColor(nil)
    end
    return self:Fit(width)
end

function Kit.ListRow(parent)
    local r = setmetatable({ buttons = {} }, Row)
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    r.frame = f
    r.title = Kit.Text(f, "strong", "label", "text")
    r.title:SetJustifyV("TOP")
    r.title:SetWordWrap(false)
    r.tag = Kit.Text(f, "strong", "small", "accent")
    r.tag:SetJustifyV("TOP")
    r.tag:SetWordWrap(false)
    r.sub = Kit.Text(f, "body", "small", "muted")
    r.sub:SetJustifyV("TOP")
    -- over the title while something of it is cut: the full text as a tooltip
    r.hit = CreateFrame("Frame", nil, f)
    r.hit:EnableMouse(true)
    r.hit:SetScript("OnEnter", function(self)
        showTip(self, r.tipText)
    end)
    r.hit:SetScript("OnLeave", hideTip)
    r.hit:Hide()
    f.zuiFit = function(width)
        return r:Fit(width)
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
