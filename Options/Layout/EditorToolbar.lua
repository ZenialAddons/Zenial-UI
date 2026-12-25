local ADDON, ns = ...

local D, Layout = ns.D, ns.Layout
local Editor = ns.Editor
local Geo, View, History = Editor.Geo, Editor.View, Editor.History
local L = ns.L

local format = string.format

-- The toolbar of the layout editor: a compact movable panel at the top centre. Built on the first Open. Under the buttons: the
-- edited layout with what it is used for (#47), the values of the chosen element and one line of help for what can be done
-- now. Lines without content are not shown and the bar gets lower.
local Toolbar = { HEIGHT = 136 }
Editor.Toolbar = Toolbar

local SPACINGS = { 4, 8, 16, 32 }
local GROUPS = { 0, 5, 10, 25, 40 }
local CONFIRM_SECONDS = 4

local bar, status, hint, layoutName, scope, tip
local buttons = {}
Toolbar.buttons = buttons
local confirmArmed = false
local armGeneration = 0
local armedLayout, armedSelection -- what the first click named; another layout or element cancels the confirmation

-- Tooltip -----------------------------------------------------------------------------------------------------------------------

local function showTip(button)
    local text = button.zuiTip and button.zuiTip()
    if not text or text == "" then
        return
    end
    if not tip then
        tip = CreateFrame("Frame", nil, View.Stage())
        tip:SetFrameLevel(View.LEVEL.toolbar + 20)
        D.panel(tip, { surface = "raised", shadow = false })
        tip.text = D.text(tip, "body", "small")
        tip.text:SetPoint("CENTER", tip, "CENTER", 0, 0)
        tip:Hide()
    end
    tip.text:SetText(text)
    local _, lines = string.gsub(text, "\n", "")
    tip:SetSize(tip.text:GetStringWidth() + 18, 24 + lines * 14)
    tip:ClearAllPoints()
    tip:SetPoint("TOP", button, "BOTTOM", 0, -6)
    tip:Show()
end

local function hideTip()
    if tip then
        tip:Hide()
    end
end

-- Buttons ------------------------------------------------------------------------------------------------------------------------

local function paint(b)
    local panel = b.zuiPanel
    local lit = b.zuiActive or b.zuiHover
    if b.zuiDisabled then
        panel:SetBorderColor(D.color("line"))
    elseif lit then
        panel:SetBorderColor(D.color("accent"))
    else
        panel:SetBorderColor(D.color("lineStrong"))
    end
    local key = b.zuiDisabled and "muted" or (b.zuiActive and "accent" or "text")
    local r, g, bl = D.color(key)
    local a = b.zuiDisabled and 0.45 or 1
    if b.zuiIcon then
        b.zuiIcon:SetVertexColor(r, g, bl, a)
    end
    if b.zuiText then
        b.zuiText:SetTextColor(r, g, bl, a)
    end
end

-- opts: icon or label, tip (function returning text), click (function).
local function button(width, opts)
    local b = CreateFrame("Button", nil, bar)
    b:SetSize(width, 26)
    b:SetFrameLevel(View.LEVEL.toolbar + 2)
    b.zuiPanel = D.panel(b, { surface = "raised", shadow = false })
    if opts.icon then
        b.zuiIcon = b:CreateTexture(nil, "ARTWORK")
        b.zuiIcon:SetSize(16, 16)
        b.zuiIcon:SetPoint("CENTER", b, "CENTER", 0, 0)
        D.setIcon(b.zuiIcon, opts.icon)
    end
    if opts.label then
        b.zuiText = D.text(b, "strong", "small")
        b.zuiText:SetPoint("CENTER", b, "CENTER", 0, 0)
        b.zuiText:SetText(opts.label)
    end
    b.zuiTip = opts.tip
    b:SetScript("OnClick", function()
        if not b.zuiDisabled then
            opts.click()
        end
    end)
    b:SetScript("OnEnter", function()
        b.zuiHover = true
        paint(b)
        showTip(b)
    end)
    b:SetScript("OnLeave", function()
        b.zuiHover = false
        paint(b)
        hideTip()
    end)
    D.register(b, paint)
    paint(b)
    buttons[#buttons + 1] = b
    return b
end

local function setState(b, active, disabled)
    b.zuiActive, b.zuiDisabled = active == true, disabled == true
    paint(b)
end

-- Actions -----------------------------------------------------------------------------------------------------------------------

local function cycle(list, value)
    for i = 1, #list do
        if list[i] == value then
            return list[i % #list + 1]
        end
    end
    return list[1]
end

local function disarm(generation)
    if generation ~= armGeneration then
        return
    end
    confirmArmed = false
    if bar and buttons.resetAll then
        Toolbar.Refresh()
    end
end

local function resetAll()
    if not confirmArmed then
        confirmArmed = true
        armedLayout, armedSelection = Layout.active, Editor.Selected()
        armGeneration = armGeneration + 1
        local generation = armGeneration
        if C_Timer and C_Timer.After then
            C_Timer.After(CONFIRM_SECONDS, function()
                disarm(generation)
            end)
        end
        Toolbar.Refresh()
        return
    end
    confirmArmed = false
    Editor.ResetAll()
end

local function togglePreview(key)
    local active = ns.Preview.active
    if active then
        ns.Preview.Set(key, not active[key])
    end
end

-- Build -----------------------------------------------------------------------------------------------------------------------------

function Toolbar.Build()
    if bar then
        return bar
    end
    local stage = View.Stage()
    bar = CreateFrame("Frame", "ZenialUIEditorToolbar", stage)
    bar:SetFrameLevel(View.LEVEL.toolbar)
    bar:SetPoint("TOP", stage, "TOP", 0, -14)
    bar:SetSize(660, Toolbar.HEIGHT)
    bar:SetClampedToScreen(true)
    bar:SetMovable(true)
    bar:EnableMouse(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)
    bar:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
    end)
    D.panel(bar, { surface = "panel", edge = "TOP" })

    local gap = 4
    local x = 10
    local function put(widget, width, space)
        widget:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -10)
        x = x + width + (space or gap)
    end

    -- layout switch
    buttons.prev = button(26, { icon = "left", click = function()
        Editor.SwitchLayout(-1)
    end, tip = function()
        return L("Vorheriges Layout", "Previous layout")
    end })
    put(buttons.prev, 26)
    layoutName = D.text(bar, "strong", "label")
    layoutName:SetSize(120, 26)
    layoutName:SetJustifyH("CENTER")
    layoutName:SetWordWrap(false)
    layoutName:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -10)
    x = x + 120 + gap
    buttons.next = button(26, { icon = "right", click = function()
        Editor.SwitchLayout(1)
    end, tip = function()
        return L("Nächstes Layout", "Next layout")
    end })
    put(buttons.next, 26, 14)

    -- grid and snapping
    buttons.grid = button(26, { icon = "grid", click = function()
        Editor.SetGrid(not View.gridOn, View.spacing)
    end, tip = function()
        return L("Raster umschalten", "Toggle grid")
    end })
    put(buttons.grid, 26)
    buttons.spacing = button(34, { label = tostring(View.spacing), click = function()
        Editor.SetGrid(View.gridOn, cycle(SPACINGS, View.spacing))
    end, tip = function()
        return format(L("Rasterabstand wechseln (%d)", "Change grid spacing (%d)"), View.spacing)
    end })
    put(buttons.spacing, 34)
    buttons.snap = button(26, { icon = "magnet", click = function()
        Editor.SetSnap(not Editor.snap)
    end, tip = function()
        return L("Einrasten umschalten (Umschalttaste pausiert)", "Toggle snapping (Shift pauses it)")
    end })
    put(buttons.snap, 26)
    buttons.bags = button(26, { icon = "bags", click = function()
        Editor.SetBagsHidden(not View.bagsOff)
    end, tip = function()
        return View.bagsOff and L("Taschen und Bank zeigen", "Show bags and bank")
            or L("Taschen und Bank ausblenden", "Hide bags and bank")
    end })
    put(buttons.bags, 26, 14)

    -- history and reset
    buttons.undo = button(26, { icon = "undo", click = function()
        Editor.Undo()
    end, tip = function()
        return L("Rückgängig (Strg+Z)", "Undo (Ctrl+Z)")
    end })
    put(buttons.undo, 26)
    buttons.redo = button(26, { icon = "redo", click = function()
        Editor.Redo()
    end, tip = function()
        return L("Wiederholen (Strg+Y)", "Redo (Ctrl+Y)")
    end })
    put(buttons.redo, 26, 14)
    buttons.resetItem = button(26, { icon = "reset", click = function()
        Editor.ResetSelected()
    end, tip = function()
        return L("Gewähltes Element zurücksetzen (Entf)", "Reset selected item (Del)")
    end })
    put(buttons.resetItem, 26)
    buttons.resetAll = button(136, { label = L("Layout zurücksetzen", "Reset layout"), click = resetAll, tip = function()
        return format(L("Layout „%s“ komplett zurücksetzen (zweimal klicken)", "Reset layout \"%s\" completely (click twice)"),
            Layout.active or "")
    end })
    put(buttons.resetAll, 136, 14)

    -- visibility and anchor of the selected item
    buttons.hide = button(26, { icon = "eye", click = function()
        Editor.ToggleHidden()
    end, tip = function()
        return L("Gewähltes Element ein-/ausblenden", "Show or hide the selected item")
    end })
    put(buttons.hide, 26)
    buttons.anchor = button(78, { label = "HUD", click = function()
        Editor.SwitchAnchor()
    end, tip = function()
        return L("Verankerung wechseln (HUD-Fläche oder Bildschirm)",
            "Switch anchor (HUD area or screen)")
    end })
    put(buttons.anchor, 78, 14)
    buttons.done = button(64, { label = L("Fertig", "Done"), click = function()
        Editor.Close()
    end, tip = function()
        return L("Editor schließen (Esc)", "Close the editor (Esc)")
    end })
    put(buttons.done, 64, 8)
    -- the keys and mouse actions of the editor, on hover
    buttons.help = button(26, { label = "?", click = function() end, tip = function()
        return L("Klick: Element wählen\nUmschalt + Klick: Auswahl erweitern oder verkleinern\nZiehen: Auswahl verschieben\n"
            .. "Pfeiltasten: 1 Pixel verschieben, mit Umschalt 10\n"
            .. "Mausrad: Größe des gewählten, skalierbaren Elements unter dem Mauszeiger ändern\n"
            .. "Entf: gewähltes Element zurücksetzen\nStrg + Z / Strg + Y: Rückgängig / Wiederholen\n"
            .. "Esc: laufende Aktion abbrechen, sonst Auswahl aufheben; ohne Auswahl den Editor schließen",
            "Click: select an element\nShift + click: extend or shrink the selection\nDrag: move the selection\n"
            .. "Arrow keys: move 1 pixel, 10 with Shift\n"
            .. "Mouse wheel: change the size of the selected, scalable element under the pointer\n"
            .. "Del: reset the selected element\nCtrl + Z / Ctrl + Y: undo / redo\n"
            .. "Esc: cancel the running action, else clear the selection; without a selection close the editor")
    end })
    put(buttons.help, 26)
    bar:SetWidth(x + 6)

    -- preview row
    x = 10
    local label = D.text(bar, "body", "small")
    label:SetTextColor(D.color("muted"))
    label:SetText(L("Vorschau", "Preview"))
    label:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -46)
    x = x + 66
    local function previewChip(key, text, tipDe, tipEn)
        local b = button(62, { label = text, click = function()
            togglePreview(key)
        end, tip = function()
            return L(tipDe, tipEn)
        end })
        b:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -42)
        x = x + 66
        buttons["preview_" .. key] = b
    end
    previewChip("target", L("Ziel", "Target"), "Ziel mit Zauber zeigen", "Show a target")
    previewChip("focus", L("Fokus", "Focus"), "Fokus zeigen", "Show a focus")
    previewChip("pet", L("Begleiter", "Pet"), "Begleiter zeigen", "Show a pet")
    previewChip("boss", L("Bosse", "Bosses"), "Boss-Frames zeigen", "Show boss frames")
    previewChip("casts", L("Zauber", "Casts"), "Zauberleisten zeigen", "Show cast bars")
    previewChip("auras", L("Auren", "Auras"), "Auren zeigen", "Show auras")
    x = x + 14
    local groupLabel = D.text(bar, "body", "small")
    groupLabel:SetTextColor(D.color("muted"))
    groupLabel:SetText(L("Gruppe", "Group"))
    groupLabel:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -46)
    x = x + 48
    for i = 1, #GROUPS do
        local size = GROUPS[i]
        local b = button(32, { label = tostring(size), click = function()
            if ns.Preview.active then
                ns.Preview.Set("group", size)
            end
        end, tip = function()
            return size == 0 and L("Keine Gruppe", "No group")
                or format(L("Gruppe mit %d Spielern", "Group of %d players"), size)
        end })
        b:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -42)
        x = x + 36
        buttons["group_" .. size] = b
    end
    if x + 6 > bar:GetWidth() then
        bar:SetWidth(x + 6)
    end
    -- the list of all elements (EditorList.lua), at the right end of the preview row
    buttons.list = button(88, { label = L("Elemente", "Elements"), click = function()
        if Editor.List then
            Editor.List.Toggle()
        end
    end, tip = function()
        return L("Alle Elemente suchen und auswählen", "Find and select any element")
    end })
    buttons.list:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -10, -42)

    -- the edited layout and what it is used for: "Heiler · Heiler, alle Situationen"
    scope = D.text(bar, "strong", "small")
    scope:SetJustifyH("LEFT")
    scope:SetWordWrap(false)
    scope:SetPoint("TOPLEFT", bar, "TOPLEFT", 12, -78)
    scope:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -12, -78)
    status = D.text(bar, "body", "small")
    status:SetTextColor(D.color("muted"))
    status:SetJustifyH("LEFT")
    status:SetWordWrap(false)
    status:SetPoint("TOPLEFT", bar, "TOPLEFT", 12, -98)
    status:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -12, -98)
    -- the help for what can be done now, dimmed, under the values of the chosen element (placed in Refresh)
    hint = D.text(bar, "body", "small")
    hint:SetTextColor(D.color("muted"))
    hint:SetAlpha(0.75)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(false)
    if bar:GetWidth() < 820 then
        bar:SetWidth(820) -- room for the hint line in both languages and the list button
    end
    return bar
