local ADDON, ns = ...

local C, E, L = ns.C, ns.E, ns.L

local type, pcall = type, pcall
local find = string.find

-- One visibility choice for every element: always, only in combat, only out of combat, on mouse-over, hidden.
--
-- The values and their texts live here (Visibility.Values), the effect for elements that only fade lives here too
-- (Visibility.Attach). The effect is the ALPHA of one carrier frame (0 or the base alpha, faded like the action
-- bars do): never Show or Hide, so it works on protected carriers in combat. A faded element keeps its mouse
-- state: the client does not stop a frame with alpha 0 from taking clicks, and nothing here changes that (no
-- EnableMouse, no hit rectangle: both would be protected calls on protected carriers).
--
-- Mouse-over: an element either gets its state pushed (spec.push, Visibility.Hover: enter and leave scripts of
-- unprotected buttons, see Extras.lua) or is checked by one shared, throttled ticker that only runs while at least
-- one element is in the mode "mouseover".
--
-- While the layout editor is open, a preview of the module runs (ns.Preview, spec.preview) or the element's own
-- preview says so, the element is fully visible.
--
-- The action bars 1 to 8 and the pet and stance bar keep their secure state driver (they must not take clicks when
-- hidden): they only use the values and texts from here.
local Vis = {}
ns.Visibility = Vis

Vis.MODES = { "always", "combat", "nocombat", "mouseover", "hidden" }

local TEXT = {
    always = { "Immer", "Always" },
    combat = { "Nur im Kampf", "In combat only" },
    nocombat = { "Nur außerhalb des Kampfes", "Out of combat only" },
    mouseover = { "Bei Mausberührung", "On mouseover" },
    hidden = { "Versteckt", "Hidden" },
}

function Vis.Label()
    return L("Sichtbarkeit", "Visibility")
end

function Vis.Text(mode)
    local t = TEXT[mode]
    return t and L(t[1], t[2]) or tostring(mode)
end

-- The list of a `select` control: { { key, text }, ... } for the given keys, in the given order.
function Vis.Values(modes)
    modes = modes or Vis.MODES
    local out = {}
    for i = 1, #modes do
        out[i] = { modes[i], Vis.Text(modes[i]) }
    end
    return out
end

-- An entry of the layout editor's side bar (Panel.RegisterSettings): the same choice for the same path.
function Vis.PanelEntry(path, modes)
    return {
        key = "visibility", label = Vis.Label(), kind = "select", values = Vis.Values(modes),
        get = function()
            return ns.DB.Base(path)
        end,
        set = function(value)
            ns.DB.Set(path, value)
        end,
    }
end

-- Registers the choice alone as the settings of a layout item in the editor's side bar (for an element that has no
-- other quick settings there).
function Vis.RegisterPanel(id, path, modes, page)
    local Panel = ns.Editor and ns.Editor.Panel
    if Panel and Panel.RegisterSettings then
        Panel.RegisterSettings(id, function()
            return { Vis.PanelEntry(path, modes) }
        end, page)
    end
end

-- Elements -------------------------------------------------------------------------------------------------------------

local FADE = 0.15       -- seconds, as the action bars fade
local POLL = 0.1        -- seconds between two mouse checks
local TICKER = "zui_visibility_hover"

local byId = {}
local list, count = {}, 0
local polling = false
local editorFlag -- nil until the editor reports; then true or false

local function editorOpen()
    if editorFlag ~= nil then
        return editorFlag
    end
    local editor = ns.Editor
    return editor ~= nil and type(editor.IsOpen) == "function" and editor.IsOpen() == true
end

local function previewOn()
    local preview = ns.Preview
    return preview ~= nil and preview.active ~= nil
end

local function baseAlpha(el)
    local fn = el.alpha
    if fn then
        local a = fn()
        if type(a) == "number" then
            return a < 0 and 0 or (a > 1 and 1 or a)
        end
    end
    return 1
end

local function targetOf(el, mode)
    local base = baseAlpha(el)
    if editorOpen() or previewOn() then
        return base
    end
    local own = el.preview
    if own and own() == true then
        return base
    end
    if mode == "hidden" then
        return 0
    elseif mode == "combat" then
        local keep = el.keep
        if C.fighting() or (keep and keep() == true) then
            return base
        end
        return 0
    elseif mode == "nocombat" then
        return C.fighting() and 0 or base
    elseif mode == "mouseover" then
        return el.hovered and base or 0
    end
    return base
end

local function overFrame(frame)
    local ok, over = pcall(frame.IsMouseOver, frame)
    return ok and over == true
end

