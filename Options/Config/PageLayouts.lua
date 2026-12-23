local ADDON, ns = ...

local DB, E, L, Config, Schema = ns.DB, ns.E, ns.L, ns.Config, ns.Schema
local Kit = Config.Kit

-- Layouts of the active profile (#47: one default for everything, exceptions only on request): what is in use now and why
-- (a switch that waits for the end of combat apart), the list with what each layout is used for, "use as default", edit
-- (held for the editor, the default stays), copy, rename, delete, create from a template, the exceptions in short with the
-- voluntary change to one shared layout, and copying from another profile. The exceptions themselves are edited on the page
-- "Roles and situations" only. Choosing never changes a layout.

Schema.Page({ id = "layouts", order = 30, icon = "layout",
    title = L("Layout", "Layout"),
    tabs = { { "_root", L("Layouts", "Layouts") }, { "smartlayout", L("Smart Layout", "Smart Layout") }, { "hud", L("HUD", "HUD") } },
    desc = L("Positionen und Größen der Oberfläche.",
        "Positions and sizes of the interface."),
})

local DEFAULT = "Default"

local function trim(text)
    return string.match(text or "", "^%s*(.-)%s*$")
end

-- The name of a template key. ns.Presets.Label names every key when it exists; without it (or when it fails) the own reading:
-- "<style>:<situation>:<ROLE>" as "ZENIAL Modern, Solo, Schaden" with the names the setup wizard uses, the shared template
-- "<style>:all[:ROLE][:density]" as "ZENIAL Modern · für alle Situationen" or "ZENIAL Modern · Heiler"; any other key as is.
-- Never fails, whatever the key.
local function presetLabel(key)
    if key == "default" then
        return L("Standard", "Default")
    end
    local Presets = ns.Presets
    if Presets and type(Presets.Label) == "function" then
        local ok, text = pcall(Presets.Label, key)
        if ok and type(text) == "string" and text ~= "" then
            return text
        end
    end
    local style, situation, role
    if Presets and Presets.Parse then
        local ok, a, b, c = pcall(Presets.Parse, key)
        if ok then
            style, situation, role = a, b, c
        end
    end
    if not style then
        return tostring(key)
    end
    local theme = ns.Themes and ns.Themes.presets and ns.Themes.presets[style]
    local styleName = theme and theme.title or tostring(style)
    local roleText = role and ns.Setup and ns.Setup.ROLE_TEXT and ns.Setup.ROLE_TEXT[role]
    local roleName = roleText and roleText[1] or (role and ns.Names and ns.Names.Role(role)) or role
    if situation == (Presets.SHARED or "all") then
        if roleName then
            return styleName .. " · " .. roleName
        end
        return styleName .. " · " .. L("für alle Situationen", "for all situations")
    end
    local names = Presets.LayoutNames and Presets.LayoutNames()
    local situationName = type(names) == "table" and names[situation] or tostring(situation)
    if not roleName then
        return styleName .. ", " .. situationName
    end
    return styleName .. ", " .. situationName .. ", " .. roleName
end
Kit.PresetLabel = presetLabel

-- Words for where a layout is used and why it applies, shared by Layouts, Roles and situations, Start, Diagnostics and the
-- toolbar of the editor. They follow the words of Layout.Describe.
local SCOPE_SITUATIONS = { "solo", "party", "dungeon", "raid", "pvp" }
local SCOPE_ROLES = { "TANK", "HEALER", "DAMAGER" }
local SCOPE_SLOTS = { "all", "solo", "party", "dungeon", "raid", "pvp" }

-- "Heiler, alle Situationen" (a whole role), "Raid als Heiler" (one role in one situation), "Raid, alle Rollen".
function Kit.LayoutScope(role, situation)
    local Names = ns.Names
    if role and situation == "all" then
        return string.format(L("%s, alle Situationen", "%s, all situations"), Names.Role(role))
    elseif role then
        return string.format(L("%s als %s", "%s as %s"), Names.Situation(situation), Names.Role(role))
    end
    return string.format(L("%s, alle Rollen", "%s, all roles"), Names.Situation(situation))
end

-- Every exception of the profile, read only, in a fixed order (every role first, then per role): { path, role (nil for every
-- role), situation ("all" for the whole role), name, missing (the layout does not exist) }.
function Kit.LayoutExceptions()
    local out = {}
    local profile = DB.profile
    local auto = profile and profile.auto
    if type(auto) ~= "table" then
        return out
    end
    local layouts = type(profile.layouts) == "table" and profile.layouts or {}
    local function add(value, path, role, situation)
        if type(value) == "string" and value ~= "" then
            out[#out + 1] = { path = path, role = role, situation = situation, name = value, missing = layouts[value] == nil }
        end
    end
    for i = 1, #SCOPE_SITUATIONS do
        local key = SCOPE_SITUATIONS[i]
        add(auto[key], "auto." .. key, nil, key)
    end
    local roles = type(auto.roles) == "table" and auto.roles or {}
    for i = 1, #SCOPE_ROLES do
        local role = SCOPE_ROLES[i]
        local map = type(roles[role]) == "table" and roles[role]
        for k = 1, map and #SCOPE_SLOTS or 0 do
            local key = SCOPE_SLOTS[k]
            add(map[key], "auto.roles." .. role .. "." .. key, role, key)
        end
    end
    return out
end

-- The undo of emptied exceptions: the change to one shared layout on this page, and earlier exceptions that a new one set to
-- "use the default" (page "Roles and situations", the setup). { list (Layout.ClearExceptions), text, profile }. It belongs to
-- the profile it was made in: a profile change drops it, and it never writes into another profile.
local undo

-- Offers the undo for `list` with `text`; an empty list offers none.
function Kit.OfferExceptionUndo(list, text)
    if type(list) == "table" and #list > 0 then
        undo = { list = list, text = text, profile = DB.profile }
    else
        undo = nil
    end
end

-- The undo on offer for the active profile, or nil.
function Kit.ExceptionUndo()
    if undo and undo.profile ~= DB.profile then
        undo = nil
    end
    return undo
end

function Kit.DropExceptionUndo()
    undo = nil
end

-- Writes the emptied entries back, those still on "use the default" only (a later own choice stays). Returns true and the
-- entries left out because their layout is gone; false without an undo.
function Kit.UndoExceptions()
    local u = Kit.ExceptionUndo()
    undo = nil
    if not u then
        return false, {}
    end
    local list = {}
    for i = 1, #u.list do
        local e = u.list[i]
        if (DB.Get(e.path) or "") == "" then
            list[#list + 1] = e
        end
    end
    local ok, gone = ns.Layout.RestoreExceptions(list)
    return ok == true, gone or {}
end

-- "Gruppe, alle Rollen: Alt · Heiler, alle Situationen: Heiler": the entries of `list` in short.
function Kit.ExceptionList(list)
    local parts = {}
    for i = 1, #(list or {}) do
        parts[i] = Kit.LayoutScope(list[i].role, list[i].situation) .. ": " .. tostring(list[i].name)
    end
    return table.concat(parts, " · ")
end

E.On("ZUI_PROFILE_CHANGED", function()
    undo = nil
end, "config_layouts_undo")

-- What a layout is used for: "Standard für alles" (the default, no exception anywhere), "Standard" (the default beside
-- exceptions), the scopes of its exceptions ("Heiler, alle Situationen · Raid, alle Rollen") or "nicht zugeordnet".
function Kit.LayoutUse(name)
    local Layout = ns.Layout
    local users = Layout.Users(name)
    local parts = {}
    if users.default then
        parts[1] = #Kit.LayoutExceptions() == 0 and L("Standard für alles", "Default for everything") or L("Standard", "Default")
    end
    for i = 1, #users.entries do
        local e = users.entries[i]
        parts[#parts + 1] = Kit.LayoutScope(e.role, e.situation)
    end
    if #parts == 0 then
        return L("nicht zugeordnet", "not assigned")
    end
    if #users.entries > 0 and DB.Get("auto.enabled") ~= true then
        parts[#parts + 1] = L("Ausnahmen aus", "exceptions off")
    end
    return table.concat(parts, " · ")
end

-- Why `name` applies (reason of Layout.Effective or Layout.Status), without the name: "Standard für alles", "Ausnahme: Heiler,
-- alle Situationen", "Ausnahme: Gruppe als Heiler", "Vorübergehend gewählt", "Ersatz, dein Standard fehlt".
function Kit.LayoutReason(reason)
    local kind = type(reason) == "table" and reason.kind or "default"
    if kind == "combo" then
        return string.format(L("Ausnahme: %s", "Exception: %s"), Kit.LayoutScope(reason.role, reason.situation))
    elseif kind == "role" then
        return string.format(L("Ausnahme: %s", "Exception: %s"), Kit.LayoutScope(reason.role, "all"))
    elseif kind == "situation" then
        return string.format(L("Ausnahme: %s", "Exception: %s"), Kit.LayoutScope(nil, reason.situation))
    elseif kind == "held" then
        return L("Vorübergehend gewählt", "Chosen for now")
    elseif kind == "fallback" then
        return L("Ersatz, dein Standard fehlt", "Fallback, your default is missing")
    elseif reason and reason.autoOff then
        return L("Standard, Ausnahmen ausgeschaltet", "Default, exceptions switched off")
    end
    if #Kit.LayoutExceptions() == 0 then
        return L("Standard für alles", "Default for everything")
    end
    local situation, role = reason and reason.askedSituation, reason and reason.askedRole
    if situation and role then
        return string.format(L("Standard, keine Ausnahme für %s", "Default, no exception for %s"), Kit.LayoutScope(role, situation))
    end
    return L("Standard", "Default")
end

-- A layout the setup assistant only tries out (ns.Presets.Trial, when it exists): not listed on the pages.
function Kit.IsTrialLayout(name)
    local Presets = ns.Presets
    local trial = Presets and Presets.Trial
    local fn = type(trial) == "table" and (trial.Is or trial.IsTrial) or Presets and Presets.IsTrial
    if type(fn) ~= "function" then
        return false
    end
    local ok, result = pcall(fn, name)
    return ok and result == true
end

-- The names of the layouts the player sees: Layout.Names without a layout that is only tried out.
function Kit.LayoutNames()
    local names = ns.Layout.Names()
    local out = {}
    for i = 1, #names do
        if not Kit.IsTrialLayout(names[i]) then
            out[#out + 1] = names[i]
        end
    end
    return out
end

-- The default of the profile as the resolution uses it ("Default" when activeLayout names no layout).
function Kit.DefaultLayout()
    local manual = DB.profile and DB.profile.activeLayout
    if ns.Layout.Exists(manual) then
        return manual
    end
    return DEFAULT
end

-- Opens the layout editor on `name` without making it the default (the editor holds it while it is open).
function Kit.EditLayout(name)
    local editor = ns.Editor
    if editor and type(editor.Edit) == "function" then
        return editor.Edit(name, Kit.OpenEditor)
    end
    return Kit.OpenEditor()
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

local function build(content)
    local S = { formBase = "default" }
    local page = Kit.Page("layouts", content)
    local child = page.scroll.child
    local top = Kit.TextLayer(child) -- the notes stand in the section cards: on a layer above them
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(top) end)
    local rows = Kit.Pool(function() return Kit.ListRow(child) end)
    local current = Kit.ListRow(child)
    local copyRow = Kit.Setting(child)
    local copyLayoutRow = Kit.Setting(child)
    local copyBar = Kit.Bar(child)
    local exceptionBar = Kit.Bar(child)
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

    -- "Use as default": only the default changes; the layout it replaces is kept. Says what applies now when an exception or
    -- the end of combat stands between the choice and the switch.
    local function useAsDefault(name)
        local Layout = ns.Layout
        local old = Kit.DefaultLayout()
        local ok, err = Layout.SetDefault(name)
        if not ok then
            S.message = { err, "danger" }
            refresh()
            return
        end
        local text = string.format(L("„%s“ ist jetzt dein Standard.", "\"%s\" is now your default."), name)
        if old ~= name and Layout.Exists(old) then
            text = text .. " " .. string.format(L("„%s“ bleibt erhalten.", "\"%s\" is kept."), old)
        end
        local st = Layout.Status()
        if st.pending then
            text = text .. " " .. L("Der Wechsel folgt nach dem Kampf.", "The switch follows after combat.")
        elseif st.active ~= name and st.active then
            text = text .. " " .. string.format(L("Gerade gilt „%s“: %s.", "\"%s\" applies right now: %s."), st.active,
                Kit.LayoutReason(st.reason))
        end
        S.message = { text, "success" }
        refresh()
    end

    -- The default has changes of its own: replacing it asks once (the layout itself stays).
    local function customized(name)
        local layouts = DB.Get("layouts")
        local entry = layouts and layouts[name]
        return entry ~= nil and type(entry.items) == "table" and next(entry.items) ~= nil
    end

    -- Only what can apply to the layout: the default has no "Use as default", the protected "Default" can neither be renamed
    -- nor deleted (its row says so).
    local function layoutActions(name, defaultName, editorOk)
        local protected = name == DEFAULT
        local actions = {}
        if name ~= defaultName then
            actions[#actions + 1] = { text = L("Als Standard verwenden", "Use as default"),
                confirm = customized(defaultName) and L("Standard ersetzen?", "Replace default?") or nil,
                run = function()
                    useAsDefault(name)
                end }
        end
        actions[#actions + 1] = { text = L("Bearbeiten", "Edit"), rare = true, enabled = editorOk, run = function()
            Kit.EditLayout(name)
        end }
        actions[#actions + 1] = { text = L("Kopieren", "Copy"), rare = true, run = function()
            openForm("copy", name)
        end }
        if not protected then
            actions[#actions + 1] = { text = L("Umbenennen", "Rename"), rare = true, run = function()
                openForm("rename", name)
            end }
            actions[#actions + 1] = { text = L("Löschen", "Delete"), danger = true,
                confirm = L("Wirklich löschen?", "Really delete?"), run = function()
                    local ok, err = ns.Layout.Delete(name)
                    S.message = ok and { string.format(L("Das Layout „%s“ wurde gelöscht.", "The layout \"%s\" was deleted."), name),
                        "success" } or { err, "danger" }
                    refresh()
                end }
        end
        return actions
    end

    -- What applies now: the layout in use (it changes only once the switch happened), why, and a switch that waits for the
    -- end of combat (#43).
    local function currentBlock(flow, st, editorOk, why)
        header(L("Gerade in Verwendung", "In use now"))
        local active = st.active or Kit.DefaultLayout()
        local def = { current = true, actions = { { text = L("Layout bearbeiten", "Edit layout"), primary = true,
            enabled = editorOk, run = Kit.OpenEditor } } }
        if st.pending and st.pending ~= active then
            def.title = string.format(L("Jetzt: %s · nach dem Kampf: %s", "Now: %s · after combat: %s"), active, st.pending)
            def.status, def.statusColor = L("Vorgemerkt", "Queued"), "warning"
            def.sub = string.format(L("„%s“: %s. Der Wechsel folgt nach dem Kampf.", "\"%s\": %s. The switch follows after combat."),
                st.pending, Kit.LayoutReason(st.reason))
        else
            def.title = active
            def.status = L("In Verwendung", "In use")
            def.sub = st.name == active and Kit.LayoutReason(st.reason) or Kit.LayoutUse(active)
        end
        current:Set(def)
        current.frame:Show()
        flow:Row(current.frame, Kit.ROW_H)
        flow:Gap(6)
        if not editorOk then
            note(why, "muted")
        end
        if S.message then
            note(S.message[1], S.message[2])
        end
    end

    -- The exceptions in short: none (one sentence and the way to make one), or how many, whether they are switched off, and
    -- the voluntary change to one shared layout with an undo while the page stays open. They are edited on the page "Roles
    -- and situations" only.
    local function exceptionBlock(flow)
        local Layout = ns.Layout
        header(L("Ausnahmen", "Exceptions"))
        local list = Kit.LayoutExceptions()
        local buttons
        local u = Kit.ExceptionUndo()
        if u then
            note(u.text, "success")
            buttons = { { label = L("Rückgängig", "Undo"), run = function()
                local _, gone = Kit.UndoExceptions()
                S.exceptionMessage = { L("Die Ausnahmen gelten wieder.", "The exceptions apply again."), "success" }
                if #gone > 0 then
                    S.exceptionMessage = { string.format(L("Die Ausnahmen gelten wieder. Ohne Layout, daher nicht zurück: %s",
                        "The exceptions apply again. Without a layout, so not back: %s"), Kit.ExceptionList(gone)), "warning" }
                end
                refresh()
            end } }
        elseif #list == 0 then
            note(L("Alle Rollen und Situationen verwenden deinen Standard.", "Every role and situation uses your default."), "muted")
            buttons = { { label = L("Eigenes Layout für eine Rolle oder Situation …", "Own layout for a role or situation …"),
                run = function()
                    Config.Select("roles")
                end } }
        else
            local missing = 0
            for i = 1, #list do
                if list[i].missing then
                    missing = missing + 1
                end
            end
            note(#list == 1 and L("Für eine Rolle oder Situation gilt ein eigenes Layout.",
                "One role or situation has a layout of its own.")
                or string.format(L("Für %d Rollen oder Situationen gilt ein eigenes Layout.",
                    "%d roles or situations have a layout of their own."), #list), "text")
            if missing > 0 then
                note(missing == 1 and L("Eine davon nennt ein fehlendes Layout und wird übersprungen.",
                    "One of them names a missing layout and is skipped.")
                    or string.format(L("%d davon nennen ein fehlendes Layout und werden übersprungen.",
                        "%d of them name a missing layout and are skipped."), missing), "warning")
            end
            local off = DB.Get("auto.enabled") ~= true
            if off then
                note(L("Die Ausnahmen sind ausgeschaltet: überall gilt dein Standard.",
                    "The exceptions are switched off: your default applies everywhere."), "warning")
            end
            if S.confirmClear then
                note(string.format(L("Alle %d Einträge werden geleert. Deine Layouts bleiben erhalten, keines wird gelöscht.",
                    "All %d entries are emptied. Your layouts stay, none is deleted."), #list), "warning")
                buttons = {
                    { label = L("Umstellen", "Switch"), primary = true, run = function()
                        S.confirmClear = nil
                        local removed = Layout.ClearExceptions()
                        Kit.OfferExceptionUndo(removed, string.format(
                            L("Alle Rollen und Situationen verwenden jetzt „%s“. Kein Layout wurde gelöscht.",
                                "Every role and situation now uses \"%s\". No layout was deleted."), Kit.DefaultLayout()))
                        refresh()
                    end },
                    { label = L("Abbrechen", "Cancel"), run = function()
                        S.confirmClear = nil
                        refresh()
                    end },
                }
            else
                buttons = { { label = L("Ausnahmen bearbeiten", "Edit exceptions"), run = function()
                    Config.Select("roles")
                end } }
                if off then
                    buttons[#buttons + 1] = { label = L("Einschalten", "Switch on"), primary = true, run = function()
                        DB.Set("auto.enabled", true)
                    end }
                end
                buttons[#buttons + 1] = { label = L("Auf ein gemeinsames Layout umstellen", "Switch to one shared layout"),
                    run = function()
                        S.confirmClear = true
                        S.exceptionMessage = nil
                        refresh()
                    end }
            end
        end
        if S.exceptionMessage then
            note(S.exceptionMessage[1], S.exceptionMessage[2])
        end
        exceptionBar:Set(buttons)
        exceptionBar.frame:Show()
        flow:Row(exceptionBar.frame, Kit.BUTTON_H)
        flow:Gap(6)
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        rows:Reset()
        local Layout = ns.Layout
        local st = Layout.Status()
        local active = st.active or Kit.DefaultLayout()
        local defaultName = Kit.DefaultLayout()
        local names = Kit.LayoutNames()
        local layouts = DB.Get("layouts")
        local editorOk, why = Kit.EditorState()

        currentBlock(flow, st, editorOk, why)

        header(L("Deine Layouts", "Your layouts"))
        local top = { { label = L("Neues Layout", "New layout"), enabled = S.mode ~= "new", run = function()
            S.formBase = "default"
            openForm("new")
        end } }
        -- the gallery of finished layouts (setup assistant), only once it exists
        if ns.Setup and type(ns.Setup.OpenGallery) == "function" then
            top[#top + 1] = { label = L("Fertige Layouts ansehen", "Browse finished layouts"), run = function()
                ns.Setup.OpenGallery()
            end }
        end
        bar:Set(top)
        flow:Row(bar.frame, Kit.BUTTON_H)
        flow:Gap(10)
        if S.mode then
            local title = S.mode == "new" and L("Neues Layout anlegen", "Create a new layout")
                or S.mode == "copy" and string.format(L("„%s“ kopieren", "Copy \"%s\""), S.source)
                or string.format(L("„%s“ umbenennen", "Rename \"%s\""), S.source)
            local okLabel = S.mode == "rename" and L("Umbenennen", "Rename")
                or S.mode == "copy" and L("Kopieren", "Copy") or L("Anlegen", "Create")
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
            local tags, tagColor = {}, "accent"
            if name == defaultName then
                tags[#tags + 1] = L("Standard", "Default")
            end
            if name == active then
                tags[#tags + 1] = L("In Verwendung", "In use")
            elseif st.pending == name then
                tags[#tags + 1] = L("Nach dem Kampf", "After combat")
                tagColor = "warning"
            end
            local sub = string.format(L("Verwendet für: %s", "Used for: %s"), Kit.LayoutUse(name)) .. "\n"
                .. string.format(L("Vorlage: %s", "Template: %s"), presetLabel(entry and entry.base or "default"))
            if name == DEFAULT then
                sub = sub .. "\n" .. L("Geschützt: lässt sich weder löschen noch umbenennen.",
                    "Protected: can be neither deleted nor renamed.")
            end
            row:Set({ title = name, current = name == active, status = #tags > 0 and table.concat(tags, " · ") or nil,
                statusColor = tagColor, sub = sub, actions = layoutActions(name, defaultName, editorOk) })
            flow:Row(row.frame, Kit.ROW_H)
            flow:Gap(6)
        end
        flow:Gap(8)

        exceptionBlock(flow)
        flow:Gap(8)

        -- copy a layout: from any profile (the current one first) into the current profile, as a new layout
        if S.copyFor ~= DB.profileName then
            S.copyFor, S.copyProfile, S.copyLayout, S.copyMessage = DB.profileName, nil, nil, nil
        end
        local profiles = DB.Profiles()
        local sources = { { DB.profileName, DB.profileName } }
        for i = 1, #profiles do
            if profiles[i] ~= DB.profileName then
                sources[#sources + 1] = { profiles[i], profiles[i] }
            end
        end
        if not S.copyProfile or not ZenialUIDB.profiles[S.copyProfile] then
            S.copyProfile, S.copyLayout = DB.profileName, nil
        end
        local sourceNames = Layout.ProfileLayoutNames(S.copyProfile)
        local layoutChoices, selected = {}, nil
        for i = 1, #sourceNames do
            local name = sourceNames[i]
            if S.copyProfile ~= DB.profileName or not Kit.IsTrialLayout(name) then
                layoutChoices[#layoutChoices + 1] = { name, name }
                if name == S.copyLayout then
                    selected = name
                end
            end
        end
        S.copyLayout = selected or (layoutChoices[1] and layoutChoices[1][1])
        local sourceLayouts = Layout.ProfileLayouts(S.copyProfile)
        local source = S.copyLayout and sourceLayouts and sourceLayouts[S.copyLayout]
        header(L("Layout aus einem Profil kopieren", "Copy a layout from a profile"))
        copyRow.frame:Show()
        copyLayoutRow.frame:Show()
        copyBar.frame:Show()
        copyRow:Set({ title = L("Quellprofil", "Source profile"),
            sub = string.format(L("Die Kopie kommt in dein aktuelles Profil „%s“.", "The copy goes into your current profile \"%s\"."),
                DB.profileName),
            select = { values = sources, current = S.copyProfile, onPick = function(value)
                S.copyProfile, S.copyLayout = value, nil
                refresh()
            end } })
        flow:Row(copyRow.frame, Kit.ROW_H)
        copyLayoutRow:Set({ title = L("Quelllayout", "Source layout"),
            sub = source and string.format(L("Vorlage: %s", "Template: %s"), presetLabel(source.base or "default")) or nil,
            select = { values = layoutChoices, current = S.copyLayout, enabled = #layoutChoices > 0, onPick = function(value)
                S.copyLayout = value
                refresh()
            end } })
        flow:Row(copyLayoutRow.frame, Kit.ROW_H)
        flow:Gap(6)
        copyBar:Set({ { label = L("Als neues Layout kopieren", "Copy as a new layout"), primary = true, enabled = source ~= nil,
            run = function()
                local from = S.copyLayout
                local ok, result = Layout.CopyFrom(S.copyProfile, from)
                S.copyMessage = ok and { string.format(L("„%s“ wurde als „%s“ in deinem aktuellen Profil angelegt.",
                    "\"%s\" was created as \"%s\" in your current profile."), from, result), "success" } or { result, "danger" }
                refresh()
            end } })
        flow:Row(copyBar.frame, Kit.BUTTON_H)
        flow:Gap(6)
        if S.copyMessage then
            note(S.copyMessage[1], S.copyMessage[2])
        end
    end

    -- The core queues its switch only after writing the default or an entry, so Status() names the queued layout one step
    -- later: a second pass on the next frame shows it.
    local function onSetting(path)
        if type(path) == "string" and (path == "layouts" or path == "activeLayout" or path == "auto"
            or string.sub(path, 1, 5) == "auto.") then
            page:Refresh()
            E.NextFrame("config.layouts.status", function()
                if page.shown then
                    page:Refresh()
                end
            end)
        end
    end

    page.onShow = function(p)
        p:Listen({ "ZUI_LAYOUT_CHANGED", "ZUI_SITUATION_CHANGED", "ZUI_ROLE_CHANGED", "ZUI_PROFILE_CHANGED",
            "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ZUI_EDITOR" }, function()
                p:Refresh()
            end)
        p:Listen({ "ZUI_SETTING_CHANGED" }, onSetting)
    end
    page.onHide = function()
        S.message, S.copyMessage, S.confirmClear, S.exceptionMessage = nil, nil, nil, nil
        Kit.DropExceptionUndo()
    end
    page.ui = { rows = rows, current = current, copyRow = copyRow, copyLayoutRow = copyLayoutRow, copyBar = copyBar,
        exceptionBar = exceptionBar, notes = notes, headers = headers, bar = bar, form = form, state = S }
    return page
end

Config.RegisterCustomPage("layouts", build, { static = true })
