local ADDON, ns = ...

local C, D, NP = ns.C, ns.D, ns.NP

local type, error, tostring, pairs, pcall = type, error, tostring, pairs, pcall

-- The sections of the health bar: what is drawn on the bar itself (the health text, the rank border, and later the highlights, the
-- absorb and the range veil) is no part with a place of its own but a setting of the `health` part. A section is a key, an option
-- of `health` that switches it (or none: always on), and the functions that draw it. The `health` kind (Widgets/Core.lua) hands its
-- lifecycle on: Acquire styles the sections that are on and clears those that went off, Update/Preview reach the ones that are on,
-- Release clears them all. A section that is off registers no events and makes nothing; its element is made on first use, cached
-- on the plate (P.barParts[key]) and reused. Every call of a section runs behind its own breaker ("plates.part.<key>"), so a failing
-- section switches only itself off, never the bar: the call that trips the breaker schedules a restyle (NP.KindTripped), and that
-- restyle clears the section. `clear` itself runs past the breaker (like the Release of a kind), so nothing of a broken section stays.
--   NP.BarParts.Register(key, def)            error() on a duplicate key or a malformed def (a programming error)
--   NP.BarParts.EventsOf(inst, detail)        events, globalEvents, messages of the sections that are on for this instance at this
--                                             detail (nil: none; detail nil = every detail)
--   NP.BarParts.Acquire(P, inst)              styles the sections that are on, clears the ones that are off
--   NP.BarParts.Update(P, inst, event)        Update of the sections that are on (event nil = full update)
--   NP.BarParts.Preview(P, inst, sample)      preview fill of the sections that are on
--   NP.BarParts.Release(P)                    clears every section that is on
--   NP.BarParts.Bind(P, inst)                 the plate got its unit: bind of the sections that are on
--   NP.BarParts.Unbind(P)                     the plate lets go of its unit: unbind of the sections that are on (past the breaker)
-- def (all fields optional):
--   switch    the key of a boolean option of `health` that switches the section; nil = always on
--   minDetail the lowest performance detail the section is drawn at (default 1)
--   on(P)     (optional) asked when the bar is styled: a plain false and the plate has no such section (a setting of the module
--             instead of an option of the design, or a section for one kind of plate only)
--   events(inst) -> events, globalEvents, messages   what it listens to while it is on (arrays of names or nil)
--   make(P) -> el        its element (nil: off on this plate); without make the element is the plate itself
--   style(P, el, inst)   gives the element its look and its place from the options (each style of the plate)
--   update(P, el, inst, event)   one of its events, or nil for a full update
--   clear(P, el)         shows nothing of it any more (switched off, the bar goes, the plate is restyled without it)
--   bind(P, el, inst)    the plate got its unit (start what follows the unit: a ticker, the hover pass)
--   unbind(P, el)        the plate lets go of its unit: stop what bind or update started (animations, the hover pass); runs past
--                        the breaker like clear, so nothing of the unit stays
--   preview(P, el, inst, sample)   fills it for the example plate
local BarParts = {}
NP.BarParts = BarParts

local defs, order = {}, {}

