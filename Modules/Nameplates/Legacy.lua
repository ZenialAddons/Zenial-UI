local ADDON, ns = ...

local C, Pixel, NP = ns.C, ns.Pixel, ns.NP

local type = type
local px = Pixel.px

-- The plan of a plate: which design styles it, compiled once per settings version and view and shared by all plates with that view.
-- Bar plates are styled with a design of the book or a template (DesignBook.lua); name-only plates keep the look they always had,
-- a fixed design that only reads the hidden flat sizes `width` and `height`.
--   NP.LegacyView(P)       the part of a plate that the layout depends on besides the settings, and a key that is equal for equal views
--   NP.NameOnlyDesign(v)   the design of a name-only plate of that view
--   NP.BUILTIN_DESIGN      the last resort of a bar plate when neither a design of the book nor the default template compiles
--   NP.PlanFor(P)          (plan, kinds, run, design id the pick named for this call) the compiled plan of the plate's view

local LEVEL_W = 28 -- room for the level text left of the name
local NAME_H = 14  -- height reserved for one line of name text
local NAME_OVER = 40 -- how far a name that is not shortened reaches over each side of the bar
local NUM_W = 36   -- room for the number of the DoT forecast
local BADGE = 14   -- the classification badge before the name
-- the name row renderer (NP.PlaceName) needs these two as well
NP.NAME_OVER, NP.BADGE = NAME_OVER, BADGE
-- The room the forecast reserves on the right of the bar for a place of its number.
function NP.DotReserve(place)
    return (place == "right" or place == "above") and (px(2) + NUM_W + 24) or 0
end

-- View ---------------------------------------------------------------------------------------------------------------------

-- P.noCast / P.noAuras: the creation of that element failed on this plate (NP.Style sets them), so the plate is laid out as if
-- it had none.
function NP.LegacyView(P)
    local Text = ns.UF and ns.UF.Text
    local dot = NP.DotNumberPlace()
    NP.dotSig = dot or false
    local view = {
        mode = P.mode, hostile = P.hostile == true, detail = P.detail,
        text = Text ~= nil and Text.available == true,
        cast = NP.CastAvailable() and not P.noCast,
        auras = NP.AurasAvailable() and not P.noAuras,
        dot = dot or "none", preview = P.preview == true,
    }
    local key = view.mode .. (view.hostile and "|h|" or "|f|") .. view.detail .. (view.text and "|t" or "|-")
        .. (view.cast and "|c" or "|-") .. (view.auras and "|a|" or "|-|") .. view.dot
    return view, key
end

-- Designs -------------------------------------------------------------------------------------------------------------------

local NONE = {} -- bounds of a part that adds nothing to the stack, the visual extent or the click area

local function zone(name, gap, align, offset)
    return { mode = "zone", zone = name, gap = gap, align = align or "start", offset = offset or 0 }
end

