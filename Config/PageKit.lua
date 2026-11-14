local ADDON, ns = ...

local C, E, D, L, Controls, Config = ns.C, ns.E, ns.D, ns.L, ns.Controls, ns.Config

-- Building blocks of the dashboard and the system pages (profiles, layouts, performance, diagnostics): a
-- scrolling page with a simple vertical flow, pooled rows, buttons, selects, switches, text fields, tables and
-- cards. Everything is drawn with the design system; nothing here creates a frame before a page is first shown.
local Kit = { PAD = 24, ROW_H = 60, BUTTON_H = 28 }
Config.Kit = Kit

local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil

local CONFIRM_SECONDS = 4
local PAD = Kit.PAD

-- Text -----------------------------------------------------------------------------------------------------------

local function paintText(fs)
    Controls.Paint(fs)
end

-- A font string that follows the palette (colorKey) and the theme.
function Kit.Text(parent, role, size, colorKey, justify)
    local fs = D.text(parent, role, size)
    fs:SetJustifyH(justify or "LEFT")
    fs.zuiColor = colorKey or "text"
    Controls.Paint(fs)
    D.register(fs, paintText)
    return fs
end

function Kit.SetColor(fs, key)
    fs.zuiColor = key
    Controls.Paint(fs)
end

-- Numbers with the decimal sign of the language; `signed` adds + for positive values.
function Kit.Num(value, decimals, signed)
    local text = string.format("%" .. (signed and "+" or "") .. "." .. (decimals or 0) .. "f", value)
    if L(",", ".") == "," then
        text = string.gsub(text, "%.", ",")
    end
    return text
end

-- First line of a message, cut to `limit` characters.
function Kit.Short(text, limit)
    text = tostring(text or "")
    text = string.match(text, "^[^\r\n]*") or ""
    limit = limit or 80
    if #text > limit then
        return string.sub(text, 1, limit - 1) .. "…"
    end
    return text
end

-- Rough height of wrapped text; the client wraps by itself, the estimate only sizes the slot.
function Kit.TextHeight(text, width, lineHeight, charWidth)
    local lines = 0
    for line in string.gmatch((text or "") .. "\n", "(.-)\n") do
        local length = #line
        lines = lines + max(1, ceil(length * (charWidth or 6.2) / max(80, width)))
    end
    return max(1, lines) * (lineHeight or 15)
end

-- Pool ---------------------------------------------------------------------------------------------------------------

local Pool = {}
Pool.__index = Pool

-- create(index) returns an object with a `frame`.
function Kit.Pool(create)
    return setmetatable({ items = {}, used = 0, create = create }, Pool)
end

function Pool:Reset()
    for i = 1, #self.items do
        self.items[i].frame:Hide()
    end
    self.used = 0
end

function Pool:Next()
    local n = self.used + 1
    self.used = n
    local item = self.items[n]
    if not item then
        item = self.create(n)
        self.items[n] = item
    end
    item.frame:Show()
    return item
end

-- Flow -----------------------------------------------------------------------------------------------------------------

local Flow = {}
Flow.__index = Flow

function Kit.Flow(scroll)
    return setmetatable({ scroll = scroll, child = scroll.child, y = 0, width = 700, inner = 700 - 2 * PAD }, Flow)
end

function Flow:Begin()
    self.y = 8
    local w = self.scroll.frame:GetWidth()
    if type(w) ~= "number" or w < 200 then
        w = 700
    end
    self.width, self.inner = w, w - 2 * PAD
end

-- One item over the full width.
function Flow:Row(frame, height, inset)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", self.child, "TOPLEFT", PAD + (inset or 0), -self.y)
    frame:SetPoint("TOPRIGHT", self.child, "TOPRIGHT", -PAD, -self.y)
    frame:SetHeight(height)
    self.y = self.y + height
end

-- Items of equal width in as many columns as fit; returns the column width.
function Flow:Cols(items, height, minWidth, gap)
    gap = gap or 12
    local n = #items
    if n == 0 then
        return self.inner
    end
    local cols = max(1, min(n, floor((self.inner + gap) / (minWidth + gap))))
    local cw = floor((self.inner - (cols - 1) * gap) / cols)
    for i = 1, n do
        local col, row = (i - 1) % cols, floor((i - 1) / cols)
        local f = items[i]
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", self.child, "TOPLEFT", PAD + col * (cw + gap), -(self.y + row * (height + gap)))
        f:SetSize(cw, height)
    end
    local rows = ceil(n / cols)
    self.y = self.y + rows * height + (rows - 1) * gap
    return cw
