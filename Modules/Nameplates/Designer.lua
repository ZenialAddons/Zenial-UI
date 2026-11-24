local ADDON, ns = ...

local C, L, Config, Controls, Schema, NP = ns.C, ns.L, ns.Config, ns.Controls, ns.Schema, ns.NP
local Kit = Config.Kit

local unpack = unpack or table.unpack

-- The settings page "Namensplaketten": the visual designer. A header says which design is edited and where it is used, the canvas
-- shows an example plate of it, the list names its parts. Every action is written at once, through ONE path, Designer.Apply: it
-- runs an operation of the draft (DesignDraft.lua) and writes the whole design with NP.SaveDesign; a design the book refuses is not
-- written, the step is taken back and the player is told why. The canvas is in DesignerCanvas.lua, the list in DesignerParts.lua.
--   Designer.Open(id)  Select(id)  Current()  Draft()  SelectPart(id)  Selected()  Apply(fn [, opts])  Undo()  Redo()  Refresh()
--   Designer.PartAt(rects, x, y)  Designer.OnSelection(fn)  Designer.Inspector  Designer.Canvas
-- The draft lives while a design is selected: a design switch, a profile switch and a change of the stored design from elsewhere
-- drop it (and its history) and open the stored data again; nothing is written by that.

Schema.Page({ id = "nameplates", order = 80, icon = "nameplate", module = "nameplates",
    title = L("Namensplaketten", "Nameplates"),
    desc = L("Aussehen der Plaketten gestalten.", "Shape the look of the plates.") })

local Designer = {}
NP.Designer = Designer

local S = {}          -- state of the page: current, draft, base, selected, message, form, pasted text ...
Designer.State = S
local callbacks = {}

local function copy(v)
    return NP.DeepCopy(v)
end

-- Which profile the draft belongs to (the page learns of a switch only while it is shown).
local function profileKey()
    local char = ns.DB.Char()
    return type(char) == "table" and char.profile or nil
end

local function locked()
    return NP.BookNewer(NP.Book())
end

-- The stored data of a design: an own design, a template with its edit. A profile of a newer version has no readable edits, so a
-- template is the one from the code there.
local function dataOf(id)
    if type(id) ~= "string" or id == "legacy" then
        return nil
    end
    local data = NP.DesignData(id)
    if data == nil and locked() and NP.IsTemplateID(id) and NP.Templates then
        data = NP.Templates.Get(id)
    end
    return data
end

local function problemText(key)
    return NP.DesignWords.Problem(key) or NP.DesignProblemText(key)
end

-- Runs fn(...) as a write the page makes itself (the page does not repaint from the message of the write, the caller repaints once)
-- and returns up to three results.
local function call(fn, ...)
    local n, args, out = select("#", ...), { ... }, nil
    NP.Quiet(S, function()
        out = { fn(unpack(args, 1, n)) }
    end)
    return unpack(out, 1, 3)
end

local function notify()
    local id = S.selected
    for i = 1, #callbacks do
        local ok, err = pcall(callbacks[i], id)
        if not ok then
            geterrorhandler()(err)
        end
    end
end

-- State of the draft ----------------------------------------------------------------------------------------------------------

local function partExists(draft, id)
    if not draft or type(id) ~= "string" then
        return false
    end
    for _, inst in ipairs(draft.design.widgets) do
        if type(inst) == "table" and inst.id == id then
            return true
        end
    end
    return false
end

-- The first problem of the design: nil when it compiles, else the key of the layout engine's first error.
local function problemOf(draft)
    if not draft then
        return "invalid"
    end
    local plan, errors = draft:Plan()
    if plan then
        return nil
    end
    local first = errors and errors[1]
    return first and first.code or "broken"
end

-- Opens the stored data of a design as a new draft. Nothing is written.
local function openDraft(id)
    S.current = id
    S.selected = nil
    local data = dataOf(id)
    S.base = data and copy(data) or nil
    S.draft = data and NP.Draft.Open(data, { clock = GetTime }) or nil
end

