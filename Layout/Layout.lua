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

-- The layout that stands in while Layout.active is gone (deleted, also a trial discarded in combat) until the switch to the
-- next one happened: the layout that switch will use (a hold while its layout exists, else Layout.Effective), never blindly
-- "Default". Defined with the activation below.
local standIn

local function activeLayout()
    local layouts = DB.profile and DB.profile.layouts
    if not layouts then
        return nil
    end
    return layouts[Layout.active] or layouts[standIn(layouts)] or layouts[DEFAULT]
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

-- The layout that editing writes into, or nil and the reason. Layout.owner is the profile (the DB.profile table) the
-- active name was settled for: between a profile change and the activation of its layout (also while that activation
-- waits for the end of combat) nothing is written, neither under the name of the old profile nor into "Default".
local function activeName()
    local layouts = DB.profile and DB.profile.layouts
    if not layouts then
        return nil, L("Die Layouts sind noch nicht geladen.", "The layouts are not loaded yet.")
    end
    if Layout.owner ~= DB.profile then
        return nil, L("Das Layout wird gerade gewechselt.", "The layout is being switched.")
    end
    if layouts[Layout.active] then
        return Layout.active
    end
    local name = standIn(layouts)
    return layouts[name] and name or DEFAULT
end

local function sameOverride(a, b)
    if a == nil or b == nil then
        return a == b
    end
    return Layout.Same(a, b)
end

-- Stores the new override (nil removes it) of one item in the active layout, then applies and announces it.
local function storeItem(item, new)
    local name, why = activeName()
    if not name then
        return false, why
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
    local name, why = activeName()
    if not name then
        return false, why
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
    local name, why = activeName()
    if not name then
        return false, why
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

-- A profile has one default layout (profile.activeLayout). Every situation (solo, party, dungeon, raid, pvp) and every role
-- uses it as long as the mapping in `auto` names no exception; an empty entry ("") means "use the default". Exceptions:
--   auto.roles[role][situation]  one role in one situation        auto.roles[role].all  one role in every situation
--   auto[situation]              one situation for every role
-- "auto.enabled" switches the evaluation of the exceptions on and off. Layout.Effective is the only place that decides which
-- layout a situation and a role get; the switching below, the settings pages, the editor and the wizard all ask it.

local SITUATION_KEYS = { solo = true, party = true, dungeon = true, raid = true, pvp = true }
local ROLE_KEYS = { TANK = true, HEALER = true, DAMAGER = true }
local SITUATION_ORDER = { "solo", "party", "dungeon", "raid", "pvp" }
local ROLE_ORDER = { "TANK", "HEALER", "DAMAGER" }
local ROLE_SLOTS = { "all", "solo", "party", "dungeon", "raid", "pvp" }
local MAPPING = { mapping = true }

local function notFound()
    return L("Layout nicht gefunden.", "Layout not found.")
end

