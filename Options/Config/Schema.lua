local ADDON, ns = ...

local DB, L = ns.DB, ns.L

-- Settings schema (ARCHITECTURE section 8). Pages and controls are plain data; the window, the search and the
-- per-page reset all work on it.
local Schema = {}
ns.Schema = Schema

local pages, byPath, seq = {}, {}, 0
local tree, index, tabCache

-- Sidebar groups in their fixed order. "start" is internal: its pages stand first, without a heading.
local GROUP_ORDER = { "start", "setup", "combat", "interface", "system" }
local GROUP_KNOWN = {}
for i = 1, #GROUP_ORDER do
    GROUP_KNOWN[GROUP_ORDER[i]] = true
end

local MAX_RESULTS = 40

local CONTROL_TYPES = { header = true, text = true, toggle = true, slider = true, select = true, color = true,
    input = true, lines = true, action = true, links = true }
local PATH_TYPES = { toggle = true, slider = true, select = true, color = true, input = true, lines = true }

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
    -- wide = full width; menu = fine setting of the main row before it (in its menu); swatch = colour field of that row (type color only)
    for _, flag in ipairs({ "wide", "menu", "swatch" }) do
        if ctl[flag] ~= nil and type(ctl[flag]) ~= "boolean" then
            error(where .. ": " .. tostring(ctl.label or kind) .. " " .. flag .. " must be a boolean", 3)
        end
    end
    if ctl.swatch and kind ~= "color" then
        error(where .. ": " .. tostring(ctl.label or kind) .. " swatch is only for type color", 3)
    end
    if (ctl.menu or ctl.swatch) and (kind == "header" or ctl.menu and ctl.swatch) then
        error(where .. ": " .. tostring(ctl.label or kind) .. " menu and swatch do not fit here", 3)
    end
    if kind == "header" then
        if not present(ctl.label, allowFunction) then
            error(where .. ": header without label", 3)
        end
        -- sec = name of the section (unique on the page, for Config.OpenSection), open = true: the folded rows (`more`) of its card
        -- start open (the player can fold them again; never stored)
        if ctl.sec ~= nil and (type(ctl.sec) ~= "string" or ctl.sec == "") then
            error(where .. ": header " .. tostring(ctl.label) .. " sec must be a string", 3)
        end
        if ctl.open ~= nil and type(ctl.open) ~= "boolean" then
            error(where .. ": header " .. tostring(ctl.label) .. " open must be a boolean", 3)
        end
        return
    end
    -- links = a row of link chips: { type = "links", label = optional text, items = { { label, page, path }, ... } }. A chip opens
    -- the page; with a path it jumps to that row (its card opens). The row has no setting and no search entry.
    if kind == "links" then
        if type(ctl.items) ~= "table" or #ctl.items == 0 then
            error(where .. ": links without items", 3)
        end
        for i = 1, #ctl.items do
            local item = ctl.items[i]
            if type(item) ~= "table" or not present(item.label, allowFunction) or type(item.page) ~= "string" or item.page == ""
                or (item.path ~= nil and type(item.path) ~= "string") then
                error(where .. ": links item " .. i .. " needs a label and a page (and an optional path)", 3)
            end
        end
        if ctl.label ~= nil and not present(ctl.label, allowFunction) then
            error(where .. ": links label must be text", 3)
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
    -- noCopy = true: "Copy to others" (Config/WindowCopy.lua) leaves the row out (a name that belongs to one element)
    if ctl.noCopy ~= nil and type(ctl.noCopy) ~= "boolean" then
        error(where .. ": " .. kind .. " " .. name .. " noCopy must be a boolean", 3)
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

local MAX_SWATCHES = 3

