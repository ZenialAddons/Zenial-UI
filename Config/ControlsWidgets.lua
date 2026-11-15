local ADDON, ns = ...

local D, L, Anim = ns.D, ns.L, ns.Anim
local Controls = ns.Controls
local PAD = Controls.PAD
local resolve = Controls.Resolve

-- The one implementation of switch, select box and button. Settings rows (toggle, select, action) and the system
-- pages (Config/PageKitInputs.lua) build the same widgets: every Build function puts its parts on a host table
-- `h` (a control object or a kit object), so state, scripts and painting are shared and nothing is drawn twice.

local CONFIRM_SECONDS = 4

-- A font string of a widget: controls track their texts for restyling, other hosts register each one.
local function label(h, parent, role, size, key)
    if h.texts then
        return Controls.Text(h, parent, role, size, key)
    end
    local fs = D.text(parent, role, size)
    fs:SetJustifyH("LEFT")
    fs.zuiColor = key or "text"
    Controls.Paint(fs)
    D.register(fs, Controls.Paint)
    return fs
end

-- Switch ---------------------------------------------------------------------------------------------------------------

local Switch = {}
Controls.Switch = Switch

local SW_W, SW_H, KNOB, KNOB_GAP = 44, 24, 18, 3
local KNOB_ON = SW_W - KNOB - KNOB_GAP
Switch.W, Switch.H = SW_W, SW_H

-- Builds track and knob on `h`: h.input (the 44x24 button the caller anchors, it calls `onClick` itself: a frame
-- with hover hooks takes the mouse in the client and the click would not reach the row), h.track, h.trackBorder,
-- h.knob (a child frame without scripts and without mouse).
function Switch.Build(h, parent, onClick)
    local sw = CreateFrame("Button", nil, parent)
    sw:SetSize(SW_W, SW_H)
    sw:RegisterForClicks("LeftButtonUp")
    sw:SetScript("OnClick", onClick)
    h.input = sw
    h.trackBorder = D.Slice(sw, "ARTWORK", 0)
    h.trackBorder:Configure(D.tex.RoundBorder6, 12, 32, 0)
    h.track = D.Slice(sw, "ARTWORK", -1)
    h.track:Configure(D.tex.Round6, 12, 32, 0)
    h.knob = CreateFrame("Frame", nil, sw)
    h.knob:SetSize(KNOB, KNOB)
    h.knob:EnableMouse(false)
    h.knobSlice = D.Slice(h.knob, "OVERLAY", 0)
    h.knobSlice:Configure(D.tex.Round3, 8, 32, 0)
    return sw
end

function Switch.Paint(h)
    if h.on == nil then
        return
    end
    if h.on then
        local r, g, b = D.color("accent")
        h.track:SetColor(r, g, b, 1)
        h.trackBorder:SetColor(r, g, b, 1)
        h.knobSlice:SetColor(D.color("bg"))
    else
        h.track:SetColor(D.color("raised"))
        h.trackBorder:SetColor(D.color("lineStrong"))
        h.knobSlice:SetColor(D.color("muted"))
    end
end

-- Sets the state; `animate` slides the knob from where it was.
function Switch.Set(h, on, animate)
    h.on = on
    local x = on and KNOB_ON or KNOB_GAP
    h.knob:ClearAllPoints()
    h.knob:SetPoint("LEFT", h.input, "LEFT", x, 0)
    if animate then
        Anim.slide(h.knob, (on and KNOB_GAP or KNOB_ON) - x, 0, 0.12)
    end
    Switch.Paint(h)
end

Controls.Class("toggle", {
    frameType = "Button",
    inputWidth = SW_W,
    create = function(c)
        local function click()
            if c.def and not c.disabled then
                c.animate = true
                c:Commit(not (Controls.Read(c.def) == true))
            end
        end
        Switch.Build(c, c.frame, click)
        c.input:SetPoint("RIGHT", c.frame, "RIGHT", -PAD, 0)
        c.frame:RegisterForClicks("LeftButtonUp")
        c.frame:SetScript("OnClick", click)
    end,
    refresh = function(c)
        local on = Controls.Read(c.def) == true
        local animate = c.animate and c.on ~= nil and c.on ~= on
        c.animate = false
        Switch.Set(c, on, animate)
    end,
    restyle = Switch.Paint,
})

-- Select box ---------------------------------------------------------------------------------------------------------------

local Select = {}
Controls.Select = Select

function Select.Label(values, current)
    for i = 1, #values do
        if Controls.Same(values[i][1], current) then
            return values[i][2]
        end
    end
    return tostring(current)
end

-- Builds the box on `h`: h.input (the button the caller anchors), h.valueText, h.chevron. `source(h)` returns
-- values, current and onPick(value) when the list may open, nil otherwise. The list is the shared popup; `h` is
-- its owner. h.selectWidth overrides the list width (default: the width given here).
function Select.Build(h, parent, width, source)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(width, 26)
    h.input = btn
    Controls.Field(btn)
    h.valueText = label(h, btn, "body", "body", "text")
    h.valueText:SetPoint("LEFT", btn, "LEFT", 10, 0)
    h.valueText:SetPoint("RIGHT", btn, "RIGHT", -26, 0)
    h.valueText:SetWordWrap(false)
    h.chevron = Controls.Icon(btn, "down", 14, "muted")
    h.chevron:SetPoint("RIGHT", btn, "RIGHT", -8, 0)
    btn:SetScript("OnEnter", function()
        Controls.StyleField(btn, "hover")
    end)
    btn:SetScript("OnLeave", function()
        Controls.StyleField(btn, Controls.Popup.owner == h and "focus" or nil)
    end)
    btn:SetScript("OnClick", function()
        local values, current, onPick = source(h)
        if not values then
            return
        end
        local Popup = Controls.Popup
        if Popup.owner == h then
            Popup.Close()
            return
        end
        Popup.Open(h, btn, values, current, function(value)
            onPick(value)
        end, h.selectWidth or width)
        Controls.StyleField(btn, "focus")
    end)
    return btn
