local ADDON, ns = ...

local NP = ns.NP

local type, pairs, pcall = type, pairs, pcall
local huge = math.huge

-- A design as text and back. The text is `Core/Serialize` of { zuiDesign = 1, design = <design> }; reading it never runs anything:
-- the text is decoded to plain data, reduced by the validator of the design book (the one place that enforces ids, counts, depth
-- and the value budget) and compiled by the layout engine before a single value is stored.
--   NP.ReadDesign(text)             the clean design, or nil, problem, detail (no write)
--   NP.PutDesign(design, opts)      ONE write: a new own design, or the content of an own design (opts.replace)  -> id | nil, problem
--   NP.ExportDesign(id)             the text of a template or an own design                                     -> text | nil, problem
--   NP.ImportDesign(text, opts)     ReadDesign, then PutDesign
-- Problems: text (not a ZENIAL UI design), profile (a profile export), newer (made by a newer version), older (made by a
-- version before the designs had this format), invalid (not a usable
-- design), large (the validator had to cut it; for ExportDesign: the stored design does not fit the text container), broken (does
-- not compile; detail = the error list of the layout engine), kind (uses a part this version does not know; detail = the same
-- list), full (40 own designs), name, design (unknown id, template as target), book (the book is of a newer version), write
-- (DB.Set refused).
-- Reading keeps only the fields below and drops everything else silently (normalisation, not a refusal): the names of a design
-- are cleaned (NP.StripName), what a design text may carry is listed in NP.DesignFields.

-- The version of the text follows what the design holds: 3 only when it chose its look (`look`, `lookDesign` of the health bar), so an
-- older version says that the design is from a newer one instead of calling it broken; every other design still exports as 2. Both are
-- read; a text of version 2 has no choice in it and keeps its own look.
local VERSION, OLDEST = 3, 2
local MAX_TEXT = 256 * 1024 -- the container limit of Core/Serialize; a longer text is "large" without being decoded
NP.MAX_DESIGN_TEXT = MAX_TEXT
local NEUTRAL = "imported" -- the id a design has while it is only read: valid in the stored form, no dot, never a stored design

-- The ONE list of what a design holds, field by field: exactly what the layout engine reads (WidgetLayout.lua, Compile and
-- compileInst; a test fails when the engine reads a field that is not listed here). The design book keeps unknown fields of a
-- design, a design text must not bring any in.
local FIELDS = {
    design = { "id", "name", "revision", "schemaVersion", "zones", "widgets" },
    zones = { "above", "below", "left", "right" },
    zone = { "start" },
    widget = { "id", "kind", "enabled", "visible", "width", "height", "sized", "layer", "priority", "placement", "point", "relativePoint",
        "relativeTo", "x", "y", "bounds", "reserve", "options" },
    placement = { "mode", "zone", "gap", "offset", "align" },
    bounds = { "hit", "stack", "visual" },
    reserve = { "hit", "stack", "visual" },
    side = { "l", "r", "t", "b" },
}
NP.DesignFields = FIELDS

-- A new table with the listed fields of `source` (a field that is nil stays nil).
local function keep(source, list)
    local out = {}
    for i = 1, #list do
        local value = source[list[i]]
        if value ~= nil then
            out[list[i]] = value
        end
    end
    return out
end

