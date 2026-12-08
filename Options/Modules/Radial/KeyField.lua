local ADDON, ns = ...

-- The "press a key" field of the radial menu: writes the Blizzard key binding (command ZENIALUI_RADIAL<n>) of a ring, so the
-- key also shows up in Blizzard's key binding window. Secure.lua mirrors it onto the ring (UPDATE_BINDINGS).
-- Click starts the capture, the next key (or mouse button 3 to 5) is taken, Esc cancels, right click clears the binding.
-- A key that already does something else is not taken over silently: the field names the action and offers "Ersetzen".
-- Key bindings are protected, so the field is switched off during the fight.

local C, E, D, L = ns.C, ns.E, ns.D, ns.L
local RX = ns.RadialSecure

local type, tostring, ipairs = type, tostring, ipairs

local RK = {}
ns.RadialKeyField = RK

-- Keys that are only a modifier, and Esc: never taken as the key.
local IGNORED = {
    LSHIFT = true, RSHIFT = true, SHIFT = true,
    LCTRL = true, RCTRL = true, CTRL = true,
    LALT = true, RALT = true, ALT = true,
    LMETA = true, RMETA = true, META = true,
    LWIN = true, RWIN = true,
    ESCAPE = true,
}

-- Mouse buttons the field accepts (left and right stay operation of the field itself).
local MOUSE = { MiddleButton = "BUTTON3", Button4 = "BUTTON4", Button5 = "BUTTON5" }

local function command(n)
    return RX.COMMAND .. n
end

-- The Blizzard name of a pressed key with its modifiers (order ALT-CTRL-SHIFT-), or nil when it is no usable key.
function RK.KeyFromInput(key, shift, ctrl, alt)
    if type(key) ~= "string" or key == "" or IGNORED[key] then
        return nil
    end
    return (alt and "ALT-" or "") .. (ctrl and "CTRL-" or "") .. (shift and "SHIFT-" or "") .. key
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

local function save()
    SaveBindings(currentSet())
end

-- Gives the old keys of the ring back, binds `key`, saves. A key bound elsewhere moves over (the client takes it away).
local function bind(n, key)
    local cmd = command(n)
    local old = { GetBindingKey(cmd) }
    for i = 1, #old do
        if old[i] ~= key then
            SetBinding(old[i])
        end
    end
    SetBinding(key, cmd)
    save()
    return true
end

local function unbind(n)
    local old = { GetBindingKey(command(n)) }
    for i = 1, #old do
        SetBinding(old[i])
    end
    save()
    return true
end

-- "ok", or "conflict" plus the command that holds the key, or "combat" (nothing is touched).
function RK.Apply(n, key)
    if type(key) ~= "string" or key == "" then
        return nil
    end
    if C.inCombat() then
        return "combat"
    end
    local action = GetBindingAction(key)
    if action ~= nil and action ~= "" and action ~= command(n) then
        return "conflict", action
    end
    if C.guard("radial.keyfield.bind", bind, n, key) then
        return "ok"
    end
    return nil
end

-- Takes the key although it was bound to something else.
function RK.Confirm(n, key)
    if type(key) ~= "string" or key == "" or C.inCombat() then
        return false
    end
    return C.guard("radial.keyfield.bind", bind, n, key) == true
end

function RK.Clear(n)
    if C.inCombat() then
        return false
    end
    return C.guard("radial.keyfield.unbind", unbind, n) == true
end

-- Text ----------------------------------------------------------------------------------------------------------------------

local function shortKey(key)
    if type(GetBindingText) == "function" then
        local ok, text = pcall(GetBindingText, key)
        if ok and type(text) == "string" and text ~= "" then
            return text
        end
    end
    local AB = ns.AB
    if AB and type(AB.ShortKey) == "function" then
        local text = AB.ShortKey(key)
        if type(text) == "string" and text ~= "" then
            return text
        end
    end
    return key
end

local function boundText(n)
    local keys = { GetBindingKey(command(n)) }
    if #keys == 0 then
        return L("Nicht belegt", "Not bound")
    end
    for i = 1, #keys do
        keys[i] = shortKey(keys[i])
    end
    return table.concat(keys, ", ")
end

local function actionName(action)
    local name = _G["BINDING_NAME_" .. tostring(action)]
    if type(name) == "string" and name ~= "" then
        return name
    end
    return tostring(action)
end

-- The field -----------------------------------------------------------------------------------------------------------------

local fields = {}

-- Combat for this field: the lock (C.inCombat) or the fight flag, which is already set at PLAYER_REGEN_DISABLED while
-- the protected calls are still allowed.
local function inFight()
    return C.inCombat() or (C.fighting and C.fighting()) or false
end

local function stopCapture(field)
    local was = field.capturing
    field.capturing = false
    local b = field.button
    b:EnableKeyboard(false)
    if was and b.SetPropagateKeyboardInput and not C.inCombat() then
        b:SetPropagateKeyboardInput(true)
    end
end

