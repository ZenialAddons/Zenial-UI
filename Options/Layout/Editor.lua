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
local selection = {} -- the chosen items, in the order they were chosen
local selected = nil -- the id when exactly one item is chosen
local attaching = nil -- the item that waits for the item it should follow
local drag = nil
local press = nil -- { x, y, moved } while a second plain click on the chosen item is held (see Editor.PickBelow)
Editor.snap = true

-- Root units the cursor has to move with the button held before a press moves or resizes anything: a click only chooses.
-- An item that the press itself has just chosen needs the longer way.
local DRAG_START, DRAG_START_NEW = 4, 10

local ARROWS = { LEFT = { -1, 0 }, RIGHT = { 1, 0 }, UP = { 0, 1 }, DOWN = { 0, -1 } }
local RESTORE_KEY = "zui_editor_restore"

function Editor.IsOpen()
    return open
end

function Editor.Selected()
    return selected
end

-- Whether the item is moved by the drag in progress: it is dragged itself or follows an item that is.
function Editor.IsDragged(id)
    return drag ~= nil and drag.moving[id] == true
end

function Editor.Selection()
    local out = {}
    for i = 1, #selection do
        out[i] = selection[i]
    end
    return out
end

function Editor.IsSelected(id)
    for i = 1, #selection do
        if selection[i] == id then
            return true
        end
    end
    return false
end

-- The item that waits for the item it should follow (nil when none does).
function Editor.Attaching()
    return attaching
end

local FX, FY = Layout.FX, Layout.FY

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

-- The state of an item as the editor works with it: an attached item has the place it really has.
local function stateOf(id)
    return Layout.State(id, Geo.env())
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

local function round4(v)
    return math.floor(v * 10000 + 0.5) / 10000
end

local PLACE = { "point", "anchor", "x", "y", "w", "h", "scale" }

-- Layout.Set for the editor. An attached item keeps its link: its offset to the item it follows is worked out again
-- from the place the change gives it, and its own point, x and y stay on that place (they count when the
-- item it follows is missing).
local function write(id, fields)
    local item = Layout.Item(id)
    local st = item and Layout.State(id)
    local moves = false
    for i = 1, #PLACE do
        moves = moves or fields[PLACE[i]] ~= nil
    end
    if st and st.attached and moves then
        local env = Geo.env()
        local abs = { point = fields.point or st.point, anchor = fields.anchor or st.anchor, x = fields.x or st.x,
            y = fields.y or st.y, w = fields.w or st.w, h = fields.h or st.h, scale = fields.scale or st.scale }
        local l, b, ew, eh, ax, ay, _, _, _, point = Geo.resolve(item, abs, env)
        local rl, rb, rew, reh = Layout.Rect(st.follow.id, env)
        local follow = st.follow
        fields.follow = { id = follow.id, fp = follow.fp, lp = follow.lp,
            x = round4(l + FX[follow.fp] * ew - rl - FX[follow.lp] * rew),
            y = round4(b + FY[follow.fp] * eh - rb - FY[follow.lp] * reh) }
        fields.point, fields.x, fields.y = point, Geo.snapOffset(env, ax), Geo.snapOffset(env, ay)
    end
    return Layout.Set(id, fields)
end

-- Puts the stored place of an attached item (point, x, y) on the place it really has.
local function syncPlace(id)
    local st = stateOf(id)
    if not (st and st.attached) then
        return
    end
    local point, _, x, y = Layout.Get(id)
    if point ~= st.point or math.abs(x - st.x) > 1e-6 or math.abs(y - st.y) > 1e-6 then
        Layout.Set(id, { point = st.point, x = st.x, y = st.y })
    end
end

