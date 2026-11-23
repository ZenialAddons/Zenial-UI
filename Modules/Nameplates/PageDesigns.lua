local ADDON, ns = ...

local L, Config, Controls, Schema, NP = ns.L, ns.Config, ns.Controls, ns.Schema, ns.NP
local Kit = Config.Kit

-- The settings page "Designs" below the nameplates page: which design the plates use when no rule matches, a design that
-- replaces all rules, the templates (copy one to get an own design) and the own designs (rename, copy, delete). Every change
-- is one write of the design book (NP.SetFallback and the others in DesignBook.lua). The page also holds what the page of the
-- rules uses too: the names of designs, the list of designs for a select and a settings row for any control kind of the
-- schema pages.

Schema.Page({ id = "nameplates.designs", parent = "nameplates", order = 10, icon = "nameplate", module = "nameplates",
    title = L("Designs", "Designs"),
    desc = L("Welches Design die Plaketten zeigen, Vorlagen und eigene Designs.",
        "Which design the plates show, templates and own designs.") })

local LEGACY = L("Deine Einstellungen", "Your settings")
local GONE = L("Gelöschtes Design", "Deleted design")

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
        return LEGACY
    end
    local designs = type(book.designs) == "table" and not NP.BookNewer(book) and book.designs or {}
    local design = type(id) == "string" and designs[id] or nil
    if type(design) == "table" then
        return labelOf(design, id)
    end
    return templateName(id) or GONE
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
    if not opts.noLegacy then
        values[#values + 1] = { "legacy", LEGACY }
    end
    local list = NP.Templates and NP.Templates.List() or {}
    for i = 1, #list do
        values[#values + 1] = { list[i].id, list[i].name, list[i].note }
    end
    local own = NP.OwnDesigns(book)
    for i = 1, #own do
        values[#values + 1] = { own[i].id, own[i].name }
    end
    local current = opts.current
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

-- Words for the problems of a design import (ReadDesign, PutDesign): one short sentence. `detail` is the error list of the layout
-- engine for "broken"; only its first entry is told, in words, never what the text itself holds.
local BROKEN = {
    range = L("ein Wert liegt außerhalb des erlaubten Bereichs", "a value is outside its allowed range"),
    count = L("es gibt zu viele oder doppelte Teile", "there are too many or repeated parts"),
    id = L("ein Teil hat einen ungültigen oder doppelten Namen", "a part has an invalid or repeated name"),
    options = L("eine Einstellung eines Teils ist ungültig", "a setting of a part is invalid"),
    zone = L("ein Teil steht in einem unbekannten Bereich", "a part is in an unknown area"),
    cycle = L("die Anordnung der Teile passt nicht zusammen", "the placement of the parts does not fit together"),
    target = L("die Anordnung der Teile passt nicht zusammen", "the placement of the parts does not fit together"),
    point = L("die Anordnung der Teile passt nicht zusammen", "the placement of the parts does not fit together"),
    self = L("die Anordnung der Teile passt nicht zusammen", "the placement of the parts does not fit together"),
}

function NP.ImportProblemText(key, detail, name)
    if key == "text" then
        return L("Das ist kein Design von ZENIAL UI.", "This is not a ZENIAL UI design.")
    elseif key == "profile" then
        return L("Das ist ein Profil. Importiere es auf der Seite „Profile“.", "This is a profile. Import it on the Profiles page.")
    elseif key == "newer" then
        return L("Dieses Design stammt aus einer neueren Version.", "This design was made by a newer version.")
    elseif key == "kind" then
        return L("Das Design nutzt einen Teil, den diese Version nicht kennt.", "The design uses a part this version does not know.")
    elseif key == "large" then
        return L("Das Design ist zu groß.", "The design is too large.")
    elseif key == "invalid" or key == "broken" then
        local first = type(detail) == "table" and type(detail[1]) == "table" and detail[1].code or nil
        local why = type(first) == "string" and BROKEN[first] or nil
        if why then
            return string.format(L("Das Design ist beschädigt: %s.", "The design is damaged: %s."), why)
        end
        return L("Das Design ist beschädigt.", "The design is damaged.")
    end
    return NP.DesignProblemText(key, name)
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

-- The page -----------------------------------------------------------------------------------------------------------------------

local function rulesUsing(book, id)
    local n = 0
    for _, rule in ipairs(type(book.rules) == "table" and book.rules or {}) do
        if type(rule) == "table" and rule.design == id then
            n = n + 1
        end
    end
    return n
end

local function build(content)
    local S = {}
    local page = Kit.Page("nameplates.designs", content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local tplRows = Kit.Pool(function() return Kit.ListRow(child) end)
    local ownRows = Kit.Pool(function() return Kit.ListRow(child) end)
    local form = Kit.Form(child)
    local fallbackRow = Kit.Setting(child)
    local overrideRow = Kit.Setting(child)
    local exportRow = Kit.Setting(child)
    local exportArea = Kit.TextArea(child, { readOnly = true })
    local importArea = Kit.TextArea(child)
    local targetRow = Kit.Setting(child)
    local nameEdit = Kit.Edit(child, 320, L("Name (leer: aus dem Text)", "Name (empty: from the text)"))
    local importBar = Kit.Bar(child)
    local anchors = {}

    local function refresh()
        page:Refresh()
    end

    local function quiet(fn, ...)
        return NP.Quiet(S, fn, ...)
    end

    local function header(text, key)
        local h = headers:Next()
        h:Set(text)
        page.flow:Row(h.frame, 38)
        if key then
            anchors[key] = h.frame
        end
    end

    local function note(text, color)
        local n = notes:Next()
        local height = n:Set(text, color, page.flow.inner)
        page.flow:Row(n.frame, height + 4)
    end

    local function say(where)
        if S.message and S.message[3] == where then
            note(S.message[1], S.message[2])
        end
    end

    local function closeForm()
        S.mode, S.source, S.formText, S.formError = nil, nil, nil, nil
    end

    local function openForm(mode, source, text)
        S.mode, S.source, S.formText, S.formError, S.message = mode, source, text, nil, nil
        refresh()
    end

    local function submitForm(text)
        local name = NP.Trim(text)
        local ok, key, result
        if S.mode == "template" then
            result, key = quiet(NP.Templates.Duplicate, S.source, name)
            ok = result ~= nil
        elseif S.mode == "copy" then
            result, key = quiet(NP.CopyDesign, S.source, name)
            ok = result ~= nil
        else
            ok, key = quiet(NP.RenameDesign, S.source, name)
        end
        if not ok then
            S.formText, S.formError = text, NP.DesignProblemText(key, text)
            refresh()
            return
        end
        if S.mode == "rename" then
            S.message = { string.format(L("Das Design heißt jetzt „%s“.", "The design is now called \"%s\"."), name), "success",
                "own" }
        else
            S.message = { string.format(L("„%s“ steht jetzt unter Eigene Designs.", "\"%s\" is now under Own designs."), name),
                "success", "own" }
        end
        closeForm()
        refresh()
    end

    -- The form stands in the section its action belongs to: copying a template under "Templates", renaming and copying an own
    -- design under "Own designs".
    local function placeForm(where)
        local at = S.mode == "template" and "templates" or S.mode and "own" or nil
        if at ~= where then
            return
        end
        local title
        if S.mode == "rename" then
            title = string.format(L("„%s“ umbenennen", "Rename \"%s\""), NP.DesignName(S.source))
        else
            title = string.format(L("„%s“ kopieren", "Copy \"%s\""), NP.DesignName(S.source))
        end
        local def = { title = title, placeholder = L("Name des Designs", "Design name"), text = S.formText or "",
            okLabel = S.mode == "rename" and L("Umbenennen", "Rename") or L("Kopieren", "Copy"), error = S.formError,
            onOk = submitForm, onChange = function(text)
                S.formText = text
            end, onCancel = function()
                closeForm()
                refresh()
            end }
        local height = form:Set(def, page.flow.inner)
        form.frame:Show()
        page.flow:Row(form.frame, height)
        page.flow:Gap(10)
    end

    local function pick(write, value, where)
        local ok, key = quiet(write, value)
        if not ok then
            S.message = { NP.DesignProblemText(key), "danger", where }
        else
            S.message = nil
        end
        refresh()
    end

    local function ownButtons(entry)
        return {
            { label = L("Umbenennen", "Rename"), run = function()
                openForm("rename", entry.id, entry.name)
            end },
            { label = L("Kopieren", "Copy"), run = function()
                openForm("copy", entry.id, NP.FitName(entry.name, L(" Kopie", " copy")))
            end },
            { label = L("Löschen", "Delete"), danger = true, confirm = L("Wirklich löschen?", "Really delete?"), run = function()
                local used = rulesUsing(NP.Book(), entry.id)
                local ok, key = quiet(NP.DeleteDesign, entry.id)
                if ok then
                    local text = string.format(L("„%s“ wurde gelöscht.", "\"%s\" was deleted."), entry.name)
                    if used > 0 then
                        text = text .. " " .. L("Regeln mit diesem Design bleiben gespeichert und zeigen „Design fehlt“.",
                            "Rules with this design stay stored and show \"Design missing\".")
                    end
                    S.message = { text, "success", "own" }
                    if S.source == entry.id then
                        closeForm()
                    end
                else
                    S.message = { NP.DesignProblemText(key), "danger", "own" }
                end
                refresh()
            end },
        }
    end

    -- a pending "Really replace?" does not survive a change of what would be replaced or with what
    local function disarm()
        local button = importBar.buttons[1]
        if button then
            Controls.Button.Cancel(button)
        end
    end

    -- the name field follows the pasted text until the player types a name of their own. The length comes first: a text over the
    -- limit is only said to be too large (nothing is read), and a text that did not change is not read again.
    importArea.onChange = function(text)
        if text == S.pasted then
            return
        end
        S.pasted = text
        disarm()
        if #text > NP.MAX_DESIGN_TEXT then
            if not S.pasteLarge then
                S.pasteLarge = true
                S.importMessage = { NP.ImportProblemText("large"), "danger" }
                refresh()
            end
            return
        end
        if S.pasteLarge then
            S.pasteLarge, S.importMessage = false, nil
            refresh()
        end
        if not S.nameTyped then
            local design = NP.Trim(text) ~= "" and NP.ReadDesign(text) or nil
            nameEdit:SetText(design and design.name or "")
        end
    end
    nameEdit.onChange = function(text)
        S.nameTyped = NP.Trim(text) ~= ""
        disarm()
    end

    local function doImport()
        local text = NP.Trim(importArea:GetText())
        if text == "" then
            S.importMessage = { L("Füge zuerst den Text eines Designs ein.", "Paste the text of a design first."), "danger" }
            refresh()
            return
        end
        local opts, name = {}, NP.Trim(nameEdit:GetText())
        if (S.target or "") ~= "" then
            opts.replace = S.target
        elseif name ~= "" then
            opts.name = name
        end
        local result = {}
        quiet(function()
            result.id, result.key, result.detail = NP.ImportDesign(text, opts)
        end)
        if result.id then
            local label = NP.DesignName(result.id)
            if opts.replace then
                S.importMessage = { string.format(L("„%s“ wurde ersetzt.", "\"%s\" was replaced."), label), "success" }
            else
                S.importMessage = { string.format(L("„%s“ steht jetzt unter Eigene Designs.", "\"%s\" is now under Own designs."),
                    label), "success" }
            end
            importArea:SetText("")
            nameEdit:SetText("")
            S.nameTyped, S.target, S.pasted, S.pasteLarge = false, "", nil, false
        else
            S.importMessage = { NP.ImportProblemText(result.key, result.detail, opts.name), "danger" }
        end
        refresh()
    end

    local function exportText(id, book)
        if S.exportFor ~= id or S.exportBook ~= book then
            S.exportFor, S.exportBook = id, book
            local text, key = NP.ExportDesign(id)
            if text then
                S.exportText = text
            elseif key == "large" then
                S.exportText = L("Dieses Design lässt sich nicht als Text ausgeben.", "This design cannot be exported as text.")
            else
                S.exportText = NP.DesignProblemText(key)
            end
        end
        return S.exportText
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        tplRows:Reset()
        ownRows:Reset()
        local book = NP.Book()
        local own = NP.OwnDesigns(book)
        if NP.BookNewer(book) then
            -- a profile of a newer version is only shown: nothing from it is listed, nothing offered
            closeForm()
            fallbackRow.frame:Hide()
            overrideRow.frame:Hide()
            exportRow.frame:Hide()
            exportArea.frame:Hide()
            importArea.frame:Hide()
            targetRow.frame:Hide()
            nameEdit.frame:Hide()
            importBar.frame:Hide()
            form.frame:Hide()
            header(L("Welches Design gilt", "Which design applies"))
            note(NP.DesignProblemText("book"), "muted")
            return
        end
        if S.mode == "rename" or S.mode == "copy" then
            local found = false
            for i = 1, #own do
                found = found or own[i].id == S.source
            end
            if not found then
                closeForm() -- the design is gone (profile switch, import): nothing to rename or copy
            end
        end

        header(L("Welches Design gilt", "Which design applies"))
        local fallback = book.fallback or "legacy"
        fallbackRow.frame:Show()
        overrideRow.frame:Show()
        fallbackRow:Set({ title = L("Ohne passende Regel", "When no rule matches"),
            select = { values = NP.DesignChoices({ current = fallback }), current = fallback, onPick = function(value)
                pick(NP.SetFallback, value, "choice")
            end } })
        flow:Row(fallbackRow.frame, Kit.ROW_H)
        local override = book.manualOverride or ""
        overrideRow:Set({ title = L("Immer dieses Design", "Always this design"),
            sub = L("Gilt für alle Plaketten, Regeln wirken dann nicht.", "Applies to all plates; rules have no effect then."),
            select = { values = NP.DesignChoices({ off = true, current = override }), current = override,
                onPick = function(value)
                    pick(NP.SetOverride, value ~= "" and value or nil, "choice")
                end } })
        flow:Row(overrideRow.frame, Kit.ROW_H)
        anchors.fallback, anchors.override = fallbackRow.frame, overrideRow.frame
        say("choice")
        flow:Gap(8)

        header(L("Vorlagen", "Templates"), "templates")
        form.frame:Hide()
        placeForm("templates")
        local list = NP.Templates and NP.Templates.List() or {}
        for i = 1, #list do
            local entry = list[i]
            local row = tplRows:Next()
            row:Set({ title = entry.name, sub = entry.note, buttons = { { label = L("Kopieren", "Copy"), run = function()
                openForm("template", entry.id, entry.name)
            end } } })
            flow:Row(row.frame, Kit.ROW_H)
            flow:Gap(6)
        end
        flow:Gap(8)

        header(L("Eigene Designs", "Own designs"), "own")
        say("own")
        placeForm("own")
        if #own == 0 then
            note(L("Noch kein eigenes Design. Kopiere eine Vorlage, dann erscheint sie hier.",
                "No own design yet. Copy a template and it shows up here."), "muted")
        end
        for i = 1, #own do
            local entry = own[i]
            local row = ownRows:Next()
            local sub = {}
            if book.fallback == entry.id then
                sub[#sub + 1] = L("Gilt ohne passende Regel.", "Applies when no rule matches.")
            end
            if book.manualOverride == entry.id then
                sub[#sub + 1] = L("Gilt immer.", "Always applies.")
            end
            local used = rulesUsing(book, entry.id)
            if used == 1 then
                sub[#sub + 1] = L("In einer Regel verwendet.", "Used by one rule.")
            elseif used > 1 then
                sub[#sub + 1] = string.format(L("In %d Regeln verwendet.", "Used by %d rules."), used)
            end
            local usable = NP.DesignUsable(book, entry.id)
            row:Set({ title = entry.name, tag = not usable and L("nicht nutzbar", "unusable") or nil, tagColor = "danger",
                sub = table.concat(sub, " "), buttons = ownButtons(entry) })
            flow:Row(row.frame, Kit.ROW_H)
            flow:Gap(6)
        end
        flow:Gap(8)

        header(L("Design exportieren", "Export design"), "export")
        local choices = NP.DesignChoices({ noLegacy = true })
        local chosen = S.exportId
        local known = false
        for i = 1, #choices do
            known = known or choices[i][1] == chosen
        end
        if not known then
            chosen = (book.fallback and book.fallback ~= "legacy" and NP.DesignExists(book, book.fallback)) and book.fallback
                or choices[1][1]
            S.exportId = chosen
        end
        exportRow.frame:Show()
        exportRow:Set({ title = L("Design", "Design"),
            select = { values = choices, current = chosen, onPick = function(value)
                S.exportId = value
                refresh()
            end } })
        flow:Row(exportRow.frame, Kit.ROW_H)
        flow:Gap(8)
        local text = exportText(chosen, book)
        if exportArea.value ~= text then
            exportArea:SetText(text)
        end
        exportArea.frame:Show()
        exportArea:Fit(flow.inner)
        flow:Row(exportArea.frame, 96)
        flow:Gap(4)
        note(L("Klicke in das Feld und kopiere den Text mit Strg+C.", "Click in the field and copy the text with Ctrl+C."), "muted")
        flow:Gap(10)

        header(L("Design importieren", "Import design"), "import")
        note(L("Füge den Text eines exportierten Designs ein.", "Paste the text of an exported design."), "muted")
        importArea.frame:Show()
        importArea:Fit(flow.inner)
        flow:Row(importArea.frame, 96)
        flow:Gap(8)
        local target = S.target or ""
        local targets = { { "", L("Neues Design", "New design") } }
        local found = target == ""
        for i = 1, #own do
            targets[#targets + 1] = { own[i].id, string.format(L("Ersatz für „%s“", "Replacement for \"%s\""), own[i].name) }
            found = found or own[i].id == target
        end
        if not found then
            target, S.target = "", "" -- the design is gone (delete, profile switch): back to a new design
        end
        targetRow.frame:Show()
        targetRow:Set({ title = L("Importieren als", "Import as"),
            select = { values = targets, current = target, onPick = function(value)
                S.target = value
                disarm()
                refresh()
            end } })
        flow:Row(targetRow.frame, Kit.ROW_H)
        flow:Gap(8)
        if target == "" then
            nameEdit.frame:Show()
            nameEdit.frame:ClearAllPoints()
            nameEdit.frame:SetPoint("TOPLEFT", child, "TOPLEFT", Kit.PAD, -flow.y)
            flow.y = flow.y + 26 + 8
        else
            nameEdit.frame:Hide() -- a replaced design keeps its name
        end
        importBar.frame:Show()
        importBar:Set({ { label = L("Importieren", "Import"), primary = true,
            confirm = target ~= "" and L("Wirklich ersetzen?", "Really replace?") or nil, run = doImport } })
        flow:Row(importBar.frame, Kit.BUTTON_H)
        flow:Gap(4)
        if S.importMessage then
            note(S.importMessage[1], S.importMessage[2])
        end
    end

    page.onShow = function(p)
        p:Listen({ "ZUI_SETTING_CHANGED" }, function(path)
            if (S.quiet or 0) > 0 then
                return
            end
            if path == nil or string.sub(path, 1, 22) == "modules.nameplates.des" then
                p:Refresh()
            end
        end)
        p:Listen({ "ZUI_PROFILE_CHANGED" }, function()
            p:Refresh()
        end)
    end
    page.onHide = function()
        S.message, S.importMessage, S.pasteLarge = nil, nil, false
    end
    page.items = {
        NP.SearchItem(L("Ohne passende Regel", "When no rule matches"), nil,
            function() return fallbackRow.frame end, function() return fallbackRow.control end),
        NP.SearchItem(L("Immer dieses Design", "Always this design"),
            L("Gilt für alle Plaketten, Regeln wirken dann nicht.", "Applies to all plates; rules have no effect then."),
            function() return overrideRow.frame end, function() return overrideRow.control end),
        NP.SearchItem(L("Vorlagen", "Templates"), nil,
            function() return anchors.templates or fallbackRow.frame end),
        NP.SearchItem(L("Eigene Designs", "Own designs"), nil,
            function() return anchors.own or fallbackRow.frame end),
        NP.SearchItem(L("Design exportieren", "Export design"), nil,
            function() return anchors.export or fallbackRow.frame end, function() return exportRow.control end),
        NP.SearchItem(L("Design importieren", "Import design"), nil,
            function() return anchors.import or fallbackRow.frame end, function() return targetRow.control end),
    }
    page.ui = { tplRows = tplRows, ownRows = ownRows, notes = notes, form = form, fallbackRow = fallbackRow,
        overrideRow = overrideRow, exportRow = exportRow, exportArea = exportArea, importArea = importArea,
        targetRow = targetRow, nameEdit = nameEdit, importBar = importBar, state = S }
    return page
end

Config.RegisterCustomPage("nameplates.designs", build)