end

-- Refresh -----------------------------------------------------------------------------------------------------------------------

-- "Mein Layout · Standard für alles", "Heiler · Heiler, alle Situationen · zum Bearbeiten gewählt" (held for the editor while
-- another layout would apply), a switch that waits for the end of combat.
local function scopeText()
    local name = Layout.active or ""
    local Kit = ns.Config and ns.Config.Kit
    local st = Layout.Status and Layout.Status()
    local held = st and st.held == name and Layout.Effective and Layout.Effective() ~= name
    local pending = st and st.pending and st.pending ~= name
    local text = name
    local users = Layout.Users and Layout.Users(name)
    if name == "Default" and not held and not pending and users and users.default and #users.entries == 0 and Kit
        and Kit.LayoutExceptions and #Kit.LayoutExceptions() == 0 then
        text = L("Gilt für alle Rollen und Situationen.", "Applies to all roles and situations.") -- the name is in the switch above
    elseif Kit and type(Kit.LayoutUse) == "function" then
        text = name .. " · " .. Kit.LayoutUse(name)
    end
    if held then
        text = text .. " · " .. L("zum Bearbeiten gewählt", "chosen for editing")
    end
    if pending then
        text = text .. " · " .. format(L("nach dem Kampf: %s", "after combat: %s"), st.pending)
    end
    return text
