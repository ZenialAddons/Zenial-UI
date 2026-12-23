local ADDON, ns = ...

local C, E, D, L, AB = ns.C, ns.E, ns.D, ns.L, ns.AB

local type, pcall, tostring, ipairs = type, pcall, tostring, ipairs

-- Own key binding mode for the ZenialUI action bars. Blizzard's quick binding only recognises Blizzard's own buttons, so
-- it never sees these bars. The operation follows Blizzard_QuickKeybind/QuickKeybind.lua and the KeybindListener in
-- Blizzard_Settings_Shared/Blizzard_Keybindings.lua: hover a button, press a key (also mouse buttons 3 to 5 and the wheel);
-- the key goes to the Blizzard binding command of the button (SetBinding), a key that did something else is taken over,
-- then SaveBindings(GetCurrentBindingSet()). Esc over a button removes its first key (QuickKeybindFrameMixin:OnKeyDown,
-- ClearActionPrimaryBinding), Esc elsewhere ends the mode. Left and right click are never keys.
-- Nothing of Blizzard's frames is touched: the mode has its own panel and one mouse overlay per button. SetBinding,
-- SaveBindings and the override bindings are protected, so the mode only starts out of combat and ends with the fight
-- (PLAYER_REGEN_DISABLED still allows protected calls).

local KB = {}
AB.Keybind = KB

KB.overlays = {} -- [button] = overlay frame, created once per button and reused
KB.active = false

-- Buttons of other modules the mode offers too, each with a binding command of its own: show(true) brings the button up for the
-- mode and returns it (nil: not offered now), show(false) ends that.
local extras = {}

