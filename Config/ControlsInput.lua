local ADDON, ns = ...

local E, D = ns.E, ns.D
local Controls = ns.Controls
local PAD = Controls.PAD
local Read = Controls.Read

-- Slider and text input.

local floor, max, min = math.floor, math.max, math.min

-- A field box with an edit box inside; the caller wires the scripts. Hover and focus colour the border. `c` is
-- the control whose row highlights on hover (nil for a field outside a settings row).
function Controls.Edit(c, parent, width)
    local eb = CreateFrame("EditBox", nil, parent)
    eb:SetSize(width, 26)
    eb:SetAutoFocus(false)
    eb:SetTextInsets(8, 8, 0, 0)
    D.font(eb, "body", "body")
    eb:SetTextColor(D.color("text"))
    Controls.Field(eb)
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
    if c then
        Controls.Hover(c, eb)
    end
    return eb
end

local function wireEdit(c, eb, commit, onFocus)
    eb:SetScript("OnEditFocusGained", function()
        Controls.StyleField(eb, "focus")
        if onFocus then
            onFocus(c)
        end
    end)
    eb:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
    end)
    eb:SetScript("OnEscapePressed", function(self)
        c.escaped = true
        self:ClearFocus()
    end)
    eb:SetScript("OnEditFocusLost", function()
        Controls.StyleField(eb, nil)
        if c.escaped then
            c.escaped = false
            c:Refresh()
        else
            commit(c)
        end
    end)
    eb:SetScript("OnTabPressed", function(self)
        self:ClearFocus()
        Controls.Tab(c, IsShiftKeyDown and IsShiftKeyDown() or false)
    end)
end

-- Slider -------------------------------------------------------------------------------------------------------------

-- the field holds "150 px" or "100 %" in the number font; the track gives up what the field needs (same total width)
local TRACK_W, EDIT_W = 102, 56

local function snap(def, v)
    local lo, hi, step = def.min, def.max, def.step
    v = max(lo, min(hi, v))
    v = lo + floor((v - lo) / step + 0.5) * step
    v = tonumber(string.format("%.6f", v))
    return max(lo, min(hi, v))
end

-- A value off the step (a size from a template scaled for a small screen is 240.469) is shown at the step; the saved value stays.
local function onStep(def, v)
    local step = def.step
    if type(step) ~= "number" or step <= 0 or type(v) ~= "number" then
        return v
    end
    local lo = type(def.min) == "number" and def.min or 0
    return tonumber(string.format("%.6f", lo + floor((v - lo) / step + 0.5) * step))
end

-- def.percent: a share of 0..1 is shown and typed as a percentage ("80 %"); the saved value stays the share.
local function display(def, v)
    local fmt = def.format
    if type(fmt) == "function" then
        return fmt(v)
    end
    if def.percent then
        return string.format("%d %%", floor(v * 100 + 0.5))
    end
    local text
    if type(fmt) == "string" then
        text = string.format(fmt, v)
    else
        text = string.format("%g", onStep(def, v))
        if def.unit then
            text = text .. " " .. def.unit
        end
    end
    return text
end

local function paintThumb(c)
    local key = c.dragging and "accent" or "text"
    c.thumb:SetColorTexture(D.color(key))
end

local function visual(c, v)
    local def = c.def
    local frac = (v - def.min) / (def.max - def.min)
    frac = max(0, min(1, frac))
    c.fill:SetWidth(max(frac * TRACK_W, 0.01))
    c.fill:SetShown(frac > 0)
    c.thumb:ClearAllPoints()
    c.thumb:SetPoint("CENTER", c.track, "LEFT", frac * TRACK_W, 0)
    if not c.edit:HasFocus() then
        c.edit:SetText(display(def, v))
        if c.edit.SetCursorPosition then
            c.edit:SetCursorPosition(0) -- a text wider than the field shows its start, not its end
        end
    end
end

