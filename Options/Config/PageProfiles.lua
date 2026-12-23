local ADDON, ns = ...

local D, DB, L, Config, Schema = ns.D, ns.DB, ns.L, ns.Config, ns.Schema
local Kit = Config.Kit

-- Profiles: list, use, duplicate, rename, delete, create, export and import. Buttons only call the DB functions;
-- their error texts are shown next to the action that failed.

Schema.Page({ id = "profiles", order = 50, icon = "profiles",
    title = L("Profile", "Profiles"),
    desc = L("Einstellungen je Charakter, Export und Import.",
        "Settings per character, export and import."),
})

local DEFAULT = "Default"

local function trim(text)
    return string.match(text or "", "^%s*(.-)%s*$")
end

local function profileValues()
    local values = {}
    local names = DB.Profiles()
    for i = 1, #names do
        values[i] = { names[i], names[i] }
    end
    return values
end

local function build(content)
    local S = { copyOf = "" }
    local page = Kit.Page("profiles", content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local rows = Kit.Pool(function() return Kit.ListRow(child) end)
    local bar = Kit.Bar(child)
    local changesBar = Kit.Bar(child)
    local form = Kit.Form(child)
    local exportRow = Kit.Setting(child)
    local exportArea = Kit.TextArea(child, { readOnly = true })
    local importArea = Kit.TextArea(child)
    local nameEdit = Kit.Edit(child, 320, L("Profilname (leer: Name aus dem Text)", "Profile name (empty: name from the text)"))
    local importBar = Kit.Bar(child)
    local collisionBar = Kit.Bar(child)
    -- S.collision: the import that would replace an existing profile, { text, name (as typed), target (resolved name),
    -- active, users, copy }. Replacing is offered for exactly this text and target; any change, error or leaving the
    -- page drops it.

    -- The export text and the count of changed settings are costly (serialising the profile, walking every page); they
    -- are kept until an action of this page, a changed setting or profile, or showing the page marks them stale. A
    -- layout pass alone (resizing the window) reuses them.
    S.stale = true
    for _, event in ipairs({ "ZUI_SETTING_CHANGED", "ZUI_PROFILE_CHANGED" }) do
        ns.E.On(event, function()
            S.stale = true
        end, "config.page.profiles.cache") -- not page:Listen: a change while the page is closed counts as well
    end
    local function refresh()
        S.stale = true
        page:Refresh()
    end

    local function header(text)
        local h = headers:Next()
        h:Set(text)
        page.flow:Row(h.frame, 38)
    end

    local function note(text, key)
        local n = notes:Next()
        local height = n:Set(text, key, page.flow.inner)
        page.flow:Row(n.frame, height + 4)
    end

    local function closeForm()
        S.mode, S.source, S.formText, S.formError, S.copyOf = nil, nil, nil, nil, ""
    end

    local function submitForm(text)
        local name = trim(text)
        local ok, err
        if S.mode == "new" then
            ok, err = DB.NewProfile(name, S.copyOf ~= "" and S.copyOf or nil)
        elseif S.mode == "copy" then
            ok, err = DB.NewProfile(name, S.source)
        else
            ok, err = DB.RenameProfile(S.source, name)
        end
        if not ok then
            S.formText, S.formError = text, err
            refresh()
            return
        end
        S.message = { string.format(S.mode == "rename" and L("Das Profil heißt jetzt „%s“.", "The profile is now called \"%s\".")
            or L("Das Profil „%s“ wurde angelegt.", "The profile \"%s\" was created."), name), "success" }
        if S.exportName == S.source and S.mode == "rename" then
            S.exportName = name
        end
        closeForm()
        refresh()
    end

    local function openForm(mode, source)
        S.mode, S.source, S.formError, S.message, S.copyOf = mode, source, nil, nil, ""
        if mode == "copy" then
            S.formText = source .. L(" Kopie", " copy")
        elseif mode == "rename" then
            S.formText = source
        else
            S.formText = ""
        end
        refresh()
    end

    -- "Use" stays visible; duplicate and rename fold into "More" on a narrow row; delete stands apart at the end
    local function profileButtons(name)
        local protected = name == DEFAULT
        return {
            { label = L("Verwenden", "Use"), enabled = name ~= DB.profileName, run = function()
                local ok, err = DB.SetProfile(name)
                S.message = ok and { string.format(L("Das Profil „%s“ gilt jetzt für diesen Charakter.",
                    "The profile \"%s\" now applies to this character."), name), "success" } or { err, "danger" }
                refresh()
            end },
            { label = L("Duplizieren", "Duplicate"), rare = true, run = function()
                openForm("copy", name)
            end },
            { label = L("Umbenennen", "Rename"), rare = true, enabled = not protected, run = function()
                openForm("rename", name)
            end },
            { label = L("Löschen", "Delete"), danger = true, enabled = not protected,
                confirm = L("Wirklich löschen?", "Really delete?"), run = function()
                    local ok, err = DB.DeleteProfile(name)
                    if ok then
                        if S.exportName == name then
                            S.exportName = nil
                        end
                        S.message = { string.format(L("Das Profil „%s“ wurde gelöscht.", "The profile \"%s\" was deleted."), name),
                            "success" }
                    else
                        S.message = { err, "danger" }
                    end
                    refresh()
                end },
        }
    end

    local function importFields()
        return trim(importArea:GetText()), trim(nameEdit:GetText())
    end

    -- `left`: what the import left out (DB.Import): layouts that are not valid and the exceptions that named them
    local function finishImport(ok, result, left)
        S.collision = nil
        if ok then
            local text = string.format(L("Das Profil „%s“ wurde importiert.", "The profile \"%s\" was imported."), result)
            if left and #left.dropped > 0 then
                local names = {}
                for i = 1, #left.dropped do
                    names[i] = tostring(left.dropped[i].name)
                end
                text = text .. " " .. string.format(L("Nicht übernommene Layouts: %s.", "Layouts left out: %s."), table.concat(names, ", "))
            end
            if left and #left.orphaned > 0 and Kit.ExceptionList then
                text = text .. " " .. string.format(L("Auf Standard gesetzt: %s.", "Set to the default: %s."), Kit.ExceptionList(left.orphaned))
            end
            S.importMessage = { text,
                "success" }
            importArea:SetText("")
            nameEdit:SetText("")
        else
            S.importMessage = { result, "danger" }
        end
        refresh()
    end

    -- the pending collision, if it still belongs to the text and name in the fields
    local function currentCollision()
        local c = S.collision
        if not c then
            return nil
        end
        local text, name = importFields()
        if text ~= c.text or name ~= c.name then
            S.collision = nil
            return nil
        end
        return c
    end

    local function doImport()
        S.collision = nil
        local text, name = importFields()
        if text == "" then
            S.importMessage = { L("Füge zuerst den Exporttext eines Profils ein.", "Paste the export text of a profile first."),
                "danger" }
            refresh()
            return
        end
        local info, err = DB.ImportInfo(text, name ~= "" and name or nil)
        if not info then
            S.importMessage = { err, "danger" }
            refresh()
            return
        end
        if info.exists then
            S.importMessage = nil
            S.collision = { text = text, name = name, target = info.name, active = info.active, users = info.users,
                copy = info.copy }
            refresh()
            return
        end
        finishImport(DB.Import(text, name ~= "" and name or nil))
    end

    -- replaces only the profile that was shown; DB.Import checks that the text still resolves to it
    local function overwriteImport()
        local c = currentCollision()
        if not c then
            refresh()
            return
        end
        finishImport(DB.Import(c.text, c.name ~= "" and c.name or nil, c.target))
    end

    local function copyImport()
        local c = currentCollision()
        if not c or not c.copy then
            refresh()
            return
        end
        finishImport(DB.Import(c.text, c.copy))
    end

    -- typing in either field ends a pending collision
    local function dropCollision()
        if S.collision then
            S.collision = nil
            refresh()
        end
    end
    importArea.onChange = dropCollision
    nameEdit.onChange = dropCollision

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        rows:Reset()
        local names = DB.Profiles()

        header(L("Deine Profile", "Your profiles"))
        if DB.profileName == DB.hiddenProfile then
            note(L("Messprofil – Änderungen werden nicht gespeichert.", "Measuring profile – changes are not saved."), "warning")
        end
        if S.message then
            note(S.message[1], S.message[2])
        end
        bar:Set({ { label = L("Neues Profil", "New profile"), primary = S.mode == nil, enabled = S.mode ~= "new", run = function()
            openForm("new")
        end } })
        flow:Row(bar.frame, Kit.BUTTON_H)
        flow:Gap(8)
        if S.mode then
            local title = S.mode == "new" and L("Neues Profil anlegen", "Create a new profile")
                or S.mode == "copy" and string.format(L("„%s“ duplizieren", "Duplicate \"%s\""), S.source)
                or string.format(L("„%s“ umbenennen", "Rename \"%s\""), S.source)
            local okLabel = S.mode == "rename" and L("Umbenennen", "Rename")
                or S.mode == "copy" and L("Duplizieren", "Duplicate") or L("Anlegen", "Create")
            local def = { title = title, placeholder = L("Name des Profils", "Profile name"),
                text = S.formText or "", okLabel = okLabel, error = S.formError, onOk = submitForm,
                onChange = function(text)
                    S.formText = text
                end, onCancel = function()
                    closeForm()
                    refresh()
                end }
            if S.mode == "new" then
                local values = { { "", L("Leeres Profil", "Empty profile") } }
                for i = 1, #names do
                    values[#values + 1] = { names[i], string.format(L("Als Kopie von %s", "Copy of %s"), names[i]) }
                end
                def.select = { values = values, current = S.copyOf, onPick = function(value)
                    S.copyOf = value
                    refresh()
                end }
            end
            local height = form:Set(def, flow.inner)
            form.frame:Show()
            flow:Row(form.frame, height)
            flow:Gap(10)
        else
            form.frame:Hide()
        end
        for i = 1, #names do
            local name = names[i]
            local row = rows:Next()
            local count = DB.UsedBy(name)
            local sub = string.format(L("Wird von %d Charakter(en) verwendet.", "Used by %d character(s)."), count)
            if name == DEFAULT then
                sub = L("Das Standardprofil ist geschützt und kann weder gelöscht noch umbenannt werden.",
                    "The default profile is protected and can be neither deleted nor renamed.")
            end
            row:Set({ title = name, current = name == DB.profileName,
                tag = name == DB.profileName and L("Aktiv für diesen Charakter", "Active for this character") or nil,
                sub = sub, buttons = profileButtons(name) })
            flow:Row(row.frame, Kit.ROW_H)
            flow:Gap(6)
        end
        flow:Gap(8)

        -- the settings that differ from the default; the list opens where the search shows its results
        header(L("Meine Änderungen", "My changes"))
        if S.stale or S.changed == nil then
            S.changed = #Schema.Modified()
        end
        local changed = S.changed
        note(changed == 0 and L("Alle Einstellungen stehen auf dem Standard.", "All settings are at their default.")
            or changed == 1 and L("Eine Einstellung weicht vom Standard ab.", "1 setting differs from the default.")
            or string.format(L("%d Einstellungen weichen vom Standard ab.", "%d settings differ from the default."), changed),
            "muted")
        changesBar:Set({ { label = L("Anzeigen", "Show"), enabled = changed > 0, run = function()
            Config.ShowChanges()
        end } })
        flow:Row(changesBar.frame, Kit.BUTTON_H)
        flow:Gap(10)

        header(L("Exportieren", "Export"))
        local chosen = S.exportName or DB.profileName
        if chosen == DB.hiddenProfile then
            chosen = names[1] or DEFAULT -- the measuring profile is not listed
        end
        local cached = S.export
        local exists = false
        for i = 1, #names do
            exists = exists or names[i] == chosen
        end
        if S.stale or not cached or cached.name ~= chosen or not exists then
            local text, err = DB.Export(chosen)
            if not text then
                S.exportName, chosen = nil, names[1] or DEFAULT
                text, err = DB.Export(chosen)
            end
            cached = { name = chosen, text = text, err = err }
            S.export = cached
        end
        local text, err = cached.text, cached.err
        S.stale = false
        exportRow:Set({ title = L("Profil", "Profile"),
            sub = string.format(L("Der Text enthält die Einstellungen und den Profilnamen „%s“, keine Chatinhalte.",
                "The text holds the settings and the profile name \"%s\", no chat content."), chosen),
            select = { values = profileValues(), current = chosen, onPick = function(value)
                S.exportName = value
                refresh()
            end } })
        flow:Row(exportRow.frame, Kit.ROW_H)
        flow:Gap(8)
        if exportArea.value ~= (text or err or "") then
            exportArea:SetText(text or err or "")
        end
        exportArea:Fit(flow.inner)
        flow:Row(exportArea.frame, 96)
        flow:Gap(4)
        note(L("Klicke in das Feld, um den ganzen Text zu markieren, und kopiere ihn mit Strg+C.",
            "Click in the field to select the whole text, then copy it with Ctrl+C."), "muted")
        flow:Gap(10)

        header(L("Importieren", "Import"))
        note(L("Füge den Text eines exportierten Profils ein.",
            "Paste the text of an exported profile."),
            "muted")
        importArea:Fit(flow.inner)
        flow:Row(importArea.frame, 96)
        flow:Gap(8)
        nameEdit.frame:ClearAllPoints()
        nameEdit.frame:SetPoint("TOPLEFT", child, "TOPLEFT", Kit.PAD, -flow.y)
        flow.y = flow.y + 26 + 8
        local collision = currentCollision()
        importBar:Set({ { label = L("Importieren", "Import"), primary = collision == nil, run = doImport } })
        flow:Row(importBar.frame, Kit.BUTTON_H)
        flow:Gap(4)
        if collision then
            -- the existing profile that would be replaced, before anything is written
            note(string.format(collision.active
                and L("Das Profil „%s“ gibt es schon und ist für diesen Charakter aktiv. Wird von %d Charakter(en) verwendet.",
                    "The profile \"%s\" already exists and is active for this character. Used by %d character(s).")
                or L("Das Profil „%s“ gibt es schon. Wird von %d Charakter(en) verwendet.",
                    "The profile \"%s\" already exists. Used by %d character(s)."), collision.target, collision.users),
                "warning")
            collisionBar:Set({
                { label = L("Überschreiben", "Overwrite"), danger = true,
                    confirm = L("Wirklich überschreiben?", "Really overwrite?"), run = overwriteImport },
                { label = L("Als Kopie importieren", "Import as a copy"), primary = true, enabled = collision.copy ~= nil,
                    run = copyImport },
                { label = L("Abbrechen", "Cancel"), run = function()
                    S.collision = nil
                    refresh()
                end },
            })
            collisionBar.frame:Show()
            flow:Row(collisionBar.frame, Kit.BUTTON_H)
            flow:Gap(4)
        else
            collisionBar.frame:Hide()
        end
        if S.importMessage then
            note(S.importMessage[1], S.importMessage[2])
        end
    end

    page.onShow = function()
        S.stale = true
    end
    page.onHide = function()
        S.message, S.importMessage, S.collision = nil, nil, nil
    end
    page.ui = { rows = rows, notes = notes, bar = bar, changesBar = changesBar, form = form, exportRow = exportRow, exportArea = exportArea,
        importArea = importArea, nameEdit = nameEdit, importBar = importBar, collisionBar = collisionBar, state = S }
    return page
end

Config.RegisterCustomPage("profiles", build, { static = true })
