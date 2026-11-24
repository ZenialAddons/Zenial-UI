local ADDON, ns = ...

local C, NP = ns.C, ns.NP

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall
local sort = table.sort
local huge = math.huge

-- The design book: the complete nameplate designs a profile holds, stored below modules.nameplates.designBook. Until a user makes
-- one every profile resolves to "legacy" (nothing chosen). For a bar plate "legacy" means the default design NP.DEFAULT_DESIGN
-- ("tpl.modern", the old flat settings are not migrated; NP.PlanFor does that); name-only plates keep the old look computed live from
-- the flat settings (Legacy.lua). Only the test harness sets NP.DEFAULT_DESIGN = "legacy" to reach the old look of a bar plate.
--   NP.ValidateBook(v)   the validator of the open path: runs on load, on import and on every write
--   NP.Book()            the book of the active profile
--   NP.ActiveDesign(v)   the design a plate view is styled with, where it comes from, and why a named design was not used
-- A design that does not compile stays in the book on purpose: a later editor can show the problem and repair it. Only what is
-- not a design at all (no valid id, no widget list) is dropped on the way in.

NP.BOOK_SCHEMA = 3
NP.DEFAULT_DESIGN = "tpl.modern"

local MAX_DESIGNS = 40
local MAX_WIDGETS = 64
local MAX_RULES = 64
local MAX_STRING = 200
local MAX_NAME = 60
local DESIGN = { depth = 8, values = 4000 }
local RULE = { depth = 6, values = 400 }
NP.MAX_DESIGNS, NP.MAX_NAME = MAX_DESIGNS, MAX_NAME

-- Validation ---------------------------------------------------------------------------------------------------------------

local function validId(id)
    return type(id) == "string" and #id >= 1 and #id <= 40 and id:match("^[%w_]+$") ~= nil
end

-- A template id: `tpl.<name>` (U3, Templates.lua). Whether the template exists is a question for resolution.
local function templateId(id)
    return type(id) == "string" and #id <= 40 and id:match("^tpl%.%w+$") ~= nil
end
NP.IsTemplateID = templateId

