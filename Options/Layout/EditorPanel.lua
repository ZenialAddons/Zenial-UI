local ADDON, ns = ...

local D, L, Layout, DB = ns.D, ns.L, ns.Layout, ns.DB
local Editor = ns.Editor
local Geo, View, History = Editor.Geo, Editor.View, Editor.History

local floor, abs = math.floor, math.abs

-- The side bar of the layout editor: a fixed panel at the screen edge, under the toolbar. It shows the chosen element
-- (position, size, visibility, connection to another element, the settings its module registered, take over from
-- another layout or profile) or says what to do. Every change goes through the same Editor operations as dragging
-- (one undo step each). On the other side of the screen when the chosen element lies under it. Built on the first
-- Open; the widgets are the shared ones of the settings pages (Config.Kit).
local Panel = {}
Editor.Panel = Panel

local WIDTH, PAD, ROW_H, GAP = 300, 12, 26, 4
local FIELD_W = 84
local TOP = 14 + Editor.Toolbar.HEIGHT + 8 -- below the toolbar: 14 margin, its height, 8 gap
local SEP = "\31"

local frame, content, scroll, title, message, status, takeButton, resetButton, attachButton, detachButton
local rows, order, headings = {}, {}, {}
local shownId
local side = "right"
local sources, sourceByKey = {}, {}
local chosen -- key of the layout picked in "Übernehmen aus"

local function kit()
    return ns.Config and ns.Config.Kit
end

local function round(v)
    return floor(v + 0.5)
end

