local ADDON, ns = ...

local D, L, Config, NP, E = ns.D, ns.L, ns.Config, ns.NP, ns.E
local Kit = Config.Kit
local Designer = NP.Designer
local Draft = NP.Draft
local Words = NP.DesignWords

local type, ipairs, pairs = type, ipairs, pairs
local floor = math.floor

-- The settings of the selected part, in the right column of the card under the canvas: the kind's name as a heading, then the
-- settings in this order: Place, Width and Height where the kind has a size of its own, then the settings of the kind from its schema (a
-- switch for a yes / no, a slider for a number, a list for a choice of words, a colour). They stand side by side in a grid: as many
-- columns as the width holds, one column when it is narrow. The switches of the sections of a kind (the highlights of the health bar)
-- are one block of toggles under a small heading, and a switched-on section shows its settings in a group of its own below the block;
-- a section without a switch has its heading and its settings. Every change is ONE draft operation through
-- Designer.Apply, so it is one write and one step to undo. The rows are the rows of the other settings pages (NP.FieldRow); they are
-- built when the selected part (or what decides its rows) changes, a change of a value only paints the values again.
--   Designer.FillInspector(container, body, x, y, w) -> height   called by the page every time it lays itself out: the container
--                                            is anchored at (x, -y) of the card's body, w wide, and the rows stand in it
--   Designer.InspectorFailed(container)      the call failed: the area shows nothing for this part
--   Designer.InspectorUI                    the handles of the area (tests): { rows = { { key, kind, row, control } ... },
--                                            Get(key), header, note, problem, hint, drag }
-- A slider drag and a colour picker only show the value on the canvas while they run; the write (one, with the last value) comes when
-- the slider lets go or the picker is confirmed. A cancelled picker writes nothing.

