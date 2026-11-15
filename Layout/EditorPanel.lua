local ADDON, ns = ...

local D, L, Layout, DB = ns.D, ns.L, ns.Layout, ns.DB
local Editor = ns.Editor
local Geo, View, History = Editor.Geo, Editor.View, Editor.History

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

-- The properties panel of the layout editor: one small panel next to the selected element with its offsets, size,
-- scale, anchor and visibility, and the take-over from another layout or profile. Every change goes through the
-- same Editor operations as dragging (one undo step each). Built on the first right click; the widgets are the
-- shared ones of the settings pages (Config.Kit).
local Panel = {}
Editor.Panel = Panel

local WIDTH, PAD, ROW_H, GAP = 252, 12, 26, 6
local FIELD_W = 84
local SEP = "\31"

local frame, catcher, title, sourceLabel, takeButton, resetButton
local rows, order = {}, {}
local shownId, panelHeight
local sources, sourceByKey = {}, {}
local chosen -- key of the layout picked in "Übernehmen aus"

local function kit()
    return ns.Config and ns.Config.Kit
end

local function round(v)
    return floor(v + 0.5)
end

local function stateOf(id)
    local point, anchor, x, y, w, h, scale, hidden = Layout.Get(id)
    return { point = point, anchor = anchor, x = x, y = y, w = w, h = h, scale = scale, hidden = hidden }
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

-- What EditorPanelSettings.lua (the settings section of the modules) builds on.
Panel.Shared = { WIDTH = WIDTH, PAD = PAD, ROW_H = ROW_H, GAP = GAP, FIELD_W = FIELD_W, parse = parse, round = round,
    kit = kit, raisePopup = raisePopup, frame = function() return frame end }

-- Build ----------------------------------------------------------------------------------------------------------------

local function newRow(key, text)
    local Kit = kit()
    local r = { key = key }
    r.label = Kit.Text(frame, "body", "small", "muted", "LEFT")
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
    local e = Kit.Edit(frame, FIELD_W, "")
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
    if not Kit or not stage then
        return false
    end
    -- The stage lets the game through; while the panel is open this layer under the overlays takes a click on
    -- empty space and closes the panel.
    catcher = CreateFrame("Button", nil, stage)
    catcher:SetAllPoints(stage)
    catcher:SetFrameLevel(stage:GetFrameLevel() + 3)
    catcher:EnableMouse(true)
    catcher:Hide()
    catcher:SetScript("OnMouseDown", function()
        Panel.Close()
    end)
    frame = CreateFrame("Frame", "ZenialUIEditorPanel", stage)
    frame:SetSize(WIDTH, 100)
    frame:SetFrameLevel(stage:GetFrameLevel() + View.LEVEL.toolbar + 10)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:Hide()
    D.panel(frame, { surface = "panel" })
    title = D.text(frame, "strong", "label")
    title:SetJustifyH("LEFT")
    title:SetWordWrap(false)
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -PAD)
    title:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -PAD)

    numberRow("x", "X", function(id, n)
        Editor.SetOffset(id, n, nil)
    end)
    numberRow("y", "Y", function(id, n)
        Editor.SetOffset(id, nil, n)
    end)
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

    local anchor = newRow("anchor", L("Verankerung", "Anchor"))
    anchor.widget = Kit.Select(frame, 124)
    anchor.frame = anchor.widget.frame
    anchor.widget.frame:HookScript("OnClick", raisePopup)

    local visible = newRow("hidden", L("Sichtbar", "Visible"))
    visible.widget = Kit.Switch(frame)
    visible.frame = visible.widget.frame

    sourceLabel = Kit.Text(frame, "body", "small", "muted", "LEFT")
    sourceLabel:SetText(L("Übernehmen aus", "Take over from"))
    local source = {}
    source.widget = Kit.Select(frame, WIDTH - 2 * PAD)
    source.frame = source.widget.frame
    source.widget.frame:HookScript("OnClick", raisePopup)
    rows.source = source

    takeButton = Kit.Button(frame)
    resetButton = Kit.Button(frame)
    return true
end