local function refresh(field)
    local b = field.button
    if inFight() then
        stopCapture(field)
        field.conflict = nil
        b:Disable()
        field.replace:Hide()
        field.text:SetText(L("Nach dem Kampf möglich", "Possible after combat"))
        return
    end
    b:Enable()
    if field.capturing then
        field.replace:Hide()
        field.text:SetText(L("Taste drücken …", "Press a key …"))
    elseif field.conflict then
        field.replace:Show()
        field.text:SetText(string.format(L("Belegt mit: %s", "In use by: %s"), actionName(field.conflict.action)))
    else
        field.replace:Hide()
        field.text:SetText(boundText(field.n))
    end
end

local function take(field, key)
    stopCapture(field)
    local result, action = RK.Apply(field.n, key)
    field.conflict = result == "conflict" and { key = key, action = action } or nil
    refresh(field)
end

local function keyDown(field, key)
    if not field.capturing then
        return
    end
    if key == "ESCAPE" then
        stopCapture(field)
        refresh(field)
        return
    end
    local full = RK.KeyFromInput(key, IsShiftKeyDown(), IsControlKeyDown(), IsAltKeyDown())
    if full then
        take(field, full)
    end
end

local function mouseDown(field, button)
    local key = field.capturing and MOUSE[button]
    if key then
        take(field, RK.KeyFromInput(key, IsShiftKeyDown(), IsControlKeyDown(), IsAltKeyDown()))
    end
end

local function click(field, button)
    if inFight() then
        return
    end
    if button == "RightButton" then
        stopCapture(field)
        field.conflict = nil
        RK.Clear(field.n)
        refresh(field)
        return
    end
    field.conflict = nil
    field.capturing = true
    local b = field.button
    b:EnableKeyboard(true)
    if b.SetPropagateKeyboardInput then
        b:SetPropagateKeyboardInput(false)
    end
    refresh(field)
end

local function skin(frame)
    local Controls = ns.Controls
    if Controls and Controls.Field then
        Controls.Field(frame)
        frame:HookScript("OnEnter", function() Controls.StyleField(frame, "hover") end)
        frame:HookScript("OnLeave", function() Controls.StyleField(frame, nil) end)
    end
end

-- A field for ring n inside `parent`. The caller places field.frame.
function RK.Create(parent, n)
    local field = { n = n }
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(230, 26)
    local button = CreateFrame("Button", nil, frame)
    button:SetSize(150, 26)
    button:SetPoint("LEFT", frame, "LEFT", 0, 0)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    skin(button)
    local text = D.text(button, "body", "body")
    text:SetPoint("LEFT", button, "LEFT", 8, 0)
    text:SetPoint("RIGHT", button, "RIGHT", -8, 0)
    text:SetJustifyH("LEFT")
    local replace = CreateFrame("Button", nil, frame)
    replace:SetSize(72, 26)
    replace:SetPoint("LEFT", button, "RIGHT", 8, 0)
    replace:RegisterForClicks("LeftButtonUp")
    skin(replace)
    local replaceText = D.text(replace, "body", "body")
    replaceText:SetPoint("CENTER", replace, "CENTER", 0, 0)
    replaceText:SetText(L("Ersetzen", "Replace"))
    replace:Hide()

    field.frame, field.button, field.text, field.replace = frame, button, text, replace
    button:SetScript("OnClick", function(_, mouse) click(field, mouse) end)
    button:SetScript("OnKeyDown", function(_, key) keyDown(field, key) end)
    button:SetScript("OnMouseDown", function(_, mouse) mouseDown(field, mouse) end)
    button:SetScript("OnHide", function()
        stopCapture(field)
        field.conflict = nil
    end)
    replace:SetScript("OnClick", function()
        local conflict = field.conflict
        field.conflict = nil
        if conflict then
            RK.Confirm(n, conflict.key)
        end
        refresh(field)
    end)
    function field:Refresh()
        refresh(self)
    end
    fields[#fields + 1] = field
    frame:HookScript("OnShow", function() RK.fieldShown(field) end)
    frame:HookScript("OnHide", function() RK.fieldHidden(field) end)
    refresh(field)
    if frame:IsVisible() then
        RK.fieldShown(field)
    end
    return field
end

-- The text follows the binding window and the fight, but only while a field is shown: the events are registered with the
-- first shown field and given back with the last one hidden.
local function refreshAll()
    for _, field in ipairs(fields) do
        C.guard("radial.keyfield.refresh", refresh, field)
    end
end

local shown = {}

local function fieldShown(field)
    local first = next(shown) == nil
    shown[field] = true
    if first then
        E.On("UPDATE_BINDINGS", refreshAll, "radialkeyfield")
        E.On("PLAYER_REGEN_DISABLED", refreshAll, "radialkeyfield")
        E.On("PLAYER_REGEN_ENABLED", refreshAll, "radialkeyfield")
    end
    C.guard("radial.keyfield.refresh", refresh, field)
end

local function fieldHidden(field)
    shown[field] = nil
    if next(shown) == nil then
        E.OffAll("radialkeyfield")
    end
end
RK.fieldShown, RK.fieldHidden = fieldShown, fieldHidden
