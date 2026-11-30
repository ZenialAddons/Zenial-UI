local ADDON, ns = ...

local D, L, Config, Controls = ns.D, ns.L, ns.Config, ns.Controls
local Kit = Config.Kit

-- The controls of the system pages. They are the widgets of the schema pages (ControlsWidgets.lua, Controls.Edit,
-- the "header" and the setting rows of Controls); these are thin adapters that give them the callback-driven
-- shape the page code uses. Nothing here draws a switch, select box, text field or button of its own.

local floor, max, min = math.floor, math.max, math.min
local Switch, Select, Button = Controls.Switch, Controls.Select, Controls.Button

-- Button ---------------------------------------------------------------------------------------------------------------------

local KitButton = {}
KitButton.__index = KitButton

-- def: label, run, enabled (default true), primary, danger, confirm (second-click label), width.
function KitButton:Configure(def)
    self.def = def
    self.confirmToken = (self.confirmToken or 0) + 1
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
    Button.Paint(self)
end

function Kit.Button(parent)
    local b = setmetatable({ enabled = true }, KitButton)
    Button.Build(b, parent, function(self)
        return self.def
    end)
    b.frame, b.text = b.input, b.buttonText
    D.register(b, Button.Paint)
    return b
end

-- Select -------------------------------------------------------------------------------------------------------------------

local KitSelect = {}
KitSelect.__index = KitSelect

-- def: values ({ { value, label, hint } }), current, onPick(value), enabled.
function KitSelect:Configure(def)
    self.def = def
    self.enabled = def.enabled ~= false
    self.text:SetText(Select.Label(def.values or {}, def.current))
    self.frame:SetEnabled(self.enabled)
    self.frame:SetAlpha(self.enabled and 1 or 0.5)
end

function KitSelect:SetWidth(width)
    self.width, self.selectWidth = width, width
    self.frame:SetWidth(width)
end

function Kit.Select(parent, width)
    local s = setmetatable({ width = width, selectWidth = width }, KitSelect)
    Select.Build(s, parent, width, function(self)
        local def = self.def
        if not def or not self.enabled then
            return nil
        end
        return def.values or {}, def.current, function(value)
            if def.onPick then
                def.onPick(value)
            end
        end
    end)
    s.frame, s.text = s.input, s.valueText
    D.register(s, Select.Restyle)
    return s
end

-- Switch -------------------------------------------------------------------------------------------------------------------

local KitSwitch = {}
KitSwitch.__index = KitSwitch

-- def: on, onChange(value), enabled.
function KitSwitch:Configure(def)
    self.def = def
    self.enabled = def.enabled ~= false
    self.frame:SetEnabled(self.enabled)
    Switch.Set(self, def.on == true)
    self.frame:SetAlpha(self.enabled and 1 or 0.5)
end

function Kit.Switch(parent)
    local t = setmetatable({ enabled = true }, KitSwitch)
    local f = CreateFrame("Button", nil, parent)
    f:SetSize(Switch.W, Switch.H)
    t.frame = f
    local function click()
        local def = t.def
        if def and t.enabled and def.onChange then
            def.onChange(not t.on)
        end
    end
    Switch.Build(t, f, click)
    t.input:SetAllPoints(f)
    f:RegisterForClicks("LeftButtonUp")
    f:SetScript("OnClick", click)
    D.register(t, Switch.Paint)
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

-- The field of the schema pages (Controls.Edit: size, hover) with a placeholder, Enter and change callbacks.
function Kit.Edit(parent, width, placeholderText)
    local e = setmetatable({}, Edit)
    local eb = Controls.Edit(nil, parent, width)
    e.frame, e.edit = eb, eb
    e.placeholder = Kit.Text(eb, "body", "body", "muted")
    e.placeholder:SetPoint("LEFT", eb, "LEFT", 8, 0)
    e.placeholder:SetPoint("RIGHT", eb, "RIGHT", -8, 0)
    e.placeholder:SetWordWrap(false)
    e.placeholder:SetText(placeholderText or "")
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

-- One setting ----------------------------------------------------------------------------------------------------------------

local Setting = {}
Setting.__index = Setting

-- def: title, sub, and one of select ({ values, current, onPick(value), enabled }) or
-- switch ({ on, onChange(value), enabled }). The row is a settings row of the schema pages (Controls "select" or
-- "toggle"): same height, fonts, insets, control size, hover and keyboard behaviour. The value shown is held here
-- until the page rebuilds the row, so a pick is visible at once.
function Setting:Set(def)
    local spec = def.select or def.switch
    local kind = def.select and "select" or "toggle"
    if self.control and self.kind ~= kind then
        self.control:Release()
        self.control = nil
    end
    if not self.control then
        self.control, self.kind = Controls.Acquire(kind, self.frame), kind
        self.control.frame:SetAllPoints(self.frame)
    end
    local c = self.control
    c.frame:Show()
    local cdef = { type = kind, label = def.title, desc = def.sub }
    if kind == "select" then
        local current = spec.current
        cdef.values = spec.values
        cdef.get = function()
            return current
        end
        cdef.set = function(value)
            current = value
            if spec.onPick then
                spec.onPick(value)
            end
        end
    else
        local on = spec.on == true
        cdef.get = function()
            return on
        end
        cdef.set = function(value)
            on = value
            if spec.onChange then
                spec.onChange(value)
            end
        end
    end
    if spec.enabled == false then
        cdef.disabled = function()
            return true
        end
    end
    -- A list open on this row stays open while the page rebuilds the row (the page refreshes every second): Bind
    -- cancels the control, and cancelling closes the list of its owner.
    local Popup = Controls.Popup
    local keepOpen = kind == "select" and Popup ~= nil and Popup.owner == c
    if keepOpen then
        Popup.owner = nil
    end
    local ok, err = pcall(c.Bind, c, cdef)
    if keepOpen then
        Popup.owner = c
        Controls.StyleField(c.input, "focus")
    end
    if not ok then
        error(err, 0)
    end
    self.frame.zuiFlat = c.height -- a setting without a description is the lower row
    self.title, self.sub = c.label, c.desc
    self.select = kind == "select" and { frame = c.input, text = c.valueText, control = c } or nil
    self.switch = kind == "toggle" and c or nil
end

function Kit.Setting(parent)
    local s = setmetatable({}, Setting)
    s.frame = CreateFrame("Frame", nil, parent)
    s.frame.zuiFlat = Kit.ROW_H
    return s
end

-- A section header of the schema pages: accent bar, title, hairline.
function Kit.Header(parent)
    local c = Controls.Acquire("header", parent)
    c.frame:Show()
    c.frame.zuiFlat, c.frame.zuiHeader = Kit.HEADER_H, true
    local h = { frame = c.frame, control = c, title = c.title }
    function h:Set(text)
        c:Bind({ label = text or "" })
    end
    return h
end