end

function Select.Restyle(h)
    h.chevron:SetVertexColor(D.color("muted"))
end

function Select.Cancel(h)
    if Controls.Popup.owner == h then
        Controls.Popup.Close()
    end
    Controls.StyleField(h.input, nil)
end

Controls.Class("select", {
    inputWidth = 180,
    create = function(c)
        Select.Build(c, c.frame, 180, function(self)
            local def = self.def
            if not def or self.disabled then
                return nil
            end
            return Controls.Values(def), Controls.Read(def), function(value)
                self:Commit(value)
            end
        end)
        c.input:SetPoint("RIGHT", c.frame, "RIGHT", -PAD, 0)
    end,
    refresh = function(c)
        c.valueText:SetText(Select.Label(Controls.Values(c.def), Controls.Read(c.def)))
    end,
    restyle = Select.Restyle,
    cancel = Select.Cancel,
})

-- Button ---------------------------------------------------------------------------------------------------------------------

local Button = {}
Controls.Button = Button
Button.H = 26

-- Builds the button on `h`: h.input (the button frame) and h.buttonText. `source(h)` returns the definition:
-- label, confirm (label of the second click, nil for none), danger, primary, run. A host with `enabled == false`
-- (or `disabled`) ignores clicks; `enabled == nil` leaves the dimming to the owner (rows dim as a whole).
function Button.Build(h, parent, source)
    local f = CreateFrame("Button", nil, parent)
    f:SetSize(100, Button.H)
    Controls.Field(f)
    h.input = f
    h.buttonText = label(h, f, "strong", "body", "text")
    h.buttonText:SetJustifyH("CENTER")
    h.buttonText:SetPoint("LEFT", f, "LEFT", 8, 0)
    h.buttonText:SetPoint("RIGHT", f, "RIGHT", -8, 0)
    h.buttonText:SetWordWrap(false)
    h.buttonSource = source
    f:SetScript("OnEnter", function()
        h.hot = true
        Button.Paint(h)
    end)
    f:SetScript("OnLeave", function()
        h.hot = false
        Button.Paint(h)
    end)
    f:SetScript("OnClick", function()
        local def = source(h)
        if not def or h.disabled or h.enabled == false then
            return
        end
        if def.confirm and not h.confirming then
            h.confirming = true
            h.confirmToken = (h.confirmToken or 0) + 1
            local token = h.confirmToken
            Button.Paint(h)
            C_Timer.After(CONFIRM_SECONDS, function()
                if h.confirmToken == token and h.confirming then
                    h.confirming = false
                    Button.Paint(h)
                end
            end)
            return
        end
        h.confirmToken = (h.confirmToken or 0) + 1
        h.confirming = false
        Button.Paint(h)
        if def.run then
            def.run()
        end
    end)
    return f
end

function Button.Paint(h)
    local def = h.buttonSource and h.buttonSource(h)
    if not def then
        h.buttonText:SetText("")
        return
    end
    local active = h.enabled ~= false
    local primary = def.primary == true and active
    local key = "text"
    if h.confirming then
        key = "danger"
    elseif not active then
        key = "muted"
    elseif primary then
        key = "bg"
    elseif def.danger then
        key = "danger"
    end
    h.buttonText:SetText(h.confirming and def.confirm or def.label or "")
    h.buttonText.zuiColor = key
    Controls.Paint(h.buttonText)
    local panel = h.input.zuiPanel
    panel.fa = nil
    if primary then
        local r, g, b = D.color("accent")
        panel:SetColor(r, g, b, 1)
    else
        panel:SetColor(nil)
    end
    if h.confirming then
        panel:SetBorderColor(D.color("danger"))
    elseif h.hot and active and not primary then
        panel:SetBorderColor(D.color("lineStrong"))
    else
        panel:SetBorderColor(nil)
    end
    if h.enabled ~= nil then
        h.input:SetAlpha(active and 1 or 0.5)
    end
end

-- Drops a pending confirmation (new definition, row released).
function Button.Cancel(h)
    if h.confirming then
        h.confirmToken = (h.confirmToken or 0) + 1
        h.confirming = false
        Button.Paint(h)
    end
end

local function actionDef(c)
    local def = c.def
    if not def then
        return nil
    end
    local text = resolve(def.button)
    local confirm
    if def.confirm then
        confirm = type(def.confirm) == "string" and def.confirm or L("Bestätigen?", "Confirm?")
    end
    return { label = text ~= "" and text or L("Ausführen", "Run"), confirm = confirm, danger = def.danger == true,
        run = def.run }
end

Controls.Class("action", {
    inputWidth = 150,
    create = function(c)
        Button.Build(c, c.frame, actionDef)
        c.input:SetSize(150, Button.H)
        c.input:SetPoint("RIGHT", c.frame, "RIGHT", -PAD, 0)
    end,
    cancel = Button.Cancel,
    refresh = Button.Paint,
    restyle = function(c)
        if c.def then
            Button.Paint(c)
        end
    end,
})
