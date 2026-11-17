local ADDON, ns = ...

local DB = ns.DB

-- Settings schema (ARCHITECTURE section 8). Pages and controls are plain data; the window, the search and the
-- per-page reset all work on it.
local Schema = {}
ns.Schema = Schema

local pages, byPath, seq = {}, {}, 0
local tree, index

local MAX_RESULTS = 40

local CONTROL_TYPES = { header = true, text = true, toggle = true, slider = true, select = true, color = true,
    input = true, action = true }
local PATH_TYPES = { toggle = true, slider = true, select = true, color = true, input = true }

-- Validation --------------------------------------------------------------------------------------------------

local function present(value, allowFunction)
    if type(value) == "string" then
        return value ~= ""
    end
    return allowFunction == true and type(value) == "function"
end

-- allowFunction: dynamic pages may use functions for label and desc (state text).
local function validate(ctl, where, allowFunction)
    local kind = ctl.type
    if not CONTROL_TYPES[kind] then
        error(where .. ": unknown control type " .. tostring(kind), 3)
    end
    if kind == "header" then
        if not present(ctl.label, allowFunction) then
            error(where .. ": header without label", 3)
        end
        return
    end
    if kind == "text" then
        if not present(ctl.text, true) then
            error(where .. ": text without text", 3)
        end
        return
    end
    local name = tostring(ctl.path or ctl.label or kind)
    if not present(ctl.label, allowFunction) then
        error(where .. ": " .. kind .. " " .. name .. " has no label", 3)
    end
    if PATH_TYPES[kind] and not ctl.path and not (ctl.get and ctl.set) then
        error(where .. ": " .. kind .. " " .. name .. " needs a path or get and set", 3)
    end
    -- link = { page = page id, path = path of a row there (optional) }: a text link in the row to the page of the setting
    local link = ctl.link
    if link ~= nil then
        if type(link) ~= "table" or type(link.page) ~= "string" or link.page == "" then
            error(where .. ": " .. kind .. " " .. name .. " link needs a page (string)", 3)
        end
        if link.path ~= nil and type(link.path) ~= "string" then
            error(where .. ": " .. kind .. " " .. name .. " link path must be a string", 3)
        end
    end
    -- layoutItem = id of the layout item of the element the row switches on: the row says so while it is on and the
    -- item is hidden in the active layout (Controls.lua). Part of the row, no setting of its own.
    if ctl.layoutItem ~= nil and (type(ctl.layoutItem) ~= "string" or ctl.layoutItem == "") then
        error(where .. ": " .. kind .. " " .. name .. " layoutItem must be a string", 3)
    end
    if kind == "slider" then
        if type(ctl.min) ~= "number" or type(ctl.max) ~= "number" or ctl.min >= ctl.max then
            error(where .. ": slider " .. name .. " needs min < max", 3)
        end
        if type(ctl.step) ~= "number" or ctl.step <= 0 then
            error(where .. ": slider " .. name .. " needs a step", 3)
        end
    elseif kind == "select" then
        if type(ctl.values) ~= "table" and type(ctl.values) ~= "function" and not ctl.like then
            error(where .. ": select " .. name .. " needs values", 3)
        end
    elseif kind == "action" then
        if type(ctl.run) ~= "function" then
            error(where .. ": action " .. name .. " needs run", 3)
        end
    end
end

Schema.Validate = function(ctl, where, allowFunction)
    validate(ctl, where or "schema", allowFunction)
end

-- Pages -----------------------------------------------------------------------------------------------------------

-- def: id, parent, order, title, icon, module, desc, build (optional: function returning more controls at
-- the time the page is shown, for content that depends on what is registered then).
function Schema.Page(def)
    assert(type(def) == "table" and type(def.id) == "string" and def.id ~= "", "schema page needs an id")
    assert(not pages[def.id], "schema page registered twice: " .. def.id)
    seq = seq + 1
    def.seq, def.order = seq, def.order or 100
    def.controls = {}
    pages[def.id] = def
    tree, index = nil, nil
    return def
end

function Schema.GetPage(pageId)
    return pages[pageId]
end

-- A page tied to a module is hidden while no module with that id is registered.
function Schema.IsVisible(pageId)
    local page = pages[pageId]
    if not page then
        return false
    end
    if page.module and not (ns.Modules and ns.Modules.Get(page.module)) then
        return false
    end
    return true
end

local function byOrder(a, b)
    if a.order ~= b.order then
        return a.order < b.order
    end
    return a.seq < b.seq
end

