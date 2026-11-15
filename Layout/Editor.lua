local ADDON, ns = ...

local C, E, Layout = ns.C, ns.E, ns.Layout
local L = ns.L
local Editor = ns.Editor
local Geo, View, History, Toolbar = Editor.Geo, Editor.View, Editor.History, Editor.Toolbar

local min, max = math.min, math.max
local IsShiftKeyDown, IsControlKeyDown, IsMouseButtonDown = IsShiftKeyDown, IsControlKeyDown, IsMouseButtonDown
local GetCursorPosition = GetCursorPosition

-- The visual layout editor (ARCHITECTURE section 7). Frames exist only after the first Open. Geometry is computed
-- from the layout data and the cursor, never from the holders; the holders only follow the result.
local open = false
local selected = nil
local drag = nil
Editor.snap = true

local ARROWS = { LEFT = { -1, 0 }, RIGHT = { 1, 0 }, UP = { 0, 1 }, DOWN = { 0, -1 } }
local RESTORE_KEY = "zui_editor_restore"

function Editor.IsOpen()
    return open
end

function Editor.Selected()
    return selected
end

function Editor.DraggedId()
    return drag and drag.id
end

local function shiftDown()
    return IsShiftKeyDown ~= nil and IsShiftKeyDown() == true
end

-- Cursor in root units: GetCursorPosition divided by the effective scale of the root, which covers the screen.
local function cursor()
    local x, y = GetCursorPosition()
    local scale = ns.Root:GetEffectiveScale()
    if type(scale) ~= "number" or scale <= 0 then
        scale = 1
    end
    return x / scale, y / scale
end

local function stateOf(id)
    local point, anchor, x, y, w, h, scale, hidden = Layout.Get(id)
    return { point = point, anchor = anchor, x = x, y = y, w = w, h = h, scale = scale, hidden = hidden }
end

local function notify()
    if open then
        Toolbar.Refresh()
        if Editor.Panel then
            Editor.Panel.Refresh()
        end
    end
end

-- Holders --------------------------------------------------------------------------------------------------------------------

-- Moves a holder live while dragging; the same placement Layout.Apply uses.
local function placeHolder(item, st)
    if C.inCombat() then
        return false
    end
    local frame = st.anchor == "screen" and ns.Root or ns.Canvas
    local holder = item.holder
    holder:ClearAllPoints()
    holder:SetPoint(st.point, frame, st.point, st.x / st.scale, st.y / st.scale)
    holder:SetSize(st.w, st.h)
    return true
end

-- Puts every holder back from the stored layout; after combat when the lockdown is already on.
local function restoreHolders()
    if C.inCombat() then
        E.AfterCombat(RESTORE_KEY, Layout.Apply)
    else
        Layout.Apply()
    end
end

-- Operations ------------------------------------------------------------------------------------------------------------------

-- Runs one layout change of one item and records it for undo. fn returns ok, err like Layout.Set.
local function perform(id, key, fn)
    if C.inCombat() then
        return false
    end
    local before = History.Snapshot(id)
    local ok, err = fn()
    if not ok then
        if err then
            ns.Print(err)
        end
        return false
    end
    History.Push({ { id = id, before = before, after = History.Snapshot(id) } }, key)
    return true
end

function Editor.Select(id)
    if id ~= nil and not Layout.Item(id) then
        id = nil
    end
    selected = id
    View.SetSelected(id)
    if Editor.Panel then
        Editor.Panel.OnSelect(id)
    end
    notify()
end

-- x, y and scale as applied right now (clamped and snapped like the holder).
local function applied(id)
    local item = Layout.Item(id)
    local st = stateOf(id)
    local _, _, _, _, x, y, w, h, scale = Geo.resolve(item, st, Geo.env())
    return item, st, x, y, w, h, scale
end

function Editor.Nudge(dx, dy, big)
    local id = selected
    if not id or not open or C.inCombat() then
        return false
    end
    local _, _, x, y = applied(id)
    local step = ns.Pixel.px(1) * (big and 10 or 1)
    return perform(id, "nudge:" .. id, function()
        local env = Geo.env()
        return Layout.Set(id, { x = Geo.snapOffset(env, x + dx * step), y = Geo.snapOffset(env, y + dy * step) })
    end)
