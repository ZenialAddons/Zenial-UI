local ADDON, ns = ...

local C, E = ns.C, ns.E
local Layout = ns.Layout

local type, pcall, pairs = type, pcall, pairs

-- Frames of other addons as elements of the layout editor (the warning bars of ZENIAL Utility, the banner and the info cards of
-- ZENIAL Community). The frame stays with its addon; ZENIAL UI owns a holder, and the addon anchors the frame to it.
--   ZenialUI.AddElement(id, spec) -> boolean   adds the element or replaces its spec
--   ZenialUI.RemoveElement(id)                 the stored place stays in the layout for the next time
--   ZenialUI.EditElement(id) -> boolean        opens the editor with the element chosen; false: not managed here
--   ZenialUI.ResetElement(id)                  back to spec.place in the active layout
--   ZenialUI.ElementsVersion = 1
-- spec, lengths in units of UIParent:
--   title     the name in the editor
--   size      { w, h } of the box
--   place     { point, x, y }: the offset of that point from the same point of the screen, where the frame stands on its own. It
--             is the default of the element, so nothing jumps and nothing is copied.
--   apply     function(holder, shown, moved): anchor the frame to `holder`; `shown` is false while the element is hidden in the
--             layout, `moved` is true once the player placed it in the editor. Runs when ZENIAL UI takes over and after every
--             change of the layout, never before the login start: until then the frame stands where its addon puts it.
--   editor    function(open): show and hide an example (optional)
--   entries   function() -> settings for the side bar of the editor, as in Panel.RegisterSettings (optional)
-- The frames must not be protected.
local Elements = {}
ns.Elements = Elements

local PREFIX = "ext_"
local byId, editorOpen = {}, false

local function call(el, fn, ...)
    if type(fn) ~= "function" then
        return
    end
    local ok, err = pcall(fn, ...)
    if not ok then
        C.LogFailure("element:" .. el.id, err)
        local handler = geterrorhandler and geterrorhandler()
        if handler then
            handler(err)
        end
    end
end

local function ready()
    return ns.Modules ~= nil and ns.Modules.started == true and Layout.active ~= nil
end

local function tell(el)
    if el.holder and not el.gone then
        call(el, el.spec.apply, el.holder, not Layout.IsHidden(el.key), Layout.IsMoved(el.key))
    end
end

local function bindPanel(el)
    local Panel = ns.Editor and ns.Editor.Panel
    if Panel and Panel.RegisterSettings and el.holder then
        Panel.RegisterSettings(el.key, function()
            return el.spec.entries and el.spec.entries() or {}
        end)
    end
end

local function register(el)
    local spec, scale = el.spec, ns.Pixel.state.scale
    local place = spec.place
    el.holder = Layout.Register(el.key, { title = spec.title, group = "external", scalable = false,
        size = { spec.size[1] / scale, spec.size[2] / scale },
        default = { point = place.point, anchor = "screen", x = place.x / scale, y = place.y / scale } })
    bindPanel(el)
    tell(el)
end

local function retire(el)
    byId[el.id] = nil
    Layout.Unregister(el.key)
end

local function valid(spec)
    local size, place = spec.size, spec.place
    return type(spec.apply) == "function" and type(size) == "table" and type(size[1]) == "number" and type(size[2]) == "number"
        and type(place) == "table" and Layout.FX[place.point] ~= nil and type(place.x) == "number" and type(place.y) == "number"
end

function Elements.Add(id, spec)
    if type(id) ~= "string" or id == "" or #id > 60 or type(spec) ~= "table" or not valid(spec) then
        return false
    end
    local el = byId[id]
    if not el then
        el = { id = id, key = PREFIX .. id }
        byId[id] = el
    end
    el.spec, el.gone = spec, nil
    if ready() then
        register(el)
        if editorOpen and not el.example then
            el.example = true
            call(el, spec.editor, true)
        end
    end
    return true
end

-- While the editor is open the element stays until it closes: it may be the chosen one.
function Elements.Remove(id)
    local el = byId[id]
    if not el then
        return
    end
    el.gone = true
    if not editorOpen then
        retire(el)
    end
end

function Elements.Edit(id)
    local el = byId[id]
    if not el or not el.holder or el.gone then
        return false
    end
    ns.OptionsCall(function()
        if ns.Editor.Open() then
            ns.Editor.Select(el.key)
        end
    end)
    return true
end

function Elements.Reset(id)
    local el = byId[id]
    if el and el.holder then
        Layout.ResetItem(el.key)
    end
end

-- Takes over what was added before the start, and passes a change of the layout on.
function Elements.Sync()
    if not ready() then
        return
    end
    for _, el in pairs(byId) do
        if el.holder then
            tell(el)
        else
            register(el)
        end
    end
end

-- The options addon has loaded its side bar.
function Elements.BindPanel()
    for _, el in pairs(byId) do
        bindPanel(el)
    end
end

E.On("ZUI_LAYOUT_CHANGED", Elements.Sync, "elements")
E.On("ZUI_PROFILE_CHANGED", Elements.Sync, "elements")
E.On("ZUI_SCALE_CHANGED", function()
    if ready() then
        for _, el in pairs(byId) do
            register(el)
        end
    end
end, "elements")
E.On("ZUI_EDITOR", function(_, open)
    editorOpen = open == true
    local gone = {}
    for _, el in pairs(byId) do
        if el.holder and (el.example == true) ~= editorOpen then
            el.example = editorOpen
            call(el, el.spec.editor, editorOpen)
        end
        if el.gone and not editorOpen then
            gone[#gone + 1] = el
        end
    end
    for i = 1, #gone do
        retire(gone[i])
    end
end, "elements")

ZenialUI.ElementsVersion = 1
ZenialUI.AddElement = Elements.Add
ZenialUI.RemoveElement = Elements.Remove
ZenialUI.EditElement = Elements.Edit
ZenialUI.ResetElement = Elements.Reset
