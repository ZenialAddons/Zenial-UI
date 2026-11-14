local ADDON, ns = ...

local C, E, D, DB, L, Anim = ns.C, ns.E, ns.D, ns.DB, ns.L, ns.Anim

-- Own-drawn settings controls (no Blizzard option templates). A control object wraps one pooled row frame:
--   c.frame, c.kind, c.def, c:Bind(def), c:Refresh(), c:Release(), c:Flash()
-- Kinds register their behaviour with Controls.Class; ControlsInput.lua and ControlsPickers.lua add slider,
-- input, select and colour.
local Controls = { classes = {}, free = {}, all = {}, serial = 0, restyleCount = 0, suspended = false, stale = false,
    ROW_H = 60, HEADER_H = 40, TEXT_H = 52, PAD = 12 }
ns.Controls = Controls

local ROW_H, HEADER_H, TEXT_H, PAD = Controls.ROW_H, Controls.HEADER_H, Controls.TEXT_H, Controls.PAD
local RESET_W = 18
local CONFIRM_SECONDS = 4

local Control = {}
Control.__index = Control
Controls.Control = Control

local function px(n)
    return ns.Pixel.px(n)
end

-- Values --------------------------------------------------------------------------------------------------

local function resolve(value)
    if type(value) == "function" then
        local ok, result = pcall(value)
        return ok and result or ""
    end
    return value or ""
end
Controls.Resolve = resolve

function Controls.Read(def)
    if def.get then
        return def.get()
    end
    return DB.Get(def.path)
end

-- A `set` function wins over the path (values that live elsewhere, or a path with side effects).
function Controls.Write(def, value)
    if def.set then
        def.set(value)
    else
        DB.Set(def.path, value)
    end
end

local function isModified(def)
    if def.isDefault then
        return not def.isDefault()
    end
    if def.path then
        return not DB.IsDefault(def.path)
    end
    return false
end

function Controls.Values(def)
    local values = def.values
    if type(values) == "function" then
        values = values()
    end
    return values or {}
end