-- One entry of the mapping: its name when it names an existing layout. An entry that names a missing layout is noted in
-- `skipped` ({ path, name }) and passed over; an empty or invalid entry is no entry.
local function entry(value, path, layouts, skipped)
    if type(value) ~= "string" or value == "" then
        return nil
    end
    if layouts[value] then
        return value
    end
    skipped[#skipped + 1] = { path = path, name = value }
    return nil
end

-- The exception for a situation and a role. The first entry that names an existing layout wins:
--   1. auto.roles[role][situation]  the combination
--   2. auto.roles[role].all         the whole role
--   3. auto[situation]              the situation for every role
--   4. a dungeon only (it builds on the party, as before): auto.roles[role].party, then auto.party
-- Returns name, kind, the key the entry stands under, the role (nil for every role), inherited, path; nil without one.
local function exception(auto, layouts, situation, role, skipped)
    if not SITUATION_KEYS[situation] then
        return nil
    end
    local roles = type(auto.roles) == "table" and auto.roles
    local byRole = ROLE_KEYS[role] and roles and type(roles[role]) == "table" and roles[role] or nil
    local prefix = byRole and ("auto.roles." .. role .. ".")
    local name
    if byRole then
        name = entry(byRole[situation], prefix .. situation, layouts, skipped)
        if name then
            return name, "combo", situation, role, false, prefix .. situation
        end
        name = entry(byRole.all, prefix .. "all", layouts, skipped)
        if name then
            return name, "role", "all", role, false, prefix .. "all"
        end
    end
    name = entry(auto[situation], "auto." .. situation, layouts, skipped)
    if name then
        return name, "situation", situation, nil, false, "auto." .. situation
    end
    local base = situation == "dungeon" and ns.Situation.Base(situation)
    if base and base ~= situation and SITUATION_KEYS[base] then
        if byRole then
            name = entry(byRole[base], prefix .. base, layouts, skipped)
            if name then
                return name, "combo", base, role, true, prefix .. base
            end
        end
        name = entry(auto[base], "auto." .. base, layouts, skipped)
        if name then
            return name, "situation", base, nil, true, "auto." .. base
        end
    end
    return nil
end

-- The layout a situation and a role get (the current ones by default) and why: name, reason.
-- reason = { kind = "combo" | "role" | "situation" | "default" | "fallback", situation = the key the entry stands under
-- ("party" for a dungeon that inherits the party, "all" for the whole role, nil for the default), role (nil for every role
-- and for the default), inherited (a dungeon takes the entry of the party), path ("auto.roles.HEALER.party", "activeLayout"
-- for the default, nil for the fallback), skipped (list of { path, name }: entries naming a missing layout, passed over),
-- autoOff (an exception exists, but "auto.enabled" is off, so the default applies), askedSituation, askedRole }.
-- After the exceptions comes the default (profile.activeLayout) and, when that layout is missing, "Default".
-- `opts.mapping` evaluates the exceptions also while "auto.enabled" is off ("what would apply").
function Layout.Effective(situation, role, opts)
    local S = ns.Situation
    situation = situation or (S and S.current)
    role = role or (S and S.role)
    local reason = { kind = "default", askedSituation = situation, askedRole = role, inherited = false, skipped = {},
        autoOff = false }
    local profile = DB.profile
    local layouts = profile and profile.layouts
    if type(layouts) ~= "table" then
        reason.kind = "fallback"
        return DEFAULT, reason
    end
    local auto = profile.auto
    if type(auto) == "table" then
        local name, kind, key, byRole, inherited, path = exception(auto, layouts, situation, role, reason.skipped)
        if name then
            if auto.enabled == true or (opts and opts.mapping) then
                reason.kind, reason.situation, reason.role, reason.inherited, reason.path = kind, key, byRole, inherited, path
                return name, reason
            end
            reason.autoOff = true
        end
    end
    local manual = profile.activeLayout
    if type(manual) == "string" and layouts[manual] then
        reason.path = "activeLayout"
        return manual, reason
    end
    if type(manual) == "string" and manual ~= "" then
        reason.skipped[#reason.skipped + 1] = { path = "activeLayout", name = manual }
    end
    reason.kind = "fallback"
    return DEFAULT, reason
end

-- The exception the mapping names for a situation and a role (the current ones by default), whatever "auto.enabled" says;
-- nil when only the default applies. A thin cover of Layout.Effective, same order.
function Layout.Mapped(situation, role)
    local name, reason = Layout.Effective(situation, role, MAPPING)
    if reason.kind == "default" or reason.kind == "fallback" then
        return nil
    end
    return name
end

-- A short line with the layout in effect and where it comes from, in the words of the player:
-- "Dungeon · alle Rollen", "PartyHeal · Gruppe als Heiler", "Mein Layout · Standard", "Heiler · Heiler, alle Situationen".
function Layout.Describe(name, reason)
    local Names = ns.Names
    local kind = type(reason) == "table" and reason.kind or "default"
    local origin
    if kind == "combo" then
        origin = string.format(L("%s als %s", "%s as %s"), Names.Situation(reason.situation), Names.Role(reason.role))
    elseif kind == "role" then
        origin = string.format(L("%s, alle Situationen", "%s, all situations"), Names.Role(reason.role))
    elseif kind == "situation" then
        if reason.inherited then
            origin = string.format(L("%s, alle Rollen", "%s, all roles"), Names.Situation(reason.situation))
        else
            origin = L("alle Rollen", "all roles")
        end
    elseif kind == "held" then
        origin = L("vorübergehend gewählt", "chosen for now")
    elseif kind == "fallback" then
        origin = L("Ersatz, Standard fehlt", "fallback, default missing")
    elseif type(reason) == "table" and reason.autoOff then
        origin = L("Standard, Umstellen aus", "default, switching off")
    else
        origin = L("Standard", "default")
    end
    return tostring(name) .. " · " .. origin
end

-- Where layout `name` is used: { default = true when it is the default, entries = list of { role (nil for every role),
-- situation ("all" for the whole role, else the situation), path } } in a fixed order (every role first, then per role).
function Layout.Users(name)
    local out = { default = false, entries = {} }
    local profile = DB.profile
    if type(name) ~= "string" or name == "" or not profile then
        return out
    end
    out.default = profile.activeLayout == name
    local auto = profile.auto
    if type(auto) ~= "table" then
        return out
    end
    local entries = out.entries
    for i = 1, #SITUATION_ORDER do
        local key = SITUATION_ORDER[i]
        if auto[key] == name then
            entries[#entries + 1] = { situation = key, path = "auto." .. key }
        end
    end
    local roles = type(auto.roles) == "table" and auto.roles or {}
    for i = 1, #ROLE_ORDER do
        local role = ROLE_ORDER[i]
        local map = type(roles[role]) == "table" and roles[role]
        for k = 1, map and #ROLE_SLOTS or 0 do
            local key = ROLE_SLOTS[k]
            if map[key] == name then
                entries[#entries + 1] = { role = role, situation = key, path = "auto.roles." .. role .. "." .. key }
            end
        end
    end
    return out
end

-- The path of an exception; nil and a reason for an unknown role or situation ("all" only with a role).
local function exceptionPath(role, situation)
    if role ~= nil and not ROLE_KEYS[role] then
        return nil, L("Unbekannte Rolle.", "Unknown role.")
    end
    if situation == "all" then
        if role == nil then
            return nil, L("Unbekannte Situation.", "Unknown situation.")
        end
    elseif not SITUATION_KEYS[situation] then
        return nil, L("Unbekannte Situation.", "Unknown situation.")
    end
    if role then
        return "auto.roles." .. role .. "." .. situation
    end
    return "auto." .. situation
end

-- Writes an exception: `role` nil = every role, `situation` "all" = every situation of the role (only with a role),
-- `name` "" = "use the default". The layout must exist. Returns true, or false and a reason. Re-evaluates (as every change
-- of auto.* does).
function Layout.SetException(role, situation, name)
    local path, why = exceptionPath(role, situation)
    if not path then
        return false, why
    end
    if type(name) ~= "string" or (name ~= "" and not Layout.Exists(name)) then
        return false, notFound()
    end
    if not DB.profile or not DB.Set(path, name) then
        return false, L("Die Zuordnung konnte nicht gespeichert werden.", "The mapping could not be saved.")
    end
    return true
end

-- The entries of the mapping that are stored but not evaluated now ("auto.enabled" off) and name an existing layout: a new
-- exception switches the evaluation on and would make them apply again. { { path, role (nil for every role), situation ("all"
-- for the whole role), name } } in a fixed order (every role first, then per role); `skip` = { [path] = true } leaves out
-- the entries the new exception writes itself. Empty while the evaluation is on.
function Layout.DormantExceptions(skip)
    local out = {}
    local profile = DB.profile
    local auto = profile and profile.auto
    if type(auto) ~= "table" or auto.enabled == true or type(profile.layouts) ~= "table" then
        return out
    end
    skip = skip or {}
    local function add(value, path, role, situation)
        if type(value) == "string" and value ~= "" and profile.layouts[value] and not skip[path] then
            out[#out + 1] = { path = path, role = role, situation = situation, name = value }
        end
    end
    for i = 1, #SITUATION_ORDER do
        local key = SITUATION_ORDER[i]
        add(auto[key], "auto." .. key, nil, key)
    end
    local roles = type(auto.roles) == "table" and auto.roles or {}
    for i = 1, #ROLE_ORDER do
        local role = ROLE_ORDER[i]
        local map = type(roles[role]) == "table" and roles[role]
        for k = 1, map and #ROLE_SLOTS or 0 do
            local key = ROLE_SLOTS[k]
            add(map[key], "auto.roles." .. role .. "." .. key, role, key)
        end
    end
    return out
end

-- Sets the entries of `list` (Layout.DormantExceptions) to "use the default" in one go; their layouts stay. Returns the
-- entries it emptied ({ path, role, situation, name }, for Layout.RestoreExceptions). Re-evaluates once.
function Layout.DropExceptions(list)
    local dropped = {}
    Layout.suspended = Layout.suspended + 1
    local ran, err = pcall(function()
        for _, e in ipairs(list or {}) do
            if Layout.SetException(e.role, e.situation, "") then
                dropped[#dropped + 1] = { path = e.path, role = e.role, situation = e.situation, name = e.name }
            end
        end
    end)
    Layout.suspended = Layout.suspended - 1
    Layout.Reevaluate()
    if not ran then
        error(err, 0)
    end
    return dropped
end

local endHold

-- Empties every exception (the voluntary change to one shared layout) and returns what it removed: a list of { path,
-- role, situation, name } for Layout.RestoreExceptions. Layouts are never deleted. Re-evaluates once.
function Layout.ClearExceptions()
    local removed = {}
    local auto = DB.profile and DB.profile.auto
    if type(auto) ~= "table" then
        return removed
    end
    for i = 1, #SITUATION_ORDER do
        local key = SITUATION_ORDER[i]
        if type(auto[key]) == "string" and auto[key] ~= "" then
            removed[#removed + 1] = { path = "auto." .. key, situation = key, name = auto[key] }
        end
    end
    local roles = type(auto.roles) == "table" and auto.roles or {}
    for i = 1, #ROLE_ORDER do
        local role = ROLE_ORDER[i]
        local map = type(roles[role]) == "table" and roles[role]
        for k = 1, map and #ROLE_SLOTS or 0 do
            local key = ROLE_SLOTS[k]
            if type(map[key]) == "string" and map[key] ~= "" then
                removed[#removed + 1] = { path = "auto.roles." .. role .. "." .. key, role = role, situation = key,
                    name = map[key] }
            end
        end
    end
    if #removed == 0 then
        return removed
    end
    Layout.suspended = Layout.suspended + 1
    local ok, err = pcall(function()
        for i = 1, #removed do
            DB.Set(removed[i].path, "")
        end
    end)
    Layout.suspended = Layout.suspended - 1
    endHold()
    Layout.Reevaluate()
    if not ok then
        error(err, 0)
    end
    return removed
end

-- Writes back what Layout.ClearExceptions returned (entries with an unknown role or situation are left out, and so is an
-- entry whose layout no longer exists: it would only name a missing layout). Re-evaluates once. Returns true and the list
-- of the entries left out because their layout is gone ({ path, role, situation, name }), or false.
function Layout.RestoreExceptions(list)
    if type(list) ~= "table" or not DB.profile then
        return false
    end
    local gone = {}
    Layout.suspended = Layout.suspended + 1
    local ok, err = pcall(function()
        for i = 1, #list do
            local e = list[i]
            local path = type(e) == "table" and type(e.name) == "string" and exceptionPath(e.role, e.situation)
            if path and (e.name == "" or Layout.Exists(e.name)) then
                DB.Set(path, e.name)
            elseif path then
                gone[#gone + 1] = { path = path, role = e.role, situation = e.situation, name = e.name }
            end
        end
    end)
    Layout.suspended = Layout.suspended - 1
    endHold()
    Layout.Reevaluate()
    if not ok then
        error(err, 0)
    end
    return true, gone
end

-- Holding: a layout used for now (to look at it or to edit it) without becoming the default. Layout.held, only for this
-- session (not saved). Precedence:
--   * In combat a switch waits for the end of combat (E.AfterCombat); the hold stays meanwhile.
--   * Keeping the data in order does not end it: rename, delete, copy, paused(...) and changes of `layouts`. When its layout
--     is renamed, the hold follows to the new name (LayoutData.lua); when it is deleted, the hold ends and the normal
--     resolution applies.
--   * A real change of the situation ends it: the situation wins over the manual choice.
--   * A role change ends it only while a role has an exception of its own (hasRoleMapping, the whole role included); a
--     hold that still waits for the end of combat is not replaced by the evaluation of the role.
--   * A change of auto.* (outside of data upkeep) re-evaluates and ends it.
--   * A profile change ends it (renaming the profile does not).
Layout.held = nil
local queued, forced, holdQueued = false, false, false -- a switch waits; forced; the waiting switch carries a hold

function endHold()
    Layout.held = nil
    holdQueued = false
end

-- The layout to use: the held one while it exists, else Layout.Effective. The second value is the reason (nil when held).
local function desired()
    local held = Layout.held
    if held and DB.profile.layouts[held] then
        return held, nil
    end
    return Layout.Effective()
end

function standIn(layouts)
    local held = Layout.held
    if held and layouts[held] then
        return held
    end
    return (Layout.Effective())
end

local function commit()
    -- a layout settled for another profile is applied anew even when the name stays (a profile changed while paused)
    local force = forced or Layout.owner ~= DB.profile
    queued, forced, holdQueued = false, false, false
    local name, reason = desired()
    local fromMapping = reason ~= nil and reason.kind ~= "default" and reason.kind ~= "fallback"
    Layout.owner = DB.profile -- from here on the layout of this profile may be written (Layout.Set)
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

-- Several requests collapse into one; in combat the whole switch waits until combat ends.
local function request(force, hold)
    forced = forced or force == true
    holdQueued = holdQueued or hold == true
    queued = true
    E.AfterCombat(KEY_SWITCH, commit)
end

function Layout.Reevaluate()
    if Layout.suspended == 0 and DB.profile then
        request(false, false)
    end
end

-- Makes `name` the default of the profile; holds nothing and re-evaluates.
function Layout.SetDefault(name)
    if not Layout.Exists(name) then
        return false, notFound()
    end
    DB.Set("activeLayout", name)
    Layout.Reevaluate()
    return true
end

-- Uses `name` for now without changing the default (see the precedence above).
function Layout.Hold(name)
    if not Layout.Exists(name) then
        return false, notFound()
    end
    Layout.held = name
    request(false, true)
    return true
end

-- Ends a hold; the normal resolution applies again.
function Layout.Release()
    if Layout.held == nil then
        return true
    end
    endHold()
    Layout.Reevaluate()
    return true
end

-- The player's manual choice: the default of the profile and used at once (SetDefault and Hold in one switch).
function Layout.Activate(name)
    if not Layout.Exists(name) then
        return false, notFound()
    end
    DB.Set("activeLayout", name)
    Layout.held = name
    request(false, true)
    return true
end

-- For the settings: { active = the layout applied now, pending = the layout waiting for the end of combat (nil when none),
-- held, default = profile.activeLayout, name = what the resolution gives, reason = its reason (kind "held" for a hold) }.
-- "In use" is `active`: it changes only once the switch happened.
function Layout.Status()
    local profile = DB.profile
    local layouts = profile and profile.layouts
    local held = Layout.held
    if held and not (layouts and layouts[held]) then
        held = nil
    end
    local name, reason
    if held then
        name = held
        reason = { kind = "held", inherited = false, skipped = {}, autoOff = false,
            askedSituation = ns.Situation and ns.Situation.current, askedRole = ns.Situation and ns.Situation.role }
    else
        name, reason = Layout.Effective()
    end
    local pending
    if queued and (name ~= Layout.active or Layout.owner ~= profile) then
        pending = name
    end
    return { active = Layout.active, pending = pending, held = held, default = profile and profile.activeLayout,
        name = name, reason = reason }
end

E.On("ZUI_SITUATION_CHANGED", function()
    endHold() -- the situation wins over the manual choice
    Layout.Reevaluate()
end, "layout")

-- A role change can only change the layout when a role has an exception of its own (any key of auto.roles, the whole role
-- `all` included). Without one it is ignored, so it does not undo a manual choice (the wizard sets the role and activates
-- a layout in the same step).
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
    if holdQueued and Layout.held then
        return
    end
    if hasRoleMapping() then
        endHold()
        Layout.Reevaluate()
    end
end, "layout")

E.On("ZUI_SETTING_CHANGED", function(_, path)
    if path == "auto" or string.sub(path or "", 1, 5) == "auto." then
        -- data upkeep (rename, delete) rewrites entries while paused: that keeps a hold
        if Layout.suspended == 0 then
            endHold()
        end
        Layout.Reevaluate()
    end
end, "layout")

E.On("ZUI_PROFILE_CHANGED", function()
    if Layout.owner ~= DB.profile then
        endHold() -- another profile (a renamed profile keeps its table and the hold)
    end
    if Layout.suspended == 0 then
        request(true, false)
    end
end, "layout")

E.On("ZUI_SCALE_CHANGED", function()
    Layout.Apply()
end, "layout")
