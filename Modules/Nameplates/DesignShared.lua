local ADDON, ns = ...

local L, Config, Controls, NP = ns.L, ns.Config, ns.Controls, ns.NP
local Kit = Config.Kit

-- What the pages of designs and rules share: the names of designs, the list of designs for a select, the words for the problems
-- of the book helpers, and a settings row for any control kind of the schema pages. Loaded before the pages that use them.

local LEGACY = L("Meine Plakette", "My plate")
local GONE = L("Gelöschtes Design", "Deleted design")
local EDITED = L("%s (angepasst)", "%s (edited)")

-- Names -----------------------------------------------------------------------------------------------------------------------

local function templateName(id)
    local list = NP.Templates and NP.Templates.List() or {}
    for i = 1, #list do
        if list[i].id == id then
            return list[i].name
        end
    end
end

-- The name of a stored design; a name that is no text is the id.
local function labelOf(design, id)
    local name = type(design) == "table" and design.name
    if type(name) == "string" and name ~= "" then
        return name
    end
    return id
end

-- The own designs of a book, sorted by name: { { id, name } ... }. Nothing for a book of a newer version (it is only shown) and
-- nothing that is not a design under a text id.
function NP.OwnDesigns(book)
    local list = {}
    if NP.BookNewer(book) or type(book.designs) ~= "table" then
        return list
    end
    for id, design in pairs(book.designs) do
        if type(id) == "string" and type(design) == "table" then
            list[#list + 1] = { id = id, name = labelOf(design, id) }
        end
    end
    table.sort(list, function(a, b)
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.id < b.id
    end)
    return list
end

-- What the player calls a design: legacy, a template or an own design; a design that is gone has a plain name too.
function NP.DesignName(id, book)
    book = book or NP.Book()
    if id == "legacy" then
        id = NP.DEFAULT_DESIGN -- "nothing chosen" is the default design for the player
        if id == "legacy" then
            return LEGACY
        end
    end
    local designs = type(book.designs) == "table" and not NP.BookNewer(book) and book.designs or {}
    local design = type(id) == "string" and designs[id] or nil
    if type(design) == "table" then
        return labelOf(design, id)
    end
    local name = templateName(id)
    if name and NP.TemplateEdited(id, book) then
        return string.format(EDITED, name)
    end
    return name or GONE
end

-- The values of a select that chooses a design: your settings, every template, every own design (sorted by name); `off` adds a
-- first entry "Off" with the value "". `current` is added as "Deleted design" when it is none of them, so the select never
-- shows a bare id.
function NP.DesignChoices(opts)
    opts = opts or {}
    local book = NP.Book()
    local values = {}
    if opts.off then
        values[#values + 1] = { "", L("Aus", "Off") }
    end
    -- "legacy" is never offered to a player; only the old-look state of the test harness (NP.DEFAULT_DESIGN == "legacy") lists it
    if NP.DEFAULT_DESIGN == "legacy" and not opts.noLegacy then
        values[#values + 1] = { "legacy", LEGACY }
    end
    local list = NP.Templates and NP.Templates.List() or {}
    for i = 1, #list do
        values[#values + 1] = { list[i].id, NP.DesignName(list[i].id, book), list[i].note }
    end
    local own = NP.OwnDesigns(book)
    for i = 1, #own do
        values[#values + 1] = { own[i].id, own[i].name }
    end
    local current = opts.current
    if current == "legacy" then
        current = NP.DEFAULT_DESIGN -- "nothing chosen" is the default design for the player
    end
    if current and current ~= "" then
        local found = false
        for i = 1, #values do
            if values[i][1] == current then
                found = true
            end
        end
        if not found then
            values[#values + 1] = { current, GONE }
        end
    end
    return values
end

-- Words for the problems of the book helpers that concern designs. For "name" the text that was refused tells which of the two it
-- is: nothing left after cleaning (empty), or too long (the limit counts bytes).
function NP.DesignProblemText(key, name)
    if key == "name" then
        if type(name) == "string" and NP.StripName(name) == "" then
            return L("Gib einen Namen ein.", "Enter a name.")
        end
        return L("Der Name ist zu lang.", "The name is too long.")
    elseif key == "full" then
        return L("Ein Profil hält höchstens 40 eigene Designs.", "A profile holds at most 40 own designs.")
    elseif key == "book" then
        return L("Dieses Profil stammt aus einer neueren Version und lässt sich hier nicht ändern.",
            "This profile comes from a newer version and cannot be changed here.")
    elseif key == "design" or key == "template" then
        return L("Dieses Design gibt es nicht mehr.", "This design no longer exists.")
    end
    return L("Das Design konnte nicht gespeichert werden.", "The design could not be saved.")
end

-- A sentence for the pages: rules rest while a manual choice is set (and usable).
function NP.RulesRestText()
    return L("Regeln wirken nicht, solange „Immer dieses Design“ gesetzt ist.",
        "Rules have no effect while \"Always this design\" is set.")
end

function NP.OverrideActive()
    local book = NP.Book()
    local id = book.manualOverride
    return type(id) == "string" and NP.DesignUsable(book, id)
end

-- A settings row for one control kind of the schema pages (select, toggle, input, slider), the way Kit.Setting holds a select
-- or a switch: the same row, only that the kind and every field of the definition are given by the caller.
local FieldRow = {}
FieldRow.__index = FieldRow

function FieldRow:Set(kind, def)
    if self.control and self.kind ~= kind then
        self.control:Release()
        self.control = nil
    end
    if not self.control then
        self.control, self.kind = Controls.Acquire(kind, self.frame), kind
        self.control.frame:SetAllPoints(self.frame)
    end
    local c = self.control
    c.frame:Show()
    def.type = kind
    c:Bind(def)
    self.frame.zuiFlat = c.height
end

function NP.FieldRow(parent)
    local r = setmetatable({}, FieldRow)
    r.frame = CreateFrame("Frame", nil, parent)
    r.frame.zuiFlat = Kit.ROW_H
    return r
end

-- A write of the book that a page makes itself: the page does not repaint from the message of the write (its listener looks at
-- S.quiet), the action repaints once when it is done.
function NP.Quiet(S, fn, ...)
    S.quiet = (S.quiet or 0) + 1
    local ok, a, b = pcall(fn, ...)
    S.quiet = S.quiet - 1
    if not ok then
        error(a, 0)
    end
    return a, b
end

-- A search entry for a row or header of a Kit page (Config/Search.lua): the entry names a setting and the page scrolls to it.
function NP.SearchItem(label, desc, frameOf, controlOf)
    local c = setmetatable({ Flash = function()
        local control = controlOf and controlOf()
        if control then
            control:Flash()
        end
    end }, { __index = function(_, key)
        if key == "frame" then
            return frameOf()
        end
    end })
    return { def = { label = label, desc = desc }, c = c }
end
