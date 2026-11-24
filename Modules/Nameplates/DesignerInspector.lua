local ADDON, ns = ...

local D, L, Config, NP, E = ns.D, ns.L, ns.Config, ns.NP, ns.E
local Kit = Config.Kit
local Designer = NP.Designer
local Draft = NP.Draft
local Words = NP.DesignWords

local type, ipairs, pairs = type, ipairs, pairs
local floor = math.floor

-- The settings of the selected part, below the canvas: the kind's name as a heading, then the rows in this order: Place, Width and
-- Height where the kind has a size of its own, then the settings of the kind from its schema (a switch for a yes / no, a slider
-- for a number, a list for a choice of words, a colour). Every change is ONE draft operation through Designer.Apply, so it is one
-- write and one step to undo. The rows are the rows of the other settings pages (NP.FieldRow) and take their place in the page's
-- flow; they are built when the selected part (or what decides its rows) changes, a change of a value only paints the values again.
--   Designer.FillInspector(flow, parent)    called by the page every time it lays itself out
--   Designer.InspectorUI                    the handles of the area (tests): { rows = { { key, kind, row, control } ... },
--                                            Get(key), header, note, problem, drag }
-- A slider drag only shows the value on the canvas while the mouse is down; the write (one, with the last value) comes when the
-- slider lets go. A colour is written with every change of the picker, as the colours of the other pages are; the one coalescing key
-- of a control makes all of them one step to undo.

local SIZE_MAX = 400
local COLOR_TOKEN = { -- the palette token an effect uses while no colour is stored (Widgets/Effects.lua)
    effectTarget = "accent", effectFocus = "info", effectMouseover = "text", effectAggro = "threatAggro",
    effectCastWarning = "warning", effectUninterruptible = "muted", effectLowHealth = "danger", effectBoss = "elite",
}
local SETTLE = "designer.inspector.settle"

local PLACES = {
    { "above", L("Über dem Balken", "Above the bar") },
    { "below", L("Unter dem Balken", "Below the bar") },
    { "left", L("Links vom Balken", "Left of the bar") },
    { "right", L("Rechts vom Balken", "Right of the bar") },
    { "free", L("Frei", "Free") },
}
local IN_ZONE = { above = true, below = true, left = true, right = true }

-- The state of the area, one per container frame.
local function stateOf(parent)
    local st = parent.zuiInspector
    if st then
        return st
    end
    st = { parent = parent }
    st.rows = Kit.Pool(function()
        return NP.FieldRow(parent)
    end)
    st.notes = Kit.Pool(function()
        return Kit.Note(parent)
    end)
    st.header = Kit.Header(parent)
    st.header.frame:Hide()
    st.list = {}
    st.ui = { rows = st.list, header = st.header }
    function st.ui.Get(key)
        for _, entry in ipairs(st.list) do
            if entry.key == key then
                return entry
            end
        end
    end
    parent.zuiInspector = st
    Designer.InspectorUI = st.ui
    return st
end

-- The raw part of the draft's design.
local function instOf(draft, id)
    for _, inst in ipairs(draft.design.widgets) do
        if type(inst) == "table" and inst.id == id then
            return inst
        end
    end
end

-- Which place of the draft's list the part is in: bar | above | below | left | right | free.
local function groupOf(draft, id)
    for _, group in ipairs(draft:Groups()) do
        for _, one in ipairs(group.ids) do
            if one == id then
                return group.key
            end
        end
    end
end

-- Settings ---------------------------------------------------------------------------------------------------------------------