end

function Toolbar.Refresh()
    if not bar then
        return
    end
    local id = Editor.Selected()
    local item = id and Layout.Item(id)
    local point, anchor, w, h, scale, hidden, x, y, auto, autoBy
    if item then
        local st = Layout.State(id, Geo.env())
        anchor, hidden = st.anchor, st.hidden
        auto = st.auto and #Editor.Selection() == 1
        autoBy = st.autoBy
        local _, _, _, _, ax, ay, aw, ah, as, ap = Geo.resolve(item, st, Geo.env())
        x, y, w, h, scale, point = ax, ay, aw, ah, as, ap
    end
    if confirmArmed and (Layout.active ~= armedLayout or id ~= armedSelection) then
        confirmArmed = false -- another layout or element: the reset is not confirmed
    end
    layoutName:SetText(Layout.active or "")
    scope:SetText(scopeText())
    setState(buttons.grid, View.gridOn)
    buttons.spacing.zuiText:SetText(tostring(View.spacing))
    setState(buttons.spacing, false, not View.gridOn)
    setState(buttons.snap, Editor.snap)
    setState(buttons.bags, View.bagsOff)
    setState(buttons.undo, false, not History.CanUndo())
    setState(buttons.redo, false, not History.CanRedo())
    setState(buttons.resetItem, false, not item)
    buttons.resetAll.zuiText:SetText(confirmArmed and L("Bestätigen", "Confirm") or L("Layout zurücksetzen", "Reset layout"))
    setState(buttons.list, Editor.List ~= nil and Editor.List.IsOpen())
    setState(buttons.resetAll, confirmArmed)
    setState(buttons.hide, hidden == true, not item)
    D.setIcon(buttons.hide.zuiIcon, hidden and "eyeoff" or "eye")
    buttons.anchor.zuiText:SetText(item and (anchor == "screen" and L("Bildschirm", "Screen") or "HUD") or "HUD")
    setState(buttons.anchor, false, not item)
    local preview = ns.Preview.active
    for _, key in ipairs({ "target", "focus", "pet", "boss", "casts", "auras" }) do
        setState(buttons["preview_" .. key], preview ~= nil and preview[key] == true, preview == nil)
    end
    for i = 1, #GROUPS do
        setState(buttons["group_" .. GROUPS[i]], preview ~= nil and preview.group == GROUPS[i], preview == nil)
    end
    -- one line of help: what is going on first (confirmation, attaching, a place that is not yours), then what can be done
    local count = #Editor.Selection()
    local text
    if confirmArmed then
        text = format(L("Layout „%s“ wird zurückgesetzt. Zum Bestätigen noch einmal klicken.",
            "Layout \"%s\" will be reset. Click once more to confirm."), Layout.active or "")
    elseif Editor.Attaching() then
        text = L("Wähle das Element, dem die Auswahl folgen soll. Esc bricht ab.",
            "Choose the element the selection should follow. Esc cancels.")
    elseif auto and autoBy == "menublock" then
        text = L("Das Mikromenü folgt der Taschenleiste.", "The micro menu follows the bag bar.")
    elseif auto then
        text = L("Smart Layout legt die Position fest.", "Smart Layout sets the position.")
    elseif count == 0 then
        text = L("Ziehe ein Element an die gewünschte Stelle.", "Drag an element to the place you want.")
    elseif item and item.scalable and View.Hovered() == id then
        text = L("Drehe das Mausrad, um die Größe zu ändern.", "Turn the mouse wheel to change the size.")
    else
        text = L("Mit den Pfeiltasten verschiebst du die Auswahl pixelweise.", "Move the selection pixel by pixel with the arrow keys.")
    end
    hint:SetText(text)
    local line
    if item then
        line = format("%s · %d × %d · %d %% · %s", item.spec.title or id, math.floor(w + 0.5), math.floor(h + 0.5),
            math.floor(scale * 100 + 0.5), anchor == "screen" and L("Bildschirm", "Screen") or "HUD")
    elseif count > 1 then
        line = format(L("%d Elemente gewählt", "%d elements selected"), count)
    end
    local top = line and -116 or -98 -- an empty values line is not kept: the help moves up and the bar gets lower
    status:SetText(line or "")
    status:SetShown(line ~= nil)
    hint:ClearAllPoints()
    hint:SetPoint("TOPLEFT", bar, "TOPLEFT", 12, top)
    hint:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -12, top)
    bar:SetHeight(-top + 20)
    if Editor.List then
        Editor.List.Refresh()
    end
end

function Toolbar.Bar()
    return bar
end

function Toolbar.Status()
    return status
end

function Toolbar.Hint()
    return hint
end

-- The line with the edited layout and what it is used for.
function Toolbar.Scope()
    return scope
end

function Toolbar.Hide()
    hideTip()
    if Editor.List then
        Editor.List.Hide()
    end
    confirmArmed = false
end