-- Links a menu / swatch row to the main row before it in its section (a main row = any row without menu/swatch except a header).
-- state.main is the last main row of the section; a header clears it.
local function linkRow(state, ctl, where)
    if ctl.type == "header" then
        state.main = nil
    elseif ctl.menu or ctl.swatch then
        local main = state.main
        if not main then
            error(where .. ": " .. tostring(ctl.label) .. " has no main row before it in its section", 3)
        end
        ctl.main = main
        local key = ctl.swatch and "swatchRows" or "menuRows"
        local list = main[key] or {}
        if ctl.swatch and #list >= MAX_SWATCHES then
            error(where .. ": " .. tostring(main.label) .. " has more than " .. MAX_SWATCHES .. " swatches", 3)
        end
        list[#list + 1] = ctl
        main[key] = list
    else
        state.main = ctl
    end
end

-- The main row of a row (the row itself when it is one).
function Schema.MainOf(ctl)
    return ctl and ctl.main or ctl
end

Schema.Validate = function(ctl, where, allowFunction)
    validate(ctl, where or "schema", allowFunction)
end

-- Pages -----------------------------------------------------------------------------------------------------------

-- def: id, parent, order, group, title, icon, module, desc, build (optional: function returning more controls at
-- the time the page is shown, for content that depends on what is registered then). copyGroup + copyBase (both or none):
-- the sub page is one of several alike elements; its settings can be copied to the others of the group ("Copy to others").
-- copyBase is the path prefix of the element's settings, with the dot at the end.
-- Main page, how the window opens it: `elements` = key of the tab whose pages are the elements of the module (player, target, bar 1 ...),
-- `false` = none; without it the main page of a module whose first tab is "_root" takes its first other tab with at least three pages.
-- The elements stand in the row under the header together with the other tabs ("_root" last), and a click on the main page in the
-- sidebar opens the first element (Schema.Entry). `landing` = id of a page of the main page that this click opens instead.
function Schema.Page(def)
    assert(type(def) == "table" and type(def.id) == "string" and def.id ~= "", "schema page needs an id")
    assert((def.copyGroup == nil) == (def.copyBase == nil), "schema page " .. def.id .. ": copyGroup and copyBase go together")
    assert(def.copyGroup == nil or (type(def.copyGroup) == "string" and def.copyGroup ~= ""
        and type(def.copyBase) == "string" and string.sub(def.copyBase, -1) == "."),
        "schema page " .. def.id .. ": copyGroup is a string, copyBase a path prefix ending with a dot")
    assert(def.elements == nil or def.elements == false or (type(def.elements) == "string" and def.elements ~= ""),
        "schema page " .. def.id .. ": elements is a tab key or false")
    assert(def.landing == nil or (type(def.landing) == "string" and def.landing ~= ""),
        "schema page " .. def.id .. ": landing is a page id")
    assert(not pages[def.id], "schema page registered twice: " .. def.id)
    assert(def.group == nil or GROUP_KNOWN[def.group], "schema page " .. def.id .. ": unknown group " .. tostring(def.group))
    seq = seq + 1
    def.seq, def.order = seq, def.order or 100
    def.controls = {}
    pages[def.id] = def
    tree, index, tabCache = nil, nil, nil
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

-- True while the main page of this page belongs to a module that is switched off in the profile (the switch decides, not
-- the activation). Pages without a module are never off.
function Schema.ModuleOff(pageId)
    local page = pages[Schema.Root(pageId) or pageId]
    local id = page and page.module
    return id ~= nil and ns.Modules and ns.Modules.Get(id) ~= nil and DB.Get("modules." .. id .. ".enabled") ~= true or false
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

-- Sidebar group of a page (a sub page: the group of its main page): its own `group`, else the group of its module, else "setup".
function Schema.GroupOf(pageId)
    local page = pages[Schema.Root(pageId) or pageId]
    if not page then
        return nil
    end
    if page.group then
        return page.group
    end
    local module = page.module and ns.Modules and ns.Modules.Get(page.module)
    return module and module.group or "setup"
end

-- { { id, pages = { page, ... } }, ... } for the sidebar: groups in fixed order, the visible main pages of each by order,
-- empty groups left out (not cached: a module registered later makes its page visible). A page whose module group is unknown stands in "setup" (CheckGroups reports it).
function Schema.Groups()
    local by = {}
    local roots = Schema.Pages()
    for i = 1, #roots do
        local root = roots[i]
        if Schema.IsVisible(root.id) then
            local id = Schema.GroupOf(root.id)
            if not GROUP_KNOWN[id] then
                id = "setup"
            end
            by[id] = by[id] or {}
            by[id][#by[id] + 1] = root
        end
    end
    local out = {}
    for i = 1, #GROUP_ORDER do
        local list = by[GROUP_ORDER[i]]
        if list then
            table.sort(list, byOrder)
            out[#out + 1] = { id = GROUP_ORDER[i], pages = list }
        end
    end
    return out
end

-- Problems of the groups: two main pages of one group with the same order, a main page whose module group is unknown.
function Schema.CheckGroups()
    local problems = {}
    local seen = {}
    local roots = Schema.Pages()
    for i = 1, #roots do
        local root = roots[i]
        local id = Schema.GroupOf(root.id)
        if not GROUP_KNOWN[id] then
            problems[#problems + 1] = root.id .. ": unknown group " .. tostring(id)
        else
            local key = id .. ":" .. root.order
            if seen[key] then
                problems[#problems + 1] = root.id .. ": same order " .. root.order .. " as " .. seen[key] .. " in group " .. id
            else
                seen[key] = root.id
            end
        end
    end
    table.sort(problems)
    return problems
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

-- Tabs of a main page ---------------------------------------------------------------------------------------------------
-- Main page: tabs = { { key, title, short }, ... } (short: optional shorter label for the chip row of the elements; order of the tabs; key "_root" is the main page itself). Sub page: tab = key of
-- one of those tabs (pages with the same key share a tab, in page order), none = a tab of its own with its title.

local MAX_TABS = 6

function Schema.Root(pageId)
    local page, guard = pages[pageId], 0
    while page and page.parent and pages[page.parent] and guard < 8 do
        page = pages[page.parent]
        guard = guard + 1
    end
    return page and page.id
end

-- A main page counts as a tab of its own when it has controls, builds some, is a custom page, or lists "_root" itself.
local function hasOwnContent(root)
    if #root.controls > 0 or root.build then
        return true
    end
    local custom = ns.Config and ns.Config.custom
    if custom and custom[root.id] then
        return true
    end
    for i = 1, #(root.tabs or {}) do
        if root.tabs[i][1] == "_root" then
            return true
        end
    end
    return false
end

local function buildTabs(root)
    local list, byKey = {}, {}
    if #root.children == 0 then
        return list
    end
    local function tabFor(key, title)
        local tab = byKey[key]
        if not tab then
            tab = { key = key, title = title, pages = {} }
            byKey[key] = tab
            list[#list + 1] = tab
        end
        return tab
    end
    local declared = {}
    for i = 1, #(root.tabs or {}) do
        declared[root.tabs[i][1]] = root.tabs[i][2]
    end
    -- declared tabs first, in their order; one without pages is dropped below (except the main page)
    for i = 1, #(root.tabs or {}) do
        local key = root.tabs[i][1]
        if key ~= "_root" or hasOwnContent(root) then
            tabFor(key, root.tabs[i][2]).short = root.tabs[i][3]
        end
    end
    if not byKey._root and hasOwnContent(root) then
        local tab = { key = "_root", title = L("Allgemein", "General"), pages = {} }
        byKey._root = tab
        table.insert(list, 1, tab)
    end
    for i = 1, #root.children do
        local child = root.children[i]
        local key = child.tab or child.id
        local tab = byKey[key]
        if not tab and child.tab then
            tab = tabFor(key, declared[key] or child.title)
        elseif not tab then
            tab = tabFor(key, child.title)
        end
        tab.pages[#tab.pages + 1] = child.id
    end
    local out = {}
    for i = 1, #list do
        if #list[i].pages > 0 or list[i].key == "_root" then
            out[#out + 1] = list[i]
        end
    end
    return out
end

local function tabsOf(rootId)
    Schema.Pages()
    tabCache = tabCache or {}
    local cached = tabCache[rootId]
    if not cached then
        local root = pages[rootId]
        cached = root and buildTabs(root) or {}
        tabCache[rootId] = cached
    end
    return cached
end

-- Forgets the tabs (a custom page registered later changes whether the main page has content of its own).
function Schema.ResetTabs()
    tabCache = nil
end

-- { { key, title, pages = { pageId, ... } }, ... }; for a sub page id the tabs of its main page. Treat as read-only.
function Schema.Tabs(rootId)
    local root = Schema.Root(rootId)
    return root and tabsOf(root) or {}
end

-- Index of the tab of a page and the index of the page in it; the main page itself is the first page of "_root".
function Schema.TabOf(pageId)
    local rootId = Schema.Root(pageId)
    if not rootId then
        return nil
    end
    local list = tabsOf(rootId)
    for i = 1, #list do
        if rootId == pageId then
            if list[i].key == "_root" then
                return i, 1
            end
        else
            for j = 1, #list[i].pages do
                if list[i].pages[j] == pageId then
                    return i, j
                end
            end
        end
    end
end

-- The element tab of a main page (see Schema.Page): the tab and its index, or nil. Needs the pages of the tab to be at least
-- three (automatic) or declared with `elements`.
local ELEMENT_MIN = 3

function Schema.ElementTab(pageId)
    local rootId = Schema.Root(pageId)
    local root = rootId and pages[rootId]
    if not root or root.elements == false then
        return nil
    end
    local list = tabsOf(rootId)
    if type(root.elements) == "string" then
        for i = 1, #list do
            if list[i].key == root.elements and list[i].key ~= "_root" then
                return list[i], i
            end
        end
        return nil
    end
    if not root.module or not list[1] or list[1].key ~= "_root" then
        return nil
    end
    for i = 2, #list do
        if #list[i].pages >= ELEMENT_MIN then
            return list[i], i
        end
    end
end

local function firstVisible(ids)
    for i = 1, #ids do
        if Schema.IsVisible(ids[i]) then
            return ids[i]
        end
    end
end

-- The page a click on a main page opens: the main page itself, or the first visible page of its first tab when the main
-- page has no content of its own (no "_root" tab). `exact` = the page itself (a tab, a pill and a chip name the page they mean).
function Schema.Landing(pageId, exact)
    local page = pages[pageId]
    if exact or not page or page.parent then
        return pageId
    end
    local first = tabsOf(pageId)[1]
    if first and first.key ~= "_root" then
        return firstVisible(first.pages) or pageId
    end
    return pageId
end

-- Where the sidebar takes a player who clicks a main page for the first time: its `landing` page, else the first element of its
-- element tab (the first player frame, bar 1, the player cast bar), else Schema.Landing. The main page stays one chip of the
-- row ("General"); a code link to the main page (Config.Select, Config.Open) still shows the main page itself.
function Schema.Entry(pageId)
    local page = pages[pageId]
    if not page or page.parent then
        return pageId
    end
    if page.landing and pages[page.landing] and Schema.Root(page.landing) == pageId and Schema.IsVisible(page.landing) then
        return page.landing
    end
    local landing = Schema.Landing(pageId)
    if landing ~= pageId then
        return landing
    end
    local tab = Schema.ElementTab(pageId)
    return tab and firstVisible(tab.pages) or pageId
end

-- Problems of the tab model over all pages: a sub page with a tab key its main page does not list, more than 6 tabs.
function Schema.CheckTabs()
    local problems = {}
    Schema.Pages()
    for id, page in pairs(pages) do
        if page.parent and pages[page.parent] and page.tab then
            local known = false
            local root = pages[Schema.Root(id)]
            for i = 1, #(root.tabs or {}) do
                if root.tabs[i][1] == page.tab then
                    known = true
                end
            end
            if not known then
                problems[#problems + 1] = id .. ": unknown tab " .. tostring(page.tab)
            end
        end
    end
    for _, root in ipairs(Schema.Pages()) do
        local count = #tabsOf(root.id)
        if count > MAX_TABS then
            problems[#problems + 1] = root.id .. ": " .. count .. " tabs (max " .. MAX_TABS .. ")"
        end
    end
    table.sort(problems)
    return problems
end

function Schema.Add(pageId, controls)
    local page = pages[pageId]
    assert(page, "schema page unknown: " .. tostring(pageId))
    for i = 1, #controls do
        local ctl = controls[i]
        validate(ctl, pageId, false)
        page.linkState = page.linkState or {}
        linkRow(page.linkState, ctl, pageId)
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

-- A row that points to the page that holds a setting: the label, the button "Open" and nothing else (no second control for the
-- setting). `target` is the page: a search result for the row opens it directly. `more` puts the row among the more options.
function Schema.LinkRow(label, pageId, more)
    return { type = "action", button = L("Öffnen", "Open"), label = label, more = more, target = pageId,
        run = function()
            ns.Config.Select(pageId)
        end }
end

-- Copying settings between alike elements -------------------------------------------------------------------------------
-- The other visible pages of the same main page and the same copyGroup, in the order of the tree; empty without a copyGroup.
function Schema.CopySiblings(pageId)
    local page = pages[pageId]
    local out = {}
    if not page or not page.copyGroup then
        return out
    end
    local rootId = Schema.Root(pageId)
    local function walk(list)
        for i = 1, #list do
            local child = list[i]
            if child.id ~= pageId and child.copyGroup == page.copyGroup and Schema.IsVisible(child.id) then
                out[#out + 1] = child.id
            end
            walk(child.children)
        end
    end
    Schema.Pages()
    walk(pages[rootId].children)
    return out
end

local COPY_TYPES = { toggle = true, slider = true, select = true, color = true, input = true, lines = true }

-- { { from = control, to = control }, ... }: the rows of the page `fromId` that have a counterpart on `toId` (the same path
-- below copyBase, the same type). Not copied: the switch "Show" of the element (<copyBase>enabled), rows with an own get/set/
-- reset/isDefault, repeated rows (noSearch) and rows with noCopy.
function Schema.CopyPairs(fromId, toId)
    local from, to = pages[fromId], pages[toId]
    local out = {}
    if not from or not to or not from.copyBase or not to.copyBase then
        return out
    end
    local list = Schema.Controls(fromId)
    local fromBase, toBase = from.copyBase, to.copyBase
    for i = 1, #list do
        local ctl = list[i]
        local path = ctl.path
        if path and COPY_TYPES[ctl.type] and not ctl.noSearch and not ctl.noCopy and not ctl.get and not ctl.set
            and not ctl.reset and not ctl.isDefault and string.sub(path, 1, #fromBase) == fromBase then
            local rest = string.sub(path, #fromBase + 1)
            if rest ~= "enabled" then
                local otherPage, other = Schema.Find(toBase .. rest)
                if otherPage == toId and other.type == ctl.type then
                    out[#out + 1] = { from = ctl, to = other }
                end
            end
        end
    end
    return out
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
-- states = { { key, label }, ... }, firstState (true: the first state is the normal look, shown as chosen, and a click on the
-- chosen chip does not switch it off; update gets nil for it), parts(stage) -> { { frame, path }, ... }, release(stage) }.
-- The window calls build once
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
    local linkState = {}
    for i = 1, #extra do
        local ctl = extra[i]
        validate(ctl, pageId, true)
        linkRow(linkState, ctl, pageId)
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

-- Lower case and umlaut-free (the core helper, shared with the bag search).
local normalize = ns.Names.Fold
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
            if ctl.type ~= "header" and ctl.type ~= "text" and ctl.type ~= "links" and not ctl.noSearch then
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
    local out, seen, seenModule = {}, {}, {}
    local function walk(page)
        if Schema.IsVisible(page.id) then
            -- a module switch that differs from the module's default belongs to the main page of the module
            local mod = page.module and not seenModule[page.module] and ns.Modules and ns.Modules.Get(page.module)
            if mod and ns.Config and ns.Config.ModuleDef then
                local ctl = ns.Config.ModuleDef(mod)
                if ns.Controls.IsModified(ctl) then
                    seenModule[page.module] = true
                    out[#out + 1] = { pageId = Schema.Root(page.id) or page.id, control = ctl, section = L("Modulschalter", "Module switch") }
                end
            end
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
            -- a page entry (the title of a main page) stays findable while its module is off; its settings do not
            if Schema.IsVisible(entry.pageId) and not hiddenControl(entry.control)
                and (entry.control.type == "page" and entry.root or not Schema.ModuleOff(entry.pageId)) then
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
