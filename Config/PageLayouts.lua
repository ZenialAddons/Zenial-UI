local ADDON, ns = ...

local DB, L, Config, Schema = ns.DB, ns.L, ns.Config, ns.Schema
local Kit = Config.Kit

-- Layouts of the active profile: list, activate, duplicate, rename, delete, create from a preset and the
-- automatic switch per situation. Switching only ever selects a layout; it never changes one.

Schema.Page({ id = "layouts", order = 700, icon = "layout",
    title = L("Layouts", "Layouts"),
    desc = L("Positionen und Größen der Oberfläche als Layouts verwalten und je Situation automatisch wechseln.",
        "Manage positions and sizes of the interface as layouts and switch them automatically per situation."),
})

local DEFAULT = "Default"
local SITUATIONS = { "solo", "party", "raid", "pvp" }

local function trim(text)
    return string.match(text or "", "^%s*(.-)%s*$")
end

-- "<style>:<situation>:<ROLE>" as "ZENIAL Modern, Solo, Schaden" with the names the setup wizard uses; any other key as is.
local function presetLabel(key)
    if key == "default" then
        return L("Standard", "Default")
    end
    local Presets = ns.Presets
    local style, situation, role
    if Presets and Presets.Parse then
        style, situation, role = Presets.Parse(key)
    end
    if not style then
        return tostring(key)
    end
    local theme = ns.Themes and ns.Themes.presets and ns.Themes.presets[style]
    local roleText = ns.Setup and ns.Setup.ROLE_TEXT and ns.Setup.ROLE_TEXT[role]
    local situationName = Presets.LayoutNames and Presets.LayoutNames()[situation]
    return (theme and theme.title or style) .. ", " .. (situationName or situation) .. ", " .. (roleText and roleText[1] or role)
end