-- Ordered tree: top-level pages, each with `children` (an ordered list, possibly empty).
function Schema.Pages()
    if tree then
        return tree
    end
    local roots = {}
    for _, page in pairs(pages) do
        page.children = {}
    end
    for _, page in pairs(pages) do
        local parent = page.parent and pages[page.parent]
        if parent then
            parent.children[#parent.children + 1] = page
        else
            roots[#roots + 1] = page
        end
    end
    table.sort(roots, byOrder)
    for _, page in pairs(pages) do
        table.sort(page.children, byOrder)
    end
    tree = roots
    return tree
end

-- Page followed by its ancestors, root first.
function Schema.Crumb(pageId)
    local list, guard = {}, 0
    local page = pages[pageId]
    while page and guard < 8 do
        table.insert(list, 1, page)
        page = page.parent and pages[page.parent]
        guard = guard + 1
    end
    return list
end

function Schema.Add(pageId, controls)
    local page = pages[pageId]
    assert(page, "schema page unknown: " .. tostring(pageId))
    for i = 1, #controls do
        local ctl = controls[i]
        validate(ctl, pageId, false)
        ctl.page = pageId
        if ctl.type == "header" then
            page.lastHeader = ctl.label
        end
        ctl.section = page.lastHeader
        -- a repeated row (noSearch) is never the row a path belongs to
        if ctl.path and not ctl.noSearch and not byPath[ctl.path] then
            byPath[ctl.path] = { pageId = pageId, control = ctl }
        end
        if ctl.like then
            page.hasLike = true
        end
        page.controls[#page.controls + 1] = ctl
    end
    index = nil
end

-- A row that repeats a setting of another page: `path` is that setting, `noSearch = true` keeps it out of the search, of the
-- list of changes and of Schema.Find, `like = path` takes what the own row of the setting says (the values of a choice, the
-- locks protected and reload, own get and set) when the rows of the page are asked for, so that both rows react alike. The own
-- row may be registered after this one, hence nothing is copied before the first request.
local LIKE = { "values", "protected", "reload", "get", "set", "reset", "isDefault" }

local function adopt(ctl)
    if not ctl.like or ctl.liked then
        return
    end
    local _, own = Schema.Find(ctl.like)
    if own then
        ctl.liked = true
        for i = 1, #LIKE do
            if ctl[LIKE[i]] == nil then
                ctl[LIKE[i]] = own[LIKE[i]]
            end
        end
    end
end

-- Preview strip of a page (Config/WindowPreview.lua). spec = { height = 56..200, build(stage), update(stage, state),
-- states = { { key, label }, ... }, parts(stage) -> { { frame, path }, ... }, release(stage) }. The window calls build once
-- (out of combat) and update whenever the page is shown or a setting changes; a failing call hides the strip.
local PREVIEW_MIN, PREVIEW_MAX = 56, 200
local previews = {}

function Schema.Preview(pageId, spec)
    assert(pages[pageId], "preview for an unknown page: " .. tostring(pageId))
    assert(type(spec) == "table" and type(spec.height) == "number", "preview needs a height: " .. pageId)
    assert(type(spec.build) == "function" and type(spec.update) == "function", "preview needs build and update: " .. pageId)
    assert(spec.parts == nil or type(spec.parts) == "function", "preview parts must be a function: " .. pageId)
    assert(spec.release == nil or type(spec.release) == "function", "preview release must be a function: " .. pageId)
    for i = 1, #(spec.states or {}) do
        local state = spec.states[i]
        assert(type(state) == "table" and type(state[1]) == "string" and type(state[2]) == "string",
            "preview state needs a key and a label: " .. pageId)
    end
    spec.height = math.max(PREVIEW_MIN, math.min(PREVIEW_MAX, spec.height))
    previews[pageId] = spec
end

function Schema.GetPreview(pageId)
    return previews[pageId]
end

-- The controls of a page in order. Treat the list as read-only.
function Schema.Controls(pageId)
    local page = pages[pageId]
    if not page then
        return {}
    end
    if page.hasLike then
        for i = 1, #page.controls do
            adopt(page.controls[i])
        end
    end
    if not page.build then
        return page.controls
    end
    local out = {}
    for i = 1, #page.controls do
        out[i] = page.controls[i]
    end
    local extra = page.build() or {}
    local section
    for i = 1, #extra do
        local ctl = extra[i]
        validate(ctl, pageId, true)
        ctl.page = pageId
        if ctl.type == "header" then
            section = ctl.label
        end
        ctl.section = ctl.section or section
        out[#out + 1] = ctl
    end
    return out
end

function Schema.Find(path)
    local entry = byPath[path]
    if entry then
        return entry.pageId, entry.control
    end
end

function Schema.Bounds(path)
    local entry = byPath[path]
    if entry and entry.control.type == "slider" then
        return entry.control.min, entry.control.max
    end
end

-- Reset and modified state ---------------------------------------------------------------------------------------

function Schema.ResetPage(pageId)
    local list = Schema.Controls(pageId)
    for i = 1, #list do
        local ctl = list[i]
        if ctl.noSearch then
            -- a row that repeats a setting of another page: the reset of this page leaves it alone
        elseif ctl.reset then
            ctl.reset()
        elseif ctl.path then
            DB.Reset(ctl.path)
        end
    end
end

function Schema.PageModified(pageId)
    local list = Schema.Controls(pageId)
    for i = 1, #list do
        local ctl = list[i]
        if ctl.path and not ctl.noSearch and not DB.IsDefault(ctl.path) then
            return true
        end
    end
    return false
end

-- Search ------------------------------------------------------------------------------------------------------------

local TRANSCRIBE = {
    ["\195\164"] = "ae", ["\195\182"] = "oe", ["\195\188"] = "ue",
    ["\195\132"] = "ae", ["\195\150"] = "oe", ["\195\156"] = "ue", ["\195\159"] = "ss",
}

-- Lower case and umlaut-free, so "Größe", "groesse" and "GROSSE"-style variants meet.
local function normalize(text)
    if type(text) ~= "string" then
        return ""
    end
    text = string.gsub(text, "\195[\132\150\156\159\164\182\188]", TRANSCRIBE)
    return string.lower(text)
end
Schema.Normalize = normalize

local function plain(value)
    if type(value) == "function" then
        local ok, result = pcall(value)
        value = ok and result or ""
    end
    return normalize(value)
end

local function buildIndex()
    local list = {}
    local roots = Schema.Pages()
    local function walk(page)
        for i = 1, #page.controls do
            local ctl = page.controls[i]
            if ctl.type ~= "header" and ctl.type ~= "text" and not ctl.noSearch then
                list[#list + 1] = { pageId = page.id, control = ctl, label = plain(ctl.label), desc = plain(ctl.desc),
                    page = plain(page.title), section = plain(ctl.section), seq = #list }
            end
        end
        for i = 1, #page.children do
            walk(page.children[i])
        end
    end
    for i = 1, #roots do
        walk(roots[i])
    end
    return list
end

local function score(entry, terms)
    local total = 0
    for i = 1, #terms do
        local term = terms[i]
        local at = string.find(entry.label, term, 1, true)
        if at then
            total = total + (at == 1 and 120 or (string.sub(entry.label, at - 1, at - 1) == " " and 100 or 80))
        elseif string.find(entry.desc, term, 1, true) then
            total = total + 30
        elseif string.find(entry.page, term, 1, true) then
            total = total + 20
        elseif string.find(entry.section, term, 1, true) then
            total = total + 10
        else
            return nil
        end
    end
    return total
end

-- fn() returns more entries in the shape of the index (pageId, control, label, desc, page, section, seq, shownSection),
-- collected by the caller on first use; the pages that are built in code (Search.lua) come in this way.
local extraSource
function Schema.SetExtraIndex(fn)
    extraSource = fn
end

local function hiddenControl(ctl)
    if type(ctl.hidden) ~= "function" then
        return false
    end
    local ok, result = pcall(ctl.hidden)
    return ok and result == true
end

-- The settings with a path whose value differs from the default (the test of the reset symbol of a row), in the order of
-- the pages: { { pageId, control, section }, ... }. A setting that is hidden by its own rule is left out, a path is listed once.
function Schema.Modified()
    local out, seen = {}, {}
    local function walk(page)
        if Schema.IsVisible(page.id) then
            local list = Schema.Controls(page.id)
            for i = 1, #list do
                local ctl = list[i]
                if ctl.path and ctl.type ~= "header" and ctl.type ~= "text" and not seen[ctl.path] and not ctl.noSearch
                    and not hiddenControl(ctl) and ns.Controls.IsModified(ctl) then
                    seen[ctl.path] = true
                    out[#out + 1] = { pageId = page.id, control = ctl, section = ctl.section }
                end
            end
        end
        for i = 1, #page.children do
            walk(page.children[i])
        end
    end
    local roots = Schema.Pages()
    for i = 1, #roots do
        walk(roots[i])
    end
    return out
end

-- Returns { { pageId, control, score }, ... }, best first, at most 40.
function Schema.Search(text)
    local terms = {}
    for term in string.gmatch(normalize(text), "%S+") do
        terms[#terms + 1] = term
    end
    local results = {}
    if #terms == 0 then
        return results
    end
    index = index or buildIndex()
    local extra = extraSource and extraSource()
    for pass = 1, 2 do
        local list = pass == 1 and index or extra
        for i = 1, #(list or {}) do
            local entry = list[i]
            if Schema.IsVisible(entry.pageId) and not hiddenControl(entry.control) then
                local value = score(entry, terms)
                if value then
                    results[#results + 1] = { pageId = entry.pageId, control = entry.control, score = value,
                        seq = entry.seq, section = entry.shownSection }
                end
            end
        end
    end
    table.sort(results, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        return a.seq < b.seq
    end)
    for i = #results, MAX_RESULTS + 1, -1 do
        results[i] = nil
    end
    return results
end
