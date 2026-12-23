local ADDON, ns = ...

local E, DB = ns.E, ns.DB
local L = ns.L

-- Layout data: validator, presets and the layout operations. Registry, resolution and applying live in
-- Layout.lua, which loads after this file and fills in the rest of ns.Layout.
local Layout = { active = nil, presets = {}, suspended = 0 }
ns.Layout = Layout

local DEFAULT = "Default"
local MAX_NAME = 32
local MAX_LAYOUTS = 50
local MAX_ITEMS = 200
local MAX_ID = 64
local LIMIT = 100000

-- Fraction of the width (from the left) and of the height (from the bottom) at which an anchor point sits.
local FX = { TOPLEFT = 0, LEFT = 0, BOTTOMLEFT = 0, TOP = 0.5, CENTER = 0.5, BOTTOM = 0.5, TOPRIGHT = 1, RIGHT = 1,
    BOTTOMRIGHT = 1 }
local FY = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5, BOTTOMLEFT = 0, BOTTOM = 0,
    BOTTOMRIGHT = 0 }
Layout.FX, Layout.FY = FX, FY
Layout.FIELDS = { "point", "anchor", "x", "y", "w", "h", "scale", "hidden", "follow" }
-- Longest chain of attached items: A follows B follows C follows D follows E is depth 4 for A.
Layout.MAX_DEPTH = 4

local function deepCopy(v)
    if type(v) ~= "table" then
        return v
    end
    local out = {}
    for key, value in pairs(v) do
        out[key] = deepCopy(value)
    end
    return out
end
Layout.deepCopy = deepCopy

-- Equal values, tables compared by content (a link between two items is a table).
local function same(a, b)
    if a == b then
        return true
    end
    if type(a) ~= "table" or type(b) ~= "table" then
        return false
    end
    for key, value in pairs(a) do
        if not same(value, b[key]) then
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
Layout.Same = same

local function finite(v)
    return type(v) == "number" and v == v and v >= -LIMIT and v <= LIMIT
end

-- A link { id, fp, lp, x, y }: the point `fp` of the item sits at the point `lp` of item `id`, moved by (x, y).
-- false stands for "not attached" and overrides a link of the template.
local function cleanFollow(raw)
    if raw == false then
        return false
    end
    if type(raw) ~= "table" then
        return nil
    end
    local id = raw.id
    if type(id) ~= "string" or id == "" or #id > MAX_ID or FX[raw.fp] == nil or FX[raw.lp] == nil
        or not finite(raw.x) or not finite(raw.y) then
        return nil
    end
    return { id = id, fp = raw.fp, lp = raw.lp, x = raw.x, y = raw.y }
end

-- Presets ------------------------------------------------------------------------------------------