-- Text -> whole number, or nil for anything that is not a plain finite number.
local function parse(text)
    text = string.gsub(text or "", "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    text = string.gsub(text, ",", ".")
    local n = tonumber(text)
    if not n or n ~= n or abs(n) > 100000 then
        return nil
    end
    return round(n)
end

local function upper(text)
    local Controls = ns.Controls
    return Controls and Controls.Upper and Controls.Upper(text) or text
end

-- Sources ----------------------------------------------------------------------------------------------------------

-- Every other layout of the active profile, then every layout of every other profile.
local function buildSources()
    sources, sourceByKey = {}, {}
    local own = DB.profileName
    local active = History.LayoutName()
    local profiles = DB.Profiles()
    table.insert(profiles, 1, own)
    for i = #profiles, 2, -1 do
        if profiles[i] == own then
            table.remove(profiles, i)
        end
    end
    for _, profile in ipairs(profiles) do
        for _, name in ipairs(Layout.ProfileLayoutNames(profile)) do
            if not (profile == own and name == active) then
                local entry = { key = profile .. SEP .. name, profile = profile, layout = name,
                    label = profile .. " › " .. name }
                sources[#sources + 1] = entry
                sourceByKey[entry.key] = entry
            end
        end
    end
    if chosen and not sourceByKey[chosen] then
        chosen = nil
    end
end

local function sourceValues()
    local values = {}
    for i = 1, #sources do
        values[i] = { sources[i].key, sources[i].label }
    end
    return values
end

local function take()
    local entry = chosen and sourceByKey[chosen]
    if not entry or not shownId then
        return
    end
    local values = Layout.ValuesOf(entry.profile, entry.layout, shownId)
    if values then
        Editor.Take(shownId, values)
    end
end

-- Popup list -----------------------------------------------------------------------------------------------------------

-- The shared list popup sits below the editor in the frame order; it is raised above the panel while it is open.
local function raisePopup()
    local Popup = ns.Controls and ns.Controls.Popup
    if Popup and Popup.frame and Popup.frame:IsShown() and frame then
        local level = frame:GetFrameLevel() + 60
        Popup.catcher:SetFrameLevel(level - 1)
        Popup.frame:SetFrameLevel(level)
    end
end

local function closeLists()
    local Select = ns.Controls and ns.Controls.Select
    if Select then
        for _, key in ipairs({ "anchor", "source" }) do
            local r = rows[key]
            if r and r.widget then
                Select.Cancel(r.widget)
            end
        end
    end
end

-- Section titles: small capitals in dimmed gold, like the cards of the settings window.
local function paintHeading(fs)
    local r, g, b = D.color("accent")
    fs:SetTextColor(r, g, b, 0.72)
end

-- Puts the title `text` of the section `name` at offset `y`; returns the offset below it.
local function heading(name, text, y)
    local fs = headings[name]
    if not fs then
        fs = D.text(content, "strong", "tiny")
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        fs:SetWidth(WIDTH - 2 * PAD)
        D.register(fs, paintHeading)
        headings[name] = fs
    end
    fs:SetText(upper(text))
    paintHeading(fs)
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -(y + 6))
    fs:Show()
    return y + 24
end

local function hideHeadings()
    for _, fs in pairs(headings) do
        fs:Hide()
    end
end

-- What EditorPanelSettings.lua (the settings section of the modules) builds on.
Panel.Shared = { WIDTH = WIDTH, PAD = PAD, ROW_H = ROW_H, GAP = GAP, FIELD_W = FIELD_W, parse = parse, round = round,
    kit = kit, raisePopup = raisePopup, frame = function() return content end, heading = heading, headings = headings }

-- Build ----------------------------------------------------------------------------------------------------------------

local function newRow(key, text)
    local Kit = kit()
    local r = { key = key }
    r.label = Kit.Text(content, "body", "small", "muted", "LEFT")
    r.label:SetText(text)
    rows[key] = r
    order[#order + 1] = r
    return r
end

-- A text field for a whole number; `apply(id, n)` writes it. Enter or leaving the field applies, anything that is
-- not a number (or Esc) puts the shown value back.
local function numberRow(key, text, apply)
    local Kit = kit()
    local r = newRow(key, text)
    local e = Kit.Edit(content, FIELD_W, "")
    r.widget, r.frame = e, e.frame
    local function commit()
        if not shownId then
            return
        end
        if e.escaped then
            e.escaped = false
        elseif e:GetText() ~= r.shown then
            local n = parse(e:GetText())
            if n then
                apply(shownId, n)
            end
        end
        Panel.Refresh()
    end
    e.onEnter = commit
    e.edit:HookScript("OnEditFocusLost", commit)
    e.edit:SetScript("OnEscapePressed", function(self)
        e.escaped = true
        self:ClearFocus()
        e.escaped = false
        Panel.Refresh()
    end)
    return r
end

local function build()
    if frame then
        return true
    end
    local Kit = kit()
    local stage = View.Stage()
    if not Kit or not stage or not ns.Config.NewScroll then
        return false
    end
    frame = CreateFrame("Frame", "ZenialUIEditorPanel", stage)
    frame:SetWidth(WIDTH)
    frame:SetFrameLevel(stage:GetFrameLevel() + View.LEVEL.toolbar + 10)
    frame:EnableMouse(true)
    frame:Hide()
    D.panel(frame, { surface = "panel" })
    -- everything the bar shows sits in a scroll area that fills the bar; it scrolls only when the rows are taller
    scroll = ns.Config.NewScroll(frame)
    scroll.frame:SetAllPoints(frame)
    content = scroll.child
    scroll.frame:HookScript("OnSizeChanged", function()
        Panel.Fit()
    end)
    title = D.text(content, "strong", "label")
    title:SetJustifyH("LEFT")
    title:SetWordWrap(false)
    title:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -PAD)
    title:SetPoint("TOPRIGHT", content, "TOPRIGHT", -PAD, -PAD)
    message = Kit.Text(content, "body", "small", "muted", "LEFT")
    message:SetWidth(WIDTH - 2 * PAD)
    message:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -PAD)

    numberRow("x", "X", function(id, n)
        Editor.SetOffset(id, n, nil)
    end)
    numberRow("y", "Y", function(id, n)
        Editor.SetOffset(id, nil, n)
    end)
    local anchor = newRow("anchor", L("Verankerung", "Anchor"))
    anchor.widget = Kit.Select(content, 124)
    anchor.frame = anchor.widget.frame
    anchor.widget.frame:HookScript("OnClick", raisePopup)
    numberRow("w", L("Breite", "Width"), function(id, n)
        Editor.SetSize(id, n, nil)
    end)
    numberRow("h", L("Höhe", "Height"), function(id, n)
        Editor.SetSize(id, nil, n)
    end)
    numberRow("scale", L("Größe (%)", "Size (%)"), function(id, n)
        local item = Layout.Item(id)
        if item then
            Editor.SetScale(id, round(Geo.clampScale(item, n / 100) * 100) / 100, true)
        end
    end)
    local hidden = newRow("hidden", L("In diesem Layout ausblenden", "Hide in this layout"))
    hidden.widget = Kit.Switch(content)
    hidden.frame = hidden.widget.frame

    status = Kit.Text(content, "body", "small", "text", "LEFT")
    status:SetWidth(WIDTH - 2 * PAD)
    status:SetWordWrap(true)
    attachButton = Kit.Button(content)
    detachButton = Kit.Button(content)

    local source = {}
    source.widget = Kit.Select(content, WIDTH - 2 * PAD)
    source.frame = source.widget.frame
    source.widget.frame:HookScript("OnClick", raisePopup)
    rows.source = source

    takeButton = Kit.Button(content)
    resetButton = Kit.Button(content)
    return true