end

function Flow:Gap(n)
    self.y = self.y + n
end

function Flow:End()
    self.scroll:SetContentHeight(self.y + PAD)
end

-- Button -----------------------------------------------------------------------------------------------------------------

local Button = {}
Button.__index = Button

local function paintButton(b)
    local def, f = b.def or {}, b.frame
    local panel = f.zuiPanel
    local primary = def.primary == true and b.enabled
    local key = "text"
    if b.confirming then
        key = "danger"
    elseif not b.enabled then
        key = "muted"
    elseif primary then
        key = "bg"
    elseif def.danger then
        key = "danger"
    end
    Kit.SetColor(b.text, key)
    panel.fa = nil
    if primary then
        local r, g, bl = D.color("accent")
        panel:SetColor(r, g, bl, 1)
    else
        panel:SetColor(nil)
    end
    if b.confirming then
        panel:SetBorderColor(D.color("danger"))
    elseif b.hot and b.enabled and not primary then
        panel:SetBorderColor(D.color("lineStrong"))
    else
        panel:SetBorderColor(nil)
    end
    f:SetAlpha(b.enabled and 1 or 0.5)
end

-- def: label, run, enabled (default true), primary, danger, confirm (second-click label), width.
function Button:Configure(def)
    self.def = def
    self.token = (self.token or 0) + 1
    self.confirming = false
    self.enabled = def.enabled ~= false
    self.text:SetText(def.label or "")
    local wide = self.text:GetStringWidth() or 0
    if def.confirm then
        self.text:SetText(def.confirm)
        wide = max(wide, self.text:GetStringWidth() or 0)
        self.text:SetText(def.label or "")
    end
    self.frame:SetSize(def.width or max(72, floor(wide + 28)), Kit.BUTTON_H)
    self.frame:SetEnabled(self.enabled)
    paintButton(self)
end

function Kit.Button(parent)
    local b = setmetatable({ enabled = true }, Button)
    local f = CreateFrame("Button", nil, parent)
    f:SetSize(100, Kit.BUTTON_H)
    Controls.Field(f)
    b.frame = f
    b.text = Kit.Text(f, "strong", "body", "text", "CENTER")
    b.text:SetPoint("LEFT", f, "LEFT", 8, 0)
    b.text:SetPoint("RIGHT", f, "RIGHT", -8, 0)
    b.text:SetWordWrap(false)
    f:SetScript("OnEnter", function()
        b.hot = true
        paintButton(b)
    end)
    f:SetScript("OnLeave", function()
        b.hot = false
        paintButton(b)
    end)
    f:SetScript("OnClick", function()
        local def = b.def
        if not def or not b.enabled then
            return
        end
        if def.confirm and not b.confirming then
            b.confirming = true
            b.token = (b.token or 0) + 1
            local token = b.token
            b.text:SetText(def.confirm)
            paintButton(b)
            C_Timer.After(CONFIRM_SECONDS, function()
                if b.token == token and b.confirming and b.def == def then
                    b.confirming = false
                    b.text:SetText(def.label or "")
                    paintButton(b)
                end
            end)
            return
        end
        b.token = (b.token or 0) + 1
        b.confirming = false
        b.text:SetText(def.label or "")
        paintButton(b)
        if def.run then
            def.run()
        end
    end)
    D.register(b, paintButton)
    return b
end

-- Select ------------------------------------------------------------------------------------------------------------------

local SelectBox = {}
SelectBox.__index = SelectBox

local function labelOf(values, current)
    for i = 1, #values do
        if Controls.Same(values[i][1], current) then
            return values[i][2]
        end
    end
    return tostring(current)
end

-- def: values ({ { value, label, hint } }), current, onPick(value), enabled.
function SelectBox:Configure(def)
    self.def = def
    self.enabled = def.enabled ~= false
    self.text:SetText(labelOf(def.values or {}, def.current))
    self.frame:SetEnabled(self.enabled)
    self.frame:SetAlpha(self.enabled and 1 or 0.5)
end

function SelectBox:SetWidth(width)
    self.width = width
    self.frame:SetWidth(width)
end

