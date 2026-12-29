local ADDON, ns = ...

local NP = ns.NP

local type, pairs, ipairs, error, tostring = type, pairs, ipairs, error, tostring
local sort = table.sort

-- Registry of the widget kinds a nameplate design can be built from. A kind is a spec table: a title, how often it may appear
-- in one design, the values an instance leaves open, the typed options and the lifecycle functions that put it on a plate.
-- The registry only stores and checks; the layout engine reads it through Get and the plate code calls the lifecycle.
--   NP.Widgets.Register(kind, spec)           error() on a duplicate kind or a malformed spec (a programming error)
--   NP.Widgets.Get(kind)                      the spec or nil
--   NP.Widgets.Kinds()                        sorted array of the kind names
--   NP.Widgets.Normalize(kind, options)       a copy with only schema keys and valid values (the rest gets the default)
--   NP.Widgets.CheckOptions(kind, options)    ok, errors: unknown keys and bad values, nothing is changed
-- `spec.retired` = array of option names an older version stored: CheckOptions and Normalize skip them (no error, no copy).
-- `spec.Upgrade(compiled, instance, options)` (optional): called when an instance is compiled, to turn what a retired option stored into the new fields of the compiled copy.
-- Lifecycle of a kind (all optional): Acquire, Measure, Apply, Park, Release while a plate is styled; Bind(P, handle, inst) when
-- the plate got its unit, Unbind(P, handle, inst) when it lets go of it, Update(P, handle, inst, event) for the events the kind
-- lists (`events`: unit events, `globalEvents`: client events without a unit, `messages`: ZUI_ messages; event == nil is a full
-- update). The runtime (Update.lua) calls them through the guard `spec.guardKey`, so a failing kind only switches itself off.
-- `spec.Room(P, handle, inst)` (optional): asked right after Acquire gave a handle; a plain false means nothing of the part is to be
-- seen on this plate now, so it keeps its handle but takes no room and no gap in its zone (Frame.lua acquire). A kind that answers it
-- asks for a new arrangement of the plate itself when its answer changes.
-- `spec.Hint(inst)` (optional): one sentence the designer shows under the heading of a selected part, or nil.
local Widgets = {}
NP.Widgets = Widgets

local specs = {}

local OPTION_TYPES = { boolean = true, number = true, string = true, color = true, list = true }

-- A list option: an array of positive integers (spell ids) without holes, at most LIST_MAX entries.
local LIST_MAX = 64
local LIST_ID_MAX = 2 ^ 53