end

-- Layout ---------------------------------------------------------------------------------------------------------------

-- The bar stands on the side opposite the chosen elements: on the left when the centre of their bounding box lies in
-- the right half of the screen.
local function place()
    local lo, hi
    for _, id in ipairs(Editor.Selection()) do
        local o = View.Overlay(id)
        local r = o and o.zuiRect
        if r then
            lo, hi = math.min(lo or r.l, r.l), math.max(hi or r.r, r.r)
        end
    end
    if lo then
        side = (lo + hi) / 2 > Geo.env().W / 2 and "left" or "right"
    end
    local stage = View.Stage()
    local edge = side == "right" and "RIGHT" or "LEFT"
    frame:ClearAllPoints()
    frame:SetPoint("TOP" .. edge, stage, "TOP" .. edge, 0, -TOP)
    frame:SetPoint("BOTTOM" .. edge, stage, "BOTTOM" .. edge, 0, 0)
end

local SECTIONS = {
    { name = "position", de = "Position", en = "Position", keys = { "x", "y", "anchor" } },
    { name = "size", de = "Größe", en = "Size", keys = { "w", "h", "scale" } },
    { name = "visibility", de = "Sichtbarkeit", en = "Visibility", keys = { "hidden" } },
}

local function showRow(r, on, y)
    r.label:SetShown(on)
    r.frame:SetShown(on)
    if on then
        r.label:ClearAllPoints()
        r.label:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -(y + 6))
        r.frame:ClearAllPoints()
        r.frame:SetPoint("TOPRIGHT", content, "TOPRIGHT", -PAD, -y)
    end
end

local function hideContent()
    hideHeadings()
    for _, r in ipairs(order) do
        showRow(r, false)
    end
    status:Hide()
    attachButton.frame:Hide()
    detachButton.frame:Hide()
    rows.source.frame:Hide()
    takeButton.frame:Hide()
    resetButton.frame:Hide()
    if Panel.Settings then
        Panel.Settings.Prepare(nil)
    end
    if Panel.Smart then
        Panel.Smart.Hide()
    end
end

local function titleOf(id)
    local item = Layout.Item(id)
    return item and (item.spec.title or id) or tostring(id)
end