function Kit.Select(parent, width)
    local s = setmetatable({ width = width }, SelectBox)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, 26)
    Controls.Field(btn)
    s.frame, s.input = btn, btn
    s.text = Kit.Text(btn, "body", "body", "text")
    s.text:SetPoint("LEFT", btn, "LEFT", 10, 0)
    s.text:SetPoint("RIGHT", btn, "RIGHT", -26, 0)
    s.text:SetWordWrap(false)
    s.chevron = Controls.Icon(btn, "down", 14, "muted")
    s.chevron:SetPoint("RIGHT", btn, "RIGHT", -8, 0)
    btn:SetScript("OnEnter", function()
        Controls.StyleField(btn, "hover")
    end)
    btn:SetScript("OnLeave", function()
        Controls.StyleField(btn, Controls.Popup.owner == s and "focus" or nil)
    end)
    btn:SetScript("OnClick", function()
        local def = s.def
        if not def or not s.enabled then
            return
        end
        if Controls.Popup.owner == s then
            Controls.Popup.Close()
            return
        end
        Controls.Popup.Open(s, btn, def.values or {}, def.current, function(value)
            if def.onPick then
                def.onPick(value)
            end
        end, s.width)
        Controls.StyleField(btn, "focus")
    end)
    D.register(s, function()
        s.chevron:SetVertexColor(D.color("muted"))
    end)
    return s
end

-- Switch -------------------------------------------------------------------------------------------------------------------

local Switch = {}
Switch.__index = Switch

local SW_W, SW_H, KNOB, KNOB_GAP = 44, 24, 18, 3

local function paintSwitch(t)
    if t.on == nil then
        return
    end
    t.knob:ClearAllPoints()
    t.knob:SetPoint("LEFT", t.frame, "LEFT", t.on and (SW_W - KNOB - KNOB_GAP) or KNOB_GAP, 0)
    if t.on then
        local r, g, b = D.color("accent")
        t.track:SetColor(r, g, b, 1)
        t.trackBorder:SetColor(r, g, b, 1)
        t.knobSlice:SetColor(D.color("bg"))
    else
        t.track:SetColor(D.color("raised"))
        t.trackBorder:SetColor(D.color("lineStrong"))
        t.knobSlice:SetColor(D.color("muted"))
    end
    t.frame:SetAlpha(t.enabled and 1 or 0.5)
end

-- def: on, onChange(value), enabled.
function Switch:Configure(def)
    self.def = def
    self.on = def.on == true
    self.enabled = def.enabled ~= false
    self.frame:SetEnabled(self.enabled)
    paintSwitch(self)
end

function Kit.Switch(parent)
    local t = setmetatable({ enabled = true }, Switch)
    local f = CreateFrame("Button", nil, parent)
    f:SetSize(SW_W, SW_H)
    t.frame = f
    t.trackBorder = D.Slice(f, "ARTWORK", 0)
    t.trackBorder:Configure(D.tex.RoundBorder6, 12, 32, 0)
    t.track = D.Slice(f, "ARTWORK", -1)
    t.track:Configure(D.tex.Round6, 12, 32, 0)
    t.knob = CreateFrame("Frame", nil, f)
    t.knob:SetSize(KNOB, KNOB)
    t.knobSlice = D.Slice(t.knob, "OVERLAY", 0)
    t.knobSlice:Configure(D.tex.Round3, 8, 32, 0)
    f:RegisterForClicks("LeftButtonUp")
    f:SetScript("OnClick", function()
        local def = t.def
        if def and t.enabled and def.onChange then
            def.onChange(not t.on)
        end
    end)
    D.register(t, paintSwitch)
    return t
end

-- Single-line text field -----------------------------------------------------------------------------------------------

local Edit = {}
Edit.__index = Edit

function Edit:GetText()
    return self.edit:GetText()
end

function Edit:SetText(text)
    self.edit:SetText(text or "")
    self.placeholder:SetShown((text or "") == "")
end

function Kit.Edit(parent, width, placeholderText)
    local e = setmetatable({}, Edit)
    local eb = CreateFrame("EditBox", nil, parent)
    eb:SetSize(width, 26)
    eb:SetAutoFocus(false)
    eb:SetTextInsets(8, 8, 0, 0)
    D.font(eb, "body", "body")
    eb:SetTextColor(D.color("text"))
    Controls.Field(eb)
    e.frame, e.edit = eb, eb
    e.placeholder = Kit.Text(eb, "body", "body", "muted")
    e.placeholder:SetPoint("LEFT", eb, "LEFT", 8, 0)
    e.placeholder:SetPoint("RIGHT", eb, "RIGHT", -8, 0)
    e.placeholder:SetWordWrap(false)
    e.placeholder:SetText(placeholderText or "")
    eb:SetScript("OnEnter", function()
        if not eb:HasFocus() then
            Controls.StyleField(eb, "hover")
        end
    end)
    eb:SetScript("OnLeave", function()
        if not eb:HasFocus() then
            Controls.StyleField(eb, nil)
        end
    end)
    eb:SetScript("OnEditFocusGained", function()
        Controls.StyleField(eb, "focus")
    end)
    eb:SetScript("OnEditFocusLost", function()
        Controls.StyleField(eb, nil)
    end)
    eb:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        if e.onEnter then
            e.onEnter()
        end
    end)
    eb:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    eb:SetScript("OnTextChanged", function(self, userInput)
        e.placeholder:SetShown(self:GetText() == "")
        if userInput and e.onChange then
            e.onChange(self:GetText())
        end
    end)
    D.register(e, function()
        eb:SetTextColor(D.color("text"))
    end)
    return e