local function flush(c)
    local v = c.pending
    if v == nil then
        return
    end
    c.pending = nil
    local def = c.def
    if def and v ~= Read(def) then
        Controls.Write(def, v)
    end
    c:Refresh()
end

-- Dragging applies at once on screen; the database sees at most one write per frame.
local function queue(c, v)
    if c.pending == v then
        return
    end
    c.pending = v
    visual(c, v)
    E.NextFrame(c.key, function()
        flush(c)
    end)
end

local function fraction(c)
    local track = c.track
    local x = GetCursorPosition()
    local left, width = track:GetLeft(), track:GetWidth()
    if type(x) ~= "number" or not left or not width or width <= 0 then
        return nil
    end
    return max(0, min(1, (x / track:GetEffectiveScale() - left) / width))
end

local endDrag

local function dragUpdate(c)
    if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
        endDrag(c)
        return
    end
    local frac = fraction(c)
    if frac and c.def then
        local def = c.def
        queue(c, snap(def, def.min + frac * (def.max - def.min)))
    end
end

function endDrag(c)
    if not c.dragging then
        return
    end
    c.dragging = false
    c.track:SetScript("OnUpdate", nil)
    paintThumb(c)
    flush(c)
end

local function beginDrag(c)
    if not c.def or c.disabled then
        return
    end
    c.dragging = true
    paintThumb(c)
    dragUpdate(c)
    if c.dragging then
        c.track:SetScript("OnUpdate", function()
            dragUpdate(c)
        end)
    end
end

local function commitSlider(c)
    local def = c.def
    if not def then
        return
    end
    if c.disabled then
        -- nothing is written, and the text typed into the greyed-out row is taken back
        c:Refresh()
        return
    end
    local text = string.gsub(c.edit:GetText(), ",", ".")
    local typed = string.match(text, "^%s*(-?%d*%.?%d+)")
    local n = tonumber(typed)
    if n then
        -- a percentage slider takes percent ("80" is 80 %); a decimal number up to 1 is the share itself ("0,8" is 80 %)
        if def.percent and not (string.find(typed, ".", 1, true) and n <= 1) then
            n = n / 100
        end
        local v = snap(def, n)
        if v ~= Read(def) then
            c:Commit(v)
            return
        end
    end
    c:Refresh()
end