local function standard()
    local id = NP.StandardDesign()
    if dataOf(id) == nil then
        id = dataOf(NP.DEFAULT_DESIGN) and NP.DEFAULT_DESIGN or nil
    end
    if id == nil then
        local list = NP.Templates and NP.Templates.List() or {}
        id = list[1] and list[1].id
    end
    return id
end

local function selectQuiet(id)
    if dataOf(id) == nil then
        id = standard()
    end
    S.message, S.mode, S.formError, S.formText = nil, nil, nil, nil
    S.profile = profileKey()
    openDraft(id)
end

-- The stored design is gone or was changed from elsewhere (profile switch, import, a rule's page): start from the stored data.
local function checkStale()
    if S.current == nil then
        selectQuiet(standard())
        return
    end
    local data = dataOf(S.current)
    if data == nil then
        selectQuiet(standard())
    elseif not NP.DeepEqual(data, S.base) then
        local keep = S.selected
        openDraft(S.current)
        S.message = nil
        if partExists(S.draft, keep) then
            S.selected = keep
        end
    end
end

local function page()
    return S.page
end

function Designer.Refresh()
    local p = page()
    if p and p.shown then
        p:Refresh()
    end
end

function Designer.Current()
    return S.current
end

function Designer.Draft()
    return S.draft
end

function Designer.Selected()
    return S.selected
end

function Designer.Select(id)
    selectQuiet(id)
    Designer.Refresh()
    notify()
end

function Designer.Open(id)
    S.request = id
    Config.Open("nameplates")
    local p = page()
    if S.request ~= nil and p and p.shown then
        local want = S.request
        S.request = nil
        Designer.Select(want)
    end
end

function Designer.SelectPart(id)
    if id ~= nil and not partExists(S.draft, id) then
        id = nil
    end
    if S.selected == id then
        return
    end
    S.selected = id
    Designer.Refresh()
    notify()
end

function Designer.OnSelection(fn)
    if type(fn) == "function" then
        callbacks[#callbacks + 1] = fn
    end
end

-- The write path ---------------------------------------------------------------------------------------------------------------

-- Writes the draft's design. -> true | false, problem key
local function save()
    local ok, problem = call(NP.SaveDesign, S.current, S.draft:Design())
    if ok then
        S.base = copy(dataOf(S.current) or {})
        return true
    end
    return false, problem or "write"
end

-- The content of a design without what a write changes (the revision).
local function contentOf(design)
    local out = copy(design)
    if type(out) == "table" then
        out.revision = nil
    end
    return out
end

-- May the draft be written now? Only while the page is shown and the stored design is still the one the draft was opened from;
-- else the draft is opened again from the stored data (it may belong to another profile or an older state) and the call is refused.
local function writable()
    local p = page()
    if not S.draft or not (p and p.shown) then
        return false
    end
    if S.profile ~= profileKey() then
        selectQuiet(standard())
        Designer.Refresh()
        notify()
        return false
    end
    local data = dataOf(S.current)
    if data == nil or not NP.DeepEqual(data, S.base) then
        checkStale()
        Designer.Refresh()
        return false
    end
    return true
end

local function afterWrite()
    if S.selected ~= nil and not partExists(S.draft, S.selected) then
        S.selected = nil
    end
    Designer.Refresh()
    notify()
end

-- fn(draft) runs one operation of the draft and returns what it returns (ok | id, problem). On success the design is written with
-- NP.SaveDesign; the book may refuse it, then the step is taken back and the sentence says why. opts.preview: the operation runs
-- and the canvas shows it, nothing is written (for a drag).
function Designer.Apply(fn, opts)
    local draft = S.draft
    if not draft then
        return false, "design"
    end
    if locked() then
        return false, "book"
    end
    if not writable() then
        return false, "design"
    end
    local token = draft:Checkpoint()
    local ok, problem = fn(draft)
    if not ok then
        S.message = { problemText(problem), "danger" }
        Designer.Refresh()
        return false, problem
    end
    if opts and opts.preview then
        Designer.Paint()
        return true
    end
    if NP.DeepEqual(contentOf(draft.design), contentOf(S.base)) then
        S.message = nil -- the operation changed nothing: nothing to write
        afterWrite()
        return ok, problem
    end
    local saved, why = save()
    if not saved then
        draft:Restore(token)
        S.message = { problemText(why), "danger" }
        Designer.Refresh()
        return false, why
    end
    S.message = nil
    afterWrite()
    return true
end

local function step(forward)
    local draft = S.draft
    if not draft or locked() then
        return false
    end
    if not writable() then
        return false, "design"
    end
    local token = draft:Checkpoint()
    if forward then
        if not draft:CanRedo() then
            return false
        end
        draft:Redo()
    else
        if not draft:CanUndo() then
            return false
        end
        draft:Undo()
    end
    local saved, why = save()
    if not saved then
        draft:Restore(token)
        S.message = { problemText(why), "danger" }
        Designer.Refresh()
        return false, why
    end
    S.message = nil
    afterWrite()
    return true
end

function Designer.Undo()
    return step(false)
end

function Designer.Redo()
    return step(true)
end

-- Paints the canvas again from the draft (during a drag).
function Designer.Paint()
    local canvas, draft = Designer.Canvas, S.draft
    if canvas and canvas.root and draft then
        canvas.Paint(draft.design, problemOf(draft) ~= nil, S.selected)
    end
end

-- The parts that lie on the bar and are no text (highlights, outlines, rank frames): the canvas does not select them by a click,
-- the list does. The health text stays a target: a click on the bar where it lies finds it.
function Designer.OverlayIds()
    local out = {}
    local draft = S.draft
    if draft then
        local bar = draft:Groups()[1]
        for i = 2, #bar.ids do
            for _, inst in ipairs(draft.design.widgets) do
                if type(inst) == "table" and inst.id == bar.ids[i] and not NP.Draft.TEXT_KINDS[inst.kind] then
                    out[inst.id] = true
                end
            end
        end
    end
    return out
end

-- Texts of an import (moved from the page "Designs") ------------------------------------------------------------------------------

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

-- The page ---------------------------------------------------------------------------------------------------------------------

-- The designs a player can pick: the own designs first, then the templates (an edited one says so).
local function designValues(book)
    local values = {}
    local own = NP.OwnDesigns(book)
    for i = 1, #own do
        values[#values + 1] = { own[i].id, own[i].name }
    end
    local list = NP.Templates and NP.Templates.List() or {}
    for i = 1, #list do
        values[#values + 1] = { list[i].id, NP.DesignName(list[i].id, book), list[i].note }
    end
    return values
end

local function usageText(id)
    local use = NP.DesignUse(id)
    local parts = {}
    if use.standard then
        parts[#parts + 1] = L("Standard", "Standard")
    end
    if #use.rules > 0 then
        parts[#parts + 1] = string.format(L("In Situation: %s", "In situation: %s"), table.concat(use.rules, ", "))
    end
    if #parts == 0 then
        return L("Nicht in Gebrauch", "Not in use"), use
    end
    return table.concat(parts, " · "), use
end

local function isOwn(book, id)
    return type(book.designs) == "table" and type(book.designs[id]) == "table"
end

local function build(content)
    local Q = {}   -- state of the exchange blocks: texts, the choice of the target
    S.exchange = Q
    local p = Kit.Page("nameplates", content)
    S.page = p
    local child = p.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local designRow = Kit.Setting(child)
    local actions = Kit.Bar(child)
    local form = Kit.Form(child)
    local body = CreateFrame("Frame", nil, child)
    local bodyNotes = Kit.Pool(function() return Kit.Note(body) end)
    local parts = Designer.NewParts(body)
    parts.frame:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
    local canvas = Designer.Canvas.Build(body)
    local inspector = CreateFrame("Frame", nil, child)
    Designer.Inspector = inspector
    Designer.inspectorHeight = Designer.inspectorHeight or 0
    local section
    local exportArea = Kit.TextArea(child, { readOnly = true })
    local importArea = Kit.TextArea(child)
    local targetRow = Kit.Setting(child)
    local nameEdit = Kit.Edit(child, 320, L("Name (leer: aus dem Text)", "Name (empty: from the text)"))
    local importBar = Kit.Bar(child)
    local anchors = {}
    local exportItem, importItem

    local function refresh()
        p:Refresh()
    end

    local function note(text, color)
        local n = notes:Next()
        local height = n:Set(text, color, p.flow.inner)
        p.flow:Row(n.frame, height + 4)
    end

    local function header(text, key)
        local h = headers:Next()
        h:Set(text)
        p.flow:Row(h.frame, 38)
        if key then
            anchors[key] = h.frame
        end
    end

    local function closeForm()
        S.mode, S.formText, S.formError = nil, nil, nil
    end

    local function openForm(mode, text)
        S.mode, S.formText, S.formError, S.message = mode, text, nil, nil
        refresh()
    end

    -- The actions of the header -------------------------------------------------------------------------------------------------

    local function makeStandard()
        local ok, key, off = call(NP.MakeStandard, S.current)
        if not ok then
            S.message = { NP.DesignProblemText(key), "danger" }
        elseif (off or 0) > 0 then
            S.message = { L("Die Situationen wurden ausgeschaltet, damit sich nichts ändert.",
                "The situations were switched off so nothing changes."), "muted" }
        else
            S.message = nil
        end
        refresh()
    end

    local function submitForm(text)
        local name = NP.Trim(text)
        local mode = S.mode
        local ok, key, id
        if mode == "saveas" then
            -- the book only checks the size: a design that does not compile is never written
            local design = S.draft and S.draft:Design()
            local plan, errors = NP.Layout.Compile(design or {})
            if not plan then
                local first = type(errors) == "table" and errors[1]
                S.formText, S.formError = text, problemText(first and first.code or "broken")
                refresh()
                return
            end
            id, key = call(NP.PutDesign, design, { name = name })
            ok = id ~= nil
        else
            ok, key = call(NP.RenameDesign, S.current, name)
        end
        if not ok then
            S.formText, S.formError = text, NP.DesignProblemText(key, text)
            refresh()
            return
        end
        closeForm()
        if mode == "saveas" then
            selectQuiet(id)
            S.message = { string.format(L("„%s“ steht jetzt unter Eigene Designs.", "\"%s\" is now under Own designs."), name),
                "success" }
            refresh()
            notify()
        else
            S.base = copy(dataOf(S.current) or {})
            S.message = { string.format(L("Das Design heißt jetzt „%s“.", "The design is now called \"%s\"."), name), "success" }
            refresh()
        end
    end

    local function deleteDesign()
        local id = S.current
        local name = NP.DesignName(id)
        local used = 0
        for _, rule in ipairs(type(NP.Book().rules) == "table" and NP.Book().rules or {}) do
            if type(rule) == "table" and rule.design == id then
                used = used + 1
            end
        end
        local ok, key = call(NP.DeleteDesign, id)
        if not ok then
            S.message = { NP.DesignProblemText(key), "danger" }
            refresh()
            return
        end
        selectQuiet(standard())
        local text = string.format(L("„%s“ wurde gelöscht.", "\"%s\" was deleted."), name)
        if used > 0 then
            text = text .. " " .. L("Regeln mit diesem Design bleiben gespeichert und zeigen „Design fehlt“.",
                "Rules with this design stay stored and show \"Design missing\".")
        end
        S.message = { text, "success" }
        refresh()
        notify()
    end

    local function resetTemplate()
        local id = S.current
        local ok, key = call(NP.ResetTemplate, id)
        if not ok then
            S.message = { NP.DesignProblemText(key), "danger" }
        else
            selectQuiet(id)
        end
        refresh()
        notify()
    end

    -- The exchange blocks (moved from the page "Designs") ------------------------------------------------------------------------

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
        if text == Q.pasted then
            return
        end
        Q.pasted = text
        disarm()
        if #text > NP.MAX_DESIGN_TEXT then
            if not Q.pasteLarge then
                Q.pasteLarge = true
                Q.importMessage = { NP.ImportProblemText("large"), "danger" }
                refresh()
            end
            return
        end
        if Q.pasteLarge then
            Q.pasteLarge, Q.importMessage = false, nil
            refresh()
        end
        if not Q.nameTyped then
            local design = NP.Trim(text) ~= "" and NP.ReadDesign(text) or nil
            nameEdit:SetText(design and design.name or "")
        end
    end
    nameEdit.onChange = function(text)
        Q.nameTyped = NP.Trim(text) ~= ""
        disarm()
    end

    local function doImport()
        local text = NP.Trim(importArea:GetText())
        if text == "" then
            Q.importMessage = { L("Füge zuerst den Text eines Designs ein.", "Paste the text of a design first."), "danger" }
            refresh()
            return
        end
        local opts, name = {}, NP.Trim(nameEdit:GetText())
        if (Q.target or "") ~= "" then
            opts.replace = Q.target
        elseif name ~= "" then
            opts.name = name
        end
        local result = {}
        NP.Quiet(S, function()
            result.id, result.key, result.detail = NP.ImportDesign(text, opts)
        end)
        if result.id then
            local label = NP.DesignName(result.id)
            if opts.replace then
                Q.importMessage = { string.format(L("„%s“ wurde ersetzt.", "\"%s\" was replaced."), label), "success" }
            else
                Q.importMessage = { string.format(L("„%s“ steht jetzt unter Eigene Designs.", "\"%s\" is now under Own designs."),
                    label), "success" }
            end
            importArea:SetText("")
            nameEdit:SetText("")
            Q.nameTyped, Q.target, Q.pasted, Q.pasteLarge = false, "", nil, false
        else
            Q.importMessage = { NP.ImportProblemText(result.key, result.detail, opts.name), "danger" }
        end
        refresh()
    end

    local function exportText(id, book)
        if Q.exportFor ~= id or Q.exportBook ~= book then
            Q.exportFor, Q.exportBook = id, book
            local text, key = NP.ExportDesign(id)
            if text then
                Q.exportText = text
            elseif key == "large" then
                Q.exportText = L("Dieses Design lässt sich nicht als Text ausgeben.", "This design cannot be exported as text.")
            else
                Q.exportText = NP.DesignProblemText(key)
            end
        end
        return Q.exportText
    end

    local function hideExchange()
        exportArea.frame:Hide()
        importArea.frame:Hide()
        targetRow.frame:Hide()
        nameEdit.frame:Hide()
        importBar.frame:Hide()
    end

    local function layoutExchange(book, own, flow)
        local function sub(text, key)
            local n = notes:Next()
            local height = n:Set(text, "text", flow.inner)
            flow:Row(n.frame, height + 4)
            anchors[key] = n.frame
        end
        sub(L("Design exportieren", "Export design"), "export")
        local text = exportText(S.current, book)
        if exportArea.value ~= text then
            exportArea:SetText(text)
        end
        exportArea.frame:Show()
        exportArea:Fit(flow.inner)
        flow:Row(exportArea.frame, 96)
        flow:Gap(4)
        note(L("Klicke in das Feld und kopiere den Text mit Strg+C.", "Click in the field and copy the text with Ctrl+C."), "muted")
        flow:Gap(10)

        sub(L("Design importieren", "Import design"), "import")
        note(L("Füge den Text eines exportierten Designs ein.", "Paste the text of an exported design."), "muted")
        importArea.frame:Show()
        importArea:Fit(flow.inner)
        flow:Row(importArea.frame, 96)
        flow:Gap(8)
        local target = Q.target or ""
        local targets = { { "", L("Neues Design", "New design") } }
        local found = target == ""
        for i = 1, #own do
            targets[#targets + 1] = { own[i].id, string.format(L("Ersatz für „%s“", "Replacement for \"%s\""), own[i].name) }
            found = found or own[i].id == target
        end
        if not found then
            target, Q.target = "", "" -- the design is gone (delete, profile switch): back to a new design
        end
        targetRow.frame:Show()
        targetRow:Set({ title = L("Importieren als", "Import as"),
            select = { values = targets, current = target, onPick = function(value)
                Q.target = value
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
        if Q.importMessage then
            note(Q.importMessage[1], Q.importMessage[2])
        end
    end

    -- The page ---------------------------------------------------------------------------------------------------------------

    section = Kit.Section(child, L("Austausch", "Exchange"), function()
        refresh()
    end)

    p.build = function(self)
        local flow = self.flow
        headers:Reset()
        notes:Reset()
        bodyNotes:Reset()
        checkStale()
        local book = NP.Book()
        local newer = NP.BookNewer(book)
        local draft, id = S.draft, S.current
        local own = isOwn(book, id)
        local edited = NP.TemplateEdited(id, book)
        if S.selected ~= nil and not partExists(draft, S.selected) then
            S.selected = nil
        end
        if S.mode and not draft then
            closeForm()
        end
        if S.mode == "rename" and not own then
            closeForm()
        end

        note(L("Welche Namensplaketten sichtbar sind, regelt das Spiel.", "The game controls which nameplates are visible."),
            "muted")

        -- header: which design, where it is used, what can be done with it
        local usage, use = usageText(id)
        designRow:Set({ title = L("Design", "Design"), sub = usage,
            select = { values = designValues(book), current = id, onPick = function(value)
                Designer.Select(value)
            end } })
        flow:Row(designRow.frame, Kit.ROW_H)
        flow:Gap(4)
        local problem = problemOf(draft)
        local list = {}
        if not use.standard then
            list[#list + 1] = { label = L("Als Standard verwenden", "Use as standard"), enabled = not newer, run = makeStandard }
        end
        list[#list + 1] = { label = L("Speichern als", "Save as"), enabled = not newer and draft ~= nil and problem == nil, run = function()
            openForm("saveas", NP.FitName(NP.DesignName(id), L(" Kopie", " copy")))
        end }
        if own then
            list[#list + 1] = { label = L("Umbenennen", "Rename"), enabled = not newer, run = function()
                openForm("rename", NP.DesignName(id))
            end }
            list[#list + 1] = { label = L("Löschen", "Delete"), enabled = not newer, danger = true,
                confirm = L("Wirklich löschen?", "Really delete?"), run = deleteDesign }
        end
        if edited then
            list[#list + 1] = { label = L("Zurücksetzen", "Reset"), enabled = not newer,
                confirm = L("Wirklich zurücksetzen?", "Really reset?"), run = resetTemplate }
        end
        actions:Set(list)
        flow:Row(actions.frame, Kit.BUTTON_H)
        flow:Gap(8)
        if newer then
            note(L("Dieses Profil stammt aus einer neueren Version.", "This profile comes from a newer version."), "warning")
        end
        if S.message then
            note(S.message[1], S.message[2])
        end
        form.frame:Hide()
        if S.mode and not newer then
            local def = { title = S.mode == "rename" and string.format(L("„%s“ umbenennen", "Rename \"%s\""), NP.DesignName(id))
                or string.format(L("„%s“ speichern als", "Save \"%s\" as"), NP.DesignName(id)),
                placeholder = L("Name des Designs", "Design name"), text = S.formText or "",
                okLabel = S.mode == "rename" and L("Umbenennen", "Rename") or L("Speichern", "Save"), error = S.formError,
                onOk = submitForm, onChange = function(text)
                    S.formText = text
                end, onCancel = function()
                    closeForm()
                    refresh()
                end }
            local height = form:Set(def, flow.inner)
            form.frame:Show()
            flow:Row(form.frame, height)
            flow:Gap(10)
        end

        -- canvas and parts
        header(L("Vorschau und Bausteine", "Preview and parts"), "parts")
        local colW = math.max(160, flow.inner - Designer.LIST_W - 12)
        canvas.SetWidth(colW)
        canvas.root:ClearAllPoints()
        canvas.root:SetPoint("TOPLEFT", body, "TOPLEFT", Designer.LIST_W + 12, 0)
        canvas.root:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, 0)
        local listH = parts:Set(draft, S.selected, newer)
        canvas.Paint(draft and draft.design or nil, problem ~= nil, S.selected)
        local lines = {}
        if not canvas.plate and C.inCombat() then
            lines[#lines + 1] = { L("Die Vorschau erscheint nach dem Kampf.", "The preview appears after combat."), "muted" }
        end
        if problem then
            local sentence = problemText(problem)
            lines[#lines + 1] = { L("Dieses Design hat einen Fehler und wird nicht verwendet.",
                "This design has an error and is not used.") .. (sentence and (" " .. sentence) or ""), "danger" }
        elseif canvas.failed then
            lines[#lines + 1] = { L("Die Vorschau lässt sich gerade nicht zeichnen.", "The preview cannot be drawn right now."),
                "danger" }
        elseif Designer.LevelHides(draft and draft:Plan()) then
            lines[#lines + 1] = { L("Die Leistungsstufe blendet einige Bausteine aus.", "The performance level hides some parts."),
                "muted" }
        end
        local y = canvas.height + 8
        for _, line in ipairs(lines) do
            local n = bodyNotes:Next()
            local height = n:Set(line[1], line[2], colW)
            n.frame:ClearAllPoints()
            n.frame:SetPoint("TOPLEFT", body, "TOPLEFT", Designer.LIST_W + 12, -y)
            n.frame:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, -y)
            y = y + height + 4
        end
        flow:Row(body, math.max(listH, y))
        flow:Gap(10)

        -- the settings area of the selected part (Task 8 fills it)
        flow:Row(inspector, Designer.inspectorHeight or 0)

        -- exchange
        flow:Row(section.frame, 36)
        anchors.exchange = section.frame
        hideExchange()
        if section.open and not newer then
            layoutExchange(book, NP.OwnDesigns(book), flow)
        end
        if newer then
            Q.exportFor = nil
        end
    end

    -- The window hides and shows the page when the search is used or a lane is switched: the player keeps design, part, draft and
    -- history. The standard design is selected on the first show, after a profile switch and when the design is gone.
    p.onShow = function(self)
        local want = S.request
        S.request = nil
        if want or S.current == nil or S.profile ~= profileKey() or dataOf(S.current) == nil then
            selectQuiet(want or standard())
        else
            checkStale()
        end
        self:Listen({ "ZUI_SETTING_CHANGED" }, function(path)
            if (S.quiet or 0) > 0 then
                return
            end
            if path == nil or string.sub(path, 1, 22) == "modules.nameplates.des" then
                self:Refresh()
            end
        end)
        self:Listen({ "ZUI_PROFILE_CHANGED" }, function()
            selectQuiet(standard())
            self:Refresh()
        end)
        self:Listen({ "PLAYER_REGEN_ENABLED" }, function()
            self:Refresh()
        end)
    end
    p.onHide = function()
        S.message = nil
        Q.importMessage, Q.pasteLarge = nil, false
    end

    exportItem = NP.SearchItem(L("Design exportieren", "Export design"), nil,
        function() return anchors.export or section.frame end, function() return nil end)
    importItem = NP.SearchItem(L("Design importieren", "Import design"), nil,
        function() return anchors.import or section.frame end, function() return targetRow.control end)
    p.items = {
        NP.SearchItem(L("Design", "Design"), nil, function() return designRow.frame end, function() return designRow.control end),
        NP.SearchItem(L("Als Standard verwenden", "Use as standard"), nil, function() return actions.frame end),
        NP.SearchItem(L("Bausteine", "Parts"), nil, function() return anchors.parts or body end),
        exportItem,
        importItem,
    }
    p.advanced = { exportItem, importItem }
    p.section = section
    p.ui = { designRow = designRow, actions = actions, form = form, notes = notes, headers = headers, body = body, parts = parts,
        partRows = parts.rows, partHeads = parts.heads, undoBar = parts.bar, removeBar = parts.removeBar, canvas = canvas,
        bodyNotes = bodyNotes, inspector = inspector, section = section, exportArea = exportArea, importArea = importArea,
        targetRow = targetRow, nameEdit = nameEdit, importBar = importBar, state = S, exchange = Q }
    return p
end

Config.RegisterCustomPage("nameplates", build)