end

-- Multi-line text area ---------------------------------------------------------------------------------------------------

local Area = {}
Area.__index = Area

function Area:GetText()
    return self.edit:GetText()
end

function Area:SetText(text)
    self.value = text or ""
    self.edit:SetText(self.value)
    self.scroll:SetVerticalScroll(0)
end

function Area:Fit(width)
    self.edit:SetWidth(max(60, width - 22))
end

-- opts.readOnly: typing is undone and the whole text is selected on focus and click, so Ctrl+C copies it.
function Kit.TextArea(parent, opts)
    opts = opts or {}
    local a = setmetatable({ value = "", readOnly = opts.readOnly == true }, Area)
    local box = CreateFrame("Frame", nil, parent)
    Controls.Field(box)
    local scroll = CreateFrame("ScrollFrame", nil, box)
    scroll:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -6)
    scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -8, 6)
    scroll:EnableMouse(true)
    scroll:EnableMouseWheel(true)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetMaxLetters(0)
    edit:SetSize(300, 1)
    edit:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)
    D.font(edit, "body", "small")
    edit:SetTextColor(D.color(a.readOnly and "muted" or "text"))
    scroll:SetScrollChild(edit)
    a.frame, a.scroll, a.edit = box, scroll, edit
    scroll:SetScript("OnMouseDown", function()
        edit:SetFocus()
    end)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local range = self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(max(0, min(range, self:GetVerticalScroll() - delta * 24)))
    end)
    scroll:SetScript("OnSizeChanged", function(_, width)
        if type(width) == "number" and width > 40 then
            edit:SetWidth(width)
        end
    end)
    edit:SetScript("OnTextChanged", function(self, userInput)
        if a.readOnly and userInput and self:GetText() ~= a.value then
            self:SetText(a.value)
            self:HighlightText()
            return
        end
        scroll:UpdateScrollChildRect()
        if userInput and a.onChange then
            a.onChange(self:GetText())
        end
    end)
    edit:SetScript("OnCursorChanged", function(_, _, y, _, h)
        if type(y) ~= "number" or type(h) ~= "number" then
            return
        end
        local top, view = -y, scroll:GetHeight()
        local at = scroll:GetVerticalScroll()
        if top < at then
            scroll:SetVerticalScroll(max(0, top))
        elseif top + h > at + view then
            scroll:SetVerticalScroll(top + h - view)
        end
    end)
    edit:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
    end)
    edit:SetScript("OnEditFocusGained", function(self)
        Controls.StyleField(box, "focus")
        if a.readOnly then
            self:HighlightText()
        end
    end)
    edit:SetScript("OnEditFocusLost", function()
        Controls.StyleField(box, nil)
    end)
    edit:SetScript("OnMouseUp", function(self)
        if a.readOnly then
            self:HighlightText()
        end
    end)
    D.register(a, function()
        edit:SetTextColor(D.color(a.readOnly and "muted" or "text"))
    end)
    return a
end

-- Header, note, card ---------------------------------------------------------------------------------------------------------

local Header = {}
Header.__index = Header

function Header:Set(text)
    self.title:SetText(text or "")
end

function Kit.Header(parent)
    local h = setmetatable({}, Header)
    local f = CreateFrame("Frame", nil, parent)
    h.frame = f
    h.mark = f:CreateTexture(nil, "ARTWORK")
    h.mark:SetSize(ns.Pixel.px(2), 12)
    h.mark:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 9)
    h.title = Kit.Text(f, "strong", "body", "text")
    h.title:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 8, 8)
    h.title:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 8)
    h.line = D.line(f)
    h.line:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    h.line:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    local function paint()
        h.mark:SetColorTexture(D.color("accent"))
    end
    paint()
    D.register(h, paint)
    return h
