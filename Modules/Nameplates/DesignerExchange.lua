local ADDON, ns = ...

local L, Config, Controls, NP = ns.L, ns.Config, ns.Controls, ns.NP
local Kit = Config.Kit

-- The section "Austausch" of the designer page: export of the selected design as text and import of a design from text. Moved out of
-- Designer.lua; the page builds it into its scroll child and lays it out as the last block.
--   NP.DesignerExchange.Build(page, parent, ctx) -> x
--     ctx = { state = the page state (current design, quiet counter), refresh = fn, note = fn(text, color), notes = the page's pool of
--             lines, anchors = table the search reads }
--     x.Layout(flow, book, newer)  the row of the section and, while it is open and the profile is readable, its blocks
--     x.items  the two search entries, x.section, x.state (texts, choice of the target) and the controls the tests use:
--     x.exportArea  x.importArea  x.targetRow  x.nameEdit  x.importBar
--   NP.ImportProblemText(key, detail, name)  one short sentence for the problems of ReadDesign / PutDesign / ImportDesign

local Exchange = {}
NP.DesignerExchange = Exchange

-- Texts of an import (moved from the page "Designs") ------------------------------------------------------------------------------

-- Words for the problems of a design import (ReadDesign, PutDesign): one short sentence. `detail` is the error list of the layout
-- engine for "broken"; only its first entry is told, in words, never what the text itself holds.
local BROKEN = {
    range = L("ein Wert liegt außerhalb des erlaubten Bereichs", "a value is outside its allowed range"),
    count = L("es gibt zu viele oder doppelte Bausteine", "there are too many or repeated parts"),
    id = L("ein Baustein hat einen ungültigen oder doppelten Namen", "a part has an invalid or repeated name"),
    options = L("eine Einstellung eines Bausteins ist ungültig", "a setting of a part is invalid"),
    zone = L("ein Baustein steht in einem unbekannten Bereich", "a part is in an unknown area"),
    cycle = L("die Anordnung der Bausteine passt nicht zusammen", "the placement of the parts does not fit together"),
    target = L("die Anordnung der Bausteine passt nicht zusammen", "the placement of the parts does not fit together"),
    point = L("die Anordnung der Bausteine passt nicht zusammen", "the placement of the parts does not fit together"),
    self = L("die Anordnung der Bausteine passt nicht zusammen", "the placement of the parts does not fit together"),
}

function NP.ImportProblemText(key, detail, name)
    if key == "text" then
        return L("Das ist kein Design von ZENIAL UI.", "This is not a ZENIAL UI design.")
    elseif key == "profile" then
        return L("Das ist ein Profil. Importiere es auf der Seite „Profile“.", "This is a profile. Import it on the Profiles page.")
    elseif key == "newer" then
        return L("Dieses Design stammt aus einer neueren Version.", "This design was made by a newer version.")
    elseif key == "older" then
        return L("Dieser Text stammt aus einer älteren Version und lässt sich nicht mehr einlesen.",
            "This text comes from an older version and can no longer be imported.")
    elseif key == "kind" then
        return L("Das Design nutzt einen Baustein, den diese Version nicht kennt.", "The design uses a part this version does not know.")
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

-- The section ----------------------------------------------------------------------------------------------------------------------

function Exchange.Build(p, child, ctx)
    local S, refresh, note, notes, anchors = ctx.state, ctx.refresh, ctx.note, ctx.notes, ctx.anchors
    local Q = {}   -- state of the exchange blocks: texts, the choice of the target
    local x = { state = Q }
    local exportArea = Kit.TextArea(child, { readOnly = true })
    local importArea = Kit.TextArea(child)
    local targetRow = Kit.Setting(child)
    local nameEdit = Kit.Edit(child, 320, L("Name (leer: aus dem Text)", "Name (empty: from the text)"))
    local importBar = Kit.Bar(child)
    local section = Kit.Section(child, L("Austausch", "Exchange"), function()
        refresh()
    end)
    x.exportArea, x.importArea, x.targetRow, x.nameEdit, x.importBar, x.section = exportArea, importArea, targetRow, nameEdit, importBar, section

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
            -- read once the text rests for a moment (a long text is decoded and compiled in full): the last change wins
            Q.suggestToken = (Q.suggestToken or 0) + 1
            local token = Q.suggestToken
            local function suggest()
                if Q.suggestToken ~= token or Q.nameTyped or importArea:GetText() ~= text then
                    return
                end
                local design = NP.Trim(text) ~= "" and NP.ReadDesign(text) or nil
                nameEdit:SetText(design and design.name or "")
            end
            if text == "" or not C_Timer then
                suggest() -- (an emptied field clears the name at once)
            else
                C_Timer.After(0.25, suggest)
            end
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
        if opts.replace ~= nil and opts.replace == NP.Designer.Current() then
            NP.Designer.Leave() -- the design that is being edited is replaced: what is pending on its draft is abandoned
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

    local function hide()
        exportArea.frame:Hide()
        importArea.frame:Hide()
        targetRow.frame:Hide()
        nameEdit.frame:Hide()
        importBar.frame:Hide()
    end

    local function layout(book, own, flow)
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

    -- The row of the section, then its blocks while it is open (never for a profile of a newer version).
    function x.Layout(flow, book, newer)
        flow:Row(section.frame, 36)
        anchors.exchange = section.frame
        hide()
        if section.open and not newer then
            layout(book, NP.OwnDesigns(book), flow)
        end
        if newer then
            Q.exportFor = nil
        end
    end

    -- What the page forgets when it is hidden.
    function x.Forget()
        Q.importMessage, Q.pasteLarge = nil, false
    end

    local exportItem = NP.SearchItem(L("Design exportieren", "Export design"), nil,
        function() return anchors.export or section.frame end, function() return nil end)
    local importItem = NP.SearchItem(L("Design importieren", "Import design"), nil,
        function() return anchors.import or section.frame end, function() return targetRow.control end)
    x.items = { exportItem, importItem }
    return x
end