-- A name-only plate: the name stands in the middle of a frame of the hidden flat size and is wider than it. The parts that are off
-- keep the places the old look gave them (a part that is off is still parked at its rect).
function NP.NameOnlyDesign(view)
    local db = NP.M.db
    local clamp = NP.clamp
    local w = clamp(db.width, 120, 40, 400)
    local h = clamp(db.height, 12, 4, 40)
    local raidSize = clamp(h * 1.6, 16, 14, 24)
    local widgets = {}
    local function add(inst)
        inst.visible = true
        widgets[#widgets + 1] = inst
    end
    add({ id = "health", kind = "health", enabled = false, width = w, height = h, bounds = NONE,
        placement = { mode = "fixed" }, point = "BOTTOMLEFT", relativePoint = "BOTTOMLEFT", x = 0, y = 0,
        options = { textFormat = "none", textJustify = "CENTER", rank = false, target = false, targetThickness = 2,
            targetArrows = "none", mouse = false, mouseThickness = 1 } })
    add({ id = "name", kind = "name", enabled = true, width = w + 60, height = NAME_H, bounds = NONE,
        reserve = { hit = { l = 30, r = 30 } }, placement = { mode = "fixed" }, point = "CENTER",
        relativePoint = "CENTER", x = 0, y = 0, options = { legacy = true, row = "none", x0 = 0, x1 = w, badge = BADGE,
            wide = false, show = true, font = "body", colorMode = "default", rankIcon = false } })
    add({ id = "level", kind = "level", enabled = false, width = LEVEL_W, height = NAME_H, bounds = NONE,
        placement = { mode = "fixed" }, point = "BOTTOMLEFT", relativePoint = "TOPLEFT", x = 0, y = px(2),
        options = { right = false, justify = "LEFT" } })
    add({ id = "castbar", kind = "castbar", enabled = false, width = w, height = 10, priority = 0,
        placement = zone("below", px(3)), bounds = { stack = "y", visual = "y" }, options = { target = false, large = false } })
    add({ id = "auras", kind = "auras", enabled = false, width = w, priority = 20, placement = zone("above", 0),
        bounds = { stack = "y", visual = "y" } })
    add({ id = "raidMarker", kind = "raidMarker", enabled = false, width = raidSize, height = raidSize, bounds = NONE,
        placement = { mode = "fixed" }, point = "BOTTOM", relativePoint = "TOP", x = 0, y = px(2) + px(2) })
    local reach = h + px(2) + NAME_H
    add({ id = "questMark", kind = "questMark", enabled = false, width = NAME_H, height = NAME_H,
        bounds = { stack = "y", visual = "xy" }, reserve = { stack = { t = reach }, visual = { t = reach } },
        placement = { mode = "fixed" }, point = "BOTTOMLEFT", relativePoint = "TOPRIGHT", x = px(2), y = px(2) })
    return { id = "names", name = "Name only", revision = 1, schemaVersion = 1,
        zones = { above = { start = px(2) }, below = { start = 0 }, left = { start = 0 }, right = { start = 0 } },
        widgets = widgets }
end

-- The bar and the name above it: what a bar plate shows when no design compiles (a mistake of the code).
NP.BUILTIN_DESIGN = { id = "builtin", name = "Built-in", revision = 1, schemaVersion = 2,
    zones = { above = { start = 2 }, below = { start = 0 } },
    widgets = {
        { id = "health", kind = "health", width = 120, height = 12, placement = { mode = "fixed" }, relativeTo = "plate",
            point = "BOTTOMLEFT", relativePoint = "BOTTOMLEFT", x = 0, y = 0, bounds = { hit = "xy" } },
        { id = "name", kind = "name", width = 120, height = 14, priority = 0,
            placement = { mode = "zone", zone = "above", gap = 0, align = "start", offset = 0 } },
    } }

-- Plan ---------------------------------------------------------------------------------------------------------------------

-- The unit events of a plate: the old rule (it only looks at the shape of the plate, its detail and whether the cast bar shows the
-- target of the spell, so a unit that casts is heard too). The lists are the tables of Frame.lua and stay the same tables.
function NP.LegacyEvents(mode, detail, castTarget)
    if mode ~= "bar" then
        return NP.EV_NAME
    elseif castTarget then
        return detail >= 2 and NP.EV_FULL_CAST or NP.EV_BASIC_CAST
    end
    return detail >= 2 and NP.EV_FULL or NP.EV_BASIC
end

-- A list that holds the legacy list plus more events is one table for every plan that needs exactly these events (a settings
-- change builds the plans again, and a bound plate registers its events anew only when the table it listens with is another).
local interned = {}

local function extended(base, extra)
    table.sort(extra)
    local list = {}
    for i = 1, #base do
        list[i] = base[i]
    end
    for i = 1, #extra do
        list[#list + 1] = extra[i]
    end
    local key = table.concat(list, "|")
    local known = interned[key]
    if known then
        return known
    end
    interned[key] = list
    return list
end

local function inList(list, name)
    for i = 1, #list do
        if list[i] == name then
            return true
        end
    end
    return false
end

local function add(list, name)
    if not inList(list, name) then
        list[#list + 1] = name
    end
end

-- Puts the instance into dispatch[name] for every name and adds the names to `known` (created when the first one comes).
local function listen(dispatch, inst, names, known)
    if not names or #names == 0 then
        return known
    end
    known = known or {}
    for i = 1, #names do
        local list = dispatch[names[i]]
        if not list then
            list = {}
            dispatch[names[i]] = list
        end
        if list[#list] ~= inst then
            list[#list + 1] = inst
        end
        add(known, names[i])
    end
    return known
end

-- What the runtime needs of a plan, worked out once when the plan enters the cache (beside the plan, which stays untouched):
--   events    the unit events to register: the legacy list, or that list plus the events of the kinds that listen (kinds with an
--             Update that are on in the plan and not above the detail of the view)
--   dispatch  event -> array of instances that get Update for it (unit events, global events and messages alike); nil when no kind
--             listens (a name-only plate listens to nothing beyond the legacy list)
--   globals / messages   the names the module has to listen to for this plan (nil when none)
-- Whether a kind is acquired on a plate is only known when the plate is styled: the dispatch asks the plate.
local function runOf(plan, view)
    local detail = view.detail
    local castTarget = false
    local dispatch, extra, globals, messages
    local widgets = plan.widgets
    for i = 1, #widgets do
        local inst = widgets[i]
        local spec = NP.Widgets.Get(inst.kind)
        if inst.enabled and inst.visible and not (spec.minDetail and detail < spec.minDetail) then
            if inst.kind == "castbar" and inst.options.target then
                castTarget = true
            end
            if spec.Update then
                dispatch = dispatch or {}
                local ev, gl, ms = spec.events, spec.globalEvents, spec.messages
                if spec.EventsOf then
                    -- the kind names its events per instance and view (an option that is off listens to nothing); a failure: no events
                    ev, gl, ms = C.guard(spec.guardKey, spec.EventsOf, inst, view)
                end
                extra = listen(dispatch, inst, ev, extra)
                globals = listen(dispatch, inst, gl, globals)
                messages = listen(dispatch, inst, ms, messages)
            end
        end
    end
    -- the unit events the rules of the book need besides the legacy ones (Context.lua; nil without an enabled rule, and for the plates
    -- that take no part: name plates and example plates)
    if view.mode == "bar" and not view.preview and NP.Context then
        local wanted = NP.Context.UnitEventsNow() -- (read, never recomputed: whoever styles brought the context up to date first)
        if wanted then
            extra = extra or {}
            for i = 1, #wanted do
                add(extra, wanted[i])
            end
        end
    end
    -- a kind with an Update whose instances listen to nothing (the bar without sections that listen) dispatches nothing
    if dispatch and next(dispatch) == nil then
        dispatch = nil
    end
    local base = NP.LegacyEvents(view.mode, detail, castTarget)
    local more
    for i = 1, #(extra or {}) do
        if not inList(base, extra[i]) then
            more = more or {}
            more[#more + 1] = extra[i]
        end
    end
    return { events = more and extended(base, more) or base, dispatch = dispatch, globals = globals, messages = messages }
end

local cache, cacheVersion = {}, nil
local previewLogged = {}

-- The module listens to the global events and messages the cached plans of the current version need (Module.lua).
function NP.PlanEvents(into)
    for k in pairs(into) do
        into[k] = nil
    end
    if cacheVersion ~= NP.version then
        return into
    end
    for _, entry in pairs(cache) do
        local run = entry.run
        for _, list in ipairs({ run.globals or {}, run.messages or {} }) do
            for i = 1, #list do
                into[list[i]] = true
            end
        end
    end
    return into
end

-- The compiled plan of a plate's view, the set of kinds it holds (the others are released on every plate that is styled) and its
-- event data. A bar plate takes the design the rules picked for it, else the profile's standard design, else the default design
-- (NP.DEFAULT_DESIGN, its code template when an edit of it does not compile), else NP.BUILTIN_DESIGN; a name-only plate takes
-- NP.NameOnlyDesign. A plan is immutable and shared: the cache key holds the view and the id and revision of a stored design, and a
-- settings change (NP.version, which every write to the book causes) empties the cache. The example plate of the settings page always
-- compiles afresh: its page may show settings of a module that is off.
-- nil and a text when the name-only or the built-in design does not compile: that is a mistake of the code, it is logged once. A
-- stored design that does not compile never gets here: it is passed over and logged by the book.
function NP.PlanFor(P)
    local view, key = NP.LegacyView(P)
    -- a preview plate that carries a design takes it directly: compiled for this plate, never cached, never in the book; a design
    -- that does not compile leaves the plate on the standard design and the problem in P.previewProblem (logged once per id and
    -- revision)
    if view.preview and type(P.previewDesign) == "table" then
        local design = P.previewDesign
        local own, errors = NP.Layout.Compile(design)
        if own then
            P.previewProblem = nil
            local ownKinds = {}
            for _, inst in ipairs(own.widgets) do
                ownKinds[inst.kind] = true
            end
            return own, ownKinds, runOf(own, view)
        end
        P.previewProblem = { id = design.id, errors = errors }
        local first = errors and errors[1]
        local mark = tostring(design.id) .. "@" .. tostring(design.revision)
        if not previewLogged[mark] then
            previewLogged[mark] = true
            C.LogFailure("plates.design", "preview design " .. tostring(design.id) .. " does not compile: " .. (first
                and (tostring(first.code) .. " " .. tostring(first.widget) .. " " .. tostring(first.field)) or "?"))
        end
    elseif view.preview then
        P.previewProblem = nil
    end
    if cacheVersion ~= NP.version then
        cacheVersion = NP.version
        for k in pairs(cache) do
            cache[k] = nil
        end
    end
    local bar = view.mode == "bar"
    local stored, picked
    if bar and view.preview then
        -- an example plate without a design of its own shows the standard design
        stored = NP.ResolvePicked(NP.StandardDesign())
    elseif bar then
        stored = NP.ResolveStored(view)
        -- the design the rules picked for this plate (Context.lua) comes before the profile-wide one. "legacy" picked by a rule is
        -- not looked up as a design: it means the default design
        picked = P.designId
        if picked == "legacy" then
            stored = nil
        elseif picked then
            local entry = NP.ResolvePicked(picked)
            if entry then
                stored = entry
            end
        end
    end
    if bar and not stored then
        stored = NP.ResolveDefault()
    end
    local fixed -- the design of a name-only plate, or the built-in one
    if stored then
        key = key .. "|" .. stored.design.id .. "@" .. stored.design.revision
    elseif bar then
        fixed = NP.BUILTIN_DESIGN
        key = key .. "|builtin"
    else
        fixed = NP.NameOnlyDesign(view)
    end
    local entry = (not view.preview) and cache[key] or nil
    if entry then
        return entry.plan, entry.kinds, entry.run, picked
    end
    local plan, kinds
    if stored then
        plan, kinds = stored.plan, stored.kinds
    else
        local errors
        plan, errors = NP.Layout.Compile(fixed)
        if not plan then
            local first = errors and errors[1]
            local text = "the " .. fixed.id .. " design does not compile: " .. (first and (tostring(first.code) .. " "
                .. tostring(first.widget) .. " " .. tostring(first.field)) or "?")
            if not NP.noDesignLogged then
                NP.noDesignLogged = true
                C.LogFailure("plates.nodesign", text)
            end
            return nil, text
        end
        kinds = {}
        for _, inst in ipairs(plan.widgets) do
            kinds[inst.kind] = true
        end
    end
    local run = runOf(plan, view)
    if not view.preview then
        cache[key] = { plan = plan, kinds = kinds, run = run }
        -- a plan that needs global events or messages tells the module at once (it unregisters what no plan needs after a change)
        if (run.globals or run.messages) and NP.OnPlanEvents then
            NP.OnPlanEvents()
        end
    end
    return plan, kinds, run, picked
end