end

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

-- List row: title, optional tag, one or two lines of explanation and buttons, a select or a switch at the right.
local Row = {}
Row.__index = Row

-- def: title, tag, tagColor, sub, subColor, current (accent border), buttons ({ Button defs }),
-- select ({ values, current, onPick, enabled, width }), switch ({ on, onChange, enabled }).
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
    if def.select then
        self.select = self.select or Kit.Select(f, 180)
        local width = def.select.width or 180
        self.select:SetWidth(width)
        self.select.frame:ClearAllPoints()
        self.select.frame:SetPoint("RIGHT", f, "RIGHT", -14, 0)
        self.select:Configure(def.select)
        self.select.frame:Show()
        used = width + 22
    elseif self.select then
        self.select.frame:Hide()
    end
    if def.switch then
        self.switch = self.switch or Kit.Switch(f)
        self.switch.frame:ClearAllPoints()
        self.switch.frame:SetPoint("RIGHT", f, "RIGHT", -14, 0)
        self.switch:Configure(def.switch)
        self.switch.frame:Show()
        used = SW_W + 22
    elseif self.switch then
        self.switch.frame:Hide()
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

-- Editor ---------------------------------------------------------------------------------------------------------------------

-- Whether the layout editor can be opened now, and a plain sentence when it cannot.
function Kit.EditorState()
    local editor = ns.Editor
    if not (editor and type(editor.Open) == "function") then
        return false, L("Der Layout-Editor ist noch nicht verfügbar.", "The layout editor is not available yet.")
    end
    if C.inCombat() then
        return false, L("Im Kampf lässt sich der Layout-Editor nicht öffnen.",
            "The layout editor cannot be opened in combat.")
    end
    return true
end

function Kit.OpenEditor()
    if not Kit.EditorState() then
        return false
    end
    Config.Close()
    ns.Editor.Open()
    return true
end

-- Page ---------------------------------------------------------------------------------------------------------------------------

local Page = {}
Page.__index = Page

-- Subscribes while the page is visible; Page:OnHide removes everything again.
function Page:Listen(events, fn)
    local handler = function(_, ...)
        if self.shown then
            fn(...)
        end
    end
    for i = 1, #events do
        E.On(events[i], handler, self.owner)
    end
end

function Page:OnShow()
    self.shown = true
    if self.onShow then
        self.onShow(self)
    end
end

function Page:OnHide()
    self.shown = false
    E.OffAll(self.owner)
    if self.tickerKey then
        E.Cancel(self.tickerKey)
    end
    Controls.CloseAll()
    if self.onHide then
        self.onHide(self)
    end
end

function Page:Refresh()
    self.refreshCount = self.refreshCount + 1
    self.flow:Begin()
    self.build(self)
    self.flow:End()
end

-- A scrolling page below `content`. build(page) lays the page out (called by Refresh); every ticker key is
-- stored in page.tickerKey and the subscriptions made with page:Listen are removed in OnHide.
function Kit.Page(id, content, build)
    local p = setmetatable({ id = id, owner = "config.page." .. id, refreshCount = 0, build = build, shown = false },
        Page)
    p.content = content
    p.scroll = Config.NewScroll(content)
    p.scroll.frame:SetAllPoints(content)
    p.flow = Kit.Flow(p.scroll)
    content:SetScript("OnSizeChanged", function()
        if p.shown and content:IsVisible() then
            p:Refresh()
        end
    end)
    return p
end

-- Plain sentences the pages share ---------------------------------------------------------------------------------------

function Kit.SituationName(situation)
    if situation == "raid" then
        return L("Raid", "Raid")
    elseif situation == "party" then
        return L("Gruppe", "Group")
    elseif situation == "pvp" then
        return "PvP"
    end
    return L("Solo", "Solo")
end

function Kit.RoleName(role)
    if role == "TANK" then
        return L("Tank", "Tank")
    elseif role == "HEALER" then
        return L("Heiler", "Healer")
    end
    return L("Schaden", "Damage")
end

-- Page id of the settings page that belongs to a module, or nil.
function Kit.ModulePage(moduleId)
    local roots = ns.Schema.Pages()
    local function walk(page)
        if page.module == moduleId and ns.Schema.IsVisible(page.id) then
            return page.id
        end
        for i = 1, #page.children do
            local found = walk(page.children[i])
            if found then
                return found
            end
        end
    end
    for i = 1, #roots do
        local found = walk(roots[i])
        if found then
            return found
        end
    end
end