local function finite(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- A colour (an array of 3 or 4 numbers, as everywhere in the addon) or a list (an array of integers) is a table value, so only
-- its entries are copied: a table that points back to itself cannot loop. A stored table is never shared with an instance.
local function copy(v, def)
    if type(v) ~= "table" then
        return v
    end
    if def and def.type == "list" then
        local out = {}
        for i = 1, #v do
            out[i] = v[i]
        end
        return out
    end
    return { v[1], v[2], v[3], v[4] }
end

-- Plain array of positive integers: the keys are exactly 1..n (no hole, no string or fractional key, no nested table).
local function validList(value)
    if type(value) ~= "table" then
        return false
    end
    -- the keys are distinct positive integers, so they are exactly 1..n when none is larger than the count n (no use of #)
    local n, top = 0, 0
    for key, id in pairs(value) do
        n = n + 1
        if n > LIST_MAX or type(key) ~= "number" or key < 1 or key % 1 ~= 0 or key > LIST_MAX then
            return false
        end
        if type(id) ~= "number" or id ~= id or id < 1 or id % 1 ~= 0 or id > LIST_ID_MAX then
            return false
        end
        if key > top then
            top = key
        end
    end
    return top == n
end

local function inValues(def, value)
    if def.values == nil then
        return true
    end
    for _, allowed in ipairs(def.values) do
        if allowed == value then
            return true
        end
    end
    return false
end

-- One option value against its schema entry. A colour is an array { r, g, b } or { r, g, b, a } of numbers 0..1.
local function valid(def, value)
    local kind = def.type
    if kind == "boolean" then
        return type(value) == "boolean"
    elseif kind == "number" then
        return finite(value) and (def.min == nil or value >= def.min) and (def.max == nil or value <= def.max)
            and inValues(def, value)
    elseif kind == "string" then
        return type(value) == "string" and inValues(def, value)
    elseif kind == "color" then
        local n = type(value) == "table" and #value or 0
        if n < 3 or n > 4 then
            return false
        end
        for i = 1, n do
            local c = value[i]
            if not finite(c) or c < 0 or c > 1 then
                return false
            end
        end
        return true
    elseif kind == "list" then
        return validList(value)
    end
    return false
end

local function sortedKeys(t)
    local keys = {}
    for key in pairs(t) do
        keys[#keys + 1] = key
    end
    sort(keys, function(a, b)
        return tostring(a) < tostring(b)
    end)
    return keys
end

function Widgets.Register(kind, spec)
    if type(kind) ~= "string" or not kind:match("^[%a][%w]*$") then
        error("widget kind must match ^[%a][%w]*$: " .. tostring(kind), 2)
    end
    if specs[kind] then
        error("widget kind registered twice: " .. kind, 2)
    end
    if type(spec) ~= "table" then
        error("widget spec of " .. kind .. " must be a table", 2)
    end
    local max = spec.max
    if max ~= nil and (not finite(max) or max < 1 or max % 1 ~= 0) then
        error("widget " .. kind .. ": max must be an integer >= 1", 2)
    end
    for _, field in ipairs({ "defaults", "schema" }) do
        if spec[field] ~= nil and type(spec[field]) ~= "table" then
            error("widget " .. kind .. ": " .. field .. " must be a table", 2)
        end
    end
    for _, field in ipairs({ "events", "globalEvents", "messages" }) do
        local list = spec[field]
        if list ~= nil then
            if type(list) ~= "table" then
                error("widget " .. kind .. ": " .. field .. " must be a table", 2)
            end
            for i = 1, #list do
                if type(list[i]) ~= "string" or list[i] == "" then
                    error("widget " .. kind .. ": " .. field .. " holds a name that is not a string", 2)
                end
            end
        end
    end
    for _, field in ipairs({ "Bind", "Unbind", "Update", "EventsOf", "Room" }) do
        if spec[field] ~= nil and type(spec[field]) ~= "function" then
            error("widget " .. kind .. ": " .. field .. " must be a function", 2)
        end
    end
    if spec.retired ~= nil and type(spec.retired) ~= "table" then
        error("widget " .. kind .. ": retired must be a table", 2)
    end
    for key, def in pairs(spec.schema or {}) do
        if type(def) ~= "table" or not OPTION_TYPES[def.type] then
            error("widget " .. kind .. ": option " .. tostring(key) .. " has no valid type", 2)
        end
        if def.values ~= nil then
            if type(def.values) ~= "table" then
                error("widget " .. kind .. ": values of option " .. tostring(key) .. " must be a table", 2)
            end
        end
        for _, bound in ipairs({ "min", "max" }) do
            if def[bound] ~= nil and not finite(def[bound]) then
                error("widget " .. kind .. ": " .. bound .. " of option " .. tostring(key) .. " must be a number", 2)
            end
        end
        if def.default ~= nil and not valid(def, def.default) then
            error("widget " .. kind .. ": the default of option " .. tostring(key) .. " is not valid", 2)
        end
    end
    -- shallow copy: the caller's table is not kept, and max is always set
    local stored = {}
    for key, value in pairs(spec) do
        stored[key] = value
    end
    stored.max = max or 1
    stored.guardKey = "plates.kind." .. kind -- the breaker of the lifecycle calls (built once: the event path allocates nothing)
    specs[kind] = stored
end

function Widgets.Get(kind)
    return specs[kind]
end

function Widgets.Kinds()
    return sortedKeys(specs)
end

function Widgets.Normalize(kind, options)
    local out = {}
    local spec = specs[kind]
    if not spec then
        return out
    end
    local given = type(options) == "table" and options or {}
    for key, def in pairs(spec.schema or {}) do
        local value = given[key] -- (a retired key is no schema key: it is not copied)
        if value ~= nil and valid(def, value) then
            out[key] = copy(value, def)
        elseif def.type == "list" then
            out[key] = copy(def.default or {}, def)
        else
            out[key] = copy(def.default)
        end
    end
    -- a kind may read what an older version stored under another key (`given` is what was stored, `out` the copy)
    if spec.Stored then
        spec.Stored(given, out)
    end
    return out
end

function Widgets.CheckOptions(kind, options)
    local spec = specs[kind]
    local errors = {}
    if not spec then
        errors[1] = { code = "kind", field = nil }
        return false, errors
    end
    if options == nil then
        return true, errors
    end
    if type(options) ~= "table" then
        errors[1] = { code = "shape", field = nil }
        return false, errors
    end
    local schema = spec.schema or {}
    local retired = {}
    for _, key in ipairs(spec.retired or {}) do
        retired[key] = true
    end
    for _, key in ipairs(sortedKeys(options)) do
        local def = schema[key]
        if def == nil and retired[key] then
            -- a key an older version stored: ignored, never an error
        elseif def == nil then
            errors[#errors + 1] = { code = "unknown", field = key }
        elseif not valid(def, options[key]) then
            errors[#errors + 1] = { code = "value", field = key }
        end
    end
    return #errors == 0, errors
end
