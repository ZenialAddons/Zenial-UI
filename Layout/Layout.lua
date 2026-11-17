local ADDON, ns = ...

local C, E, DB, Pixel = ns.C, ns.E, ns.DB, ns.Pixel
local L = ns.L
local Layout = ns.Layout
local FX, FY, FIELDS = Layout.FX, Layout.FY, Layout.FIELDS

local DEFAULT = "Default"
local KEY_PROTECTED = "zui_layout_protected"
local KEY_SWITCH = "zui_layout_switch"

local byId, list = {}, {}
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

-- Returns the holder: a plain frame under the root. Registering an id again updates its spec.
function Layout.Register(id, spec)
    assert(type(id) == "string" and id ~= "" and #id <= 64, "invalid layout item id")
    assert(type(spec) == "table", "layout item spec must be a table")
    local item = byId[id]
    if item then
        configure(item, spec)
    else
        item = { id = id }
        configure(item, spec)
        item.holder = CreateFrame("Frame", "ZenialUIHolder_" .. id, ns.Root)
        byId[id] = item
        list[#list + 1] = item
    end
    if applied then
        applyOne(item)
    end
    return item.holder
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
    elseif key == "hidden" then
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

-- True when `value` is what the preset (or, without an entry, the item default) already says.
function Layout.EqualsBase(id, key, value, presetKey)
    local preset = Layout.presets[presetKey]
    local p = preset and preset[id]
    local item = byId[id]
    if item then
        return value == pick(nil, p, key, itemDefault(item, key))
    end
    return p ~= nil and p[key] ~= nil and p[key] == value
end

-- Applying --------------------------------------------------------------------------------------------------------

local function applyItem(item, W, H, CW, combat)
    if item.protected and combat then
        item.pending = true
        pendingProtected = true
        return
    end
    item.pending = false
    local point, anchor, x, y, w, h, scale, hidden = resolve(item)
    if FX[point] == nil then
        point = item.point
    end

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
    if not item.scalable then
        scale = 1
    elseif scale < 0.5 then
        scale = 0.5
    elseif scale > 2 then
        scale = 2
    end
    w, h = Pixel.snap(w), Pixel.snap(h)

    -- Keep the whole holder inside the root. Geometry comes from the known sizes, never from the frame.
    -- Offsets are root units; a frame's own scale multiplies them, so they are divided by it when set.
    local ew, eh = w * scale, h * scale
    local frame, left, width
    if anchor == "screen" then
        frame, left, width = ns.Root, 0, W
    else
        frame, left, width = ns.Canvas, (W - CW) / 2, CW
    end
    local fx, fy = FX[point], FY[point]
    local refX = left + fx * width
    local hiX = W - ew - refX + fx * ew
    local loX = fx * ew - refX
    local refY = fy * H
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
    x, y = Pixel.round(x), Pixel.round(y)
    -- Snapping may round half a pixel over the edge: move back by one pixel.
    local pixel = Pixel.px(1)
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
        local fn = spec.onSize
        if fn then
            local ok, err = pcall(fn, w, h)
            if not ok then
                report(item, err)
            end
        end
    end
    if item.appliedShown ~= show then
        item.appliedShown = show
        local fn = spec.onShown
        if fn then
            local ok, err = pcall(fn, show)
            if not ok then
                report(item, err)
            end
        end
    end
end

local function applyPending()
    pendingProtected = false
    local W, H = Pixel.Size()
    local CW = Pixel.state.canvasWidth
    for i = 1, #list do
        local item = list[i]
        if item.pending then
            applyItem(item, W, H, CW, false)
        end
    end
end

function applyOne(item)
    if not Layout.active then
        return
    end
    local W, H = Pixel.Size()
    applyItem(item, W, H, Pixel.state.canvasWidth, C.inCombat())
    if pendingProtected then
        E.AfterCombat(KEY_PROTECTED, applyPending)
    end
end

-- Positions every holder from the active layout. Protected items wait for the end of combat.
function Layout.Apply()
    if not Layout.active then
        return
    end
    applied = true
    local W, H = Pixel.Size()
    local CW = Pixel.state.canvasWidth
    local combat = C.inCombat()
    for i = 1, #list do
        applyItem(list[i], W, H, CW, combat)
    end
    if pendingProtected then
        E.AfterCombat(KEY_PROTECTED, applyPending)
    end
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
    for key, value in pairs(a) do
        if b[key] ~= value then
            return false
        end
    end
    for key in pairs(b) do
        if a[key] == nil then
            return false
        end
    end
    return true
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
local function desired()
    local profile = DB.profile
    local layouts = profile.layouts
    local auto = profile.auto
    if auto and auto.enabled == true then
        local roles = type(auto.roles) == "table" and auto.roles[ns.Situation.role]
        local name = type(roles) == "table" and roles[ns.Situation.current]
        if type(name) == "string" and name ~= "" and layouts[name] then
            return name, true
        end
        name = auto[ns.Situation.current]
        if type(name) == "string" and name ~= "" and layouts[name] then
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