local SIZE_MAX = 400
local GRID_MIN = 270 -- the least width of a cell with a slider, a list or a colour (the control is 214 wide, the label stands over it)
local TOGGLE_MIN = 190 -- the least width of a cell of a toggle block
local GRID_GAP = 4
local COLOR_TOKEN = { -- the palette token a highlight of the bar uses while no colour is stored (Widgets/Effects.lua)
    targetColor = "accent", mouseColor = "text", focusColor = "info", aggroColor = "threatAggro", castColor = "warning",
    lowColor = "danger", bossColor = "elite",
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
    local heading = Kit.Text(parent, "strong", "label", "text")
    heading:SetWordWrap(false)
    heading:Hide()
    st.header = { frame = heading }
    st.list = {}
    st.blocks = {}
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

-- The order of the settings of a kind: the label (alphabetical); sections give their own order.
local function orderedKeys(kind)
    local spec = NP.Widgets.Get(kind)
    local keys = {}
    for key, def in pairs(spec.schema or {}) do
        if def.type ~= "list" and Words.Option(kind, key) and not Words.Hidden(kind, key) then
            keys[#keys + 1] = key
        end
    end
    table.sort(keys, function(a, b)
        local la, lb = Words.Option(kind, a), Words.Option(kind, b)
        if la ~= lb then
            return la < lb
        end
        return a < b
    end)
    return keys
end

-- What the rows of a part are: { place, size = "base" | "both" | "width" | nil, keys }.
local function layoutOf(draft, id, inst)
    local kind = inst.kind
    local group = groupOf(draft, id)
    local lay = { keys = orderedKeys(kind) }
    -- the keys of a section stand under its title, not among the loose ones
    lay.sections = Words.Sections(kind)
    if lay.sections then
        local inSection = {}
        for _, section in ipairs(lay.sections) do
            for _, key in ipairs(section.keys) do
                inSection[key] = true
            end
            if section.switch then
                inSection[section.switch] = true
            end
        end
        local loose = {}
        for _, key in ipairs(lay.keys) do
            if not inSection[key] then
                loose[#loose + 1] = key
            end
        end
        lay.keys = loose
        local options = NP.Widgets.Normalize(kind, inst.options)
        lay.on = {}
        for _, section in ipairs(lay.sections) do
            if section.key == "shape" then
                lay.look = NP.LookOf(draft.design)
                section.keys = lay.look == "fixed" and { "style", "look", "lookDesign" } or { "style", "look" }
            end
            if section.switch then
                lay.on[section.switch] = options[section.switch] == true
                lay.hasSwitches = true
            end
        end
    end
    lay.place = kind ~= "health" and group ~= "bar" and draft:Plan() ~= nil
    if kind == "health" then
        lay.size = "base"
    elseif Draft.CONTENT_KINDS[kind] or group == "bar" then
        lay.size = nil
    elseif Draft.TEXT_KINDS[kind] then
        lay.size = "width"
    else
        lay.size = "both"
    end
    if draft:Plan() == nil then
        lay.size = nil -- a design that does not compile has no sizes to show
    end
    return lay
end

-- The rows stand from y down: a heading over the full width, the cells of a run side by side in as many columns as the width holds
-- (at least one), left to right in the order of the list. A run of toggles only has narrower cells. A line is as high as its highest
-- cell, a lower cell stands in the middle of it. In one column a control keeps its old row (label and control side by side); in
-- two or more it is a cell with the label over the control. Returns the y below the last row.
local function place(st, container, w, y)
    local list = st.list
    local i = 1
    while i <= #list do
        local entry = list[i]
        local frame = entry.row.frame
        frame:ClearAllPoints()
        if entry.full then
            frame:SetPoint("TOPLEFT", container, "TOPLEFT", 0, -y)
            frame:SetPoint("TOPRIGHT", container, "TOPRIGHT", 0, -y)
            frame:SetHeight(frame.zuiFlat)
            frame.zuiX, frame.zuiY, frame.zuiW = 0, y, w
            y = y + frame.zuiFlat
            i = i + 1
        else
            local block, last, toggles = entry.block, i, true
            while last <= #list and list[last].block == block do
                toggles = toggles and list[last].kind == "toggle"
                last = last + 1
            end
            local min = toggles and TOGGLE_MIN or GRID_MIN
            local columns = math.max(1, floor((w + GRID_GAP) / (min + GRID_GAP)))
            local width = (w - GRID_GAP * (columns - 1)) / columns
            for first = i, last - 1, columns do
                local line = 0
                for k = first, math.min(first + columns - 1, last - 1) do
                    local cell = list[k]
                    local control = cell.control
                    if control.class.stack then
                        control:SetCell(columns >= 2)
                        local label = control.label
                        if label then
                            label:SetWordWrap(columns < 2)
                            if label.SetMaxLines then
                                label:SetMaxLines(columns < 2 and 2 or 1)
                            end
                        end
                        cell.row.frame.zuiFlat = control.height
                    end
                    line = math.max(line, cell.row.frame.zuiFlat)
                end
                for k = first, math.min(first + columns - 1, last - 1) do
                    local cell = list[k].row.frame
                    cell:ClearAllPoints()
                    local x = (k - first) * (width + GRID_GAP)
                    local top = y + floor((line - cell.zuiFlat) / 2)
                    cell:SetPoint("TOPLEFT", container, "TOPLEFT", x, -top)
                    cell:SetWidth(width)
                    cell:SetHeight(cell.zuiFlat)
                    cell.zuiX, cell.zuiY, cell.zuiW = x, top, width
                end
                y = y + line
            end
            i = last
        end
    end
    return y
end

local function signature(id, inst, lay, locked)
    local switches = {}
    for _, section in ipairs(lay.sections or {}) do
        if section.switch then
            switches[#switches + 1] = lay.on[section.switch] and "1" or "0"
        end
    end
    return table.concat({ id, inst.kind, lay.place and "p" or "-", lay.size or "-", locked and "l" or "-", table.concat(switches),
        lay.look == "fixed" and "fixed" or "-" }, "|")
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
        local r, g, b = D.color(COLOR_TOKEN[key] or "accent")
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

-- A colour picker was cancelled: the draft goes back to where the picker began, nothing is written.
local function abort(st, control)
    local drag = st.drag
    if not drag or drag.control ~= control then
        return
    end
    st.drag, st.ui.drag = nil, nil
    if Designer.Draft() == drag.draft then
        drag.draft:Restore(drag.token)
    end
    Designer.Refresh()
end

-- A control reports a value: while a slider is dragged or a colour picker is open it only shows on the canvas, else it is written.
local function change(st, entry, op, value, key)
    local control = entry.row.control
    if control and (control.dragging == true or control.picking == true) then
        local draft = Designer.Draft()
        if not draft then
            return
        end
        local drag = st.drag
        if drag and drag.draft ~= draft then
            -- the draft was opened again since: the checkpoint belongs to the other one, nothing is restored or written
            st.drag, st.ui.drag = nil, nil
            drag = nil
        end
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
        if control.dragging == true then
            watch(st)
        end
        return
    end
    if st.drag then
        local other = st.drag.control ~= control
        if other then
            finish(st)
        else
            local drag = st.drag
            st.drag, st.ui.drag = nil, nil
            if Designer.Draft() == drag.draft and not drag.draft:Restore(drag.token) then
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

-- A new run of cells of one grid; the next rows stand in it until a heading or another run begins.
local function openBlock(st)
    st.blocks[#st.blocks + 1] = {}
    st.cur = #st.blocks
end

-- A row is a cell of the current grid; a heading stands over the full width and ends the run.
local function addRow(st, key, kind, def)
    local row = st.rows:Next()
    def.disabled = locked
    def.cell = true
    row:Set(kind, def)
    local control = row.control
    -- a toggle beside a narrow cell wraps a long label to a second line instead of running into the edge; the label of a control
    -- that has it under the label stays on one line
    local label = control.label
    if label then
        local stacked = control.class.stack == true
        label:SetWordWrap(not stacked)
        if label.SetMaxLines then
            label:SetMaxLines(stacked and 1 or 2)
        end
    end
    local entry = { key = key, kind = kind, row = row, control = control }
    if kind == "header" then
        entry.full = true
        st.cur = nil
    else
        if not st.cur then
            openBlock(st)
        end
        entry.block = st.cur
    end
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
                -- a part that already stands in a row keeps its alignment there; a free part is centred in its new row
                local align
                if IN_ZONE[groupOf(draft, id)] then
                    align = nil
                else
                    align = "center"
                end
                return draft:ToZone(id, zone, align, key)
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
        if value ~= def.internal then
            values[#values + 1] = { value, Words.Value(kind, key, value) or tostring(value) }
        end
    end
    return values
end

local function buildOption(st, id, kind, key, label)
    local def = NP.Widgets.Get(kind).schema[key]
    label = label or Words.Option(kind, key)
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
        entry = addRow(st, key, "color", { label = label, alpha = alpha == true, get = get, set = write(true),
            pickerDone = function(confirmed)
                if confirmed then
                    finish(st)
                else
                    abort(st, entry.row.control)
                end
            end })
    end
    if entry then
        entry.option = true
    end
end

-- The look of the bar (Modules/Nameplates/Look.lua): the visual design of the profile, a fixed one, or none. A design that
-- never chose shows what it does. Choosing "fixed" starts with the visual design that is in use, in the same step.
local lookSteps = 0

local function lookDesigns()
    local values = {}
    for _, design in ipairs(ns.VisualDesigns.List()) do
        if design.art then
            values[#values + 1] = { design.id, design.title }
        end
    end
    return values
end

local function buildLook(st, id, kind)
    local values = optionLabels(kind, "look", NP.Widgets.Get(kind).schema.look)
    local entry
    entry = addRow(st, "look", "select", { label = Words.Option(kind, "look"), values = values,
        get = function()
            local draft = Designer.Draft()
            return draft and (NP.LookOf(draft.design))
        end,
        set = function(value)
            lookSteps = lookSteps + 1
            change(st, entry, function(draft, look, key)
                local ok, problem = draft:SetOption(id, "look", look, key)
                if not ok then
                    return ok, problem
                end
                local fixed
                if look == "fixed" then
                    local list, designId = lookDesigns(), (ns.VisualDesigns.Effective())
                    fixed = list[1] and list[1][1]
                    for _, design in ipairs(list) do
                        if design[1] == designId then
                            fixed = designId
                        end
                    end
                end
                return draft:SetOption(id, "lookDesign", fixed, key)
            end, value, "look:" .. lookSteps) -- both settings are one step to undo, a second choice is another one
        end })
    entry.option = true
end

local function buildLookDesign(st, id, kind)
    local entry
    entry = addRow(st, "lookDesign", "select", { label = Words.Option(kind, "lookDesign"), values = lookDesigns(),
        get = function()
            local draft = Designer.Draft()
            return draft and valueOf(draft, id, kind, "lookDesign")
        end,
        set = function(value)
            change(st, entry, function(draft, v, key)
                return draft:SetOption(id, "lookDesign", v, key)
            end, value)
        end })
    entry.option = true
end

local BUILD = { look = buildLook, lookDesign = buildLookDesign }

-- A small heading over a run of cells.
local function buildHeading(st, key, title)
    local header = addRow(st, key, "header", { label = title })
    header.option = false
end

-- A section: its heading and its settings (a section with a switch has them below the block of switches, only while it is on; one
-- without settings has no heading).
local function buildSection(st, id, kind, section)
    if #section.keys == 0 then
        return
    end
    buildHeading(st, "section:" .. section.key, section.title)
    for _, key in ipairs(section.keys) do
        (section.key == "shape" and BUILD[key] or buildOption)(st, id, kind, key)
    end
end

-- The switches of all sections of a kind: one block of toggles, each labelled with the title of its section.
local function buildSwitches(st, id, kind, sections)
    local title = Words.SwitchTitle(kind)
    if title then
        buildHeading(st, "block:switches", title)
    end
    openBlock(st)
    for _, section in ipairs(sections) do
        if section.switch then
            buildOption(st, id, kind, section.switch, section.title)
        end
    end
    st.cur = nil
end

-- Notes ----------------------------------------------------------------------------------------------------------------------------

-- A line of text at the container's y; returns its height.
local function note(st, text, color, y, w)
    local n = st.notes:Next()
    local height = n:Set(text, color, w)
    n.frame:ClearAllPoints()
    n.frame:SetPoint("TOPLEFT", st.parent, "TOPLEFT", 0, -y)
    n.frame:SetPoint("TOPRIGHT", st.parent, "TOPRIGHT", 0, -y)
    n.frame.zuiY = y
    return n, height + 4
end

-- Every colour control whose picker is still open is cancelled, also the ones of rows that are hidden by now: the pool only hides
-- its rows, so a picker of a row that is no longer shown would otherwise stay bound and write into whatever draft is open later.
local function detach(st)
    for _, row in ipairs(st.rows.items) do
        local control = row.control
        if control and control.picking == true then
            control:Cancel()
        end
    end
end

local function clear(st)
    detach(st)
    st.rows:Reset()
    for i = #st.list, 1, -1 do
        st.list[i] = nil
    end
    for i = #st.blocks, 1, -1 do
        st.blocks[i] = nil
    end
    st.cur = nil
    st.sig = nil
    st.header.frame:Hide()
end

-- The page's call ------------------------------------------------------------------------------------------------------------------

-- The area could not be built for the selected part: it shows nothing until another part is selected.
function Designer.InspectorFailed(container)
    local st = stateOf(container)
    local id, draft = Designer.Selected(), Designer.Draft()
    local inst = draft and id and instOf(draft, id)
    st.failedFor = inst and (id .. "|" .. tostring(inst.kind)) or false
    st.notes:Reset()
    st.ui.note, st.ui.problem, st.ui.hint = nil, nil, nil
    clear(st)
    container:SetHeight(0)
end

function Designer.FillInspector(container, body, x, y, w)
    local st = stateOf(container)
    container:ClearAllPoints()
    container:SetPoint("TOPLEFT", body, "TOPLEFT", x, -y)
    container:SetWidth(w)
    st.notes:Reset()
    st.ui.note, st.ui.problem, st.ui.hint = nil, nil, nil
    local draft, id = Designer.Draft(), Designer.Selected()
    local inst = draft and id and instOf(draft, id)
    local height = 0
    if not inst then
        -- the selection is gone while a slider drag or a colour picker is pending: its value is written as an action of its own,
        -- as when another part is selected (after a design or profile switch nothing is pending any more: Designer.OnLeave)
        if st.drag then
            finish(st)
        end
        clear(st)
        st.failedFor = nil
        if draft then
            local n, h = note(st, L("Klicke einen Baustein an, um ihn einzustellen.", "Click a part to adjust it."), "muted", 0, w)
            st.ui.note, height = n, h
        end
        container:SetHeight(height)
        return height
    end
    if st.failedFor == id .. "|" .. tostring(inst.kind) then
        clear(st)
        container:SetHeight(0)
        return 0
    end
    st.failedFor = nil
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
        -- the sections before the first switch, the block of the switches, then the sections that show their settings
        local sections = lay.sections or {}
        local rest = 1
        for i, section in ipairs(sections) do
            if section.switch then
                break
            end
            buildSection(st, id, inst.kind, section)
            rest = i + 1
        end
        if lay.hasSwitches then
            buildSwitches(st, id, inst.kind, sections)
        end
        for i = rest, #sections do
            local section = sections[i]
            if not section.switch or lay.on[section.switch] then
                buildSection(st, id, inst.kind, section)
            end
        end
        st.sig = sig
    else
        for _, entry in ipairs(st.list) do
            entry.control:Refresh()
        end
    end
    local heading = st.header.frame
    heading:Show()
    heading:SetText(Words.Kind(inst.kind) or "")
    heading:ClearAllPoints()
    heading:SetPoint("TOPLEFT", container, "TOPLEFT", 0, 0)
    heading:SetPoint("TOPRIGHT", container, "TOPRIGHT", 0, 0)
    heading:SetHeight(24)
    height = 28
    -- what the kind has to say about the part (Widgets spec.Hint), between the heading and the settings
    local spec = NP.Widgets.Get(inst.kind)
    local hint = spec and type(spec.Hint) == "function" and spec.Hint(inst) or nil
    if type(hint) == "string" and hint ~= "" then
        local n, h = note(st, hint, "muted", height, w)
        st.ui.hint = n
        height = height + h
    end
    height = place(st, container, w, height)
    local problem = st.problem
    if problem and problem.part == id and problem.draft == draft and problem.design == draft.design then
        local n, h = note(st, sayProblem(problem.key) or "", "danger", height + 4, w)
        st.ui.problem = n
        height = height + 4 + h
    else
        st.problem = nil
    end
    container:SetHeight(height)
    return height
end

-- The page opens the draft of another design or profile: a pending drag or colour picker belongs to the old draft and is abandoned.
-- The colour controls are cancelled (a later confirm of the picker then does nothing), the draft goes back to where the preview began
-- and nothing is written (Designer.OnLeave).
Designer.OnLeave(function()
    local container = Designer.Inspector
    local st = container and container.zuiInspector
    if not st then
        return
    end
    -- the draft goes back first, so the cancel of a control (which reports "cancelled" to its row) finds nothing pending
    local drag = st.drag
    if drag then
        st.drag, st.ui.drag = nil, nil
        if Designer.Draft() == drag.draft then
            drag.draft:Restore(drag.token)
        end
    end
    detach(st)
end)

-- Any other write of the page ends a pending drag or picker first: its last value is written as one action, then the other write
-- runs on the draft as it is then (Designer.OnBeforeWrite).
Designer.OnBeforeWrite(function()
    local container = Designer.Inspector
    local st = container and container.zuiInspector
    if st and st.drag then
        finish(st)
    end
end)