local function overElement(el)
    local hover = el.hover
    if type(hover.IsMouseOver) == "function" then
        return overFrame(hover)
    end
    for i = 1, #hover do
        if overFrame(hover[i]) then
            return true
        end
    end
    return false
end

local function apply(el)
    local mode = el.read()
    local prev = el.mode
    el.mode = mode
    el.polled = mode == "mouseover" and not el.push
    if el.polled and prev ~= "mouseover" then
        el.hovered = overElement(el) -- the mouse may already be there
    end
    local a = targetOf(el, mode)
    if el.target ~= a or el.appliedTo ~= el.frame then
        el.target, el.appliedTo = a, el.frame
        ns.Anim.fade(el.frame, a, FADE)
    end
end

local function pass()
    for i = 1, count do
        local el = list[i]
        if el.polled then
            local over = overElement(el)
            if over ~= el.hovered then
                el.hovered = over
                apply(el)
            end
        end
    end
end

-- The ticker runs exactly while an element waits for the mouse.
local function syncPoll()
    local need = false
    for i = 1, count do
        if list[i].polled then
            need = true
            break
        end
    end
    if need and not polling then
        polling = true
        E.Every(TICKER, POLL, pass)
    elseif not need and polling then
        polling = false
        E.Cancel(TICKER)
    end
end

local function applyAll()
    for i = 1, count do
        apply(list[i])
    end
    syncPoll()
end

-- spec = { frame = <Frame whose alpha is steered>,
--          read = function() return <key> end,
--          hover = <Frame or list of Frames for the mouse>, default: frame,
--          alpha = function() return <base alpha 0..1> end, optional,
--          keep = function() return true end -- optional: stays visible in mode "combat" while it says true,
--          preview = function() return true end -- optional: the element's own preview, fully visible,
--          push = true -- optional: the owner reports the mouse through Visibility.Hover }
function Vis.Attach(id, spec)
    if type(id) ~= "string" or type(spec) ~= "table" or not spec.frame or type(spec.read) ~= "function" then
        return false
    end
    local el = byId[id]
    if not el then
        el = { id = id, hovered = false }
        byId[id] = el
        count = count + 1
        list[count] = el
    elseif el.frame ~= spec.frame then
        ns.Anim.fade(el.frame, 1, 0) -- the carrier changed: the old one is given back
    end
    el.frame, el.read, el.hover = spec.frame, spec.read, spec.hover or spec.frame
    el.alpha, el.keep, el.preview, el.push = spec.alpha, spec.keep, spec.preview, spec.push == true
    el.target = nil
    apply(el)
    syncPoll()
    return true
end

function Vis.Refresh(id)
    local el = byId[id]
    if el then
        apply(el)
        syncPoll()
    end
end

function Vis.RefreshAll()
    applyAll()
end

-- The mouse is on the element or left it (pushed by the owner; for spec.push).
function Vis.Hover(id, on)
    local el = byId[id]
    if el and el.hovered ~= (on == true) then
        el.hovered = on == true
        apply(el)
    end
end

function Vis.IsHovered(id)
    local el = byId[id]
    return el ~= nil and el.hovered == true
end

-- The element is given back with its base alpha; nothing is steered any more.
function Vis.Detach(id)
    local el = byId[id]
    if not el then
        return
    end
    byId[id] = nil
    for i = 1, count do
        if list[i] == el then
            list[i] = list[count]
            list[count] = nil
            count = count - 1
            break
        end
    end
    ns.Anim.fade(el.frame, baseAlpha(el), 0)
    syncPoll()
end

function Vis.Attached(id)
    return byId[id] ~= nil
end

-- For tests: what an element does now.
function Vis.Info(id)
    local el = byId[id]
    return el and { mode = el.mode, target = el.target, hovered = el.hovered, polled = el.polled } or nil
end

function Vis.Polling()
    return polling
end

-- Messages ---------------------------------------------------------------------------------------------------------------------

local function onChange()
    applyAll()
end

E.On("PLAYER_REGEN_DISABLED", onChange, "visibility")
E.On("PLAYER_REGEN_ENABLED", onChange, "visibility")
E.On("PLAYER_ENTERING_WORLD", onChange, "visibility")
E.On("ZUI_PREVIEW", onChange, "visibility")
E.On("ZUI_EDITOR", function(_, open)
    editorFlag = open == true
    applyAll()
end, "visibility")
E.On("ZUI_PROFILE_CHANGED", onChange, "visibility")
E.On("ZUI_SETTING_CHANGED", function(_, path)
    if type(path) ~= "string" or find(path, "visibility", 1, true) then
        applyAll()
    end
end, "visibility")