-- `tbl` maps an item id to a full or partial item { point, anchor, x, y, w, h, scale, hidden }.
function Layout.RegisterPreset(key, tbl)
    assert(type(key) == "string" and key ~= "" and #key <= MAX_ID, "invalid layout preset key")
    assert(type(tbl) == "table", "layout preset must be a table")
    Layout.presets[key] = tbl
end

function Layout.HasPreset(key)
    return type(key) == "string" and Layout.presets[key] ~= nil
end

Layout.RegisterPreset("default", {})

-- Validation -----------------------------------------------------------------------------------------

-- Keeps only valid fields of one item; nil when nothing valid is left.
local function cleanItem(raw)
    if type(raw) ~= "table" then
        return nil
    end
    local out = {}
    local point, anchor = raw.point, raw.anchor
    if type(point) == "string" and FX[point] ~= nil then
        out.point = point
    end
    if anchor == "hud" or anchor == "screen" then
        out.anchor = anchor
    end
    if finite(raw.x) then
        out.x = raw.x
    end
    if finite(raw.y) then
        out.y = raw.y
    end
    if finite(raw.w) and raw.w > 0 then
        out.w = raw.w
    end
    if finite(raw.h) and raw.h > 0 then
        out.h = raw.h
    end
    if finite(raw.scale) and raw.scale > 0 then
        out.scale = math.min(2, math.max(0.5, raw.scale))
    end
    if type(raw.hidden) == "boolean" then
        out.hidden = raw.hidden
    end
    local follow = cleanFollow(raw.follow)
    if follow ~= nil then
        out.follow = follow
    end
    if next(out) == nil then
        return nil
    end
    return out
end
Layout.CleanItem = cleanItem

local function sortedKeys(t)
    local keys = {}
    for key in pairs(t) do
        keys[#keys + 1] = key
    end
    table.sort(keys)
    return keys
end

local function cleanItems(raw)
    local out = {}
    if type(raw) ~= "table" then
        return out
    end
    local ids = {}
    for id in pairs(raw) do
        if type(id) == "string" and id ~= "" and #id <= MAX_ID then
            ids[#ids + 1] = id
        end
    end
    table.sort(ids)
    local count = 0
    for i = 1, #ids do
        local item = cleanItem(raw[ids[i]])
        if item and count < MAX_ITEMS then
            out[ids[i]] = item
            count = count + 1
        end
    end
    -- A link to itself, a cycle or a chain deeper than MAX_DEPTH is not attached (in the sorted order of the ids).
    for i = 1, #ids do
        local id = ids[i]
        local item = out[id]
        if item and item.follow then
            local current, hops = id, 0
            while out[current] and out[current].follow do
                hops = hops + 1
                current = out[current].follow.id
                if current == id or hops > Layout.MAX_DEPTH then
                    item.follow = nil
                    if next(item) == nil then
                        out[id] = nil
                    end
                    break
                end
            end
        end
    end
    return out
end

-- A name is stored exactly as it is shown: trimmed, 1 to 32 bytes, no control characters.
local function cleanName(name)
    if type(name) ~= "string" then
        return nil, L("Der Layoutname fehlt.", "The layout name is missing.")
    end
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" or #name > MAX_NAME or name:find("%c") then
        return nil, L("Ungültiger Layoutname.", "Invalid layout name.")
    end
    return name
end
Layout.CleanName = cleanName

local function validLayoutName(name)
    return type(name) == "string" and cleanName(name) == name
end

local function validate(raw)
    local out = {}
    if type(raw) == "table" then
        local names = {}
        for name in pairs(raw) do
            if validLayoutName(name) and type(raw[name]) == "table" then
                names[#names + 1] = name
            end
        end
        table.sort(names)
        local count = 0
        for i = 1, #names do
            local name = names[i]
            if name ~= DEFAULT and count < MAX_LAYOUTS - 1 then
                local layout = raw[name]
                local base = layout.base
                out[name] = { base = (type(base) == "string" and Layout.presets[base]) and base or "default",
                    items = cleanItems(layout.items) }
                count = count + 1
            end
        end
    end
    local default = type(raw) == "table" and raw[DEFAULT]
    if type(default) == "table" then
        local base = default.base
        out[DEFAULT] = { base = (type(base) == "string" and Layout.presets[base]) and base or "default",
            items = cleanItems(default.items) }
    else
        out[DEFAULT] = { base = "default", items = {} }
    end
    return out
end
Layout.Validate = validate

-- What the check of the layouts (validate) leaves out of a profile table that comes from outside (an import), read only:
-- { dropped = { { name, why = "name" (not a valid layout name or no layout) | "limit" (more than MAX_LAYOUTS) } },
-- orphaned = { { path, role (nil for every role), situation, name } } = the entries of `auto` that name a dropped layout }.
-- The import preview names both; Layout.CleanImport sets the orphaned entries to "use the default".
local IMPORT_SITUATIONS = { "solo", "party", "dungeon", "raid", "pvp" }
local IMPORT_ROLES = { "TANK", "HEALER", "DAMAGER" }
local IMPORT_SLOTS = { "all", "solo", "party", "dungeon", "raid", "pvp" }
function Layout.ImportCheck(profile)
    local out = { dropped = {}, orphaned = {} }
    local raw = type(profile) == "table" and profile.layouts
    if type(raw) ~= "table" then
        return out
    end
    local kept = validate(raw)
    local names = {}
    for name in pairs(raw) do
        if kept[name] == nil then
            names[#names + 1] = name
        end
    end
    table.sort(names, function(a, b)
        return tostring(a) < tostring(b)
    end)
    local gone = {}
    for i = 1, #names do
        local name = names[i]
        local why = (validLayoutName(name) and type(raw[name]) == "table") and "limit" or "name"
        out.dropped[#out.dropped + 1] = { name = tostring(name), why = why }
        if type(name) == "string" then
            gone[name] = true
        end
    end
    local auto = type(profile.auto) == "table" and profile.auto
    if not auto or next(gone) == nil then
        return out
    end
    local function check(value, path, role, situation)
        if type(value) == "string" and gone[value] then
            out.orphaned[#out.orphaned + 1] = { path = path, role = role, situation = situation, name = value }
        end
    end
    for _, key in ipairs(IMPORT_SITUATIONS) do
        check(auto[key], "auto." .. key, nil, key)
    end
    local roles = type(auto.roles) == "table" and auto.roles or {}
    for _, role in ipairs(IMPORT_ROLES) do
        local map = type(roles[role]) == "table" and roles[role]
        for _, key in ipairs(map and IMPORT_SLOTS or {}) do
            check(map[key], "auto.roles." .. role .. "." .. key, role, key)
        end
    end
    return out
end

-- Sets the entries of `auto` in the imported profile table `profile` that name a layout the check leaves out to "" ("use the
-- default"), in place, before the profile is stored. Returns Layout.ImportCheck(profile) as it was before.
function Layout.CleanImport(profile)
    local check = Layout.ImportCheck(profile)
    local auto = type(profile) == "table" and type(profile.auto) == "table" and profile.auto
    for _, e in ipairs(check.orphaned) do
        if e.role then
            auto.roles[e.role][e.situation] = ""
        else
            auto[e.situation] = ""
        end
    end
    return check
end

DB.RegisterOpen("layouts", validate)
DB.RegisterDefaults("layouts", { [DEFAULT] = { base = "default", items = {} } })

-- Operations -----------------------------------------------------------------------------------------------

local function notReady()
    return L("Die Layouts sind noch nicht geladen.", "The layouts are not loaded yet.")
end

local function notFound()
    return L("Layout nicht gefunden.", "Layout not found.")
end

local function currentLayouts()
    return DB.profile and DB.profile.layouts
end

-- Writes `layout` (or nil to remove) under `name`; the DB validates and keeps the saved profile sparse.
function Layout.Commit(name, layout)
    local layouts = currentLayouts()
    if not layouts then
        return false, notReady()
    end
    local map = {}
    for key, value in pairs(layouts) do
        map[key] = value
    end
    map[name] = layout
    if not DB.Set("layouts", map) then
        return false, L("Das Layout konnte nicht gespeichert werden.", "The layout could not be saved.")
    end
    return true
end

-- Default first, then alphabetical.
function Layout.Names()
    local layouts = currentLayouts()
    local names = {}
    if not layouts then
        return names
    end
    for _, name in ipairs(sortedKeys(layouts)) do
        if name ~= DEFAULT then
            names[#names + 1] = name
        end
    end
    table.insert(names, 1, DEFAULT)
    return names
end

-- The layouts ({ name = { base, items } }) of any profile, read without switching to it. The active profile
-- returns its live table, another profile a validated copy of what is saved. Read only; nil for an unknown profile.
function Layout.ProfileLayouts(profile)
    if profile == DB.profileName then
        return currentLayouts()
    end
    local profiles = ZenialUIDB and ZenialUIDB.profiles
    local saved = type(profiles) == "table" and profiles[profile]
    if type(saved) ~= "table" then
        return nil
    end
    return validate(saved.layouts)
end

-- Layout names of a profile: Default first, then alphabetical.
function Layout.ProfileLayoutNames(profile)
    local layouts = Layout.ProfileLayouts(profile)
    local names = {}
    if not layouts then
        return names
    end
    for _, name in ipairs(sortedKeys(layouts)) do
        if name ~= DEFAULT then
            names[#names + 1] = name
        end
    end
    table.insert(names, 1, DEFAULT)
    return names
end

function Layout.Exists(name)
    local layouts = currentLayouts()
    return type(name) == "string" and layouts ~= nil and layouts[name] ~= nil
end

-- `base` is a preset key (default: the source's base when copying, else "default"). Copying keeps the
-- source's overrides unchanged, even when `base` names another preset.
function Layout.Create(name, base, copyFrom)
    local clean, err = cleanName(name)
    if not clean then
        return false, err
    end
    local layouts = currentLayouts()
    if not layouts then
        return false, notReady()
    end
    if layouts[clean] then
        return false, L("Ein Layout mit diesem Namen existiert bereits.", "A layout with this name already exists.")
    end
    if #Layout.Names() >= MAX_LAYOUTS then
        return false, L("Es sind höchstens 50 Layouts möglich.", "At most 50 layouts are possible.")
    end
    local new = { base = "default", items = {} }
    if copyFrom ~= nil then
        local source = layouts[copyFrom]
        if not source then
            return false, notFound()
        end
        new = deepCopy(source)
    end
    if base ~= nil then
        if not Layout.HasPreset(base) then
            return false, L("Vorlage nicht gefunden.", "Template not found.")
        end
        new.base = base
    end
    return Layout.Commit(clean, new)
end

function Layout.Copy(from, to)
    if type(from) ~= "string" or not Layout.Exists(from) then
        return false, notFound()
    end
    return Layout.Create(to, nil, from)
end

-- Copies a layout of another profile (or of the active one) into the active profile under its own name, numbered
-- when taken ("Raid 2"). Base and element overrides are validated like imported data; the source is only read.
-- Returns true and the new name.
function Layout.CopyFrom(profile, name)
    local layouts = currentLayouts()
    if not layouts then
        return false, notReady()
    end
    local source = Layout.ProfileLayouts(profile)
    source = type(name) == "string" and source and source[name]
    if not source then
        return false, notFound()
    end
    if #Layout.Names() >= MAX_LAYOUTS then
        return false, L("Es sind höchstens 50 Layouts möglich.", "At most 50 layouts are possible.")
    end
    local new, n = name, 1
    while layouts[new] do
        n = n + 1
        local suffix = " " .. n
        -- Cut on a character boundary: step back while the first dropped byte is a UTF-8 continuation byte.
        local keep = MAX_NAME - #suffix
        while keep > 0 do
            local nextByte = string.byte(name, keep + 1)
            if nextByte and nextByte >= 0x80 and nextByte <= 0xBF then
                keep = keep - 1
            else
                break
            end
        end
        new = string.sub(name, 1, keep) .. suffix
    end
    local ok, err = Layout.Commit(new, validate({ [new] = deepCopy(source) })[new])
    if not ok then
        return false, err
    end
    return true, new
end

-- Runs fn with the activation logic paused, then re-evaluates once. Data upkeep keeps a held layout (Layout.held, see
-- Layout.lua): the re-evaluation does not end it.
local function paused(fn)
    Layout.suspended = Layout.suspended + 1
    local ok, err = pcall(fn)
    Layout.suspended = Layout.suspended - 1
    Layout.Reevaluate()
    if not ok then
        error(err, 0)
    end
end

-- Points every automatic-switching entry (per situation, per role and situation, and for a whole role) that names `old`
-- to `new`.
local AUTO_SITUATIONS = { "solo", "party", "dungeon", "raid", "pvp" }
local AUTO_ROLE_KEYS = { "all", "solo", "party", "dungeon", "raid", "pvp" }
local AUTO_ROLES = { "TANK", "HEALER", "DAMAGER" }
local function remapAuto(old, new)
    local auto = DB.profile.auto
    for _, key in ipairs(AUTO_SITUATIONS) do
        if auto[key] == old then
            DB.Set("auto." .. key, new)
        end
    end
    for _, role in ipairs(AUTO_ROLES) do
        local map = type(auto.roles) == "table" and auto.roles[role]
        if type(map) == "table" then
            for _, key in ipairs(AUTO_ROLE_KEYS) do
                if map[key] == old then
                    DB.Set("auto.roles." .. role .. "." .. key, new)
                end
            end
        end
    end
end

function Layout.Rename(old, new)
    if old == DEFAULT then
        return false, L("Das Layout „Default“ kann nicht umbenannt werden.", "The layout “Default” cannot be renamed.")
    end
    if not Layout.Exists(old) then
        return false, notFound()
    end
    local clean, err = cleanName(new)
    if not clean then
        return false, err
    end
    if Layout.Exists(clean) then
        return false, L("Ein Layout mit diesem Namen existiert bereits.", "A layout with this name already exists.")
    end
    local layouts = currentLayouts()
    local ok, commitErr
    paused(function()
        local map = {}
        for key, value in pairs(layouts) do
            map[key] = value
        end
        map[clean], map[old] = layouts[old], nil
        ok = DB.Set("layouts", map)
        if not ok then
            commitErr = L("Das Layout konnte nicht gespeichert werden.", "The layout could not be saved.")
            return
        end
        if Layout.active == old then
            Layout.active = clean -- same content under a new name: nothing to apply
        end
        if Layout.held == old then
            Layout.held = clean -- a held (or still waiting) choice follows its layout
        end
        if DB.profile.activeLayout == old then
            DB.Set("activeLayout", clean)
        end
        remapAuto(old, clean)
    end)
    return ok, commitErr
end

function Layout.Delete(name)
    if name == DEFAULT then
        return false, L("Das Layout „Default“ kann nicht gelöscht werden.", "The layout “Default” cannot be deleted.")
    end
    if not Layout.Exists(name) then
        return false, notFound()
    end
    local ok, err
    paused(function()
        ok, err = Layout.Commit(name, nil)
        if not ok then
            return
        end
        if DB.profile.activeLayout == name then
            DB.Set("activeLayout", DEFAULT)
        end
        if Layout.held == name then
            Layout.held = nil -- the hold ends with its layout: the normal resolution applies
        end
        remapAuto(name, "")
    end)
    return ok, err
end

-- Changing the base keeps the overrides but drops those that now equal the new base.
function Layout.SetBase(name, presetKey)
    local layouts = currentLayouts()
    if not layouts then
        return false, notReady()
    end
    local layout = layouts[name]
    if not layout then
        return false, notFound()
    end
    if not Layout.HasPreset(presetKey) then
        return false, L("Vorlage nicht gefunden.", "Template not found.")
    end
    local items = {}
    for id, item in pairs(layout.items) do
        local kept = {}
        for key, value in pairs(item) do
            if not Layout.EqualsBase(id, key, value, presetKey) then
                kept[key] = value
            end
        end
        if next(kept) ~= nil then
            items[id] = kept
        end
    end
    local ok, err = Layout.Commit(name, { base = presetKey, items = items })
    if ok and name == Layout.active then
        Layout.Refresh()
    end
    return ok, err
end