Controls.Class("slider", {
    inputWidth = TRACK_W + 8 + EDIT_W,
    cell = 58,
    stack = true,
    format = function(c, value)
        if type(value) == "number" then
            return display(c.def, value)
        end
    end,
    create = function(c)
        local box = CreateFrame("Frame", nil, c.frame)
        box:SetSize(TRACK_W + 8 + EDIT_W, 26)
        box:SetPoint("RIGHT", c.frame, "RIGHT", -PAD, 0)
        c.input = box
        local track = CreateFrame("Button", nil, box)
        track:SetSize(TRACK_W, 26)
        track:SetPoint("LEFT", box, "LEFT", 0, 0)
        track:EnableMouseWheel(true)
        c.track = track
        c.rail = track:CreateTexture(nil, "ARTWORK")
        c.rail:SetPoint("LEFT", track, "LEFT", 0, 0)
        c.rail:SetPoint("RIGHT", track, "RIGHT", 0, 0)
        c.rail:SetHeight(4)
        c.fill = track:CreateTexture(nil, "ARTWORK", nil, 1)
        c.fill:SetPoint("LEFT", track, "LEFT", 0, 0)
        c.fill:SetHeight(4)
        c.thumb = track:CreateTexture(nil, "OVERLAY")
        c.thumb:SetSize(8, 18)
        c.edit = Controls.Edit(c, box, EDIT_W)
        c.edit:SetPoint("RIGHT", box, "RIGHT", 0, 0)
        c.edit:SetJustifyH("CENTER")
        wireEdit(c, c.edit, commitSlider, function()
            if c.def then
                local v = c.pending or Read(c.def)
                if type(v) == "number" then
                    c.edit:SetText(string.format("%g", c.def.percent and floor(v * 100 + 0.5) or onStep(c.def, v)))
                    c.edit:HighlightText()
                end
            end
        end)
        Controls.Hover(c, track)
        track:SetScript("OnMouseDown", function(_, button)
            if button == "LeftButton" or button == nil then
                beginDrag(c)
            end
        end)
        track:SetScript("OnMouseUp", function()
            endDrag(c)
        end)
        track:SetScript("OnMouseWheel", function(_, delta)
            local def = c.def
            if not def or c.disabled then
                return
            end
            local cur = c.pending or Read(def)
            if type(cur) ~= "number" then
                cur = def.min
            end
            local steps = (IsShiftKeyDown and IsShiftKeyDown()) and 10 or 1
            local v = snap(def, cur + (delta > 0 and 1 or -1) * def.step * steps)
            if v ~= cur then
                c.pending = v
                flush(c)
            end
        end)
    end,
    refresh = function(c)
        local v = c.pending or Read(c.def)
        if type(v) ~= "number" then
            v = c.def.min
        end
        visual(c, v)
        c.class.restyle(c)
    end,
    restyle = function(c)
        c.rail:SetColorTexture(D.color("lineStrong"))
        c.fill:SetColorTexture(D.color("accent"))
        paintThumb(c)
        c.edit:SetTextColor(D.color("text"))
    end,
    cancel = function(c)
        if c.dragging then
            c.dragging = false
            c.track:SetScript("OnUpdate", nil)
        end
        c.pending, c.escaped = nil, false
        if c.edit:HasFocus() then
            c.edit:ClearFocus()
        end
    end,
})

-- Input -----------------------------------------------------------------------------------------------------------------

local function commitInput(c)
    local def = c.def
    if not def then
        return
    end
    if c.disabled then
        -- nothing is written, and the text typed into the greyed-out row is taken back
        c:Refresh()
        return
    end
    local text = c.edit:GetText()
    if text ~= Read(def) then
        c:Commit(text)
    else
        c:Refresh()
    end
end

Controls.Class("input", {
    inputWidth = 160,
    format = function(c, value)
        if type(value) == "string" and value ~= "" then
            return value
        end
    end,
    create = function(c)
        c.edit = Controls.Edit(c, c.frame, 160)
        c.edit:SetPoint("RIGHT", c.frame, "RIGHT", -PAD, 0)
        c.input = c.edit
        wireEdit(c, c.edit, commitInput)
    end,
    bind = function(c)
        c.edit:SetMaxLetters(c.def.maxLength or 0)
    end,
    refresh = function(c)
        local v = Read(c.def)
        if not c.edit:HasFocus() then
            c.edit:SetText(type(v) == "string" and v or "")
        end
    end,
    restyle = function(c)
        c.edit:SetTextColor(D.color("text"))
    end,
    cancel = function(c)
        c.escaped = false
        if c.edit:HasFocus() then
            c.edit:ClearFocus()
        end
    end,
})

-- Lines ----------------------------------------------------------------------------------------------------------------
-- A multi-line text field: one entry per line, saved as one string with "\n" between the lines. A value without a line
-- break is the old way of writing a list with "/" and is shown as lines; it stays as saved until the field is committed.

local LINES_H = 148
local LINES_TOP = 50