function Controls.Same(a, b)
    if type(a) == "table" and type(b) == "table" then
        for i = 1, math.max(#a, #b) do
            if a[i] ~= b[i] then
                return false
            end
        end
        return true
    end
    return a == b
end

-- Colours and text ------------------------------------------------------------------------------------------

function Controls.Paint(fs)
    fs:SetTextColor(D.color(fs.zuiColor or "text"))
end

-- A font string that follows the palette (colorKey) and the theme.
function Controls.Text(c, parent, role, size, colorKey)
    local fs = D.text(parent, role, size)
    fs:SetJustifyH("LEFT")
    fs.zuiColor = colorKey or "text"
    Controls.Paint(fs)
    c.texts[#c.texts + 1] = fs
    return fs
end

-- Border of a field box: normal, hover or focus.
function Controls.StyleField(frame, state)
    local panel = frame.zuiPanel
    if not panel then
        return
    end
    if state == "focus" then
        panel:SetBorderColor(D.color("accent"))
    elseif state == "hover" then
        panel:SetBorderColor(D.color("lineStrong"))
    else
        panel:SetBorderColor(nil)
    end
end

function Controls.Field(frame)
    return D.panel(frame, { surface = "raised", shadow = false })
end

function Controls.Icon(parent, name, size, colorKey)
    local t = parent:CreateTexture(nil, "OVERLAY")
    D.setIcon(t, name)
    t:SetSize(size, size)
    t.zuiColor = colorKey or "muted"
    t:SetVertexColor(D.color(t.zuiColor))
    return t
end

-- Classes ----------------------------------------------------------------------------------------------------

-- spec: frameType, height, inputWidth, bare (no label/description/reset), create(c), bind(c), refresh(c),
-- restyle(c), cancel(c)
function Controls.Class(kind, spec)
    Controls.classes[kind] = spec
end

local function hover(c, child)
    child:HookScript("OnEnter", function()
        c.hl:Show()
    end)
    child:HookScript("OnLeave", function()
        c.hl:Hide()
    end)
end
Controls.Hover = hover

local function restyle(c)
    Controls.restyleCount = Controls.restyleCount + 1
    c.stale = false
    local hl = c.hl
    if hl then
        local r, g, b = D.color("raised")
        hl:SetColorTexture(r, g, b, 0.55)
        local ar, ag, ab = D.color("accent")
        c.flash:SetColorTexture(ar, ag, ab, 0.22)
    end
    for i = 1, #c.texts do
        Controls.Paint(c.texts[i])
    end
    if c.resetIcon then
        c.resetIcon:SetVertexColor(D.color("muted"))
    end
    local cls = c.class
    if cls.restyle then
        cls.restyle(c)
    end
    if c.def then
        c:UpdateNote()
    end
end

local function build(kind, parent)
    local cls = Controls.classes[kind]
    assert(cls, "unknown control kind " .. tostring(kind))
    Controls.serial = Controls.serial + 1
    local frame = CreateFrame(cls.frameType or "Frame", nil, parent)
    local c = setmetatable({ frame = frame, kind = kind, class = cls, id = Controls.serial, texts = {},
        key = "zuiCfg" .. Controls.serial }, Control)
    frame:SetHeight(cls.height or ROW_H)
    if not cls.bare then
        frame:EnableMouse(true)
        c.hl = frame:CreateTexture(nil, "BACKGROUND")
        c.hl:SetAllPoints(frame)
        c.hl:Hide()
        c.flash = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
        c.flash:SetAllPoints(frame)
        c.flash:SetAlpha(0)
        c.sep = D.line(frame)
        c.sep:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 0)
        c.sep:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 0)
        frame:SetScript("OnEnter", function()
            c.hl:Show()
        end)
        frame:SetScript("OnLeave", function()
            c.hl:Hide()
        end)
        c.zone = CreateFrame("Frame", nil, frame)
        c.zone:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
        c.zone:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
        c.zone:SetWidth((cls.inputWidth or 0) + RESET_W + 3 * PAD)
        c.note = Controls.Text(c, frame, "body", "small", "warning")
        c.note:SetJustifyH("RIGHT")
        c.note:SetPoint("TOPRIGHT", c.zone, "TOPLEFT", 0, -PAD)
        c.label = Controls.Text(c, frame, "strong", "label", "text")
        c.label:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -PAD + 1)
        c.label:SetPoint("TOPRIGHT", c.note, "TOPLEFT", -8, 0)
        c.label:SetWordWrap(false)
        c.desc = Controls.Text(c, frame, "body", "small", "muted")
        c.desc:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -PAD - 19)
        c.desc:SetPoint("TOPRIGHT", c.zone, "TOPLEFT", 0, -PAD - 19)
        c.desc:SetHeight(28)
        c.desc:SetJustifyV("TOP")
        if c.desc.SetMaxLines then
            c.desc:SetMaxLines(2)
        end
    end
    if cls.create then
        cls.create(c)
    end
    if not cls.bare then
        c.reset = CreateFrame("Button", nil, frame)
        c.reset:SetSize(RESET_W, RESET_W)
        c.reset:SetPoint("RIGHT", c.input or frame, c.input and "LEFT" or "RIGHT", c.input and -8 or -PAD, 0)
        c.resetIcon = Controls.Icon(c.reset, "reset", 14, "muted")
        c.resetIcon:SetPoint("CENTER", c.reset, "CENTER", 0, 0)
        c.reset:SetScript("OnClick", function()
            c:DoReset()
        end)
        c.reset:SetScript("OnEnter", function()
            c.resetIcon:SetVertexColor(D.color("accent"))
            c.hl:Show()
        end)
        c.reset:SetScript("OnLeave", function()
            c.resetIcon:SetVertexColor(D.color("muted"))
            c.hl:Hide()
        end)
        c.reset:Hide()
        if c.input then
            hover(c, c.input)
        end
    end
    Controls.all[#Controls.all + 1] = c
    -- While the window is closed a theme change costs nothing; the controls catch up when it opens.
    D.register(c, function()
        if Controls.suspended then
            c.stale, Controls.stale = true, true
            return
        end
        restyle(c)
    end)
    return c
end

function Controls.Restyle()
    Controls.stale = false
    for i = 1, #Controls.all do
        restyle(Controls.all[i])
    end
end

-- Takes a control of this kind from the pool (or builds one) and puts it under `parent`. The caller binds
-- it, anchors it and shows it.
function Controls.Acquire(kind, parent)
    local list = Controls.free[kind]
    local c = list and table.remove(list)
    if not c then
        c = build(kind, parent)
    else
        c.frame:SetParent(parent)
    end
    return c
end

function Controls.Height(kind)
    local cls = Controls.classes[kind]
    return cls and cls.height or ROW_H
end

-- Methods -------------------------------------------------------------------------------------------------------

function Control:Cancel()
    local cls = self.class
    if cls.cancel then
        cls.cancel(self)
    end
end

function Control:Release()
    self:Cancel()
    self.def, self.pending = nil, nil
    self.frame:Hide()
    self.frame:ClearAllPoints()
    if self.hl then
        self.hl:Hide()
    end
    local list = Controls.free[self.kind]
    if not list then
        list = {}
        Controls.free[self.kind] = list
    end
    list[#list + 1] = self
end

function Control:Bind(def)
    self:Cancel()
    self.def, self.pending, self.hiddenNow = def, nil, false
    if self.zone then
        self.zone:SetWidth((self.class.inputWidth or 0) + RESET_W + 3 * PAD)
    end
    if self.flash then
        self.flash:SetAlpha(0)
    end
    if self.class.bind then
        self.class.bind(self)
    end
    self:Refresh()
end

function Control:UpdateNote()
    local def = self.def
    if not self.note then
        return
    end
    local text, color
    if def.badge then
        local ok, t, key = pcall(def.badge)
        if ok then
            text, color = t, key
        end
    elseif def.protected and C.inCombat() then
        text, color = L("Wird nach dem Kampf angewendet", "Applies after combat"), "warning"
    elseif def.reload then
        text, color = L("Benötigt /reload", "Needs a /reload"), "warning"
    end
    self.note.zuiColor = color or "warning"
    Controls.Paint(self.note)
    self.note:SetText(text or "")
    self.noteText = text
end

-- Re-reads value, state and texts. Returns true when the control is hidden by its `hidden` function.
function Control:Refresh()
    local def = self.def
    if not def then
        return false
    end
    self.refreshCount = (self.refreshCount or 0) + 1
    local cls = self.class
    self.disabled = type(def.disabled) == "function" and def.disabled() == true or false
    self.hiddenNow = type(def.hidden) == "function" and def.hidden() == true or false
    if self.label then
        self.label:SetText(resolve(def.label))
        self.desc:SetText(resolve(def.desc))
        self:UpdateNote()
        self.frame:SetAlpha(self.disabled and 0.5 or 1)
    end
    if cls.refresh then
        cls.refresh(self)
    end
    if self.reset then
        local shown = not self.disabled and isModified(def)
        self.reset:SetShown(shown)
    end
    return self.hiddenNow
end

function Control:DoReset()
    local def = self.def
    if not def or self.disabled then
        return
    end
    if def.reset then
        def.reset()
    elseif def.path then
        DB.Reset(def.path)
    end
    self:Refresh()
end

-- Writes a value from user input and re-reads the control.
function Control:Commit(value)
    local def = self.def
    if not def or self.disabled then
        return
    end
    Controls.Write(def, value)
    self:Refresh()
end

function Control:Flash()
    self.flashCount = (self.flashCount or 0) + 1
    if Anim.level >= 2 then
        self.flash:SetAlpha(0)
        Anim.flash(self.flash, 1.1)
    else
        self.flash:SetAlpha(1)
        C_Timer.After(0.9, function()
            if self.flash then
                self.flash:SetAlpha(0)
            end
        end)
    end
end

-- Tab moves between edit fields; the window decides the order.
function Controls.Tab(c, backwards)
    if Controls.OnTab then
        Controls.OnTab(c, backwards)
    end
end

-- Header and text ---------------------------------------------------------------------------------------------------

Controls.Class("header", {
    height = HEADER_H,
    bare = true,
    create = function(c)
        c.mark = c.frame:CreateTexture(nil, "ARTWORK")
        c.mark:SetSize(px(2), 12)
        c.mark:SetPoint("BOTTOMLEFT", c.frame, "BOTTOMLEFT", PAD, 9)
        c.title = Controls.Text(c, c.frame, "strong", "body", "text")
        c.title:SetPoint("BOTTOMLEFT", c.frame, "BOTTOMLEFT", PAD + 8, 8)
        c.title:SetPoint("BOTTOMRIGHT", c.frame, "BOTTOMRIGHT", -PAD, 8)
        c.line = D.line(c.frame)
        c.line:SetPoint("BOTTOMLEFT", c.frame, "BOTTOMLEFT", PAD, 0)
        c.line:SetPoint("BOTTOMRIGHT", c.frame, "BOTTOMRIGHT", -PAD, 0)
    end,
    refresh = function(c)
        c.title:SetText(resolve(c.def.label))
    end,
    restyle = function(c)
        c.mark:SetColorTexture(D.color("accent"))
    end,
})

Controls.Class("text", {
    height = TEXT_H,
    bare = true,
    create = function(c)
        c.body = Controls.Text(c, c.frame, "body", "small", "muted")
        c.body:SetPoint("TOPLEFT", c.frame, "TOPLEFT", PAD, -8)
        c.body:SetPoint("TOPRIGHT", c.frame, "TOPRIGHT", -PAD, -8)
        c.body:SetJustifyV("TOP")
        c.body:SetHeight(TEXT_H - 12)
    end,
    refresh = function(c)
        c.body:SetText(resolve(c.def.text))
    end,
})

-- Toggle ---------------------------------------------------------------------------------------------------------------

local SW_W, SW_H, KNOB, KNOB_GAP = 44, 24, 18, 3
local KNOB_ON = SW_W - KNOB - KNOB_GAP

local function placeKnob(c, on, animate)
    local x = on and KNOB_ON or KNOB_GAP
    c.knob:ClearAllPoints()
    c.knob:SetPoint("LEFT", c.input, "LEFT", x, 0)
    if animate then
        local from = on and KNOB_GAP or KNOB_ON
        Anim.slide(c.knob, from - x, 0, 0.12)
    end
end

Controls.Class("toggle", {
    frameType = "Button",
    inputWidth = SW_W,
    create = function(c)
        local sw = CreateFrame("Frame", nil, c.frame)
        sw:SetSize(SW_W, SW_H)
        sw:SetPoint("RIGHT", c.frame, "RIGHT", -PAD, 0)
        c.input = sw
        c.trackBorder = D.Slice(sw, "ARTWORK", 0)
        c.trackBorder:Configure(D.tex.RoundBorder6, 12, 32, 0)
        c.track = D.Slice(sw, "ARTWORK", -1)
        c.track:Configure(D.tex.Round6, 12, 32, 0)
        c.knob = CreateFrame("Frame", nil, sw)
        c.knob:SetSize(KNOB, KNOB)
        c.knobSlice = D.Slice(c.knob, "OVERLAY", 0)
        c.knobSlice:Configure(D.tex.Round3, 8, 32, 0)
        c.frame:RegisterForClicks("LeftButtonUp")
        c.frame:SetScript("OnClick", function()
            if c.def and not c.disabled then
                c.animate = true
                c:Commit(not (Controls.Read(c.def) == true))
            end
        end)
    end,
    refresh = function(c)
        local on = Controls.Read(c.def) == true
        local animate = c.animate and c.on ~= nil and c.on ~= on
        c.animate = false
        c.on = on
        placeKnob(c, on, animate)
        c.class.restyle(c)
    end,
    restyle = function(c)
        if c.on == nil then
            return
        end
        if c.on then
            local r, g, b = D.color("accent")
            c.track:SetColor(r, g, b, 1)
            c.trackBorder:SetColor(r, g, b, 1)
            c.knobSlice:SetColor(D.color("bg"))
        else
            c.track:SetColor(D.color("raised"))
            c.trackBorder:SetColor(D.color("lineStrong"))
            c.knobSlice:SetColor(D.color("muted"))
        end
    end,
})

-- Action ------------------------------------------------------------------------------------------------------------------------

local function actionText(c)
    local def = c.def
    if c.confirming then
        return type(def.confirm) == "string" and def.confirm or L("Bestätigen?", "Confirm?")
    end
    return resolve(def.button) ~= "" and resolve(def.button) or L("Ausführen", "Run")
end

local function paintAction(c)
    local def = c.def
    local key = (def and def.danger == true) and "danger" or "text"
    c.buttonText.zuiColor = c.confirming and "danger" or key
    Controls.Paint(c.buttonText)
    c.buttonText:SetText(def and actionText(c) or "")
    Controls.StyleField(c.input, c.confirming and "focus" or nil)
    if c.confirming then
        c.input.zuiPanel:SetBorderColor(D.color("danger"))
    end
end

Controls.Class("action", {
    inputWidth = 150,
    create = function(c)
        local btn = CreateFrame("Button", nil, c.frame)
        btn:SetSize(150, 26)
        btn:SetPoint("RIGHT", c.frame, "RIGHT", -PAD, 0)
        c.input = btn
        Controls.Field(btn)
        c.buttonText = Controls.Text(c, btn, "strong", "body", "text")
        c.buttonText:SetJustifyH("CENTER")
        c.buttonText:SetPoint("LEFT", btn, "LEFT", 6, 0)
        c.buttonText:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
        btn:SetScript("OnEnter", function()
            if not c.confirming then
                Controls.StyleField(btn, "hover")
            end
        end)
        btn:SetScript("OnLeave", function()
            if not c.confirming then
                Controls.StyleField(btn, nil)
            end
        end)
        btn:SetScript("OnClick", function()
            local def = c.def
            if not def or c.disabled then
                return
            end
            if def.confirm and not c.confirming then
                c.confirming = true
                c.confirmToken = (c.confirmToken or 0) + 1
                local token = c.confirmToken
                paintAction(c)
                C_Timer.After(CONFIRM_SECONDS, function()
                    if c.confirmToken == token and c.confirming then
                        c.confirming = false
                        paintAction(c)
                    end
                end)
                return
            end
            c.confirmToken = (c.confirmToken or 0) + 1
            c.confirming = false
            paintAction(c)
            def.run()
        end)
    end,
    cancel = function(c)
        if c.confirming then
            c.confirmToken = (c.confirmToken or 0) + 1
            c.confirming = false
            if c.def then
                paintAction(c)
            end
        end
    end,
    refresh = paintAction,
    restyle = function(c)
        if c.def then
            paintAction(c)
        end
    end,
})