-- The connection to another element: attach button, the wait for a click, or what the element follows.
local function arrangeLink(id, st, y)
    y = heading("link", L("Verbindung", "Connection"), y)
    local width = WIDTH - 2 * PAD
    if Editor.Attaching() == id then
        status:SetText(L("Klicke das Element an, dem dieses folgen soll.", "Click the element this one should follow."))
        status:ClearAllPoints()
        status:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -(y + 2))
        status:Show()
        return y + 36
    end
    if st.follow then
        status:SetText(string.format(L("Folgt: %s", "Follows: %s"), titleOf(st.follow.id)))
        status:ClearAllPoints()
        status:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -(y + 2))
        status:Show()
        y = y + 22
        detachButton:Configure({ label = L("Lösen", "Detach"), width = width, run = function()
            Editor.Detach(id)
        end })
        detachButton.frame:ClearAllPoints()
        detachButton.frame:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -y)
        detachButton.frame:Show()
        return y + ROW_H + GAP
    end
    attachButton:Configure({ label = L("An Element anheften", "Attach to element"), width = width, run = function()
        Editor.StartAttach()
    end })
    attachButton.frame:ClearAllPoints()
    attachButton.frame:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -y)
    attachButton.frame:Show()
    return y + ROW_H + GAP
end

-- The height the rows need (set by arrange, 0 without rows) and the room the link to all settings takes below them.
local needed = 0

-- Gives the content the height of the rows, at least the height of the bar (the link stays at its bottom), so the
-- bar scrolls only when the rows do not fit. The scroll position is clamped.
function Panel.Fit()
    if not scroll then
        return
    end
    local view = scroll.frame:GetHeight()
    scroll:SetContentHeight(math.max(needed, type(view) == "number" and view or 0))
end

-- Puts the rows that apply to the item in a column.
local function arrange(id, item, st)
    title:SetText(item.spec.title or id)
    title:Show()
    message:Hide()
    local y = PAD + 24
    if Panel.Settings then
        Panel.Settings.Prepare(id)
    end
    for _, section in ipairs(SECTIONS) do
        local list = {}
        for _, key in ipairs(section.keys) do
            local on = true
            if key == "w" or key == "h" then
                on = item.spec.resizable == true
            elseif key == "scale" then
                on = item.scalable == true
            end
            if on then
                list[#list + 1] = rows[key]
            end
        end
        local choice = section.name == "visibility" and Panel.Settings and Panel.Settings.HasVisibility()
        if #list > 0 then
            y = heading(section.name, L(section.de, section.en), y)
            if choice then
                y = Panel.Settings.ArrangeVisibility(y)
            end
            for _, r in ipairs(list) do
                showRow(r, true, y)
                y = y + ROW_H + GAP
            end
        end
    end
    if Panel.Smart then
        y = Panel.Smart.Arrange(id, y)
    end
    y = arrangeLink(id, st, y)
    -- the module settings of the element (EditorPanelSettings.lua), when it registered any
    if Panel.Settings then
        y = Panel.Settings.Arrange(id, y)
    end
    y = heading("take", L("Übernehmen aus", "Take over from"), y)
    rows.source.frame:ClearAllPoints()
    rows.source.frame:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -y)
    rows.source.frame:Show()
    y = y + ROW_H + GAP
    takeButton.frame:ClearAllPoints()
    takeButton.frame:SetPoint("TOPLEFT", content, "TOPLEFT", PAD, -y)
    takeButton.frame:Show()
    resetButton.frame:ClearAllPoints()
    resetButton.frame:SetPoint("TOPRIGHT", content, "TOPRIGHT", -PAD, -y)
    resetButton.frame:Show()
    needed = y + ROW_H + PAD
    local settings = Panel.Settings
    if settings and settings.FooterHeight then
        needed = needed + settings.FooterHeight()
    end
end

-- Values -----------------------------------------------------------------------------------------------------------------

local function setNumber(key, value)
    local r = rows[key]
    r.shown = tostring(round(value))
    r.widget:SetText(r.shown)
end

local function setNumbers(st)
    setNumber("x", st.x)
    setNumber("y", st.y)
    setNumber("w", st.w)
    setNumber("h", st.h)
    setNumber("scale", st.scale * 100)
end

