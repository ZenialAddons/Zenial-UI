local ADDON, ns = ...

local C = ns.C
local Startup = {}
ns.ProbeStartup = Startup

-- Save only fixed states and counts. Never store a character name, a key, or an API error string.
local function textState(ok, value)
    if not ok then
        return "error"
    elseif C.secret(value) then
        return "secret"
    elseif value == nil then
        return "nil"
    elseif type(value) ~= "string" then
        return "other"
    end
    return value == "" and "empty" or "present"
end

local function visibleState(region)
    local ok, visible = pcall(region.IsVisible, region)
    if ok then
        return C.plain(visible)
    end
end

local function labelState(label)
    if not label then
        return "missing"
    elseif visibleState(label) == false then
        return "hidden"
    end
    return textState(pcall(label.GetText, label))
end

local function bindingState(command)
    return textState(pcall(GetBindingKey, command))
end

local function count(states, state)
    states[state] = (states[state] or 0) + 1
end

local function sampleButton(hotkeys, AB, button)
    local visible = visibleState(button)
    if visible == false then
        return
    elseif visible == nil then
        hotkeys.visibilityUnknown = hotkeys.visibilityUnknown + 1
    end
    local cached = button.zuiHas == true
    local ok, has = pcall(C_ActionBar and C_ActionBar.HasAction, button.slot)
    has = ok and C.plain(has)
    if not ok or type(has) ~= "boolean" then
        hotkeys.actionUnknown = hotkeys.actionUnknown + 1
    elseif has ~= cached then
        hotkeys.actionMismatch = hotkeys.actionMismatch + 1
    end
    if not cached and has ~= true then
        return
    end
    local lookup = bindingState(AB.BindingCommand(button))
    if lookup == "nil" or lookup == "error" then
        local click = bindingState("CLICK " .. button:GetName() .. ":LeftButton")
        if lookup == "nil" or click ~= "nil" then
            lookup = click
        end
    end
    local label = labelState(button.zuiOv.hot)
    local cfg = AB.Cfg(button.zuiBar.n)
    hotkeys.slots = hotkeys.slots + 1
    if cfg and cfg.showHotkeys == true then
        hotkeys.enabled = hotkeys.enabled + 1
        if lookup == "present" and label ~= "present" and label ~= "secret" then
            hotkeys.boundWithoutLabel = hotkeys.boundWithoutLabel + 1
        end
    end
    count(hotkeys.lookup, lookup)
    count(hotkeys.cached, textState(true, button.zuiKeyText))
    count(hotkeys.label, label)
end

local function sampleHotkeys()
    local AB = ns.AB
    local buttons = AB and AB.list
    local hotkeys = {
        firstAction = bindingState("ACTIONBUTTON1"), breaker = C.broken["actionbars.binding"] == true,
        buttons = buttons and #buttons or 0, passive = AB ~= nil and AB.passive == true,
        slots = 0, enabled = 0, boundWithoutLabel = 0, lookup = {}, cached = {}, label = {},
        visibilityUnknown = 0, actionUnknown = 0, actionMismatch = 0,
    }
    for i = 1, hotkeys.buttons do
        sampleButton(hotkeys, AB, buttons[i])
    end
    return hotkeys
end

function Startup.Sample()
    local ok, first, surname = pcall(UnitName, "player")
    local frame = _G.ZenialUIUnit_player
    return {
        name = { first = textState(ok, first), surname = textState(ok, surname),
            enabled = frame ~= nil and frame.zuiNameOn == true, label = labelState(frame and frame.zuiName) },
        hotkeys = sampleHotkeys(),
    }
end
