local ADDON, ns = ...

local C, E, DB, Pixel = ns.C, ns.E, ns.DB, ns.Pixel
local L = ns.L
local Layout = ns.Layout
local FX, FY, FIELDS = Layout.FX, Layout.FY, Layout.FIELDS

local DEFAULT = "Default"
local KEY_PROTECTED = "zui_layout_protected"
local KEY_SWITCH = "zui_layout_switch"

local byId, list = {}, {}
local retired = {} -- items taken out again; a frame cannot be freed, so its holder waits for the next time
local applied = false -- true once the first apply ran; holders registered later are positioned at once
local pendingProtected = false

-- Registry -----------------------------------------------------------------------------------------------

local function report(item, err)
    C.LogFailure("layout:" .. item.id, err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end

local function configure(item, spec)
    local d = type(spec.default) == "table" and spec.default or {}
    local size = type(spec.size) == "table" and spec.size or {}
    local lo = type(spec.minSize) == "table" and spec.minSize or {}
    local hi = type(spec.maxSize) == "table" and spec.maxSize or {}
    item.spec = spec
    item.point = FX[d.point] ~= nil and d.point or "CENTER"
    item.anchor = d.anchor == "screen" and "screen" or "hud"
    item.x = type(d.x) == "number" and d.x or 0
    item.y = type(d.y) == "number" and d.y or 0
    item.w = type(size[1]) == "number" and size[1] > 0 and size[1] or 100
    item.h = type(size[2]) == "number" and size[2] > 0 and size[2] or 100
    item.minW, item.minH = lo[1], lo[2]
    item.maxW, item.maxH = hi[1], hi[2]
    item.scalable = spec.scalable ~= false
    item.protected = spec.protected == true
end

local applyOne

-- Runs fn(...) inside a pass of the smart column's plan cache (Stack.Batch), plain without the column.
local function batch(fn, ...)
    local stack = ns.Stack
    if stack and stack.Batch then
        return stack.Batch(fn, ...)
    end
    return fn(...)
end

-- A value the smart plan reads has changed.
local function invalidate()
    local stack = ns.Stack
    if stack and stack.Invalidate then
        stack.Invalidate()
    end
end

-- Returns the holder: a plain frame under the root. Registering an id again updates its spec.
function Layout.Register(id, spec)
    assert(type(id) == "string" and id ~= "" and #id <= 64, "invalid layout item id")
    assert(type(spec) == "table", "layout item spec must be a table")
    local item = byId[id]
    if item then
        configure(item, spec)
    elseif retired[id] then
        item = retired[id]
        retired[id] = nil
        configure(item, spec)
        byId[id] = item
        list[#list + 1] = item
    else
        item = { id = id }
        configure(item, spec)
        item.holder = CreateFrame("Frame", "ZenialUIHolder_" .. id, ns.Root)
        byId[id] = item
        list[#list + 1] = item
    end
    invalidate()
    if applied then
        applyOne(item)
    end
    -- an action bar that appears or changes its size moves the smart column (it keeps clear of the bars)
    if spec.group == "actionbars" and ns.Stack and ns.Stack.Enabled() then
        ns.Stack.Refresh()
    end
    return item.holder
end

-- Takes an item out of the registry (an element of another addon that went off). What the layouts store for it stays.
function Layout.Unregister(id)
    local item = byId[id]
    if not item then
        return
    end
    byId[id], retired[id] = nil, item
    for i = #list, 1, -1 do
        if list[i] == item then
            table.remove(list, i)
        end
    end
    item.pending = false
    item.holder:Hide()
    invalidate()
end

-- Registered items in registration order: { id, spec, holder, ... }. Read only.
function Layout.Items()
    return list
end

function Layout.Item(id)
    return byId[id]
end

-- Resolution ---------------------------------------------------------------------------------------------------

local function pick(o, p, key, fallback)
    local v
    if o then
        v = o[key]
        if v ~= nil then
            return v
        end
    end
    if p then
        v = p[key]
        if v ~= nil then
            return v
        end
    end
    return fallback
end

local function itemDefault(item, key)
    if key == "scale" then
        return 1
    elseif key == "hidden" or key == "follow" then
        return false
    end
    return item[key]
end

local function activeLayout()
    local layouts = DB.profile and DB.profile.layouts
    if not layouts then
        return nil
    end
    return layouts[Layout.active] or layouts[DEFAULT]
end

-- point, anchor, x, y, w, h, scale, hidden of one item as `layout` ({ base, items }) defines them.
local function resolveIn(layout, item)
    local o, p
    if layout then
        local items = layout.items
        o = items and items[item.id]
        local preset = Layout.presets[layout.base]
        p = preset and preset[item.id]
    end
    return pick(o, p, "point", item.point), pick(o, p, "anchor", item.anchor), pick(o, p, "x", item.x),
        pick(o, p, "y", item.y), pick(o, p, "w", item.w), pick(o, p, "h", item.h), pick(o, p, "scale", 1),
        pick(o, p, "hidden", false)
end

local function resolve(item)
    return resolveIn(activeLayout(), item)
end

-- The resolved values of item `id` in layout `layoutName` of profile `profile` (a field the layout does not
-- override falls back to its base preset, then to the item default), as a table with the fields of Layout.FIELDS.
-- Reads only: no profile is switched or written, nothing is applied. Nil for an unknown item, profile or layout.
function Layout.ValuesOf(profile, layoutName, id)
    local item = byId[id]
    local layouts = item and Layout.ProfileLayouts(profile)
    local layout = layouts and layouts[layoutName]
    if not layout then
        return nil
    end
    local point, anchor, x, y, w, h, scale, hidden = resolveIn(layout, item)
    return { point = point, anchor = anchor, x = x, y = y, w = w, h = h, scale = scale, hidden = hidden }
end

-- point, anchor, x, y, w, h, scale, hidden of the active layout; nothing for an unknown id.
function Layout.Get(id)
    local item = byId[id]
    if not item then
        return
    end
    return resolve(item)
end

-- True when item `id` is hidden in the active layout (false for an unknown id).
function Layout.IsHidden(id)
    local _, _, _, _, _, _, _, hidden = Layout.Get(id)
    return hidden == true
end

-- True when the active layout stores a place of its own for item `id`.
function Layout.IsMoved(id)
    local layout = activeLayout()
    local o = layout and layout.items[id]
    return o ~= nil and (o.point ~= nil or o.anchor ~= nil or o.x ~= nil or o.y ~= nil or type(o.follow) == "table")
end

-- Shows item `id` in the active layout: the stored effect of showing it in the editor. Layout.Set applies the item at once, a
-- protected one after combat.
function Layout.Show(id)
    return Layout.Set(id, { hidden = false })
end

-- True when `value` is what the preset (or, without an entry, the item default) already says.
function Layout.EqualsBase(id, key, value, presetKey)
    local preset = Layout.presets[presetKey]
    local p = preset and preset[id]
    local item = byId[id]
    if item then
        return Layout.Same(value, pick(nil, p, key, itemDefault(item, key)))
    end
    return p ~= nil and p[key] ~= nil and Layout.Same(p[key], value)
end

-- Attaching ---------------------------------------------------------------------------------------------------------

local MAX_DEPTH = Layout.MAX_DEPTH

-- The link { id, fp, lp, x, y } the layout gives `item`, nil when it is not attached.
local function followIn(layout, item)
    local o, p
    if layout then
        local items = layout.items
        o = items and items[item.id]
        local preset = Layout.presets[layout.base]
        p = preset and preset[item.id]
    end
    return pick(o, p, "follow", nil) or nil
end

-- The link of an item while the items in `ov` (id -> state) are placed by the state given there instead of
-- the layout: such an item follows nothing.
local function followFor(item, ov)
    if ov and ov[item.id] then
        return nil
    end
    return followIn(activeLayout(), item)
end

-- Walks up the chain of `item`. Returns true when the chain ends within MAX_DEPTH links (an unknown item also ends it)
-- and whether the item or one of the items it follows is protected.
local function chain(item, ov)
    local current, protected = item, false
    for _ = 1, MAX_DEPTH + 1 do
        if current.protected then
            protected = true
        end
        local follow = followFor(current, ov)
        local ref = follow and byId[follow.id]
        if not ref then
            return true, protected
        end
        current = ref
    end
    return false, protected
end

-- The link of item `id` when it is in effect: the item it follows exists and the chain is not too long.
function Layout.Attached(id, ov)
    local item = byId[id]
    local follow = item and followFor(item, ov)
    if follow and byId[follow.id] and chain(item, ov) then
        return follow
    end
end

-- Ids of the items that follow `id`, directly and through other items (read only, allocates).
function Layout.Followers(id)
    local out, seen = {}, { [id] = true }
    local layout = activeLayout()
    local queue, head = { id }, 1
    while queue[head] do
        local ref = queue[head]
        head = head + 1
        for i = 1, #list do
            local item = list[i]
            local follow = not seen[item.id] and followIn(layout, item)
            if follow and follow.id == ref and Layout.Attached(item.id) then
                seen[item.id] = true
                out[#out + 1] = item.id
                queue[#queue + 1] = item.id
            end
        end
    end
    return out
end

-- Longest chain of items that follow `ref` (0 when none).
local function below(layout, ref, depth)
    if depth > MAX_DEPTH + 1 then
        return depth
    end
    local best = 0
    for i = 1, #list do
        local item = list[i]
        local follow = item ~= ref and followIn(layout, item)
        if follow and follow.id == ref.id then
            local d = 1 + below(layout, item, depth + 1)
            if d > best then
                best = d
            end
        end
    end
    return best
end

-- Whether `id` may follow `refId`: not itself, no cycle, and the whole chain stays within MAX_DEPTH.
function Layout.CanFollow(id, refId)
    local item = byId[id]
    if id == refId then
        return false, L("Ein Element kann nicht sich selbst folgen.", "An item cannot follow itself.")
    end
    local layout = activeLayout()
    local up, current = 0, byId[refId]
    while current do
        if current.id == id then
            return false, L("Das Element folgt bereits diesem Element.", "That item already follows this item.")
        end
        local follow = followIn(layout, current)
        if not follow or up > MAX_DEPTH then
            break
        end
        up = up + 1
        current = byId[follow.id]
    end
    if item and below(layout, item, 1) + 1 + up > MAX_DEPTH then
        return false, L("Die Kette ist zu lang.", "The chain is too long.")
    end
    return true
end

-- Resolving -----------------------------------------------------------------------------------------------------------

local shared = {}

-- Root size, canvas width and the pixel helpers; the table is reused.
function Layout.Env()
    shared.W, shared.H = Pixel.Size()
    shared.CW = Pixel.state.canvasWidth
    shared.snap = Pixel.snap
    shared.round = Pixel.round
    shared.pixel = Pixel.px(1)
    return shared
end

-- Size limits of an item.
function Layout.ClampSize(item, w, h)
    if item.minW and w < item.minW then
        w = item.minW
    end
    if item.maxW and w > item.maxW then
        w = item.maxW
    end
    if item.minH and h < item.minH then
        h = item.minH
    end
    if item.maxH and h > item.maxH then
        h = item.maxH
    end
    return w, h
end

-- The one place that decides where an item sits (Layout.Apply and the editor both use it): left, bottom, effective
-- width and height (size times scale), the applied offsets x and y, the applied size and scale and the anchor point.
-- With a link and the rectangle of the item it follows (rl, rb, rew, reh) the offsets come from that rectangle. The
-- whole holder stays inside the root. Geometry comes from the known sizes, never from the frame. Offsets are root units.
function Layout.Resolve(item, point, anchor, x, y, w, h, scale, env, follow, rl, rb, rew, reh)
    if FX[point] == nil then
        point = item.point
    end
    w, h = Layout.ClampSize(item, w, h)
    if not item.scalable then
        scale = 1
    elseif scale < 0.5 then
        scale = 0.5
    elseif scale > 2 then
        scale = 2
    end
    w, h = env.snap(w), env.snap(h)
    local ew, eh = w * scale, h * scale
    local W, H = env.W, env.H
    local left, width = 0, W
    if anchor ~= "screen" then
        left, width = (W - env.CW) / 2, env.CW
    end
    local fx, fy = FX[point], FY[point]
    local refX = left + fx * width
    local refY = fy * H
    if follow and rl and FX[follow.fp] and FX[follow.lp] and type(follow.x) == "number" and type(follow.y) == "number" then
        x = rl + FX[follow.lp] * rew + follow.x - FX[follow.fp] * ew + fx * ew - refX
        y = rb + FY[follow.lp] * reh + follow.y - FY[follow.fp] * eh + fy * eh - refY
    end
    local hiX = W - ew - refX + fx * ew
    local loX = fx * ew - refX
    local hiY = H - eh - refY + fy * eh
    local loY = fy * eh - refY
    if x > hiX then
        x = hiX
    end
    if x < loX then
        x = loX
    end
    if y > hiY then
        y = hiY
    end
    if y < loY then
        y = loY
    end
    x, y = env.round(x), env.round(y)
    -- Snapping may round half a pixel over the edge: move back by one pixel.
    local pixel = env.pixel
    local eps = pixel * 0.01
    if hiX >= loX then
        if x > hiX + eps then
            x = x - pixel
        elseif x < loX - eps then
            x = x + pixel
        end
    end
    if hiY >= loY then
        if y > hiY + eps then
            y = y - pixel
        elseif y < loY - eps then
            y = y + pixel
        end
    end
    return refX + x - fx * ew, refY + y - fy * eh, ew, eh, x, y, w, h, scale, point
end

-- Automatic places besides the smart column (the menu block of the action bars): name -> { StateOf(id, env, ov) -> state
-- or nil, Peers(id) -> list of ids that move with id, or nil }. Such a state places an item like an editor state.
local autos = {}

function Layout.RegisterAuto(name, provider)
    for i = 1, #autos do
        if autos[i].name == name then
            autos[i].provider = provider
            return
        end
    end
    autos[#autos + 1] = { name = name, provider = provider }
end

-- The automatic state of item `id` and the name of what gives it ("smart" for the column), or nil. `plain` leaves out
-- the column only.
local function autoState(id, env, ov, plain)
    local stack = ns.Stack
    if not plain and stack then
        local state = stack.StateOf(id, env, ov)
        if state then
            return state, "smart"
        end
    end
    for i = 1, #autos do
        local state = autos[i].provider.StateOf(id, env, ov)
        if state then
            return state, autos[i].name
        end
    end
    return nil
end

function Layout.AutoState(id, env, ov)
    return autoState(id, env or Layout.Env(), ov)
end

-- Rectangle and applied values of an item from the active layout (Layout.Resolve); an item that follows another is
-- placed from that item's resolved rectangle, which is resolved first. `ov` (id -> state with point, anchor, x, y, w,
-- h, scale) places the given items by that state instead (the editor while dragging); they follow nothing.
local function rectOf(item, env, ov, plain)
    local state = ov and ov[item.id]
    if not state then
        -- the smart column (not with `plain`) and the other automatic places put an item like an editor state: such an
        -- item follows nothing
        state = autoState(item.id, env, ov, plain)
    end
    local point, anchor, x, y, w, h, scale, follow
    if state then
        point, anchor, x, y, w, h, scale = state.point, state.anchor, state.x, state.y, state.w, state.h, state.scale
    else
        point, anchor, x, y, w, h, scale = resolve(item)
        follow = followIn(activeLayout(), item)
    end
    local rl, rb, rew, reh
    local ref = follow and byId[follow.id]
    if ref and chain(item, ov) then
        rl, rb, rew, reh = rectOf(ref, env, ov)
    end
    return Layout.Resolve(item, point, anchor, x, y, w, h, scale, env, follow, rl, rb, rew, reh)
end

-- left, bottom, effective width and height, applied x and y, applied width and height, scale and point of item `id`.
-- `plain` leaves out the place the smart column would give the item.
function Layout.Rect(id, env, ov, plain)
    local item = byId[id]
    if item then
        return rectOf(item, env or Layout.Env(), ov, plain)
    end
end

-- Measured size of an element in units of its holder (nil = the size of the holder) and whether it is there at all
-- (nil = yes). Not stored. The smart column stacks by what is reported here.
local extents = {}

function Layout.SetExtent(id, w, h, present)
    local e = extents[id]
    if not e then
        e = { present = true }
        extents[id] = e
    end
    local shown = present ~= false
    if e.w == w and e.h == h and e.present == shown then
        return
    end
    e.w, e.h, e.present = w, h, shown
    invalidate()
    if ns.Stack then
        ns.Stack.Refresh()
    end
end

function Layout.Extent(id)
    local e = extents[id]
    if not e then
        return nil, nil, true
    end
    return e.w, e.h, e.present
end

-- The state of item `id` as a table (point, anchor, x, y, w, h, scale, hidden, follow). What the layout stores, except
-- for an attached item: its offsets, size and scale are the applied ones, so that the editor always works with the
-- place the item really has. `attached` is true then. `ov` as in Layout.Rect.
function Layout.State(id, env, ov)
    local item = byId[id]
    if not item then
        return
    end
    local point, anchor, x, y, w, h, scale, hidden = resolve(item)
    local follow = followIn(activeLayout(), item)
    local st = { point = point, anchor = anchor, x = x, y = y, w = w, h = h, scale = scale, hidden = hidden,
        follow = follow }
    if follow and Layout.Attached(id, ov) then
        local _
        _, _, _, _, st.x, st.y, st.w, st.h, st.scale, st.point = rectOf(item, env or Layout.Env(), ov)
        st.attached = true
    end
    local auto, by = autoState(id, env or Layout.Env(), ov)
    if auto and not auto.companion then -- buffs and debuffs only step aside, they are no part of the column
        st.auto, st.autoBy = true, by
    end
    return st
end

-- Applying --------------------------------------------------------------------------------------------------------

local function applyItem(item, env, combat)
    -- a protected item, and everything attached to it, waits for the end of combat
    local _, waits = chain(item, nil)
    if combat and waits then
        item.pending = true
        pendingProtected = true
        return
    end
    item.pending = false
    local ran = false -- a size, scale or shown callback ran: it may have changed what the plan reads
    local _, anchor, _, _, _, _, _, hidden = resolve(item)
    local auto = autoState(item.id, env, nil)
    if auto then
        anchor = auto.anchor
    end
    local _, _, _, _, x, y, w, h, scale, point = rectOf(item, env, nil)
    local frame = anchor == "screen" and ns.Root or ns.Canvas
    local holder = item.holder
    holder:ClearAllPoints()
    holder:SetPoint(point, frame, point, x / scale, y / scale)
    holder:SetSize(w, h)
    holder:SetScale(scale)
    local show = not hidden
    holder:SetShown(show)

    local spec = item.spec
    if item.appliedW ~= w or item.appliedH ~= h then
        item.appliedW, item.appliedH = w, h
        ran = true
        local fn = spec.onSize
        if fn then
            local ok, err = pcall(fn, w, h)
            if not ok then
                report(item, err)
            end
        end
    end
    -- the smart column sets the scale of its members, so a scale can change without a stored layout changing
    if item.appliedScale ~= scale then
        item.appliedScale = scale
        ran = true
        local fn = spec.onScale
        if fn then
            local ok, err = pcall(fn, scale)
            if not ok then
                report(item, err)
            end
        end
    end
    if item.appliedShown ~= show then
        item.appliedShown = show
        ran = true
        local fn = spec.onShown
        if fn then
            local ok, err = pcall(fn, show)
            if not ok then
                report(item, err)
            end
        end
    end
    if ran then
        invalidate()
    end
end

local function applyPendingNow()
    pendingProtected = false
    local env = Layout.Env()
    for i = 1, #list do
        local item = list[i]
        if item.pending then
            applyItem(item, env, false)
        end
    end
end

local function applyPending()
    return batch(applyPendingNow)
end

-- Applies the items that follow `ref`, and those that follow them.
local function applyFollowers(ref, env, combat, depth)
    if depth > MAX_DEPTH then
        return
    end
    local layout = activeLayout()
    for i = 1, #list do
        local item = list[i]
        local follow = item ~= ref and followIn(layout, item)
        if follow and follow.id == ref.id then
            applyItem(item, env, combat)
            applyFollowers(item, env, combat, depth + 1)
        end
    end
end

local function applyOneNow(item)
    if not Layout.active then
        return
    end
    local env, combat = Layout.Env(), C.inCombat()
    applyItem(item, env, combat)
    applyFollowers(item, env, combat, 1)
    -- a member of the smart column moves the others with it
    local stack = ns.Stack
    -- copied: stack.Peers returns a shared table that a nested applyOne (through a size callback) refills
    local peers = {}
    local shared = stack and stack.Peers(item.id)
    for i = 1, shared and #shared or 0 do
        peers[i] = shared[i]
    end
    for i = 1, #peers do
        local peer = byId[peers[i]]
        if peer then
            applyItem(peer, env, combat)
            applyFollowers(peer, env, combat, 1)
        end
    end
    -- and so does an element of another automatic place
    for i = 1, #autos do
        local list = autos[i].provider.Peers and autos[i].provider.Peers(item.id)
        for k = 1, list and #list or 0 do
            local peer = byId[list[k]]
            if peer then
                applyItem(peer, env, combat)
                applyFollowers(peer, env, combat, 1)
            end
        end
    end
    if pendingProtected then
        E.AfterCombat(KEY_PROTECTED, applyPending)
    end
end

function applyOne(item)
    return batch(applyOneNow, item)
end

-- Applies the given items and the ones that follow them; protected ones that must wait are scheduled together.
local function applyItemsNow(ids)
    if not Layout.active then
        return
    end
    local env, combat = Layout.Env(), C.inCombat()
    for i = 1, #ids do
        local item = byId[ids[i]]
        if item then
            applyItem(item, env, combat)
            applyFollowers(item, env, combat, 1)
        end
    end
    if pendingProtected then
        E.AfterCombat(KEY_PROTECTED, applyPending)
    end
end

function Layout.ApplyItems(ids)
    return batch(applyItemsNow, ids)
end

-- Positions every holder from the active layout. Protected items wait for the end of combat.
local function applyNow()
    if not Layout.active then
        return
    end
    applied = true
    local env = Layout.Env()
    local combat = C.inCombat()
    for i = 1, #list do
        applyItem(list[i], env, combat)
    end
    if pendingProtected then
        E.AfterCombat(KEY_PROTECTED, applyPending)
    end
end

function Layout.Apply()
    return batch(applyNow)
end

-- Editing the active layout ------------------------------------------------------------------------------------------

local function activeName()
    local layouts = DB.profile and DB.profile.layouts
    if not layouts then
        return nil
    end
    return layouts[Layout.active] and Layout.active or DEFAULT
end

local function sameOverride(a, b)
    if a == nil or b == nil then
        return a == b
    end
    return Layout.Same(a, b)
end

-- Stores the new override (nil removes it) of one item in the active layout, then applies and announces it.
local function storeItem(item, new)
    local name = activeName()
    if not name then
        return false, L("Die Layouts sind noch nicht geladen.", "The layouts are not loaded yet.")
    end
    local layout = DB.profile.layouts[name]
    local old = layout.items[item.id]
    if new ~= nil and next(new) == nil then
        new = nil
    end
    if sameOverride(old, new) then
        return true
    end
    local items = {}
    for id, value in pairs(layout.items) do
        items[id] = value
    end
    items[item.id] = new
    local ok, err = Layout.Commit(name, { base = layout.base, items = items })
    if not ok then
        return false, err
    end
    applyOne(item)
    E.Fire("ZUI_LAYOUT_CHANGED", name)
    return true
end

-- Writes the given fields into the active layout; a value equal to the base is not stored.
function Layout.Set(id, fields)
    local item = byId[id]
    if not item then
        return false, L("Element nicht gefunden.", "Item not found.")
    end
    local clean = type(fields) == "table" and Layout.CleanItem(fields)
    if not clean then
        return false, L("Ungültige Werte.", "Invalid values.")
    end
    for i = 1, #FIELDS do
        if fields[FIELDS[i]] ~= nil and clean[FIELDS[i]] == nil then
            return false, L("Ungültige Werte.", "Invalid values.")
        end
    end
    if type(clean.follow) == "table" then
        local ok, err = Layout.CanFollow(id, clean.follow.id)
        if not ok then
            return false, err
        end
    end
    local name = activeName()
    if not name then
        return false, L("Die Layouts sind noch nicht geladen.", "The layouts are not loaded yet.")
    end
    local layout = DB.profile.layouts[name]
    local new = {}
    local old = layout.items[id]
    if old then
        for key, value in pairs(old) do
            new[key] = value
        end
    end
    for i = 1, #FIELDS do
        local key = FIELDS[i]
        local value = clean[key]
        if value ~= nil then
            if Layout.EqualsBase(id, key, value, layout.base) then
                new[key] = nil
            else
                new[key] = value
            end
        end
    end
    return storeItem(item, new)
end

function Layout.ResetItem(id)
    local item = byId[id]
    if not item then
        return false, L("Element nicht gefunden.", "Item not found.")
    end
    return storeItem(item, nil)
end

-- Active layout back to its base.
function Layout.ResetAll()
    local name = activeName()
    if not name then
        return false, L("Die Layouts sind noch nicht geladen.", "The layouts are not loaded yet.")
    end
    local layout = DB.profile.layouts[name]
    if next(layout.items) == nil then
        return true
    end
    local ok, err = Layout.Commit(name, { base = layout.base, items = {} })
    if not ok then
        return false, err
    end
    Layout.Refresh()
    return true
end

-- Applies everything and announces it once.
function Layout.Refresh()
    Layout.Apply()
    E.Fire("ZUI_LAYOUT_CHANGED", Layout.active)
end

-- Activation -------------------------------------------------------------------------------------------------------------

-- Manual choice unless the situation mapping names an existing layout. The second value is true when the name comes
-- from the mapping (per role or per situation).
-- The layout the mapping names for a situation and a role (the current ones by default): the mapping of the role, then
-- the one of the situation. A dungeon asks for its own entries first and then for those of the party. nil when the
-- mapping names no existing layout. Does not look at "auto.enabled".
function Layout.Mapped(situation, role)
    local profile = DB.profile
    local auto = profile and profile.auto
    if type(auto) ~= "table" then
        return nil
    end
    local layouts = profile.layouts
    situation = situation or ns.Situation.current
    local byRole = type(auto.roles) == "table" and auto.roles[role or ns.Situation.role]
    local steps = situation == "dungeon" and { "dungeon", ns.Situation.Base(situation) } or { situation }
    for i = 1, #steps do
        local name = type(byRole) == "table" and byRole[steps[i]]
        if type(name) == "string" and name ~= "" and layouts[name] then
            return name
        end
        name = auto[steps[i]]
        if type(name) == "string" and name ~= "" and layouts[name] then
            return name
        end
    end
    return nil
end

local function desired()
    local profile = DB.profile
    local layouts = profile.layouts
    local auto = profile.auto
    if auto and auto.enabled == true then
        local name = Layout.Mapped()
        if name then
            return name, true
        end
    end
    local manual = profile.activeLayout
    if layouts[manual] then
        return manual
    end
    return DEFAULT
end

local explicit, forced -- the latest pending request: a layout name or nil (= evaluate), and whether to force

local function commit()
    local name = explicit
    local force = forced
    explicit, forced = nil, false
    local fromMapping = false
    if not name or not DB.profile.layouts[name] then
        name, fromMapping = desired()
    end
    if name ~= Layout.active then
        local first = Layout.active == nil
        Layout.active = name
        Layout.Refresh()
        -- only a switch by the mapping says so: not the first evaluation, not a profile change, not a chosen layout
        if fromMapping and not first and not force then
            ns.Print(string.format(L("Layout gewechselt: %s", "Layout switched: %s"), name))
        end
    elseif force then
        Layout.Apply() -- same layout name in a new profile: positions follow, modules re-read through the profile message
    end
end

-- Several requests collapse into the latest one; in combat the whole switch waits until combat ends.
local function request(name, force)
    explicit = name
    forced = forced or force == true
    E.AfterCombat(KEY_SWITCH, commit)
end

function Layout.Reevaluate()
    if Layout.suspended == 0 and DB.profile then
        request(nil, false)
    end
end

-- The player's manual choice; it wins over the situation mapping until the next re-evaluation.
function Layout.Activate(name)
    if not Layout.Exists(name) then
        return false, L("Layout nicht gefunden.", "Layout not found.")
    end
    DB.Set("activeLayout", name)
    request(name, false)
    return true
end

E.On("ZUI_SITUATION_CHANGED", function()
    Layout.Reevaluate()
end, "layout")

-- A role change can only change the layout when a role has a mapping of its own. Without one it is ignored, so it
-- does not undo a manual choice (the wizard sets the role and activates a layout in the same step).
local function hasRoleMapping()
    local auto = DB.profile and DB.profile.auto
    local roles = auto and auto.enabled == true and type(auto.roles) == "table" and auto.roles
    if not roles then
        return false
    end
    for _, map in pairs(roles) do
        if type(map) == "table" then
            for _, name in pairs(map) do
                if type(name) == "string" and name ~= "" then
                    return true
                end
            end
        end
    end
    return false
end

E.On("ZUI_ROLE_CHANGED", function()
    -- a chosen layout that still waits for the end of combat is not replaced by the evaluation of the role
    if explicit == nil and hasRoleMapping() then
        Layout.Reevaluate()
    end
end, "layout")

E.On("ZUI_SETTING_CHANGED", function(_, path)
    if path == "auto" or string.sub(path or "", 1, 5) == "auto." then
        Layout.Reevaluate()
    end
end, "layout")

E.On("ZUI_PROFILE_CHANGED", function()
    if Layout.suspended == 0 then
        request(nil, true)
    end
end, "layout")

E.On("ZUI_SCALE_CHANGED", function()
    Layout.Apply()
end, "layout")