-- Puts the rows that apply to the item in a column and sizes the panel.
local function arrange(item)
    local y = PAD + 22
    for _, r in ipairs(order) do
        local on = true
        if r.key == "w" or r.key == "h" then
            on = item.spec.resizable == true
        elseif r.key == "scale" then
            on = item.scalable == true
        end
        r.label:SetShown(on)
        r.frame:SetShown(on)
        if on then
            r.label:ClearAllPoints()
            r.label:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -(y + 6))
            r.frame:ClearAllPoints()
            r.frame:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -y)
            y = y + ROW_H + GAP
        end
    end
    -- the module settings of the element (EditorPanelSettings.lua), when it registered any
    if Panel.Settings then
        y = Panel.Settings.Arrange(shownId, y)
    end
    sourceLabel:ClearAllPoints()
    sourceLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -(y + 4))
    y = y + 20
    rows.source.frame:ClearAllPoints()
    rows.source.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -y)
    y = y + ROW_H + GAP
    takeButton.frame:ClearAllPoints()
    takeButton.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -y)
    resetButton.frame:ClearAllPoints()
    resetButton.frame:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -y)
    y = y + ROW_H + PAD
    panelHeight = y
    frame:SetHeight(y)
end

-- Next to the overlay of the element, on the side with room, and inside the screen.
local function place(id)
    local env = Geo.env()
    local o = View.Overlay(id)
    local r = o and o.zuiRect
    local x, top
    if r then
        x = r.r + 8
        if x + WIDTH > env.W then
            x = r.l - 8 - WIDTH
        end
        top = r.t
    else
        x, top = (env.W - WIDTH) / 2, env.H / 2
    end
    x = max(0, min(x, env.W - WIDTH))
    top = max(panelHeight, min(top, env.H))
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", View.Stage(), "BOTTOMLEFT", x, top)
end

-- Values -----------------------------------------------------------------------------------------------------------------

local function setNumber(key, value)
    local r = rows[key]
    r.shown = tostring(round(value))
    r.widget:SetText(r.shown)
end

-- Shows the values of the shown element; `live` (a table like the drag state) shows the values of a drag in progress.
function Panel.Refresh(live)
    if not shownId or not frame or not frame:IsShown() then
        return
    end
    local item = Layout.Item(shownId)
    if not item then
        Panel.Close()
        return
    end
    local st = live or stateOf(shownId)
    setNumber("x", st.x)
    setNumber("y", st.y)
    setNumber("w", st.w)
    setNumber("h", st.h)
    setNumber("scale", st.scale * 100)
    if live then
        return
    end
    local id = shownId
    rows.anchor.widget:Configure({ values = { { "hud", "HUD" }, { "screen", L("Bildschirm", "Screen") } },
        current = st.anchor, onPick = function(value)
            if value ~= (select(2, Layout.Get(id))) then
                Editor.SwitchAnchor(id)
            end
        end })
    rows.hidden.widget:Configure({ on = st.hidden ~= true, onChange = function()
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
end

-- Open and close ----------------------------------------------------------------------------------------------------------

local function show(id)
    local item = Layout.Item(id)
    shownId = id
    title:SetText(item.spec.title or id)
    arrange(item)
    catcher:Show()
    frame:Show()
    place(id)
    Panel.Refresh()
end

-- The built parts for the tests: { frame, catcher, rows, take, reset, sources }.
function Panel.Parts()
    return { frame = frame, catcher = catcher, rows = rows, take = takeButton, reset = resetButton, sources = sources,
        settings = Panel.Settings and Panel.Settings.Parts() }
end

function Panel.IsOpen()
    return frame ~= nil and shownId ~= nil and frame:IsShown()
end

function Panel.Shown()
    return Panel.IsOpen() and shownId or nil
end

function Panel.Open(id)
    id = id or Editor.Selected()
    if not Editor.IsOpen() or not id or not Layout.Item(id) or not build() then
        return false
    end
    show(id)
    return true
end

function Panel.Close()
    if not frame or not frame:IsShown() then
        shownId = nil
        return
    end
    -- A value that is still being typed is applied before the panel goes.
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
    shownId = nil
    catcher:Hide()
    frame:Hide()
end

-- The panel follows the selection and goes with it.
function Panel.OnSelect(id)
    if not frame or not frame:IsShown() then
        return
    end
    if not id then
        Panel.Close()
    elseif id ~= shownId then
        show(id)
    end
end