-- Shows what the editor has chosen: nothing, one element or several.
local blur

local function render()
    local ids = Editor.Selection()
    local id = #ids == 1 and ids[1] or nil
    local item = id and Layout.Item(id)
    local previous = shownId
    shownId = item and id or nil
    needed = 0
    if shownId ~= previous then
        scroll:SetScroll(0)
    end
    hideContent()
    -- without a choice, and while an element to attach to is awaited, nothing covers the elements
    if #ids == 0 or Editor.Attaching() then
        if frame:IsShown() then
            blur()
            frame:Hide()
        end
        return
    end
    frame:Show()
    if not item then
        title:Hide()
        message:SetText(string.format(L("%d Elemente gewählt", "%d elements selected"), #ids))
        message:Show()
        Panel.Fit()
        place()
        return
    end
    local st = Layout.State(id, Geo.env())
    arrange(id, item, st)
    setNumbers(st)
    rows.anchor.widget:Configure({ values = { { "hud", "HUD" }, { "screen", L("Bildschirm", "Screen") } },
        current = st.anchor, onPick = function(value)
            if value ~= (select(2, Layout.Get(id))) then
                Editor.SwitchAnchor(id)
            end
        end })
    rows.hidden.widget:Configure({ on = st.hidden == true, onChange = function()
        Editor.ToggleHidden(id)
    end })
    if Panel.Settings then
        Panel.Settings.Refresh()
    end
    buildSources()
    local source = rows.source.widget
    source:Configure({ values = sourceValues(), current = chosen, enabled = #sources > 0, onPick = function(key)
        chosen = key
        Panel.Refresh()
    end })
    if not chosen then
        source.text:SetText(#sources > 0 and L("Auswählen", "Choose") or "–")
    end
    takeButton:Configure({ label = L("Übernehmen", "Take over"), width = floor((WIDTH - 2 * PAD - GAP) / 2),
        enabled = chosen ~= nil, run = take })
    resetButton:Configure({ label = L("Zurücksetzen", "Reset"), width = floor((WIDTH - 2 * PAD - GAP) / 2),
        run = function()
            Editor.ResetSelected()
        end })
    Panel.Fit()
    place()
end

-- Shows the values of the shown element; `live` (a table like the drag state) shows the values of a drag in progress.
function Panel.Refresh(live)
    if not frame or not Editor.IsOpen() then
        return
    end
    if live then
        if shownId then
            setNumbers(live)
        end
        return
    end
    render()
end

-- Open and close ----------------------------------------------------------------------------------------------------------

-- A value that is still being typed is applied before the bar changes.
function blur()
    for _, r in ipairs(order) do
        local edit = r.widget and r.widget.edit
        if edit and edit.HasFocus and edit:HasFocus() then
            edit:ClearFocus()
        end
    end
    closeLists()
    if Panel.Settings then
        Panel.Settings.Blur()
    end
end

-- The built parts for the tests.
function Panel.Parts()
    return { frame = frame, scroll = scroll, title = title, message = message, status = status, rows = rows, headings = headings,
        attach = attachButton, detach = detachButton, take = takeButton, reset = resetButton, sources = sources,
        side = side, settings = Panel.Settings and Panel.Settings.Parts(), smart = Panel.Smart and Panel.Smart.Parts() }
end

function Panel.IsOpen()
    return frame ~= nil and frame:IsShown()
end

-- The shown element (nil when none or several are chosen).
function Panel.Shown()
    return Panel.IsOpen() and shownId or nil
end

function Panel.Open()
    if not Editor.IsOpen() or not build() then
        return false
    end
    side = "right"
    render()
    return true
end

function Panel.Close()
    if not frame or not frame:IsShown() then
        shownId = nil
        return
    end
    blur()
    shownId = nil
    frame:Hide()
end

-- The bar follows the selection.
function Panel.OnSelect()
    if not frame or not Editor.IsOpen() then
        return
    end
    blur()
    render()
end