-- The design reduced to the known fields. A value that is no table where the engine expects one is kept as it is (the engine
-- refuses it); the keys of the widget list are kept as they are (a hole or a stray key is the validator's to refuse).
local function known(design)
    local out = keep(design, FIELDS.design)
    if type(out.name) == "string" then
        out.name = NP.StripName(out.name)
        if out.name == "" then
            out.name = nil
        end
    end
    if type(out.zones) == "table" then
        local zones = {}
        for _, name in ipairs(FIELDS.zones) do
            local zone = out.zones[name]
            zones[name] = type(zone) == "table" and keep(zone, FIELDS.zone) or zone
        end
        out.zones = zones
    end
    if type(out.widgets) == "table" then
        local list = {}
        for key, inst in pairs(out.widgets) do
            if type(inst) == "table" then
                local widget = keep(inst, FIELDS.widget)
                for _, name in ipairs({ "placement", "bounds" }) do
                    if type(widget[name]) == "table" then
                        widget[name] = keep(widget[name], FIELDS[name])
                    end
                end
                if type(widget.reserve) == "table" then
                    local reserve = {}
                    for _, box in ipairs(FIELDS.reserve) do
                        local sides = widget.reserve[box]
                        reserve[box] = type(sides) == "table" and keep(sides, FIELDS.side) or sides
                    end
                    widget.reserve = reserve
                end
                inst = widget
            end
            list[key] = inst
        end
        out.widgets = list
    end
    return out
end

local function shallow(t)
    local out = {}
    for key, value in pairs(t) do
        out[key] = value
    end
    return out
end

-- Does the table hold something the validator drops for being no plain data (a key that is no whole number or text, a number
-- that is no number)? Only used to name a difference; reading never depends on it.
local function unplain(value, level)
    if type(value) == "number" then
        return value ~= value or value == huge or value == -huge
    end
    if type(value) ~= "table" or level > 20 then
        return false
    end
    for key, sub in pairs(value) do
        if type(key) == "number" and (key % 1 ~= 0 or key ~= key) then
            return true
        end
        if unplain(sub, level + 1) then
            return true
        end
    end
    return false
end

-- The design as the book would store it under a stored-form id, or nil, "invalid" | "large". The validator silently cuts what is
-- over its budget (4000 values, depth 8, strings of 200, names of 60), so a cut is found by comparing: the reduced design must
-- equal the given one apart from what the validator always supplies by itself, and nothing else counts as normalisation:
--   id             always replaced by the neutral id;
--   name           missing or no text: the validator uses the id (a text name that is too long is a cut, not a normalisation);
--   revision       whatever it was: the validator keeps a whole number from 1, else 1 (and a stored design gets its own revision);
--   schemaVersion  a number is kept, anything else becomes 1.
-- Every other difference (a dropped value, a shortened text, a table below depth 8, a dropped widget, a key that is no plain
-- data) means the text is not what the sender made: "large" when the limits cut it, "invalid" when the validator dropped the
-- design or something that is no plain data.
local function reduceDesign(design)
    local probe = shallow(design)
    probe.id = NEUTRAL
    local book = NP.ValidateBook({ schemaVersion = NP.BOOK_SCHEMA, designs = { [NEUTRAL] = probe } })
    local reduced = type(book.designs) == "table" and book.designs[NEUTRAL] or nil
    if type(reduced) ~= "table" then
        return nil, "invalid"
    end
    local expected = shallow(design)
    expected.id = NEUTRAL
    if type(expected.name) ~= "string" then
        expected.name = NEUTRAL
    end
    expected.revision, expected.schemaVersion = reduced.revision, reduced.schemaVersion
    if not NP.DeepEqual(expected, reduced) then
        return nil, unplain(design, 1) and "invalid" or "large"
    end
    return reduced
end
NP.ReduceDesign = reduceDesign -- the same check for the designer: does the book keep this design whole? (reduced | nil, "invalid" | "large")

local function read(text)
    if type(text) ~= "string" then
        return nil, "text"
    end
    if #text > MAX_TEXT then
        return nil, "large"
    end
    local data = ns.Serialize.Decode(text)
    if type(data) ~= "table" then
        return nil, "text"
    end
    local version = data.zuiDesign
    if type(version) == "number" and version < OLDEST then
        return nil, "older"
    elseif (version == VERSION or version == OLDEST) and type(data.design) == "table" then
        -- the shape of an export of this version
    elseif type(version) == "number" and version > VERSION then
        return nil, "newer"
    elseif data.zui == 1 and type(data.profile) == "table" then
        return nil, "profile"
    else
        return nil, "text"
    end
    local given = known(data.design)
    local reduced, problem = reduceDesign(given)
    if not reduced then
        return nil, problem
    end
    if type(given.name) ~= "string" then
        reduced.name = ns.L("Importiertes Design", "Imported design")
    end
    reduced.revision = 1
    local plan, errors = NP.Layout.Compile(reduced)
    if not plan then
        for i = 1, #errors do
            if errors[i].code == "kind" then
                return nil, "kind", errors
            end
        end
        return nil, "broken", errors
    end
    return reduced
end

function NP.ReadDesign(text)
    local ok, design, problem, detail = pcall(read, text)
    if not ok then
        return nil, "invalid"
    end
    return design, problem, detail
end

-- A design as it is stored: a copy, so nothing of the caller's table ends up in the book.
function NP.PutDesign(design, opts)
    opts = type(opts) == "table" and opts or {}
    if type(design) ~= "table" then
        return nil, "design"
    end
    local nb, problem = NP.EditableBook()
    if not nb then
        return nil, problem
    end
    local replace = opts.replace
    local old
    if replace ~= nil then
        old = type(replace) == "string" and nb.designs[replace] or nil
        if type(old) ~= "table" then
            return nil, "design"
        end
    end
    local label
    if opts.name ~= nil then
        label = NP.CleanName(opts.name)
        if not label then
            return nil, "name"
        end
    elseif old then
        label = old.name
    else
        label = NP.FitName(NP.StripName(design.name), "")
        if label == "" then
            label = ns.L("Neues Design", "New design")
        end
    end
    if not old then
        local count = 0
        for _ in pairs(nb.designs) do
            count = count + 1
        end
        if count >= NP.MAX_DESIGNS then
            return nil, "full"
        end
    end
    local ok, copy = pcall(NP.DeepCopy, design)
    if not ok or type(copy) ~= "table" then
        return nil, "invalid"
    end
    local id = old and replace or NP.FreshDesignId(nb)
    copy.id, copy.name = id, label
    copy.revision = old and (type(old.revision) == "number" and old.revision or 1) + 1 or 1
    -- what the book would cut or drop is refused instead of stored shortened
    local _, why = reduceDesign(copy)
    if why then
        return nil, why
    end
    nb.designs[id] = copy
    local written, key = NP.CommitBook(nb)
    if not written then
        return nil, key
    end
    return id
end

-- Replaces the content of an existing design in ONE write: an own design (its entry) or a template (its edit in templateEdits). Id
-- and name stay what they were, the revision is the stored one + 1. The design must stay whole under the book's budget and compile,
-- else nothing is written. -> true | false, problem ("design", "invalid", "large", "broken", "book", "write"; "broken" adds the
-- error list of the layout engine)
function NP.SaveDesign(id, design)
    local nb, problem = NP.EditableBook()
    if not nb then
        return false, problem
    end
    if type(id) ~= "string" or id == "legacy" then
        return false, "design"
    end
    local old, edit = nb.designs[id], false
    if old == nil and NP.IsTemplateID(id) then
        local template = NP.Templates.Get(id)
        if template then
            edit = true
            old = type(nb.templateEdits) == "table" and nb.templateEdits[id] or template
        end
    end
    if type(old) ~= "table" then
        return false, "design"
    end
    if type(design) ~= "table" then
        return false, "invalid"
    end
    local ok, copy = pcall(NP.DeepCopy, design)
    if not ok or type(copy) ~= "table" then
        return false, "invalid"
    end
    local ok2, clean = pcall(known, copy)
    if not ok2 or type(clean) ~= "table" then
        return false, "invalid"
    end
    clean.id = id
    clean.name = edit and NP.Templates.Get(id).name or old.name
    clean.revision = (type(old.revision) == "number" and old.revision or 1) + 1
    local _, why = reduceDesign(clean)
    if why then
        return false, why
    end
    local plan, errors = NP.Layout.Compile(clean)
    if not plan then
        return false, "broken", errors
    end
    if edit then
        if NP.SameContent(clean, NP.Templates.Get(id)) then
            clean = nil -- every change was taken back: the template is unedited again
        end
        local edits = {}
        for key, value in pairs(type(nb.templateEdits) == "table" and nb.templateEdits or {}) do
            edits[key] = value
        end
        edits[id] = clean
        nb.templateEdits = next(edits) ~= nil and edits or nil
    else
        nb.designs[id] = clean
    end
    return NP.CommitBook(nb)
end

function NP.ExportDesign(id)
    if type(id) ~= "string" then
        return nil, "design"
    end
    local design = NP.IsTemplateID(id) and (NP.DesignData(id) or NP.Templates.Get(id)) or nil -- an edited template exports as it is edited
    if not design then
        local book = NP.Book()
        if not NP.BookNewer(book) and type(book.designs) == "table" then
            design = book.designs[id]
        end
    end
    if type(design) ~= "table" then
        return nil, "design"
    end
    if NP.IsPristineTemplate(id) then
        design = NP.AdoptLook(design) -- the text is a copy of the template
    end
    local ok, text = pcall(ns.Serialize.Encode, { zuiDesign = NP.UsesLook(design) and VERSION or OLDEST, design = design })
    if not ok then
        return nil, "text"
    elseif type(text) ~= "string" then
        return nil, "large" -- the container refused it: too many values, too deep or too long
    end
    return text
end

function NP.ImportDesign(text, opts)
    local design, problem, detail = NP.ReadDesign(text)
    if not design then
        return nil, problem, detail
    end
    return NP.PutDesign(design, opts)
end
