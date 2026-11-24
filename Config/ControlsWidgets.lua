local ADDON, ns = ...

local D, L = ns.D, ns.L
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

-- Check box ------------------------------------------------------------------------------------------------------------
-- The switch of the settings rows, the system pages, the wizard and the layout editor: an 18 x 18 box with the surface
-- of an input field. Chosen: the check mark of the icon set (Icons.tga) in the accent colour and a border in dimmed
-- gold; not chosen: empty with a visible border (lineStrong); mouse over: lighter border. The names (Switch, Build, Set, Paint) are kept from the slide
-- switch it replaced.

local Switch = {}
Controls.Switch = Switch

local SIZE, MARK = Controls.CHECK, 14
Switch.W, Switch.H = SIZE, SIZE

-- Builds the box on `h`: h.input (the 18 x 18 button the caller anchors, it calls `onClick` itself: a frame with
-- hover hooks takes the mouse in the client and the click would not reach the row) and h.mark (the check mark).
function Switch.Build(h, parent, onClick)
    local sw = CreateFrame("Button", nil, parent)
    sw:SetSize(SIZE, SIZE)
    sw:RegisterForClicks("LeftButtonUp")
    sw:SetScript("OnClick", onClick)
    Controls.Field(sw)
    h.input = sw
    h.mark = Controls.Icon(sw, "check", MARK, "accent")
    h.mark:SetPoint("CENTER", sw, "CENTER", 0, 0)
    h.mark:Hide()
    sw:SetScript("OnEnter", function()
        h.hot = true
        Switch.Paint(h)
    end)
    sw:SetScript("OnLeave", function()
        h.hot = false
        Switch.Paint(h)
    end)
    return sw
end

function Switch.Paint(h)
    if h.on == nil then
        return
    end
    local panel = h.input.zuiPanel
    local r, g, b = D.color("accent")
    if h.on then
        panel:SetBorderColor(r, g, b, h.hot and 0.95 or 0.6)
    elseif h.hot then
        panel:SetBorderColor(D.color("muted"))
    else
        panel:SetBorderColor(D.color("lineStrong"))
    end
    h.mark:SetShown(h.on == true)
    h.mark:SetVertexColor(r, g, b)
end

-- Sets the state. `animate` stays for the callers of the slide switch and does nothing.
function Switch.Set(h, on)
    h.on = on
    Switch.Paint(h)
end

Controls.Class("toggle", {
    frameType = "Button",
    inputWidth = 0,
    inputLeft = true,
    cell = 36,
    create = function(c)
        local function click()
            if c.def and not c.disabled then
                c:Commit(not (Controls.Read(c.def) == true))
            end
        end
        Switch.Build(c, c.frame, click)
        c.frame:RegisterForClicks("LeftButtonUp")
        c.frame:SetScript("OnClick", click)
    end,
    -- the box stands left of the label: on the label line of a full row, centred in the lower row
    place = function(c, compact)
        c.input:ClearAllPoints()
        if compact then
            c.input:SetPoint("LEFT", c.frame, "LEFT", PAD, 0)
        else
            c.input:SetPoint("TOPLEFT", c.frame, "TOPLEFT", PAD, -PAD + 2)
        end
    end,
    refresh = function(c)
        Switch.Set(c, Controls.Read(c.def) == true)
    end,
    restyle = Switch.Paint,
    -- the value as text, for "Default: ..." and the tooltips of adjustments
    format = function(c, value)
        return value == true and L("An", "On") or L("Aus", "Off")
    end,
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
    cell = 58,
    stack = true,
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
    format = function(c, value)
        return Select.Label(Controls.Values(c.def), value)
    end,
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