-- The order of the settings of a kind: the label (alphabetical) unless the words give an order.
local function orderedKeys(kind)
    local spec = NP.Widgets.Get(kind)
    local keys = {}
    for key, def in pairs(spec.schema or {}) do
        if def.type ~= "list" and Words.Option(kind, key) and not Words.Hidden(kind, key)
            and not (kind == "dotForecast" and key == "place") then
            keys[#keys + 1] = key
        end
    end
    local order = Words.Order and Words.Order(kind)
    if order then
        local rank = {}
        for i, key in ipairs(order) do
            rank[key] = i
        end
        table.sort(keys, function(a, b)
            local ra, rb = rank[a] or 1000, rank[b] or 1000
            if ra ~= rb then
                return ra < rb
            end
            return a < b
        end)
    else
        table.sort(keys, function(a, b)
            local la, lb = Words.Option(kind, a), Words.Option(kind, b)
            if la ~= lb then
                return la < lb
            end
            return a < b
        end)
    end
    return keys
end

-- What the rows of a part are: { place, size = "base" | "both" | "width" | nil, keys }.
local function layoutOf(draft, id, inst)
    local kind = inst.kind
    local group = groupOf(draft, id)
    local lay = { keys = orderedKeys(kind) }
    lay.place = kind ~= "health" and kind ~= "dotForecast" and group ~= "bar"
    if kind == "health" then
        lay.size = "base"
    elseif Draft.CONTENT_KINDS[kind] or kind == "dotForecast" or group == "bar" then
        lay.size = nil
    elseif Draft.TEXT_KINDS[kind] then
        lay.size = "width"
    else
        lay.size = "both"
    end
    return lay
end

local function signature(id, inst, lay, locked)
    return table.concat({ id, inst.kind, lay.place and "p" or "-", lay.size or "-", locked and "l" or "-" }, "|")
end

-- The value a setting shows: the stored one, else the default of the schema (an effect's colour: the colour of its palette token).
local function valueOf(draft, id, kind, key)
    local inst = instOf(draft, id)
    if not inst then
        return nil
    end
    local def = NP.Widgets.Get(kind).schema[key]
    if def.type == "color" then
        local stored = inst.options and inst.options[key]
        if type(stored) == "table" then
            return { stored[1], stored[2], stored[3], stored[4] }
        end
        if type(def.default) == "table" then
            return { def.default[1], def.default[2], def.default[3], def.default[4] }
        end
        local r, g, b = D.color(COLOR_TOKEN[kind] or "accent")
        return { r, g, b }
    end
    return NP.Widgets.Normalize(kind, inst.options)[key]
end

-- Writing --------------------------------------------------------------------------------------------------------------------------

local function sayProblem(key)
    return Words.Problem(key) or NP.DesignProblemText(key)
end

-- one write: the operation runs on the draft through the write path; a refusal leaves the sentence under the rows
local function commit(st, op, value, key)
    st.problem = nil
    local ok, problem = Designer.Apply(function(draft)
        return op(draft, value, key)
    end)
    if not ok then
        local draft = Designer.Draft()
        st.problem = { key = problem, part = Designer.Selected(), draft = draft, design = draft and draft.design }
        Designer.Refresh()
    end
end

-- A drag that ended: the draft goes back to where the drag began and the last value is written once.
local function finish(st)
    local drag = st.drag
    st.drag = nil
    st.ui.drag = nil
    if not drag then
        return
    end
    if Designer.Draft() ~= drag.draft or not drag.draft:Restore(drag.token) then
        Designer.Refresh()
        return
    end
    commit(st, drag.op, drag.value, drag.key)
end

local function watch(st)
    E.NextFrame(SETTLE, function()
        local drag = st.drag
        if not drag then
            return
        end
        if drag.control.dragging then
            watch(st)
        else
            finish(st)
        end
    end)
end

-- A control reports a value: while a slider is dragged it only shows on the canvas, else it is written.
local function change(st, entry, op, value, key)
    local control = entry.row.control
    if control and control.dragging == true then
        local draft = Designer.Draft()
        if not draft then
            return
        end
        local drag = st.drag
        if drag and drag.control ~= control then
            finish(st)
            drag = nil
        end
        if not drag then
            drag = { draft = draft, token = draft:Checkpoint(), control = control, key = key }
            st.drag = drag
            st.ui.drag = drag
        end
        drag.op, drag.value = op, value
        st.problem = nil
        Designer.Apply(function(d)
            return op(d, value, key)
        end, { preview = true })
        watch(st)
        return
    end
    if st.drag then
        local other = st.drag.control ~= control
        if other then
            finish(st)
        else
            local drag = st.drag
            st.drag, st.ui.drag = nil, nil
            if Designer.Draft() ~= drag.draft or not drag.draft:Restore(drag.token) then
                Designer.Refresh()
                return
            end
        end
    end
    commit(st, op, value, key)
end

-- Rows ----------------------------------------------------------------------------------------------------------------------------

local function locked()
    return NP.BookNewer(NP.Book())
end

local function addRow(st, key, kind, def)
    local row = st.rows:Next()
    def.disabled = locked
    row:Set(kind, def)
    local entry = { key = key, kind = kind, row = row, control = row.control }
    st.list[#st.list + 1] = entry
    return entry
end

local function sizeOf(draft, id, field)
    local plan = draft:Plan()
    local c = plan and plan.byId[id]
    return c and c[field] or 0
end

local function buildPlace(st, id)
    local entry
    entry = addRow(st, "place", "select", {
        label = L("Platz", "Place"),
        values = PLACES,
        get = function()
            local draft = Designer.Draft()
            local group = draft and groupOf(draft, id)
            return group
        end,
        set = function(value)
            change(st, entry, function(draft, zone, key)
                if zone == "free" then
                    return draft:ToFixed(id, key)
                end
                local now = groupOf(draft, id)
                return draft:ToZone(id, zone, IN_ZONE[now] and nil or "center", key)
            end, value) -- a choice is a step of its own: no coalescing key
        end,
    })
end

local function buildSize(st, id, kind, field, base)
    local label = field == "width" and L("Breite", "Width") or L("Höhe", "Height")
    local lo, hi
    if base then
        lo, hi = field == "width" and 20 or 2, field == "width" and SIZE_MAX or 40
    else
        lo, hi = 0, SIZE_MAX
    end
    local entry
    entry = addRow(st, field, "slider", {
        label = label,
        min = lo, max = hi, step = 1,
        get = function()
            local draft = Designer.Draft()
            return draft and sizeOf(draft, id, field) or lo
        end,
        set = function(value)
            change(st, entry, function(draft, v, key)
                local w, h
                if field == "width" then
                    w = v
                else
                    h = v
                end
                if base then
                    return draft:ResizeBase(w, h, key)
                end
                return draft:Resize(id, w, h, key)
            end, value, "size:" .. field .. ":" .. id)
        end,
    })
end

local function optionLabels(kind, key, def)
    local values = {}
    for _, value in ipairs(def.values or {}) do
        values[#values + 1] = { value, Words.Value(kind, key, value) or tostring(value) }
    end
    return values
end

local function buildOption(st, id, kind, key)
    local def = NP.Widgets.Get(kind).schema[key]
    local label = Words.Option(kind, key)
    local entry
    -- a slider and a colour change many times in a row: their changes share one key and so are one step to undo; a switch and a
    -- choice are steps of their own
    local function write(merge)
        return function(value)
            change(st, entry, function(draft, v, k)
                return draft:SetOption(id, key, v, k)
            end, value, merge and ("option:" .. id .. ":" .. key) or nil)
        end
    end
    local function get()
        local draft = Designer.Draft()
        return draft and valueOf(draft, id, kind, key)
    end
    if def.type == "boolean" then
        entry = addRow(st, key, "toggle", { label = label, get = get, set = write() })
    elseif def.type == "number" then
        local lo, hi = def.min or 0, def.max or 100
        local whole = lo == floor(lo) and hi == floor(hi)
        entry = addRow(st, key, "slider", { label = label, min = lo, max = hi, step = whole and 1 or 0.05, get = get, set = write(true) })
    elseif def.type == "string" and def.values then
        entry = addRow(st, key, "select", { label = label, values = optionLabels(kind, key, def), get = get, set = write() })
    elseif def.type == "color" then
        local draft = Designer.Draft()
        local inst = draft and instOf(draft, id)
        local stored = inst and inst.options and inst.options[key]
        local alpha = (type(stored) == "table" and stored[4] ~= nil) or (type(def.default) == "table" and def.default[4] ~= nil)
        entry = addRow(st, key, "color", { label = label, alpha = alpha == true, get = get, set = write(true) })
    end
    if entry then
        entry.option = true
    end
end

-- Notes ----------------------------------------------------------------------------------------------------------------------------

local function note(st, flow, text, color)
    local n = st.notes:Next()
    local height = n:Set(text, color, flow.inner)
    flow:Row(n.frame, height + 4)
    return n
end

local function clear(st)
    st.rows:Reset()
    for i = #st.list, 1, -1 do
        st.list[i] = nil
    end
    st.sig = nil
    st.header.frame:Hide()
end

-- The page's call ------------------------------------------------------------------------------------------------------------------

function Designer.FillInspector(flow, parent)
    local st = stateOf(parent)
    st.notes:Reset()
    st.ui.note, st.ui.problem = nil, nil
    local draft, id = Designer.Draft(), Designer.Selected()
    local inst = draft and id and instOf(draft, id)
    if not inst then
        clear(st)
        if draft then
            st.ui.note = note(st, flow, L("Klicke einen Baustein an, um ihn einzustellen.", "Click a part to adjust it."), "muted")
        end
        return
    end
    local lay = layoutOf(draft, id, inst)
    local sig = signature(id, inst, lay, locked())
    if sig ~= st.sig then
        if st.drag then
            finish(st)
        end
        clear(st)
        if lay.place then
            buildPlace(st, id)
        end
        if lay.size == "base" then
            buildSize(st, id, inst.kind, "width", true)
            buildSize(st, id, inst.kind, "height", true)
        elseif lay.size == "both" then
            buildSize(st, id, inst.kind, "width", false)
            buildSize(st, id, inst.kind, "height", false)
        elseif lay.size == "width" then
            buildSize(st, id, inst.kind, "width", false)
        end
        for _, key in ipairs(lay.keys) do
            buildOption(st, id, inst.kind, key)
        end
        st.sig = sig
    else
        for _, entry in ipairs(st.list) do
            entry.control:Refresh()
        end
    end
    st.header.frame:Show()
    st.header:Set(Words.Kind(inst.kind) or "")
    flow:Row(st.header.frame, 38)
    for _, entry in ipairs(st.list) do
        flow:Row(entry.row.frame, entry.row.frame.zuiFlat)
    end
    local problem = st.problem
    if problem and problem.part == id and problem.draft == draft and problem.design == draft.design then
        st.ui.problem = note(st, flow, sayProblem(problem.key) or "", "danger")
    else
        st.problem = nil
    end
    -- the card of the settings ends here: what follows on the page (the exchange section) is not a setting of the part
    flow:CloseCard()
    flow:Gap(10)
end