-- The keys a stored table may have, in a fixed order (integers ascending, then strings): what an overflow removes does not
-- depend on the order `pairs` happens to give.
local function orderedKeys(t)
    local ints, strs = {}, {}
    for key in pairs(t) do
        local kind = type(key)
        if kind == "string" then
            strs[#strs + 1] = key
        elseif kind == "number" and key % 1 == 0 then
            ints[#ints + 1] = key
        end
    end
    sort(ints)
    sort(strs)
    for i = 1, #strs do
        ints[#ints + 1] = strs[i]
    end
    return ints
end

-- A copy that holds plain data only: strings (cut when `cut`), finite numbers, booleans and tables with string or integer keys.
-- `state.left` counts the values still allowed (every stored value counts, tables too); a table deeper than `state.depth` is
-- removed with everything below it, which also ends a table that holds itself. Returns nil for what does not survive.
local function reduce(value, level, state)
    local kind = type(value)
    if state.left <= 0 then
        return nil
    end
    if kind == "string" then
        state.left = state.left - 1
        if state.cut and #value > MAX_STRING then
            return value:sub(1, MAX_STRING)
        end
        return value
    elseif kind == "number" then
        if value ~= value or value == huge or value == -huge then
            return nil
        end
        state.left = state.left - 1
        return value
    elseif kind == "boolean" then
        state.left = state.left - 1
        return value
    elseif kind == "table" then
        if level > state.depth then
            return nil
        end
        state.left = state.left - 1
        local out = {}
        local keys = orderedKeys(value)
        for i = 1, #keys do
            local sub = reduce(value[keys[i]], level + 1, state)
            if sub ~= nil then
                out[keys[i]] = sub
            end
        end
        return out
    end
    return nil
end

-- The design table is level 1, its widgets list level 2, a widget level 3.
local FIXED = { id = true, name = true, revision = true, schemaVersion = true, widgets = true }

-- `edit`: the entry of templateEdits, whose id is a template id (`tpl.<name>`) instead of a stored id
local function cleanDesign(key, design, edit)
    if type(key) ~= "string" or type(design) ~= "table" then
        return nil
    end
    local id, widgets = design.id, design.widgets
    if not (edit and templateId(id) or validId(id)) or id ~= key or id == "legacy" or type(widgets) ~= "table" then
        return nil
    end
    local count = 0
    for _ in pairs(widgets) do
        count = count + 1
    end
    if count > MAX_WIDGETS then
        return nil
    end
    for i = 1, count do
        if type(widgets[i]) ~= "table" then
            return nil
        end
    end
    local state = { left = DESIGN.values - 1, depth = DESIGN.depth, cut = true }
    local out = {}
    local keys = orderedKeys(design)
    for i = 1, #keys do
        if not FIXED[keys[i]] then
            local sub = reduce(design[keys[i]], 2, state)
            if sub ~= nil then
                out[keys[i]] = sub
            end
        end
    end
    local list = {}
    for i = 1, count do
        local sub = reduce(widgets[i], 3, state)
        if sub ~= nil then
            list[#list + 1] = sub
        end
    end
    local name, revision, version = design.name, design.revision, design.schemaVersion
    out.id = id
    out.name = type(name) == "string" and name:sub(1, MAX_NAME) or id
    out.revision = (type(revision) == "number" and revision >= 1 and revision < huge and revision % 1 == 0) and revision or 1
    out.schemaVersion = (type(version) == "number" and version == version and version > -huge and version < huge) and version or 1
    out.widgets = list
    return out
end

local function cleanBook(value)
    local version = value.schemaVersion
    if type(version) == "number" and version > NP.BOOK_SCHEMA and version < huge then
        -- written by a newer version: kept as it came (only what is not plain data goes) and ignored at run time
        return reduce(value, 1, { left = 100000, depth = 50, cut = false }) or {}
    end
    local designs, count = {}, 0
    local given = value.designs
    -- a book older than version 3 that holds own designs or template edits loses both (never converted): the book says so once
    local discarded = false
    if not (type(version) == "number" and version >= 3) and (type(given) == "table" and next(given) ~= nil
        or type(value.templateEdits) == "table" and next(value.templateEdits) ~= nil) then
        discarded = true
        given = nil
    end
    if type(given) == "table" then
        local keys = orderedKeys(given)
        for i = 1, #keys do
            if count >= MAX_DESIGNS then
                break
            end
            local design = cleanDesign(keys[i], given[keys[i]])
            if design then
                designs[keys[i]] = design
                count = count + 1
            end
        end
    end
    -- edited templates: cleaned like a stored design; the key must name a template that exists (looked up now: Templates.lua loads
    -- after this file)
    local edits, editCount = {}, 0
    if not discarded and type(value.templateEdits) == "table" then
        local templates = NP.Templates
        local keys = orderedKeys(value.templateEdits)
        for i = 1, #keys do
            local key = keys[i]
            if type(key) == "string" and templateId(key) and type(templates) == "table" and type(templates.Get) == "function"
                and templates.Get(key) ~= nil then
                local design = cleanDesign(key, value.templateEdits[key], true)
                if design then
                    edits[key] = design
                    editCount = editCount + 1
                end
            end
        end
    end
    local rules
    if type(value.rules) == "table" then
        local list = {}
        local keys = orderedKeys(value.rules)
        for i = 1, #keys do
            local rule = value.rules[keys[i]]
            if type(keys[i]) == "number" and type(rule) == "table" and #list < MAX_RULES then
                local sub = reduce(rule, 1, { left = RULE.values, depth = RULE.depth, cut = true })
                if sub ~= nil then
                    local target = type(sub) == "table" and sub.design
                    if discarded and type(target) == "string" and designs[target] == nil and not templateId(target) then
                        sub.design = "legacy"
                    end
                    list[#list + 1] = sub
                end
            end
        end
        rules = list
    end
    -- fallback and manual override name a stored design, a template (its existence is checked when a plate resolves) or legacy
    local fallback = value.fallback
    if type(fallback) ~= "string" or (designs[fallback] == nil and not templateId(fallback)) then
        fallback = "legacy"
    end
    local override = value.manualOverride
    if type(override) ~= "string" or (designs[override] == nil and override ~= "legacy" and not templateId(override)) then
        override = nil
    end
    local notice = (discarded or value.notice == "discarded") and "discarded" or nil
    if count == 0 and editCount == 0 and (rules == nil or #rules == 0) and override == nil and fallback == "legacy"
        and notice == nil then
        return {} -- nothing but the defaults: stored as nothing
    end
    local book = { schemaVersion = NP.BOOK_SCHEMA, fallback = fallback, manualOverride = override, notice = notice }
    if count > 0 then
        book.designs = designs
    end
    if editCount > 0 then
        book.templateEdits = edits
    end
    if rules and #rules > 0 then
        book.rules = rules
    end
    return book
end

-- Never raises and never returns anything but plain data. It builds new tables, so what the caller handed in stays as it was.
function NP.ValidateBook(value)
    if type(value) ~= "table" then
        return {}
    end
    local ok, book = pcall(cleanBook, value)
    if ok and type(book) == "table" then
        return book
    end
    return {}
end

ns.DB.RegisterOpen("modules.nameplates.designBook", NP.ValidateBook)

-- Resolution ---------------------------------------------------------------------------------------------------------------

local EMPTY = {}

function NP.Book()
    local db = NP.M and NP.M.db
    local book = db and db.designBook
    return type(book) == "table" and book or EMPTY
end

-- A stored design is compiled once: the entry is valid while the stored table is the same table and has the same revision (every
-- write to the profile hands out new tables).
local compiled = {}
local logged = {}

local function compileEntry(design)
    local plan, errors = NP.Layout.Compile(design)
    local entry = { design = design, revision = design.revision, plan = plan, errors = errors }
    if plan then
        local kinds = {}
        for _, inst in ipairs(plan.widgets) do
            kinds[inst.kind] = true
        end
        entry.kinds = kinds
    end
    return entry
end

local function entryOf(design)
    local entry = compiled[design.id]
    if entry and entry.design == design and entry.revision == design.revision then
        return entry
    end
    entry = compileEntry(design)
    compiled[design.id] = entry
    return entry
end

-- The compiled template from code (never an edit of it), once per id; false when it does not exist or does not compile. Kept apart
-- from `compiled`, which holds one entry per id: a broken edit and its template would otherwise replace each other on every call.
local codeEntries = {}

local function codeEntry(id)
    local entry = codeEntries[id]
    if entry == nil then
        entry = false
        local templates = NP.Templates
        local design = type(templates) == "table" and type(templates.Get) == "function" and templates.Get(id) or nil
        if type(design) == "table" and type(design.id) == "string" then
            local made = compileEntry(design)
            if made.plan then
                entry = made
            end
        end
        codeEntries[id] = entry
    end
    return entry or nil
end

local function note(id, revision, errors)
    local key = id .. "@" .. tostring(revision)
    if logged[key] then
        return
    end
    logged[key] = true
    local first = errors and errors[1]
    C.LogFailure("plates.design", "design " .. id .. " does not compile: " .. (first and (tostring(first.code) .. " "
        .. tostring(first.widget) .. " " .. tostring(first.field)) or "?"))
end

-- The design a stored id names: a stored design of the book, or a template through NP.Templates.Get once that module exists
-- (looked up at call time, so there is no load order). nil for legacy, a missing design and a book of a newer version.
local function designOf(book, id)
    if type(id) ~= "string" or type(book) ~= "table" then
        return nil
    end
    local design
    local version = book.schemaVersion
    local designs = book.designs
    if type(designs) == "table" and not (type(version) == "number" and version > NP.BOOK_SCHEMA) then
        design = designs[id]
    end
    if design == nil and templateId(id) then
        local edits = book.templateEdits
        if type(edits) == "table" and not (type(version) == "number" and version > NP.BOOK_SCHEMA) then
            design = edits[id]
        end
    end
    if design == nil and templateId(id) then
        local templates = NP.Templates
        if type(templates) == "table" and type(templates.Get) == "function" then
            design = templates.Get(id)
        end
    end
    if type(design) == "table" and type(design.id) == "string" then
        return design
    end
    return nil
end

-- Does the id name something that exists: legacy, a stored design (compiling or not) or a template.
function NP.DesignExists(book, id)
    return id == "legacy" or designOf(book, id) ~= nil
end

-- Can a plate be styled with the id: legacy always, a stored design or template that exists and compiles (the compiled entry is
-- cached, so this allocates only the first time).
function NP.DesignUsable(book, id)
    if id == "legacy" then
        return true
    end
    local design = designOf(book, id)
    return design ~= nil and entryOf(design).plan ~= nil
end

-- Why a rule of the active book is not part of the active set: { [ruleID] = problemKey }. A rule without a usable id, or one
-- whose id an earlier rule already has, is listed as "#<position>". Built once per book (every write hands out a new book).
local problemsOf = setmetatable({}, { __mode = "k" })

function NP.RuleProblems()
    local book = NP.Book()
    local out = problemsOf[book]
    if out then
        return out
    end
    out = {}
    local rules = NP.Rules
    local list = type(book.rules) == "table" and book.rules or nil
    if rules and list then
        local byIndex = rules.Problems(book)
        local claimed = {}
        for i = 1, #list do
            local rule = list[i]
            local id = type(rule) == "table" and rule.id or nil
            local key = "#" .. i
            if validId(id) and not claimed[id] then
                claimed[id] = true
                key = id
            end
            if byIndex[i] then
                out[key] = byIndex[i]
            end
        end
    end
    problemsOf[book] = out
    return out
end

-- The stored design a view is styled with: entry (design, plan, kinds), source, problem. nil when the view uses legacy. Name-only
-- plates and the example plate of the settings page always use legacy; so does a book of a newer version.
-- NP.designProblem describes the book of the active profile, not the last view: a bar-view resolution sets it when a named design
-- does not compile and clears it when the named design is usable or the book names none; name-only and example plates return
-- before and leave it as it is, so a profile switch or a book write is re-evaluated by the next bar plate that is styled.
function NP.ResolveStored(view)
    if view.mode ~= "bar" or view.preview then
        return nil, "legacy"
    end
    local book = NP.Book()
    local version = book.schemaVersion
    local problem
    if not (type(version) == "number" and version > NP.BOOK_SCHEMA) then
        for i = 1, 2 do
            local id, source
            if i == 1 then
                id, source = book.manualOverride, "override"
            else
                id, source = book.fallback, "fallback"
            end
            if id == "legacy" then
                break -- named explicitly: nothing after it counts
            end
            local design = designOf(book, id)
            if design then
                local entry = entryOf(design)
                if entry.plan then
                    NP.designProblem = problem
                    return entry, source, problem
                end
                note(design.id, design.revision, entry.errors)
                problem = problem or { id = design.id, errors = entry.errors }
            elseif templateId(id) then
                problem = problem or { id = id, errors = { { code = "template" } } }
            end
        end
    end
    NP.designProblem = problem
    return nil, "legacy", problem
end

-- The compiled entry of a design id the rules picked for one plate (a stored design or a template), nil when it does not exist or does
-- not compile (the plate then takes the profile-wide design). A book of a newer version has none.
function NP.ResolvePicked(id)
    local book = NP.Book()
    local version = book.schemaVersion
    if type(version) == "number" and version > NP.BOOK_SCHEMA then
        return nil
    end
    local design = designOf(book, id)
    if design then
        local entry = entryOf(design)
        if entry.plan then
            return entry
        end
    end
    return nil
end

-- The compiled entry of the default design for a bar plate that chose nothing. A book of a newer version has no readable edits, so the
-- template from code applies there; so it does when the stored edit of the default does not compile (the problem is reported like
-- that of any other design). nil when the default is legacy or neither compiles.
function NP.ResolveDefault()
    local id = NP.DEFAULT_DESIGN
    if id == "legacy" then
        return nil
    end
    local design = designOf(NP.Book(), id)
    if design then
        local entry = entryOf(design)
        if entry.plan then
            return entry
        end
        note(design.id, design.revision, entry.errors)
        local code = codeEntry(id)
        if code then
            NP.designProblem = NP.designProblem or { id = design.id, errors = entry.errors }
            return code
        end
    end
    return nil
end

function NP.ActiveDesign(view)
    local entry, source, problem = NP.ResolveStored(view)
    if entry then
        return entry.design, source, problem
    end
    return NP.LegacyDesign(view), "legacy", problem
end

-- Writes of the book ---------------------------------------------------------------------------------------------------------
-- What the settings pages (and the later designer) change. Every function is ONE validated write of the whole book through
-- DB.Set (a new table, one version bump, one restyle) and returns ok, problemKey. A write keeps everything it was not asked to
-- change (the other designs, the rules, the fallback and the manual override); nothing is written when a check fails.
--   NP.SetFallback(id)            id: legacy, a stored design or a template            "design"
--   NP.SetOverride(id | nil)      the same ids; nil switches the manual override off  "design"
--   NP.RenameDesign(id, name)     an own design; the name is cleaned (NP.CleanName)                  "design", "name"
--   NP.CopyDesign(id, name)       an own design, as a new one with a fresh id; name nil = "<name> copy" -> newID  "design", "name", "full"
--   NP.DeleteDesign(id)           an own design; a fallback or override on it goes back to legacy / off; rules stay as they are  "design"
--   NP.SetRules(list)             the whole rule list (a rule that is new or changed must pass NP.Rules.Check, no id more often than before, at most 64)
--                                 "full", "list", "id" and the keys of NP.Rules.Check; a third result names the position of the rule
-- Every function can also answer "book" (the book is of a newer version) and "write" (DB.Set refused).

local BOOK = "modules.nameplates.designBook"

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

NP.DeepCopy = deepCopy

-- Text without the white space around it (a non-string is nothing). Linear for every text: no pattern that backtracks (a long run
-- of white space inside a pasted text must not cost more than its length), see the test of the design exchange.
function NP.Trim(text)
    if type(text) ~= "string" then
        return ""
    end
    local first = text:find("%S")
    if not first then
        return ""
    end
    local last = #text
    while text:find("^%s", last) do
        last = last - 1
    end
    return text:sub(first, last)
end

-- A copy of a list (its entries are shared): what a write changes while the stored list stays as it is.
function NP.ListCopy(list)
    local out = {}
    if type(list) == "table" then
        for i = 1, #list do
            out[i] = list[i]
        end
    end
    return out
end

-- `base` followed by `suffix`, cut so that the whole is at most 60 characters (the name limit): the base is cut, never inside a
-- multi-byte character.
function NP.FitName(base, suffix)
    base = type(base) == "string" and base or ""
    local room = MAX_NAME - #suffix
    if #base > room then
        local cut = room
        while cut > 0 do
            local byte = base:byte(cut + 1)
            if byte and byte >= 0x80 and byte < 0xC0 then
                cut = cut - 1
            else
                break
            end
        end
        base = base:sub(1, cut)
    end
    return NP.Trim(base .. suffix)
end

-- A book of a newer version than this one: shown, never changed.
function NP.BookNewer(book)
    local version = type(book) == "table" and book.schemaVersion
    return type(version) == "number" and version > NP.BOOK_SCHEMA
end

-- A design id that is not in use: the first d<n> that no stored design is called and that no rule, the fallback and the manual
-- choice still name. An id that a rule still names after its design was deleted is not handed to a new, unrelated design.
function NP.FreshDesignId(book)
    local taken = {}
    if type(book.designs) == "table" then
        for key in pairs(book.designs) do
            taken[key] = true
        end
    end
    if type(book.rules) == "table" then
        for _, rule in pairs(book.rules) do
            if type(rule) == "table" and type(rule.design) == "string" then
                taken[rule.design] = true
            end
        end
    end
    if type(book.fallback) == "string" then
        taken[book.fallback] = true
    end
    if type(book.manualOverride) == "string" then
        taken[book.manualOverride] = true
    end
    local n = 1
    while taken["d" .. n] do
        n = n + 1
    end
    return "d" .. n
end

local function deepEqual(a, b)
    if type(a) ~= type(b) then
        return false
    end
    if type(a) ~= "table" then
        return a == b
    end
    for key, value in pairs(a) do
        if not deepEqual(value, b[key]) then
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
NP.DeepEqual = deepEqual

-- A shallow copy of the active book that may be changed (designs and rules are copied as lists, their entries are shared).
-- nil, "book" for a book of a newer version.
local function editable()
    local book = NP.Book()
    local version = book.schemaVersion
    if type(version) == "number" and version > NP.BOOK_SCHEMA then
        return nil, "book"
    end
    local nb = {}
    for key, value in pairs(book) do
        nb[key] = value
    end
    local designs = {}
    for key, value in pairs(type(book.designs) == "table" and book.designs or {}) do
        designs[key] = value
    end
    nb.designs = designs
    if type(book.rules) == "table" then
        nb.rules = NP.ListCopy(book.rules)
    end
    if type(book.templateEdits) == "table" then
        local edits = {}
        for key, value in pairs(book.templateEdits) do
            edits[key] = value
        end
        nb.templateEdits = edits
    end
    return nb
end

local function commit(nb)
    nb.schemaVersion = NP.BOOK_SCHEMA -- every write stores the current version
    nb.notice = nil -- the sentence about discarded designs is shown until the next write
    if not ns.DB.Set(BOOK, nb) then
        return false, "write"
    end
    return true
end

NP.EditableBook, NP.CommitBook = editable, commit -- for the design exchange (DesignExchange.lua)

function NP.SetFallback(id)
    local nb, problem = editable()
    if not nb then
        return false, problem
    end
    if type(id) ~= "string" or not NP.DesignExists(nb, id) then
        return false, "design"
    end
    nb.fallback = id
    return commit(nb)
end

function NP.SetOverride(id)
    local nb, problem = editable()
    if not nb then
        return false, problem
    end
    if id ~= nil and (type(id) ~= "string" or not NP.DesignExists(nb, id)) then
        return false, "design"
    end
    nb.manualOverride = id
    return commit(nb)
end

-- A design name without what would garble a list or a message: control characters (a new line, a tab) and every "|" (which starts
-- a colour or texture escape of the game) are dropped, then the white space around it.
function NP.StripName(name)
    if type(name) ~= "string" then
        return ""
    end
    return NP.Trim((name:gsub("[%z\1-\31\127|]", "")))
end

local function trimmed(name)
    if type(name) ~= "string" then
        return nil
    end
    name = NP.StripName(name)
    if name == "" or #name > MAX_NAME then
        return nil
    end
    return name
end
NP.CleanName = trimmed -- a name for a design: without control characters and "|", trimmed, 1 to 60 bytes, or nil

local function stored(nb, id)
    return type(id) == "string" and nb.designs[id] or nil
end

function NP.RenameDesign(id, name)
    local nb, problem = editable()
    if not nb then
        return false, problem
    end
    local design = stored(nb, id)
    if not design then
        return false, "design"
    end
    local label = trimmed(name)
    if not label then
        return false, "name"
    end
    local renamed = deepCopy(design)
    renamed.name = label
    nb.designs[id] = renamed
    return commit(nb)
end

function NP.CopyDesign(id, name)
    local nb, problem = editable()
    if not nb then
        return nil, problem
    end
    local design = stored(nb, id)
    if not design then
        return nil, "design"
    end
    local label
    if name == nil then
        label = NP.FitName(type(design.name) == "string" and design.name or id, " " .. ns.L("Kopie", "copy"))
    else
        label = trimmed(name)
        if not label then
            return nil, "name"
        end
    end
    local count = 0
    for _ in pairs(nb.designs) do
        count = count + 1
    end
    if count >= MAX_DESIGNS then
        return nil, "full"
    end
    local newId = NP.FreshDesignId(nb)
    local copy = deepCopy(design)
    copy.id, copy.name, copy.revision = newId, label, 1
    nb.designs[newId] = copy
    local ok, key = commit(nb)
    if not ok then
        return nil, key
    end
    return newId
end

function NP.DeleteDesign(id)
    local nb, problem = editable()
    if not nb then
        return false, problem
    end
    if not stored(nb, id) then
        return false, "design"
    end
    nb.designs[id] = nil
    if nb.fallback == id then
        nb.fallback = "legacy"
    end
    if nb.manualOverride == id then
        nb.manualOverride = nil
    end
    return commit(nb)
end

function NP.SetRules(list)
    local nb, problem = editable()
    if not nb then
        return false, problem
    end
    if type(list) ~= "table" then
        return false, "list"
    end
    local n = #list
    if n > MAX_RULES then
        return false, "full"
    end
    local old = type(NP.Book().rules) == "table" and NP.Book().rules or {}
    local unchanged = NP.ListCopy(old)
    -- an id may not be used more often than before: a stored list that repeats an id keeps its rules, and the first of them stays
    -- editable, but a write never adds one more
    local was, seen = {}, {}
    for i = 1, #unchanged do
        local id = type(unchanged[i]) == "table" and unchanged[i].id
        if type(id) == "string" then
            was[id] = (was[id] or 0) + 1
        end
    end
    for i = 1, n do
        local rule = list[i]
        local same = false
        for k = 1, #unchanged do
            if deepEqual(rule, unchanged[k]) then
                same = true
                break
            end
        end
        if not same then
            local ok, key = NP.Rules.Check(rule)
            if not ok then
                return false, key, i
            end
        end
        local id = type(rule) == "table" and rule.id
        if type(id) == "string" then
            seen[id] = (seen[id] or 0) + 1
            if seen[id] > 1 and seen[id] > (was[id] or 0) then
                return false, "id", i
            end
        end
    end
    local out = {}
    for i = 1, n do
        out[i] = deepCopy(list[i])
    end
    nb.rules = out
    return commit(nb)
end

-- Edited templates, the standard design, where a design is used -----------------------------------------------------------------
--   NP.DesignData(id [, book])      the stored table of a design (read only): own, edited template or template from code; nil for
--                                   legacy, an unknown id and a book of a newer version
--   NP.TemplateEdited(id [, book])  does the book hold an edit of this template
--   NP.ResetTemplate(id)            removes the edit                                                    "design"
--   NP.StandardDesign([book])       the design plates without a pick use: a usable manual override, else a usable fallback, else legacy
--   NP.MakeStandard(id)             sets the fallback; a manual override goes and every enabled rule is switched off in the same
--                                   write; ok, problem, number of rules switched off                   "design"
--   NP.DesignUse(id [, book])       { standard = boolean, rules = { name ... } } the enabled, valid rules that pick the design
-- NP.SaveDesign (DesignExchange.lua) replaces the content of a design. Every function can also answer "book" and "write".

function NP.DesignData(id, book)
    book = book == nil and NP.Book() or book
    if id == "legacy" or type(book) ~= "table" or NP.BookNewer(book) then
        return nil
    end
    return designOf(book, id)
end

function NP.TemplateEdited(id, book)
    book = book == nil and NP.Book() or book
    if type(book) ~= "table" or NP.BookNewer(book) or type(id) ~= "string" then
        return false
    end
    local edits = book.templateEdits
    return type(edits) == "table" and type(edits[id]) == "table"
end

function NP.ResetTemplate(id)
    local nb, problem = editable()
    if not nb then
        return false, problem
    end
    if type(id) ~= "string" or type(nb.templateEdits) ~= "table" or nb.templateEdits[id] == nil then
        return false, "design"
    end
    nb.templateEdits[id] = nil
    if next(nb.templateEdits) == nil then
        nb.templateEdits = nil
    end
    return commit(nb)
end

function NP.StandardDesign(book)
    book = book == nil and NP.Book() or book
    if type(book) ~= "table" or NP.BookNewer(book) then
        return NP.DEFAULT_DESIGN
    end
    local override, fallback = book.manualOverride, book.fallback
    -- "legacy" means the default design for a player; it only leaves this function as "legacy" when the default itself is legacy
    if type(override) == "string" and NP.DesignUsable(book, override) then
        return override == "legacy" and NP.DEFAULT_DESIGN or override
    end
    if type(fallback) == "string" and NP.DesignUsable(book, fallback) then
        return fallback == "legacy" and NP.DEFAULT_DESIGN or fallback
    end
    return NP.DEFAULT_DESIGN
end

function NP.MakeStandard(id)
    local nb, problem = editable()
    if not nb then
        return false, problem, 0
    end
    if type(id) ~= "string" or not NP.DesignExists(nb, id) then
        return false, "design", 0
    end
    nb.fallback = id
    local off = 0
    if nb.manualOverride ~= nil then
        nb.manualOverride = nil
        if type(nb.rules) == "table" then
            for i = 1, #nb.rules do
                local rule = nb.rules[i]
                if type(rule) == "table" and rule.enabled ~= false then
                    local switched = {}
                    for key, value in pairs(rule) do
                        switched[key] = value
                    end
                    switched.enabled = false
                    nb.rules[i] = switched
                    off = off + 1
                end
            end
        end
    end
    local ok, key = commit(nb)
    if not ok then
        return false, key, 0
    end
    return true, nil, off
end

function NP.DesignUse(id, book)
    book = book == nil and NP.Book() or book
    local out = { standard = false, rules = {} }
    if type(book) ~= "table" or NP.BookNewer(book) then
        out.standard = id == NP.DEFAULT_DESIGN
        return out
    end
    out.standard = NP.StandardDesign(book) == id
    local list = book.rules
    if type(list) == "table" and NP.Rules then
        local problems = NP.Rules.Problems(book)
        for i = 1, #list do
            local rule = list[i]
            -- a rule that stores "legacy" shows the default design in production
            local target = type(rule) == "table" and (rule.design == "legacy" and NP.DEFAULT_DESIGN or rule.design) or nil
            if type(rule) == "table" and rule.enabled ~= false and problems[i] == nil and target == id then
                out.rules[#out.rules + 1] = type(rule.name) == "string" and rule.name or tostring(rule.id)
            end
        end
    end
    return out
end
