local ADDON, ns = ...

local C = ns.C
local MM = ns.MM

local type, pairs, ipairs, select = type, pairs, ipairs, select

-- "Buttons on mouse-over only": the buttons other addons hang on the minimap (Button children of Minimap) are fully
-- transparent until the mouse is over the map or over one of them. Only the alpha changes: nothing is hidden, moved or
-- given another mouse state, and the remembered alpha comes back when the setting goes off. The own frames and the
-- frames of Blizzard's part (MM.IsBlizzardPart) are left alone. Nothing is touched or hooked while the setting is off or
-- the module does not run. The list of buttons is read at every trigger (map and button enter and leave, MM.Apply, the
-- setting), because addons add their buttons late.
local touched = setmetatable({}, { __mode = "k" }) -- button -> its alpha before the module made it transparent
local hooked = setmetatable({}, { __mode = "k" })

-- The module runs from the end of its OnEnable on (MM.state.started; Module.lua): its `active` flag is set only after
-- OnEnable returns, and there is no OnDisable.
local function wanted()
    local cfg = MM.Cfg()
    return MM.state.started == true and cfg ~= nil and cfg.buttonsOnHover == true
end

local function pack(...)
    return { n = select("#", ...), ... }
end

local PIN_NAMES = { "GatherMate", "HandyNotes", "Pin%d*$", "POI" }
local PIN_MIN_SIZE = 16 -- smaller buttons are map pins, not buttons
local LIB_PREFIX = "LibDBIcon10_"

-- True for a map pin of another addon (not a button): by its frame name or by its size. The Buttons of LibDBIcon are never pins.
-- Shared with the collector (Collector.lua), so that both treat the same children.
function MM.IsMapPin(button)
    local name = type(button.GetName) == "function" and C.plain(button:GetName()) or nil
    if type(name) == "string" and string.find(name, "^" .. LIB_PREFIX) then
        return false
    end
    if type(name) == "string" then
        for _, pattern in ipairs(PIN_NAMES) do
            if string.find(name, pattern) then
                return true
            end
        end
    end
    local w = type(button.GetWidth) == "function" and C.plain(button:GetWidth()) or nil
    local h = type(button.GetHeight) == "function" and C.plain(button:GetHeight()) or nil
    return type(w) == "number" and w < PIN_MIN_SIZE or type(h) == "number" and h < PIN_MIN_SIZE
end

-- The buttons to treat: Button children of the map that neither belong to the module nor to Blizzard's part.
local function list()
    local map, found = _G.Minimap, {}
    if type(map) ~= "table" or type(map.GetChildren) ~= "function" then
        return found
    end
    local children = pack(map:GetChildren())
    local parts = MM.BlizzardParts()
    for i = 1, children.n do
        local child = children[i]
        if type(child) == "table" and child ~= MM.frames.back and child ~= MM.frames.zone
            and type(child.IsObjectType) == "function" and type(child.SetAlpha) == "function"
            and child:IsObjectType("Button") and not MM.IsBlizzardPart(child, parts) and child ~= MM.frames.collector
            and not MM.IsMapPin(child) then
            found[#found + 1] = child
        end
    end
    return found
end

-- The collector (Collector.lua) reads the same list of children; buttons it collects are skipped in sync below, so this
-- setting then applies to the buttons left at the map only.
MM.ListMapButtons = list

local function isOver(frame)
    return type(frame) == "table" and type(frame.IsMouseOver) == "function" and frame:IsMouseOver() == true
end

-- The mouse is over the map or over one of the buttons.
local function pointerOn(buttons)
    if isOver(_G.Minimap) then
        return true
    end
    for i = 1, #buttons do
        if isOver(buttons[i]) then
            return true
        end
    end
    return false
end

local function setAlpha(button, value)
    button:SetAlpha(value)
    return true
end

local function nameOf(button)
    local name = type(button.GetName) == "function" and button:GetName() or nil
    return "minimap.buttons." .. (type(name) == "string" and name or "unnamed")
end

local sync

-- Everything that runs from a script of the client or of another addon is guarded.
local function run(shown)
    C.guard("minimap.buttons.sync", sync, shown)
end

local function hook(button)
    if hooked[button] or type(button.HookScript) ~= "function" then
        return
    end
    hooked[button] = true
    C.guard(nameOf(button) .. ".hook", function()
        button:HookScript("OnEnter", function()
            if wanted() then
                run(true)
            end
        end)
        button:HookScript("OnLeave", function()
            if wanted() then
                run(nil)
            end
        end)
        return true
    end)
end

-- Every button gets its remembered alpha (shown) or 0. `shown` nil: asks where the mouse is.
function sync(shown)
    local buttons = {}
    for _, button in ipairs(list()) do
        if not (MM.IsCollected and MM.IsCollected(button)) then
            buttons[#buttons + 1] = button
        end
    end
    if shown == nil then
        shown = pointerOn(buttons)
    end
    for i = 1, #buttons do
        local button = buttons[i]
        if touched[button] == nil then
            local ok, value = pcall(button.GetAlpha, button)
            touched[button] = ok and type(value) == "number" and value or 1
        end
        hook(button)
        C.guard(nameOf(button), setAlpha, button, shown and touched[button] or 0)
    end
end

-- The setting went off (or the module stopped): every button we touched gets its alpha back.
local function release()
    for button, alpha in pairs(touched) do
        C.guard(nameOf(button), setAlpha, button, alpha)
        touched[button] = nil
    end
end

-- The collector takes over a button that was transparent through this setting: returns the alpha it had before.
function MM.TakeOverButton(button)
    local alpha = touched[button]
    touched[button] = nil
    return alpha
end

-- Brings the buttons in line with the setting (MM.Apply, the setting itself). The collector goes first: what it collects
-- is no longer handled here, what it gives back is handled again.
function MM.SyncButtons()
    if MM.SyncCollector then
        MM.SyncCollector()
    end
    if wanted() then
        run(nil)
    else
        C.guard("minimap.buttons.release", release)
    end
end

-- The mouse enters or leaves the map (MM.OnMapEnter, MM.OnMapLeave).
function MM.OnButtonsHover(entered)
    if wanted() then
        run(entered == true or nil)
    end
end