local function presetValues()
    local keys = {}
    if ns.Presets and ns.Presets.Keys then
        keys = ns.Presets.Keys() -- the layouts are built when first needed, so Layout.presets lists only some of them
    else
        for key in pairs(ns.Layout.presets) do
            if key ~= "default" then
                keys[#keys + 1] = key
            end
        end
        table.sort(keys)
    end
    table.insert(keys, 1, "default")
    local values = {}
    for i = 1, #keys do
        values[i] = { keys[i], presetLabel(keys[i]) }
    end
    return values
end

local function layoutValues()
    local values = { { "", L("Keines", "None") } }
    local names = ns.Layout.Names()
    for i = 1, #names do
        values[#values + 1] = { names[i], names[i] }
    end
    return values
end

local function build(content)
    local S = { formBase = "default" }
    local page = Kit.Page("layouts", content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local rows = Kit.Pool(function() return Kit.ListRow(child) end)
    local autoRows = Kit.Pool(function() return Kit.ListRow(child) end)
    local bar = Kit.Bar(child)
    local form = Kit.Form(child)

    local function refresh()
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
        S.mode, S.source, S.formText, S.formError = nil, nil, nil, nil
    end

    local function submitForm(text)
        local name = trim(text)
        local ok, err
        if S.mode == "new" then
            ok, err = ns.Layout.Create(name, S.formBase)
        elseif S.mode == "copy" then
            ok, err = ns.Layout.Copy(S.source, name)
        else
            ok, err = ns.Layout.Rename(S.source, name)
        end
        if not ok then
            S.formText, S.formError = text, err
            refresh()
            return
        end
        S.message = { string.format(S.mode == "rename" and L("Das Layout heißt jetzt „%s“.", "The layout is now called \"%s\".")
            or L("Das Layout „%s“ wurde angelegt.", "The layout \"%s\" was created."), name), "success" }
        closeForm()
        refresh()
    end

    local function openForm(mode, source)
        S.mode, S.source, S.formError, S.message = mode, source, nil, nil
        if mode == "copy" then
            S.formText = source .. L(" Kopie", " copy")
        elseif mode == "rename" then
            S.formText = source
        else
            S.formText = ""
        end
        refresh()
    end

    local function layoutButtons(name, active)
        local protected = name == DEFAULT
        return {
            { label = L("Aktivieren", "Activate"), enabled = name ~= active, run = function()
                local ok, err = ns.Layout.Activate(name)
                S.message = ok and { string.format(L("Das Layout „%s“ wird verwendet.", "The layout \"%s\" is now in use."), name),
                    "success" } or { err, "danger" }
                refresh()
            end },
            { label = L("Duplizieren", "Duplicate"), run = function()
                openForm("copy", name)
            end },
            { label = L("Umbenennen", "Rename"), enabled = not protected, run = function()
                openForm("rename", name)
            end },
            { label = L("Löschen", "Delete"), danger = true, enabled = not protected,
                confirm = L("Wirklich löschen?", "Really delete?"), run = function()
                    local ok, err = ns.Layout.Delete(name)
                    S.message = ok and { string.format(L("Das Layout „%s“ wurde gelöscht.", "The layout \"%s\" was deleted."), name),
                        "success" } or { err, "danger" }
                    refresh()
                end },
        }
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        rows:Reset()
        autoRows:Reset()
        local Layout = ns.Layout
        local manual = DB.Get("activeLayout")
        local active = Layout.active or manual
        local auto = DB.Get("auto.enabled") == true
        local names = Layout.Names()
        local layouts = DB.Get("layouts")

        header(L("Deine Layouts", "Your layouts"))
        note(L("Ein Layout speichert nur, was von seiner Vorlage abweicht. Das Layout „Default“ ist immer vorhanden.",
            "A layout stores only what differs from its preset. The layout \"Default\" is always there."), "muted")
        if auto and active ~= manual then
            note(string.format(L("„%s“ ist gerade durch den automatischen Wechsel in Verwendung. Deine manuelle Wahl ist „%s“.",
                "\"%s\" is in use right now because of automatic switching. Your manual choice is \"%s\"."), active, manual),
                "warning")
        end
        if S.message then
            note(S.message[1], S.message[2])
        end
        local ok, why = Kit.EditorState()
        bar:Set({
            { label = L("Neues Layout", "New layout"), enabled = S.mode ~= "new", run = function()
                S.formBase = "default"
                openForm("new")
            end },
            { label = L("Layout bearbeiten", "Edit layout"), primary = true, enabled = ok, run = Kit.OpenEditor },
        })
        flow:Row(bar.frame, Kit.BUTTON_H)
        flow:Gap(6)
        if not ok then
            note(why, "muted")
        end
        flow:Gap(4)
        if S.mode then
            local title = S.mode == "new" and L("Neues Layout anlegen", "Create a new layout")
                or S.mode == "copy" and string.format(L("„%s“ duplizieren", "Duplicate \"%s\""), S.source)
                or string.format(L("„%s“ umbenennen", "Rename \"%s\""), S.source)
            local okLabel = S.mode == "rename" and L("Umbenennen", "Rename")
                or S.mode == "copy" and L("Duplizieren", "Duplicate") or L("Anlegen", "Create")
            local def = { title = title, placeholder = L("Name des Layouts", "Layout name"), text = S.formText or "",
                okLabel = okLabel, error = S.formError, onOk = submitForm,
                onChange = function(text)
                    S.formText = text
                end, onCancel = function()
                    closeForm()
                    refresh()
                end }
            if S.mode == "new" then
                def.select = { values = presetValues(), current = S.formBase, onPick = function(value)
                    S.formBase = value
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
            local entry = layouts and layouts[name]
            local sub = string.format(L("Vorlage: %s", "Preset: %s"), presetLabel(entry and entry.base or "default"))
            local tag
            if name == active then
                tag = auto and active ~= manual and L("In Verwendung (automatisch)", "In use (automatic)")
                    or L("In Verwendung", "In use")
            end
            if auto and name == manual and active ~= manual then
                sub = sub .. " · " .. L("Deine manuelle Wahl; gerade vom automatischen Wechsel überdeckt.",
                    "Your manual choice; currently covered by automatic switching.")
            elseif not auto and name == manual and active ~= manual then
                sub = sub .. " · " .. L("Wird nach dem Kampf angewendet.", "Applied after combat.")
            end
            if name == DEFAULT then
                sub = sub .. "\n" .. L("Geschützt: kann weder gelöscht noch umbenannt werden.",
                    "Protected: it can be neither deleted nor renamed.")
            end
            row:Set({ title = name, current = name == active, tag = tag, sub = sub,
                buttons = layoutButtons(name, active) })
            flow:Row(row.frame, Kit.ROW_H)
            flow:Gap(6)
        end
        flow:Gap(8)

        header(L("Automatischer Wechsel", "Automatic switching"))
        note(L("Der automatische Wechsel ändert nie den Inhalt eines Layouts. Er wählt nur, welches Layout gilt, und wartet dafür auf das Ende des Kampfes.",
            "Automatic switching never changes the content of a layout. It only chooses which layout applies, and waits for the end of combat."),
            "muted")
        local row = autoRows:Next()
        row:Set({ title = L("Automatisch wechseln", "Switch automatically"),
            sub = L("Wählt je nach Situation das Layout aus der Liste unten.",
                "Picks the layout from the list below according to the situation."),
            switch = { on = auto, onChange = function(value)
                DB.Set("auto.enabled", value)
            end } })
        flow:Row(row.frame, Kit.ROW_H)
        flow:Gap(6)
        for i = 1, #SITUATIONS do
            local key = SITUATIONS[i]
            row = autoRows:Next()
            row:Set({ title = Kit.SituationName(key),
                sub = string.format(L("Layout für die Situation „%s“.", "Layout for the situation \"%s\"."), Kit.SituationName(key)),
                select = { values = layoutValues(), current = DB.Get("auto." .. key) or "", onPick = function(value)
                    DB.Set("auto." .. key, value)
                end } })
            flow:Row(row.frame, Kit.ROW_H)
            flow:Gap(6)
        end
    end

    local function onSetting(path)
        if type(path) == "string" and (path == "layouts" or path == "activeLayout" or string.sub(path, 1, 5) == "auto.") then
            page:Refresh()
        end
    end

    page.onShow = function(p)
        p:Listen({ "ZUI_LAYOUT_CHANGED", "ZUI_SITUATION_CHANGED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
            "ZUI_EDITOR" }, function()
                p:Refresh()
            end)
        p:Listen({ "ZUI_SETTING_CHANGED" }, onSetting)
    end
    page.onHide = function()
        S.message = nil
    end
    page.ui = { rows = rows, autoRows = autoRows, notes = notes, bar = bar, form = form, state = S }
    return page
end

Config.RegisterCustomPage("layouts", build)