function BarParts.Register(key, def)
    if type(key) ~= "string" or not key:match("^[%a][%w]*$") then
        error("bar section key must match ^[%a][%w]*$: " .. tostring(key), 2)
    end
    if defs[key] then
        error("bar section registered twice: " .. key, 2)
    end
    if type(def) ~= "table" then
        error("bar section " .. key .. " must be a table", 2)
    end
    if def.switch ~= nil and type(def.switch) ~= "string" then
        error("bar section " .. key .. ": switch must be an option key", 2)
    end
    if def.minDetail ~= nil and type(def.minDetail) ~= "number" then
        error("bar section " .. key .. ": minDetail must be a number", 2)
    end
    for _, field in pairs({ "events", "make", "style", "update", "clear", "preview", "bind", "unbind", "on" }) do
        if def[field] ~= nil and type(def[field]) ~= "function" then
            error("bar section " .. key .. ": " .. field .. " must be a function", 2)
        end
    end
    if def.own ~= nil and type(def.own) ~= "table" then
        error("bar section " .. key .. ": own must be a set of event names", 2)
    end
    local stored = {}
    for k, v in pairs(def) do
        stored[k] = v
    end
    stored.key = key
    stored.guardKey = "plates.part." .. key
    defs[key] = stored
    order[#order + 1] = stored
end

-- Switched on by the options of the instance (the detail of the plate is asked by Acquire).
local function switchedOn(def, inst)
    local switch = def.switch
    return switch == nil or (inst.options and inst.options[switch] == true)
end

local function union(into, names)
    if type(names) ~= "table" then
        return into
    end
    for i = 1, #names do
        local name = names[i]
        into = into or {}
        local known = false
        for j = 1, #into do
            if into[j] == name then
                known = true
                break
            end
        end
        if not known then
            into[#into + 1] = name
        end
    end
    return into
end

-- For `health.EventsOf` (worked out once per plan, never on the event path): the union of what the switched-on sections listen to.
-- A section below its minDetail is off at that detail and listens to nothing (detail nil: the detail is not asked).
function BarParts.EventsOf(inst, detail)
    local events, globals, messages
    for i = 1, #order do
        local def = order[i]
        if def.events and switchedOn(def, inst) and not C.broken[def.guardKey]
            and not (detail and detail < (def.minDetail or 1)) then
            local ev, gl, ms = C.guard(def.guardKey, def.events, inst)
            events, globals, messages = union(events, ev), union(globals, gl), union(messages, ms)
        end
    end
    return events, globals, messages
end

-- A call of a section behind its breaker; the call that opens the breaker restyles the plates (the section then counts as off).
local function guarded(def, fn, ...)
    local key = def.guardKey
    local was = C.broken[key]
    local result = C.guard(key, fn, ...)
    if not was and C.broken[key] and NP.KindTripped then
        NP.KindTripped()
    end
    return result
end

local function make(def, P)
    if def.make then
        return def.make(P)
    end
    return P
end

-- A call that runs past the breaker (clear, unbind): a section that broke must not leave anything visible or running; a failure is
-- logged under its key.
local function always(def, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        C.LogFailure(def.guardKey, err)
    end
end

-- Clears one section of the plate (when it was on).
local function clearOne(P, def)
    local on = P.barPartsOn
    if not (on and on[def.key]) then
        return
    end
    on[def.key] = nil
    local el = P.barParts[def.key]
    if def.clear and el then
        always(def, def.clear, P, el)
    end
end

function BarParts.Acquire(P, inst)
    local cache, on = P.barParts, P.barPartsOn
    if not cache then
        cache, on = {}, {}
        P.barParts, P.barPartsOn = cache, on
    end
    local detail = P.detail or 1
    for i = 1, #order do
        local def = order[i]
        local key = def.key
        local wanted = switchedOn(def, inst) and detail >= (def.minDetail or 1) and not C.broken[def.guardKey]
            and (def.on == nil or def.on(P) == true)
        local el = wanted and cache[key]
        if wanted and not el then
            el = guarded(def, make, def, P)
            cache[key] = el
        end
        if el then
            on[key] = true
            if def.style then
                guarded(def, def.style, P, el, inst)
            end
        else
            clearOne(P, def)
        end
    end
end

function BarParts.Update(P, inst, event)
    local on, cache = P.barPartsOn, P.barParts
    if not on then
        return
    end
    for i = 1, #order do
        local def = order[i]
        -- `own` (optional): the set of events the section answers; any other event does not reach it (no breaker call for nothing)
        if def.update and on[def.key] and not C.broken[def.guardKey] and (event == nil or def.own == nil or def.own[event]) then
            guarded(def, def.update, P, cache[def.key], inst, event)
        end
    end
end

function BarParts.Preview(P, inst, sample)
    local on, cache = P.barPartsOn, P.barParts
    if not on then
        return
    end
    for i = 1, #order do
        local def = order[i]
        if def.preview and on[def.key] and not C.broken[def.guardKey] then
            guarded(def, def.preview, P, cache[def.key], inst, sample)
        end
    end
end

function BarParts.Release(P)
    if not P.barPartsOn then
        return
    end
    for i = 1, #order do
        clearOne(P, order[i])
    end
end

function BarParts.Bind(P, inst)
    local on, cache = P.barPartsOn, P.barParts
    if not on then
        return
    end
    for i = 1, #order do
        local def = order[i]
        if def.bind and on[def.key] and not C.broken[def.guardKey] then
            guarded(def, def.bind, P, cache[def.key], inst)
        end
    end
end

function BarParts.Unbind(P)
    local on, cache = P.barPartsOn, P.barParts
    if not on then
        return
    end
    for i = 1, #order do
        local def = order[i]
        if def.unbind and on[def.key] then
            always(def, def.unbind, P, cache[def.key])
        end
    end
end

-- Health text ----------------------------------------------------------------------------------------------------------------------

-- The width of the text per format when it stands at one end of the bar (centred it has the whole bar), and its distance from that end.
local TEXT_W = { percent = 34, current = 38, both = 70, deficit = 42 }
local TEXT_PAD = 3

-- Drawn by NP.UpdateHealth (Update.lua) on the base events of the plate: the section only sets the flags and the place.
-- The text is placed by its alignment.
BarParts.Register("text", {
    minDetail = 2, -- the old code showed it from detail 2 on
    make = function(P)
        return P.healthText
    end,
    style = function(P, fs, inst)
        local o = inst.options
        local format = o.textFormat
        local Text = ns.UF and ns.UF.Text
        local shown = format ~= "none" and Text ~= nil
        P.showHealthText = shown
        P.healthRender = shown and Text.Health(format == "both" and "current-percent" or format) or nil
        D.font(fs, "number", "tiny", "theme")
        local justify = o.textJustify
        local x, w
        if justify == "CENTER" then
            x, w = 0, (NP.BaseSize(P))
        else
            w = TEXT_W[format] or TEXT_W.percent
            x = justify == "LEFT" and TEXT_PAD + NP.ShapeInsetLeft(P, D.type.tiny) or -TEXT_PAD - NP.ShapeInset(P, D.type.tiny)
        end
        fs:ClearAllPoints()
        fs:SetPoint(justify, P, justify, x, 0)
        fs:SetWidth(w)
        fs:SetJustifyH(justify)
        fs:SetShown(shown)
    end,
    clear = function(P, fs)
        P.showHealthText = false
        fs:Hide()
    end,
})

-- Rank border ----------------------------------------------------------------------------------------------------------------------

-- The border in the colour of the rank lies on the bar (the frame covers the plate as it was created); NP.UpdateClass paints it.
BarParts.Register("rank", {
    switch = "rank",
    minDetail = 2, -- the old code showed it from detail 2 on
    make = function(P)
        return P.classFrame
    end,
    style = function(P)
        P.classBorderOn = true
        NP.StyleClassBorder(P) -- (also resets P.classShown: NP.UpdateClass paints the border again, also when it was off before)
    end,
    clear = function(P, frame)
        P.classBorderOn = false
        frame:Hide()
        NP.ClassMarksChanged(P)
    end,
})