local function linesText(v)
    if type(v) ~= "string" then
        return ""
    end
    if string.find(v, "\n", 1, true) then
        return (string.gsub(v, "\r", ""))
    end
    local out = {}
    for part in string.gmatch(v, "[^/]+") do
        local line = string.match(part, "^%s*(.-)%s*$")
        if line ~= "" then
            out[#out + 1] = line
        end
    end
    return table.concat(out, "\n")
end
Controls.LinesText = linesText

local function commitLines(c)
    local def = c.def
    if not def then
        return
    end
    if c.disabled then
        -- nothing is written, and the text typed into the greyed-out row is taken back
        c:Refresh()
        return
    end
    local text = (string.gsub(c.edit:GetText(), "\r", ""))
    if text ~= linesText(Read(def)) then
        c:Commit(text)
    else
        c:Refresh()
    end
end

Controls.Class("lines", {
    height = LINES_H,
    wide = true,
    inputWidth = 0,
    format = function(c, value)
        local text = linesText(value)
        if text ~= "" then
            return (string.gsub(text, "\n", " / "))
        end
    end,
    create = function(c)
        local box = CreateFrame("Frame", nil, c.frame)
        box:SetPoint("TOPLEFT", c.frame, "TOPLEFT", PAD, -LINES_TOP)
        box:SetPoint("BOTTOMRIGHT", c.frame, "BOTTOMRIGHT", -(PAD + 26), PAD)
        Controls.Field(box)
        local scroll = CreateFrame("ScrollFrame", nil, box)
        scroll:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -6)
        scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -8, 6)
        scroll:EnableMouse(true)
        scroll:EnableMouseWheel(true)
        local eb = CreateFrame("EditBox", nil, scroll)
        eb:SetMultiLine(true)
        eb:SetAutoFocus(false)
        eb:SetSize(300, 1)
        eb:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0)
        D.font(eb, "body", "small")
        eb:SetTextColor(D.color("text"))
        scroll:SetScrollChild(eb)
        c.box, c.scroll, c.edit = box, scroll, eb
        scroll:SetScript("OnMouseDown", function()
            if not eb:HasFocus() then
                eb:SetFocus()
            end
        end)
        scroll:SetScript("OnMouseWheel", function(self, delta)
            local range = self:GetVerticalScrollRange() or 0
            self:SetVerticalScroll(max(0, min(range, self:GetVerticalScroll() - delta * 24)))
        end)
        scroll:SetScript("OnSizeChanged", function(_, width)
            if type(width) == "number" and width > 40 then
                eb:SetWidth(width)
            end
        end)
        eb:SetScript("OnTextChanged", function()
            scroll:UpdateScrollChildRect()
        end)
        eb:SetScript("OnCursorChanged", function(_, _, y, _, h)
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
        -- Enter makes a line break; the text is taken over when the field loses the focus
        eb:SetScript("OnEditFocusGained", function()
            Controls.StyleField(box, "focus")
        end)
        eb:SetScript("OnEscapePressed", function(self)
            c.escaped = true
            self:ClearFocus()
        end)
        eb:SetScript("OnEditFocusLost", function()
            Controls.StyleField(box, nil)
            if c.escaped then
                c.escaped = false
                c:Refresh()
            else
                commitLines(c)
            end
        end)
        eb:SetScript("OnTabPressed", function(self)
            self:ClearFocus()
            Controls.Tab(c, IsShiftKeyDown and IsShiftKeyDown() or false)
        end)
        local function hoverOn()
            if not eb:HasFocus() then
                Controls.StyleField(box, "hover")
            end
        end
        local function hoverOff()
            if not eb:HasFocus() then
                Controls.StyleField(box, nil)
            end
        end
        scroll:SetScript("OnEnter", hoverOn)
        scroll:SetScript("OnLeave", hoverOff)
        Controls.Hover(c, scroll)
    end,
    bind = function(c)
        c.edit:SetMaxLetters(c.def.maxLength or 0)
    end,
    refresh = function(c)
        if not c.edit:HasFocus() then
            local text = linesText(Read(c.def))
            if text ~= c.edit:GetText() then
                c.edit:SetText(text)
                c.scroll:SetVerticalScroll(0)
            end
        end
    end,
    restyle = function(c)
        c.edit:SetTextColor(D.color("text"))
    end,
    cancel = function(c)
        c.escaped = false
        if c.edit:HasFocus() then
            c.edit:ClearFocus()
        end
    end,
})