-- Runs one layout change of the items `ids` (fn returns ok, err like Layout.Set) and records it as one undo step. The
-- items that follow them move with them, so their stored places are put on the new places in the same step.
local function performMany(ids, key, fn)
    if C.inCombat() then
        return false
    end
    local list, seen, dependents = {}, {}, {}
    for _, id in ipairs(ids) do
        if not seen[id] then
            seen[id] = true
            list[#list + 1] = id
        end
    end
    for _, id in ipairs(ids) do
        for _, follower in ipairs(Layout.Followers(id)) do
            if not seen[follower] then
                seen[follower] = true
                list[#list + 1] = follower
                dependents[#dependents + 1] = follower
            end
        end
    end
    local before = {}
    for _, id in ipairs(list) do
        before[id] = History.Snapshot(id)
    end
    local ok, err = fn()
    if not ok then
        if err then
            ns.Print(err)
        end
        return false
    end
    for _, id in ipairs(dependents) do
        syncPlace(id)
    end
    local changes = {}
    for _, id in ipairs(list) do
        changes[#changes + 1] = { id = id, before = before[id], after = History.Snapshot(id) }
    end
    History.Push(changes, key)
    return true
end

local function perform(id, key, fn)
    return performMany({ id }, key, fn)
end

local function setSelection(ids)
    selection = ids
    selected = #ids == 1 and ids[1] or nil
    if attaching and attaching ~= selected then
        attaching = nil
    end
    View.SetSelection(ids)
    if Editor.Panel then
        Editor.Panel.OnSelect()
    end
    notify()
end

function Editor.Select(id)
    if id ~= nil and not Layout.Item(id) then
        id = nil
    end
    setSelection(id and { id } or {})
end

-- Adds the item to the chosen ones, or takes it out when it is one of them.
function Editor.ToggleSelect(id)
    if not Layout.Item(id) then
        return
    end
    local list, found = {}, false
    for i = 1, #selection do
        if selection[i] == id then
            found = true
        else
            list[#list + 1] = selection[i]
        end
    end
    if not found then
        list[#list + 1] = id
    end
    setSelection(list)
end

-- The chosen items that move by themselves: one that is attached to another chosen item (directly or through others)
-- moves with it.
local function movers()
    local out = {}
    for _, id in ipairs(selection) do
        local own = false
        local follow, hops = Layout.Attached(id), 0
        while follow and hops <= Layout.MAX_DEPTH do
            if Editor.IsSelected(follow.id) then
                own = true
                break
            end
            follow, hops = Layout.Attached(follow.id), hops + 1
        end
        if not own then
            out[#out + 1] = id
        end
    end
    return out
end

-- x, y and scale as applied right now (clamped and snapped like the holder).
local function applied(id)
    local item = Layout.Item(id)
    local st = stateOf(id)
    local _, _, _, _, x, y, w, h, scale = Geo.resolve(item, st, Geo.env())
    return item, st, x, y, w, h, scale
end

function Editor.Nudge(dx, dy, big)
    if #selection == 0 or not open or C.inCombat() then
        return false
    end
    local step = ns.Pixel.px(1) * (big and 10 or 1)
    local ids, target = movers(), {}
    for i, id in ipairs(ids) do
        local _, _, x, y = applied(id)
        target[i] = { x + dx * step, y + dy * step }
    end
    return performMany(ids, "nudge:" .. table.concat(ids, ","), function()
        local env = Geo.env()
        for i, id in ipairs(ids) do
            local ok, err = write(id, { x = Geo.snapOffset(env, target[i][1]), y = Geo.snapOffset(env, target[i][2]) })
            if not ok then
                return ok, err
            end
        end
        return true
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
        return write(id, { scale = scale })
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
        return write(id, fields)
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
        return write(id, fields)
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
        return write(id, fields)
    end)
end

function Editor.ToggleHidden(id)
    id = id or selected
    if not id or not open then
        return false
    end
    local _, _, _, _, _, _, _, hidden = Layout.Get(id)
    return perform(id, nil, function()
        return write(id, { hidden = not hidden })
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
        return write(id, { anchor = anchor, point = point, x = Geo.snapOffset(env, x), y = Geo.snapOffset(env, y) })
    end)
end

-- Attaching: the item follows the other one from now on, from where it is (nothing moves).
function Editor.Attach(id, refId)
    local item, ref = Layout.Item(id), Layout.Item(refId)
    if not open or drag or C.inCombat() or not item or not ref or id == refId then
        return false
    end
    local env = Geo.env()
    local l, b, ew, eh, x, y = Geo.resolve(item, stateOf(id), env)
    local rl, rb, rew, reh = Layout.Rect(refId, env)
    local fp, lp = Geo.linkPoints(l, b, ew, eh, rl, rb, rew, reh)
    local follow = { id = refId, fp = fp, lp = lp, x = round4(l + FX[fp] * ew - rl - FX[lp] * rew),
        y = round4(b + FY[fp] * eh - rb - FY[lp] * reh) }
    return perform(id, nil, function()
        return Layout.Set(id, { follow = follow, x = Geo.snapOffset(env, x), y = Geo.snapOffset(env, y) })
    end)
end

-- Detaching leaves the item where it is.
function Editor.Detach(id)
    id = id or selected
    local st = id and open and not drag and not C.inCombat() and stateOf(id)
    if not st or not st.follow then
        return false
    end
    local fields = { follow = false }
    if st.attached then
        local env = Geo.env()
        fields.point, fields.x, fields.y = st.point, Geo.snapOffset(env, st.x), Geo.snapOffset(env, st.y)
    end
    return perform(id, nil, function()
        return Layout.Set(id, fields)
    end)
end

-- The next click on another item attaches the chosen one to it (Esc or a click on empty space cancels).
function Editor.StartAttach()
    if not selected or not open or drag or C.inCombat() then
        return false
    end
    attaching = selected
    View.SetCatcher(true)
    notify()
    return true
end

function Editor.CancelAttach()
    if attaching then
        attaching = nil
        notify()
    end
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

-- The layouts the editor steps through: those of the profile, without one the setup assistant only tries out.
local function editableNames()
    local Kit = ns.Config and ns.Config.Kit
    if Kit and type(Kit.LayoutNames) == "function" then
        return Kit.LayoutNames()
    end
    return Layout.Names()
end

-- Choosing a layout in the editor holds it (Layout.Hold): it is shown and edited without becoming the default. The hold
-- belongs to the editor and ends when the editor closes; then the normal resolution applies again. ownedHold is the name
-- the editor held (false without one): a hold taken since by something else (a layout trial of the setup, the setup's own
-- hold) is not the editor's and stays.
local ownedHold = false

function Editor.SwitchLayout(direction)
    if not open or drag or C.inCombat() then
        return false
    end
    local names = editableNames()
    if #names == 0 then
        return false
    end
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
    local ok, err = Layout.Hold(name)
    if ok then
        ownedHold = name
    end
    return ok, err
end

-- Opens the editor on layout `name` without changing the default: when another layout applies now, `name` is held while the
-- editor is open. `opener` opens the editor (default Editor.Open; the settings pass Kit.OpenEditor, which returns to the page).
-- Nothing is held when the editor does not open.
function Editor.Edit(name, opener)
    if C.inCombat() then
        ns.Print(L("Der Layout-Editor lässt sich im Kampf nicht öffnen.",
            "The layout editor cannot be opened in combat."))
        return false
    end
    local held = false
    if type(name) == "string" and name ~= Layout.active then
        local ok, err = Layout.Hold(name)
        if not ok then
            ns.Print(err)
            return false
        end
        held = true
    end
    if not open then
        local openEditor = opener or Editor.Open
        openEditor()
    end
    if not open then
        if held then
            Layout.Release()
        end
        return false
    end
    if held then
        ownedHold = name
    end
    if Toolbar.Refresh then
        Toolbar.Refresh()
    end
    return true
end

function Editor.SetGrid(on, spacing)
    View.SetGrid(on, spacing)
    notify()
end

function Editor.SetSnap(on)
    Editor.snap = on == true
    notify()
end

-- Bags and bank out of the way in the editor (only their tiles; nothing in the layout changes). A chosen one is let go.
function Editor.SetBagsHidden(on)
    View.bagsOff = on == true
    if View.bagsOff then
        local keep = {}
        for _, id in ipairs(selection) do
            if not View.BAGS[id] then
                keep[#keep + 1] = id
            end
        end
        if #keep ~= #selection then
            setSelection(keep)
        end
    end
    View.Refresh()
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
    if press and d.moved then
        press.moved = true -- the click moved the item: it picks nothing below
    end
    local ok = true
    if commit and d.moved then
        local env = Geo.env()
        local ids = {}
        for _, m in ipairs(d.members) do
            ids[#ids + 1] = m.id
        end
        ok = performMany(ids, nil, function()
            for _, m in ipairs(d.members) do
                local live = m.live
                local fields
                if d.kind == "move" then
                    local l, b, ew, eh = Geo.resolve(m.item, live, env)
                    local point = Geo.nearestPoint(live.anchor, l, b, ew, eh, env)
                    local x, y = Geo.offsets(point, live.anchor, l, b, ew, eh, env)
                    fields = { point = point, x = Geo.snapOffset(env, x), y = Geo.snapOffset(env, y) }
                else
                    fields = { w = live.w, h = live.h, x = live.x, y = live.y }
                end
                local written, err = write(m.id, fields)
                if not written then
                    return false, err
                end
            end
            return true
        end)
    end
    if d.touched and not (commit and d.moved and ok) then
        restoreHolders()
    end
    -- a click on one of several chosen items, without moving, chooses only that one
    if d.collapse and not d.moved then
        Editor.Select(d.collapse)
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
    if not d.started then
        if max(math.abs(dx), math.abs(dy)) < d.start then
            return
        end
        d.started = true
    end
    local env = Geo.env()
    local grid = View.gridOn and View.spacing or nil
    local snapping = Editor.snap and not shiftDown()
    local gx, gy
    local P = d.primary
    local moved = false
    if d.kind == "move" then
        local l, b = P.l + dx, P.b + dy
        if snapping then
            local sx, sy
            sx, sy, gx, gy = Geo.snapRect(l, b, P.ew, P.eh, d.tx, d.ty, grid)
            l, b = l + sx, b + sy
        end
        -- the whole group stays inside the screen and stops at the edge together
        local sdx, sdy = l - P.l, b - P.b
        if sdx > env.W - d.maxR then
            sdx = env.W - d.maxR
        end
        if sdx < -d.minL then
            sdx = -d.minL
        end
        if sdy > env.H - d.maxT then
            sdy = env.H - d.maxT
        end
        if sdy < -d.minB then
            sdy = -d.minB
        end
        for _, m in ipairs(d.members) do
            local x, y = Geo.offsets(m.point, m.st.anchor, m.l + sdx, m.b + sdy, m.ew, m.eh, env)
            local live = m.live
            live.point, live.anchor, live.scale, live.hidden = m.point, m.st.anchor, m.scale, m.st.hidden
            live.x, live.y, live.w, live.h = Geo.snapOffset(env, x), Geo.snapOffset(env, y), m.w, m.h
        end
    else
        local l, b, ew, eh, w, h = P.l, P.b, P.ew, P.eh, P.w, P.h
        local top = P.b + P.eh
        local nw, nh = P.ew, P.eh
        if d.kind ~= "bottom" then
            local r = P.l + P.ew + dx
            if snapping then
                local shift, guides = Geo.snapAxis({ r }, d.tx, grid)
                r, gx = r + shift, guides
            end
            nw = min(r - P.l, env.W - P.l)
        end
        if d.kind ~= "right" then
            local bottom = P.b + dy
            if snapping then
                local shift, guides = Geo.snapAxis({ bottom }, d.ty, grid)
                bottom, gy = bottom + shift, guides
            end
            nh = min(top - bottom, top)
        end
        local rw, rh = Geo.clampSize(P.item, nw / P.scale, nh / P.scale)
        if d.kind ~= "bottom" then
            w = env.snap(max(rw, Geo.MIN_SIZE))
        end
        if d.kind ~= "right" then
            h = env.snap(max(rh, Geo.MIN_SIZE))
        end
        ew, eh = w * P.scale, h * P.scale
        l, b = P.l, top - eh
        local x, y = Geo.offsets(P.point, P.st.anchor, l, b, ew, eh, env)
        local live = P.live
        live.point, live.anchor, live.scale, live.hidden = P.point, P.st.anchor, P.scale, P.st.hidden
        live.x, live.y, live.w, live.h = Geo.snapOffset(env, x), Geo.snapOffset(env, y), w, h
    end
    local states = {}
    for _, m in ipairs(d.members) do
        local live = m.live
        states[m.id] = live
        moved = moved or live.x ~= m.x or live.y ~= m.y or live.w ~= m.w or live.h ~= m.h
        if placeHolder(m.item, live) then
            d.touched = true
        end
        View.Place(m.item, live)
    end
    d.moved = moved
    -- what is attached to the moving items goes along
    for _, id in ipairs(d.followers) do
        local item = Layout.Item(id)
        local st = Layout.State(id, env, states)
        if placeHolder(item, st) then
            d.touched = true
        end
        View.Place(item, st)
    end
    View.DrawLinks()
    View.ShowGuides(gx, gy)
    if Editor.Panel then
        Editor.Panel.Refresh(P.live)
    end
end

-- Several chosen items are dragged together (those attached to another chosen one go along with it).
local function newMember(id, env)
    local item = Layout.Item(id)
    local st = stateOf(id)
    local l, b, ew, eh, x, y, w, h, scale, point = Geo.resolve(item, st, env)
    return { id = id, item = item, st = st, l = l, b = b, ew = ew, eh = eh, x = x, y = y, w = w, h = h, scale = scale,
        point = point, live = {} }
end

-- `fresh`: the press has just chosen the item. The drag waits for the cursor to go far enough (DRAG_START).
local function beginDrag(id, kind, fresh)
    if drag or not open or C.inCombat() then
        return
    end
    local item = Layout.Item(id)
    if not item or (kind ~= "move" and not item.spec.resizable) then
        return
    end
    local env = Geo.env()
    local ids = { id }
    if kind == "move" and Editor.IsSelected(id) then
        ids = movers()
    end
    -- The smart column places its members and scales their holders: a drag with the stored state would move the holder
    -- further than the cursor, and the column puts the element back anyway.
    local free = {}
    for _, memberId in ipairs(ids) do
        if not Layout.State(memberId, env).auto then
            free[#free + 1] = memberId
        end
    end
    ids = free
    if #ids == 0 then
        return
    end
    local members, moving, primary = {}, {}, nil
    local minL, maxR, minB, maxT = math.huge, -math.huge, math.huge, -math.huge
    for _, memberId in ipairs(ids) do
        local m = newMember(memberId, env)
        members[#members + 1] = m
        moving[memberId] = true
        minL, maxR = min(minL, m.l), max(maxR, m.l + m.ew)
        minB, maxT = min(minB, m.b), max(maxT, m.b + m.eh)
        if memberId == id then
            primary = m
        end
    end
    primary = primary or members[1]
    local followers = {}
    for _, m in ipairs(members) do
        for _, followerId in ipairs(Layout.Followers(m.id)) do
            if not moving[followerId] then
                moving[followerId] = true
                followers[#followers + 1] = followerId
            end
        end
    end
    local cx, cy = cursor()
    local tx, ty = Geo.targets(env, View.Rects(moving))
    -- the pressed item may be one the column holds: the drag is the first item that really moves
    drag = { id = primary.id, item = primary.item, kind = kind, members = members, primary = primary, followers = followers,
        moving = moving, cx = cx, cy = cy, tx = tx, ty = ty, minL = minL, maxR = maxR, minB = minB, maxT = maxT,
        moved = false, touched = false, started = false, start = fresh and DRAG_START_NEW or DRAG_START }
    View.Stage():SetScript("OnUpdate", dragUpdate)
end

-- Scripts of the overlays, handles and the stage (called from EditorView) -----------------------------------------------

-- Picking the item below: a second click without moving on the same spot of the single chosen item chooses the next
-- item under the mouse (round through all of them). The spot of the last plain click and the click in progress.
local PICK_NEAR = 3
local lastX, lastY

local function near(x1, y1, x2, y2)
    return x1 ~= nil and math.abs(x1 - x2) <= PICK_NEAR and math.abs(y1 - y2) <= PICK_NEAR
end

-- Chooses the item after the chosen one among the items under the point (root units); false when there is only one.
function Editor.PickBelow(x, y)
    local hits = View.HitsAt(x, y)
    if #hits < 2 then
        return false
    end
    local index = 0
    for i = 1, #hits do
        if hits[i] == selected then
            index = i
        end
    end
    Editor.Select(hits[index % #hits + 1])
    return true
end

function Editor.OnOverlayDown(id)
    press = nil
    if attaching then
        local follower = attaching
        if id ~= follower then
            attaching = nil
            Editor.Attach(follower, id)
            notify()
        end
        return
    end
    if shiftDown() then
        Editor.ToggleSelect(id)
        return
    end
    local fresh = not Editor.IsSelected(id)
    local group = not fresh and #selection > 1
    local cx, cy = cursor()
    if not group and selected == id and near(lastX, lastY, cx, cy) then
        press = { x = cx, y = cy, moved = false }
    end
    lastX, lastY = cx, cy
    if not group then
        Editor.Select(id)
    end
    beginDrag(id, "move", fresh)
    if drag and group then
        drag.collapse = id
    end
end

-- A right click chooses the element.
function Editor.OnOverlayRightDown(id)
    if drag or not open then
        return
    end
    Editor.Select(id)
end

-- A click on empty space: cancels the attaching, otherwise nothing is chosen any more.
function Editor.OnEmptyClick()
    if drag or not open then
        return
    end
    if attaching then
        Editor.CancelAttach()
    else
        Editor.Select(nil)
    end
end

function Editor.OnHandleDown(kind)
    press = nil
    if selected then
        beginDrag(selected, kind)
    end
end

function Editor.OnMouseUp()
    local p = press
    press = nil
    endDrag(true)
    if p and not p.moved and open then
        local cx, cy = cursor()
        if near(p.x, p.y, cx, cy) then
            Editor.PickBelow(cx, cy)
        end
    end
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

-- Only the keys the editor uses are consumed; everything else, movement keys included, goes on to the game.
function Editor.OnKey(frame, key)
    local consumed = false
    local ctrl = IsControlKeyDown ~= nil and IsControlKeyDown() == true
    local arrow = ARROWS[key]
    if key == "ESCAPE" then
        consumed = true
        if drag then
            cancelDrag()
        elseif attaching then
            Editor.CancelAttach()
        elseif #selection > 0 then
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
    elseif #selection > 0 and arrow then
        consumed = true
        Editor.Nudge(arrow[1], arrow[2], shiftDown())
    elseif selected and (key == "DELETE" or key == "BACKSPACE") then
        consumed = true
        Editor.ResetSelected()
    end
    E.PropagateKeys(frame, not consumed)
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
    open, selection, selected, attaching = true, {}, nil, nil
    History.Clear()
    History.layout = History.LayoutName()
    stage:Show()
    stage:EnableKeyboard(true)
    View.SetSelection({})
    View.Refresh()
    if Editor.Panel then
        Editor.Panel.Open()
    end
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
    open, selection, selected, attaching = false, {}, nil, nil
    local stage = View.Stage()
    stage:EnableKeyboard(false)
    stage:Hide()
    Toolbar.Hide()
    History.Clear()
    ns.Preview.Stop()
    -- a layout chosen in the editor was only held: the normal resolution applies again
    if ownedHold then
        local mine = ownedHold
        ownedHold = false
        if Layout.held ~= nil and Layout.held == mine then
            Layout.Release()
        end
    end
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
    stats.selection = #selection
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