end

function Editor.ResetSelected()
    local id = selected
    if not id or not open then
        return false
    end
    return perform(id, nil, function()
        return Layout.ResetItem(id)
    end)
end

function Editor.ResetAll()
    if not open or C.inCombat() then
        return false
    end
    local name = History.LayoutName()
    local layout = name and ns.DB.profile.layouts[name]
    if not layout then
        return false
    end
    local changes = {}
    for id, override in pairs(layout.items) do
        changes[#changes + 1] = { id = id, before = Layout.deepCopy(override), after = nil }
    end
    local ok, err = Layout.ResetAll()
    if not ok then
        if err then
            ns.Print(err)
        end
        return false
    end
    History.Push(changes)
    return true
end

-- `separate` makes the change its own undo step (typed values) instead of joining the wheel steps before it.
function Editor.SetScale(id, scale, separate)
    if not open or C.inCombat() then
        return false
    end
    return perform(id, not separate and "scale:" .. id or nil, function()
        return Layout.Set(id, { scale = scale })
    end)
end

-- Typed offsets (either may be nil): clamped into the screen exactly as the holder is, like a drag would leave them.
function Editor.SetOffset(id, x, y)
    if not open or drag or C.inCombat() or not Layout.Item(id) or (x == nil and y == nil) then
        return false
    end
    local item, st = applied(id)
    local env = Geo.env()
    st.x, st.y = x or st.x, y or st.y
    local _, _, _, _, ax, ay = Geo.resolve(item, st, env)
    local fields = { x = x ~= nil and Geo.snapOffset(env, ax) or nil, y = y ~= nil and Geo.snapOffset(env, ay) or nil }
    return perform(id, nil, function()
        return Layout.Set(id, fields)
    end)
end

-- Typed size (either may be nil) of a resizable item, limited like a resize by handle: the item limits, the
-- smallest size and the screen. The offsets follow so that the item stays inside the screen.
function Editor.SetSize(id, w, h)
    local item = Layout.Item(id)
    if not open or drag or C.inCombat() or not item or not item.spec.resizable or (w == nil and h == nil) then
        return false
    end
    local _, st = applied(id)
    local env = Geo.env()
    local scale = Geo.clampScale(item, st.scale)
    local nw, nh = Geo.clampSize(item, w or st.w, h or st.h)
    nw = env.snap(max(min(nw, env.W / scale), Geo.MIN_SIZE))
    nh = env.snap(max(min(nh, env.H / scale), Geo.MIN_SIZE))
    st.w, st.h = nw, nh
    local _, _, _, _, ax, ay = Geo.resolve(item, st, env)
    local fields = { x = Geo.snapOffset(env, ax), y = Geo.snapOffset(env, ay), w = w ~= nil and nw or nil,
        h = h ~= nil and nh or nil }
    return perform(id, nil, function()
        return Layout.Set(id, fields)
    end)
end

-- Takes over resolved values (point, anchor, x, y, w, h, scale, hidden; see Layout.ValuesOf) from another layout,
-- clamped to the current screen and the limits of the item, as one undo step.
function Editor.Take(id, values)
    local item = Layout.Item(id)
    if not open or drag or C.inCombat() or not item or type(values) ~= "table" then
        return false
    end
    local st = { point = values.point, anchor = values.anchor, x = values.x, y = values.y, w = values.w, h = values.h,
        scale = values.scale, hidden = values.hidden == true }
    if type(st.x) ~= "number" or type(st.y) ~= "number" or type(st.w) ~= "number" or type(st.h) ~= "number"
        or type(st.scale) ~= "number" or (st.anchor ~= "hud" and st.anchor ~= "screen") then
        return false
    end
    local env = Geo.env()
    local _, _, _, _, x, y, w, h, scale, point = Geo.resolve(item, st, env)
    local fields = { point = point, anchor = st.anchor, x = Geo.snapOffset(env, x), y = Geo.snapOffset(env, y), w = w,
        h = h, scale = scale, hidden = st.hidden }
    return perform(id, nil, function()
        return Layout.Set(id, fields)
    end)
end

function Editor.ToggleHidden(id)
    id = id or selected
    if not id or not open then
        return false
    end
    local _, _, _, _, _, _, _, hidden = Layout.Get(id)
    return perform(id, nil, function()
        return Layout.Set(id, { hidden = not hidden })
    end)
end

-- Switches the selected item between the HUD canvas and the whole screen without moving it.
function Editor.SwitchAnchor(id)
    id = id or selected
    if not id or not open or C.inCombat() then
        return false
    end
    local item, st = applied(id)
    local env = Geo.env()
    local l, b, ew, eh = Geo.resolve(item, st, env)
    local anchor = st.anchor == "screen" and "hud" or "screen"
    local point = Geo.nearestPoint(anchor, l, b, ew, eh, env)
    local x, y = Geo.offsets(point, anchor, l, b, ew, eh, env)
    return perform(id, nil, function()
        return Layout.Set(id, { anchor = anchor, point = point, x = Geo.snapOffset(env, x), y = Geo.snapOffset(env, y) })
    end)
end

function Editor.Undo()
    if open and not drag and not C.inCombat() then
        return History.Undo()
    end
    return false
end

function Editor.Redo()
    if open and not drag and not C.inCombat() then
        return History.Redo()
    end
    return false
end

function Editor.SwitchLayout(direction)
    if not open or drag or C.inCombat() then
        return false
    end
    local names = Layout.Names()
    local index = 1
    for i = 1, #names do
        if names[i] == Layout.active then
            index = i
        end
    end
    local name = names[(index - 1 + direction) % #names + 1]
    if name == Layout.active then
        return false
    end
    return Layout.Activate(name)
end

function Editor.SetGrid(on, spacing)
    View.SetGrid(on, spacing)
    notify()
end

function Editor.SetSnap(on)
    Editor.snap = on == true
    notify()
end

-- Dragging -------------------------------------------------------------------------------------------------------------------------

local function stopDrag()
    drag = nil
    local stage = View.Stage()
    if stage then
        stage:SetScript("OnUpdate", nil)
    end
    View.HideGuides()
end

local function cancelDrag()
    local d = drag
    if not d then
        return
    end
    stopDrag()
    if d.touched then
        restoreHolders()
    end
    View.Refresh()
end

local function endDrag(commit)
    local d = drag
    if not d then
        return
    end
    stopDrag()
    local ok = true
    if commit and d.moved then
        local live, env = d.live, Geo.env()
        local fields
        if d.kind == "move" then
            local l, b, ew, eh = Geo.resolve(d.item, live, env)
            local point = Geo.nearestPoint(live.anchor, l, b, ew, eh, env)
            local x, y = Geo.offsets(point, live.anchor, l, b, ew, eh, env)
            fields = { point = point, x = Geo.snapOffset(env, x), y = Geo.snapOffset(env, y) }
        else
            fields = { w = live.w, h = live.h, x = live.x, y = live.y }
        end
        ok = perform(d.id, nil, function()
            return Layout.Set(d.id, fields)
        end)
    end
    if d.touched and not (commit and d.moved and ok) then
        restoreHolders()
    end
    View.Refresh()
    notify()
end

local function dragUpdate()
    local d = drag
    if not d then
        return
    end
    if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
        endDrag(true)
        return
    end
    if C.inCombat() then
        return
    end
    local cx, cy = cursor()
    local dx, dy = cx - d.cx, cy - d.cy
    local env = Geo.env()
    local grid = View.gridOn and View.spacing or nil
    local snapping = Editor.snap and not shiftDown()
    local gx, gy
    local l, b, ew, eh, w, h = d.l, d.b, d.ew, d.eh, d.w, d.h
    if d.kind == "move" then
        l, b = d.l + dx, d.b + dy
        if snapping then
            local sx, sy
            sx, sy, gx, gy = Geo.snapRect(l, b, ew, eh, d.tx, d.ty, grid)
            l, b = l + sx, b + sy
        end
        l, b = Geo.clampRect(l, b, ew, eh, env)
    else
        local top = d.b + d.eh
        local nw, nh = d.ew, d.eh
        if d.kind ~= "bottom" then
            local r = d.l + d.ew + dx
            if snapping then
                local shift, guides = Geo.snapAxis({ r }, d.tx, grid)
                r, gx = r + shift, guides
            end
            nw = min(r - d.l, env.W - d.l)
        end
        if d.kind ~= "right" then
            local bottom = d.b + dy
            if snapping then
                local shift, guides = Geo.snapAxis({ bottom }, d.ty, grid)
                bottom, gy = bottom + shift, guides
            end
            nh = min(top - bottom, top)
        end
        local rw, rh = Geo.clampSize(d.item, nw / d.scale, nh / d.scale)
        if d.kind ~= "bottom" then
            w = env.snap(max(rw, Geo.MIN_SIZE))
        end
        if d.kind ~= "right" then
            h = env.snap(max(rh, Geo.MIN_SIZE))
        end
        ew, eh = w * d.scale, h * d.scale
        l, b = d.l, top - eh
    end
    local x, y = Geo.offsets(d.point, d.st.anchor, l, b, ew, eh, env)
    local live = d.live
    live.point, live.anchor, live.scale, live.hidden = d.point, d.st.anchor, d.scale, d.st.hidden
    live.x, live.y, live.w, live.h = Geo.snapOffset(env, x), Geo.snapOffset(env, y), w, h
    d.moved = live.x ~= d.x or live.y ~= d.y or live.w ~= d.w or live.h ~= d.h
    if placeHolder(d.item, live) then
        d.touched = true
    end
    View.Place(d.item, live)
    View.ShowGuides(gx, gy)
    if Editor.Panel then
        Editor.Panel.Refresh(live)
    end
end

local function beginDrag(id, kind)
    if drag or not open or C.inCombat() then
        return
    end
    local item = Layout.Item(id)
    if not item or (kind ~= "move" and not item.spec.resizable) then
        return
    end
    local st = stateOf(id)
    local env = Geo.env()
    local l, b, ew, eh, x, y, w, h, scale, point = Geo.resolve(item, st, env)
    local cx, cy = cursor()
    local tx, ty = Geo.targets(env, View.Rects(id))
    drag = { id = id, item = item, kind = kind, st = st, cx = cx, cy = cy, l = l, b = b, ew = ew, eh = eh, x = x, y = y,
        w = w, h = h, scale = scale, point = point, tx = tx, ty = ty, moved = false, touched = false, live = {} }
    View.Stage():SetScript("OnUpdate", dragUpdate)
end

-- Scripts of the overlays, handles and the stage (called from EditorView) -----------------------------------------------

function Editor.OnOverlayDown(id)
    Editor.Select(id)
    beginDrag(id, "move")
end

-- A right click selects the element and opens its properties panel; on the element that already shows it, it closes it.
function Editor.OnOverlayRightDown(id)
    if drag or not open or not Editor.Panel then
        return
    end
    if selected == id and Editor.Panel.IsOpen() then
        Editor.Panel.Close()
        return
    end
    Editor.Select(id)
    if selected == id then
        Editor.Panel.Open(id)
    end
end

function Editor.OnHandleDown(kind)
    if selected then
        beginDrag(selected, kind)
    end
end

function Editor.OnMouseUp()
    endDrag(true)
end

function Editor.OnEye(id)
    Editor.Select(id)
    Editor.ToggleHidden(id)
end

function Editor.OnWheel(id, delta)
    if not open or drag or selected ~= id or C.inCombat() or delta == 0 then
        return
    end
    local item, _, _, _, _, _, scale = applied(id)
    if not item.scalable then
        return
    end
    local new = Geo.stepScale(scale, delta)
    if new ~= scale then
        Editor.SetScale(id, new)
    end
end

local function propagate(frame, flag)
    if frame.SetPropagateKeyboardInput then
        pcall(frame.SetPropagateKeyboardInput, frame, flag)
    end
end

-- Only the keys the editor uses are consumed; everything else, movement keys included, goes on to the game.
function Editor.OnKey(frame, key)
    local consumed = false
    local ctrl = IsControlKeyDown ~= nil and IsControlKeyDown() == true
    local arrow = ARROWS[key]
    if key == "ESCAPE" then
        consumed = true
        if drag then
            cancelDrag()
        elseif Editor.Panel and Editor.Panel.IsOpen() then
            Editor.Panel.Close()
            Editor.Select(nil)
        elseif selected then
            Editor.Select(nil)
        else
            Editor.Close()
        end
    elseif ctrl and key == "Z" then
        consumed = true
        if shiftDown() then
            Editor.Redo()
        else
            Editor.Undo()
        end
    elseif ctrl and key == "Y" then
        consumed = true
        Editor.Redo()
    elseif selected and arrow then
        consumed = true
        Editor.Nudge(arrow[1], arrow[2], shiftDown())
    elseif selected and (key == "DELETE" or key == "BACKSPACE") then
        consumed = true
        Editor.ResetSelected()
    end
    propagate(frame, not consumed)
end

-- Open and close -------------------------------------------------------------------------------------------------------------

-- The preview group that matches the player: 5 alone or in a party, the nearest of 10, 25 and 40 in a raid.
local function previewGroup()
    local size = 5
    if IsInRaid and IsInRaid() and GetNumGroupMembers then
        local count = GetNumGroupMembers()
        if type(count) == "number" then
            local best
            for _, bucket in ipairs({ 10, 25, 40 }) do
                if not best or math.abs(bucket - count) <= math.abs(best - count) then
                    best = bucket
                end
            end
            size = best
        end
    end
    return size
end

function Editor.Open()
    if open then
        return true
    end
    if C.inCombat() then
        ns.Print(L("Der Layout-Editor lässt sich im Kampf nicht öffnen.",
            "The layout editor cannot be opened in combat."))
        return false
    end
    if not Layout.active or not History.LayoutName() then
        ns.Print(L("Die Layouts sind noch nicht geladen.", "The layouts are not loaded yet."))
        return false
    end
    local stage = View.Build()
    Toolbar.Build()
    open, selected = true, nil
    History.Clear()
    History.layout = History.LayoutName()
    stage:Show()
    stage:EnableKeyboard(true)
    View.SetSelected(nil)
    View.Refresh()
    ns.Preview.Start({ target = true, focus = true, pet = true, boss = true, casts = true, auras = true,
        group = previewGroup() })
    Toolbar.Refresh()
    E.Fire("ZUI_EDITOR", true)
    return true
end

-- An unfinished drag is cancelled: nothing half-done is written and the holder returns to its stored place.
function Editor.Close()
    if not open then
        return
    end
    cancelDrag()
    if Editor.Panel then
        Editor.Panel.Close()
    end
    open, selected = false, nil
    local stage = View.Stage()
    stage:EnableKeyboard(false)
    stage:Hide()
    Toolbar.Hide()
    History.Clear()
    ns.Preview.Stop()
    E.Fire("ZUI_EDITOR", false)
end

function Editor.Toggle()
    if open then
        Editor.Close()
        return true
    end
    return Editor.Open()
end

-- Counts for the tests and the diagnostics page.
function Editor.Stats()
    local stats = View.Stats()
    stats.selected = selected
    stats.undo, stats.redo = History.Count()
    stats.dragging = drag ~= nil
    return stats
end

-- Events ---------------------------------------------------------------------------------------------------------------------------

-- Inside this handler protected calls still work, so the editor ends before the lockdown starts.
E.On("PLAYER_REGEN_DISABLED", function()
    Editor.Close()
end, "editor")

local function refresh()
    if open then
        View.Refresh()
        Toolbar.Refresh()
        if Editor.Panel then
            Editor.Panel.Refresh()
        end
    end
end

E.On("ZUI_LAYOUT_CHANGED", refresh, "editor")
E.On("ZUI_SCALE_CHANGED", refresh, "editor")
E.On("ZUI_PREVIEW", notify, "editor")
E.On("ZUI_PROFILE_CHANGED", function()
    if open then
        E.NextFrame("zui_editor_refresh", refresh)
    end
end, "editor")

function Editor.OnHistory()
    notify()
end

ns.Slash.Register("edit", function()
    Editor.Toggle()
end, "Layout-Editor öffnen oder schließen", "Open or close the layout editor")