function KB.Add(command, show)
    extras[#extras + 1] = { command = command, show = show }
end

local panel, hover
local shown = {} -- the overlays of this run

-- Keys that are only a modifier: never taken as the key (IsKeyPressIgnoredForBinding does the same in the client).
local IGNORED = {
    LSHIFT = true, RSHIFT = true, SHIFT = true,
    LCTRL = true, RCTRL = true, CTRL = true,
    LALT = true, RALT = true, ALT = true,
    LMETA = true, RMETA = true, META = true,
    LWIN = true, RWIN = true,
}

-- Mouse buttons the mode accepts; left and right stay what they are.
local MOUSE = { MiddleButton = "BUTTON3", Button4 = "BUTTON4", Button5 = "BUTTON5" }

local function inFight()
    return C.inCombat() or (C.fighting and C.fighting()) or false
end

-- The Blizzard name of a key with the pressed modifiers (order ALT-CTRL-SHIFT-), nil when it is no usable key.
-- The client's own helpers are used when they exist.
function KB.Chord(key)
    if type(key) ~= "string" or key == "" or IGNORED[key] then
        return nil
    end
    if type(GetConvertedKeyOrButton) == "function" then
        local ok, converted = pcall(GetConvertedKeyOrButton, key)
        if ok and type(converted) == "string" and converted ~= "" then
            key = converted
        end
    end
    if IGNORED[key] then
        return nil
    end
    if type(IsKeyPressIgnoredForBinding) == "function" then
        local ok, ignored = pcall(IsKeyPressIgnoredForBinding, key)
        if ok and ignored then
            return nil
        end
    end
    if type(CreateKeyChordStringUsingMetaKeyState) == "function" then
        local ok, chord = pcall(CreateKeyChordStringUsingMetaKeyState, key)
        if ok and type(chord) == "string" and chord ~= "" then
            return chord
        end
    end
    return (IsAltKeyDown() and "ALT-" or "") .. (IsControlKeyDown() and "CTRL-" or "")
        .. (IsShiftKeyDown() and "SHIFT-" or "") .. key
end

local function currentSet()
    if type(GetCurrentBindingSet) == "function" then
        local set = GetCurrentBindingSet()
        if set then
            return set
        end
    end
    return ACCOUNT_BINDINGS or 1
end

local function context(command)
    local api = C_KeyBindings
    if api and type(api.GetBindingContextForAction) == "function" then
        local ok, value = pcall(api.GetBindingContextForAction, command)
        if ok then
            return value
        end
    end
    return nil
end

local function bindingName(command)
    if type(GetBindingName) == "function" then
        local ok, name = pcall(GetBindingName, command)
        if ok and type(name) == "string" and name ~= "" then
            return name
        end
    end
    local name = _G["BINDING_NAME_" .. tostring(command)]
    if type(name) == "string" and name ~= "" then
        return name
    end
    return tostring(command)
end

local function keyText(key)
    if type(GetBindingText) == "function" then
        local ok, text = pcall(GetBindingText, key)
        if ok and type(text) == "string" and text ~= "" then
            return text
        end
    end
    return AB.ShortKey(key)
end

-- Binding ------------------------------------------------------------------------------------------------------------------

-- Gives `command` the key as its first key (the second one stays); the key is taken from whatever command held it.
-- Returns true, or false when the client refused, plus the command the key was taken from.
local function assign(command, key)
    local ctx = context(command)
    local old1, old2 = GetBindingKey(command, nil, ctx)
    local previous = GetBindingAction(key, nil, ctx)
    if previous == "" or previous == command then
        previous = nil
    end
    if old1 then
        SetBinding(old1, nil, ctx)
    end
    if old2 then
        SetBinding(old2, nil, ctx)
    end
    SetBinding(key, nil, ctx)
    local ok = SetBinding(key, command, ctx)
    if ok then
        if old2 and old2 ~= key then
            SetBinding(old2, command, ctx)
        end
    else
        if old1 then
            SetBinding(old1, command, ctx)
        end
        if old2 then
            SetBinding(old2, command, ctx)
        end
    end
    SaveBindings(currentSet())
    return ok and true or false, previous
end

-- Removes the first key of `command` (a second key stays). Returns whether there was one.
local function clearFirst(command)
    local ctx = context(command)
    local key1 = GetBindingKey(command, nil, ctx)
    if not key1 then
        return false
    end
    SetBinding(key1, nil, ctx)
    SaveBindings(currentSet())
    return true
end

-- Panel text --------------------------------------------------------------------------------------------------------------------

local function say(text)
    if panel then
        panel.result:SetText(text or "")
    end
end

local function refresh()
    for i = 1, #shown do
        local o = shown[i]
        o.key:SetText(AB.KeyText(o.button))
    end
end

local function tooltip(o)
    if not (GameTooltip and GameTooltip.SetOwner) then
        return
    end
    local command = AB.BindingCommand(o.button)
    GameTooltip:SetOwner(o, "ANCHOR_RIGHT")
    GameTooltip:AddLine(bindingName(command), 1, 1, 1)
    local keys = { GetBindingKey(command) }
    if #keys > 0 then
        for i = 1, #keys do
            GameTooltip:AddLine(keyText(keys[i]), 0.5, 1, 0.5)
        end
        GameTooltip:AddLine(L("Esc entfernt die Taste.", "Esc clears the key."), 0.8, 0.8, 0.8)
    else
        GameTooltip:AddLine(L("Nicht belegt", "Not bound"), 1, 0.4, 0.4)
        GameTooltip:AddLine(L("Taste drücken zum Belegen.", "Press a key to bind it."), 0.8, 0.8, 0.8)
    end
    GameTooltip:Show()
end

local function hideTooltip()
    if GameTooltip and GameTooltip.Hide then
        GameTooltip:Hide()
    end
end

local function afterChange()
    AB.UpdateHotkeys() -- the key text of the buttons follows at once
    if not inFight() then
        AB.MirrorBindings() -- and so do the override bindings that fire the buttons
    end
    refresh()
    if hover then
        tooltip(hover)
    end
end

-- A key for the hovered button.
local function press(key)
    local o = hover
    if not o or inFight() then
        return
    end
    local ok, done, previous = pcall(assign, AB.BindingCommand(o.button), key)
    if not ok or not done then
        say(L("Die Taste konnte nicht belegt werden.", "The key could not be bound."))
    elseif previous then
        say(string.format(L("Belegt. Vorher bei: %s", "Bound. Before: %s"), bindingName(previous)))
    else
        say(L("Belegt.", "Bound."))
    end
    afterChange()
end

local function clear()
    local o = hover
    if not o or inFight() then
        return
    end
    local ok, had = pcall(clearFirst, AB.BindingCommand(o.button))
    if not ok then
        say(L("Die Taste konnte nicht entfernt werden.", "The key could not be removed."))
    elseif had then
        say(L("Taste entfernt.", "Key removed."))
    else
        say(L("Nicht belegt.", "Not bound."))
    end
    afterChange()
end

function KB.OnKey(input)
    if inFight() then
        KB.Stop("combat")
        return
    end
    if input == "ESCAPE" then
        if hover then
            clear()
        else
            KB.Stop()
        end
        return
    end
    local key = KB.Chord(input)
    if key then
        press(key)
    end
end

-- Overlays and panel --------------------------------------------------------------------------------------------------------

local function overlayFor(b)
    local o = KB.overlays[b]
    if o then
        return o
    end
    o = CreateFrame("Frame", nil, UIParent)
    o:SetFrameStrata("DIALOG")
    o:SetFrameLevel(20)
    o:EnableMouse(true)
    o:EnableMouseWheel(true)
    o.button = b
    o.fill = o:CreateTexture(nil, "BACKGROUND")
    o.fill:SetAllPoints(o)
    o.edges = {}
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local t = o:CreateTexture(nil, "BORDER")
        if side == "TOP" or side == "BOTTOM" then
            t:SetPoint(side .. "LEFT", o, side .. "LEFT", 0, 0)
            t:SetPoint(side .. "RIGHT", o, side .. "RIGHT", 0, 0)
            t:SetHeight(2)
        else
            t:SetPoint("TOP" .. side, o, "TOP" .. side, 0, 0)
            t:SetPoint("BOTTOM" .. side, o, "BOTTOM" .. side, 0, 0)
            t:SetWidth(2)
        end
        o.edges[#o.edges + 1] = t
    end
    o.key = D.text(o, "strong", "small", "OUTLINE")
    o.key:SetPoint("TOPRIGHT", o, "TOPRIGHT", -2, -2)
    o:SetScript("OnEnter", function(self)
        hover = self
        self:Paint(true)
        tooltip(self)
    end)
    o:SetScript("OnLeave", function(self)
        if hover == self then
            hover = nil
        end
        self:Paint(false)
        hideTooltip()
    end)
    o:SetScript("OnMouseDown", function(_, button)
        local key = MOUSE[button]
        if key and not inFight() then
            local chord = KB.Chord(key)
            if chord then
                press(chord)
            end
        end
    end)
    o:SetScript("OnMouseWheel", function(_, delta)
        if not inFight() then
            local chord = KB.Chord(delta > 0 and "MOUSEWHEELUP" or "MOUSEWHEELDOWN")
            if chord then
                press(chord)
            end
        end
    end)
    function o:Paint(lit)
        local r, g, b2 = D.color("accent")
        self.fill:SetColorTexture(r, g, b2, lit and 0.35 or 0.15)
        for i = 1, #self.edges do
            self.edges[i]:SetColorTexture(r, g, b2, lit and 1 or 0.7)
        end
    end
    KB.overlays[b] = o
    return o
end

local function buildPanel()
    if panel then
        return panel
    end
    panel = CreateFrame("Frame", nil, UIParent)
    panel:SetFrameStrata("DIALOG")
    panel:SetFrameLevel(40)
    panel:SetSize(440, 76)
    panel:SetPoint("TOP", UIParent, "TOP", 0, -70)
    panel:EnableMouse(true)
    D.panel(panel, { surface = "raised" })
    panel.title = D.text(panel, "strong", "body")
    panel.title:SetPoint("TOPLEFT", panel, "TOPLEFT", 12, -10)
    panel.title:SetText(L("Tastenbelegung ändern", "Change key bindings"))
    panel.hint = D.text(panel, "body", "small")
    panel.hint:SetPoint("TOPLEFT", panel.title, "BOTTOMLEFT", 0, -6)
    panel.hint:SetText(L("Knopf überfahren und Taste drücken. Esc entfernt die Taste.",
        "Hover a button and press a key. Esc clears the key."))
    panel.result = D.text(panel, "body", "small")
    panel.result:SetPoint("TOPLEFT", panel.hint, "BOTTOMLEFT", 0, -4)
    panel.result:SetTextColor(D.color("accent"))
    panel.done = CreateFrame("Button", nil, panel)
    panel.done:SetSize(84, 26)
    panel.done:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -10, -10)
    panel.done.panel = D.panel(panel.done, { surface = "panel", shadow = false })
    panel.done.text = D.text(panel.done, "strong", "small")
    panel.done.text:SetPoint("CENTER", panel.done, "CENTER", 0, 0)
    panel.done.text:SetText(L("Fertig", "Done"))
    panel.done:SetScript("OnClick", function()
        KB.Stop()
    end)
    panel:SetScript("OnKeyDown", function(_, input)
        KB.OnKey(input)
    end)
    panel:Hide()
    return panel
end

-- Every button of an enabled bar that has a binding command and shows now (the empty slots show while the mode is on).
local function collect()
    local out = {}
    local lists = { AB.list, AB.specialList }
    for l = 1, #lists do
        local list = lists[l]
        for i = 1, #list do
            local b = list[i]
            if b.zuiBar and b.zuiIndex and b:IsVisible() then
                out[#out + 1] = b
            end
        end
    end
    for i = 1, #extras do
        local b = extras[i].show(true)
        if b and b:IsVisible() then
            b.zuiCommand = extras[i].command
            out[#out + 1] = b
        end
    end
    return out
end

-- Entry ------------------------------------------------------------------------------------------------------------------------

-- Whether the mode can start now, and a plain sentence when it cannot.
function KB.State()
    if inFight() then
        return false, L("Im Kampf nicht möglich.", "Not possible in combat.")
    end
    if AB.passive or (#AB.list == 0 and #(AB.specialList or {}) == 0) then
        return false, L("Keine Aktionsleiste aktiv.", "No action bar is active.")
    end
    return true
end

function KB.Start()
    if KB.active then
        return true
    end
    if not KB.State() then
        return false
    end
    KB.gridBefore = AB.grid
    AB.SetGrid(true) -- empty slots show, like Blizzard's grids while its quick binding runs
    buildPanel()
    shown = {}
    local buttons = collect()
    for i = 1, #buttons do
        local o = overlayFor(buttons[i])
        o:ClearAllPoints()
        o:SetAllPoints(buttons[i])
        o:Paint(false)
        o.key:SetText(AB.KeyText(buttons[i]))
        o:Show()
        shown[#shown + 1] = o
    end
    hover = nil
    say("")
    panel:Show()
    panel:EnableKeyboard(true)
    panel:SetPropagateKeyboardInput(false) -- the keys belong to the mode, not to the bindings or the chat
    KB.active = true
    E.On("PLAYER_REGEN_DISABLED", function()
        KB.Stop("combat")
    end, "ab_keybind")
    E.On("ZUI_EDITOR", function(_, open)
        if open then
            KB.Stop()
        end
    end, "ab_keybind")
    E.On("UPDATE_BINDINGS", refresh, "ab_keybind")
    E.Fire("ZUI_KEYBIND_MODE", true)
    return true
end

function KB.Stop(reason)
    if not KB.active then
        return
    end
    KB.active = false
    E.OffAll("ab_keybind")
    hover = nil
    hideTooltip()
    for i = 1, #shown do
        shown[i]:Hide()
    end
    shown = {}
    panel:EnableKeyboard(false)
    if not C.inCombat() then
        panel:SetPropagateKeyboardInput(true)
    end
    panel:Hide()
    AB.SetGrid(KB.gridBefore == true)
    for i = 1, #extras do
        extras[i].show(false)
    end
    if reason == "combat" then
        ns.Print(L("Die Tastenbelegung wurde wegen des Kampfes beendet.", "Key binding mode ended because of combat."))
    end
    E.Fire("ZUI_KEYBIND_MODE", false)
end
