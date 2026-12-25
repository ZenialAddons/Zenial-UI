local ADDON, ns = ...

local C, D, L, Config, Schema = ns.C, ns.D, ns.L, ns.Config, ns.Schema
local GF = ns.GroupFrames
local Kit = Config.Kit
local SP = GF.SpellPicker
local ROW_H = SP.ROW_H
local className, spellLabel, spellIcon, withRank, copy, newRow = SP.ClassName, SP.Label, SP.Icon, SP.WithRank, SP.Copy, SP.NewRow

local max = math.max

-- The click binding editor and the quick spell lists: one custom page below the group frames page, two views chosen by pills.
-- The quick spell view is the list of the spells of the character's class for the row beside every member (ActionSpells.lua).
-- The click binding editor: It lists the bindings of the character's
-- class (mouse button, modifier, action, spell or the first line of the macro; edit, remove) and holds the form to
-- add or change one. A spell is chosen from the character's spell book (searchable by name; no id is typed). Frames
-- are made when the page is first shown; it listens for SPELLS_CHANGED only while it is visible.

Schema.Page({ id = "groupframes.clicks", parent = "groupframes", order = 30, icon = "group", module = "groupframes",
    title = L("Klicks und Schnellzauber", "Clicks and quick spells"),
    desc = L("Mausklicks belegen und Schnellzauber für Gruppen- und Raidframes wählen.",
        "Bind mouse clicks and choose quick spells for group and raid frames.") })

local function mouseNames()
    return { L("Links", "Left"), L("Rechts", "Right"), L("Mitte", "Middle"), L("Taste 4", "Button 4"),
        L("Taste 5", "Button 5") }
end

local function modNames()
    return {
        [""] = L("Keine", "None"), shift = L("Umschalt", "Shift"), ctrl = L("Strg", "Ctrl"), alt = L("Alt", "Alt"),
        ["ctrl-shift"] = L("Strg + Umschalt", "Ctrl + Shift"), ["alt-shift"] = L("Alt + Umschalt", "Alt + Shift"),
        ["alt-ctrl"] = L("Alt + Strg", "Alt + Ctrl"), ["alt-ctrl-shift"] = L("Alt + Strg + Umschalt", "Alt + Ctrl + Shift"),
    }
end

local function actionNames()
    return {
        target = L("Ziel wählen", "Select target"), menu = L("Menü öffnen", "Open the menu"),
        focus = L("Fokus setzen", "Set focus"), assist = L("Assistieren", "Assist"),
        spell = L("Zauber", "Spell"), macro = L("Makro", "Macro"),
    }
end

local function newFields(parent)
    local box = { frame = CreateFrame("Frame", nil, parent), labels = {}, selects = {} }
    for i = 1, 3 do
        box.labels[i] = Kit.Text(box.frame, "body", "small", "muted")
        box.labels[i]:SetPoint("TOPLEFT", box.frame, "TOPLEFT", (i - 1) * 190, 0)
        box.selects[i] = Kit.Select(box.frame, 180)
        box.selects[i].frame:SetPoint("TOPLEFT", box.frame, "TOPLEFT", (i - 1) * 190, -18)
    end
    return box
end

local DISPEL_NAMES = function()
    return { Magic = L("Magie", "Magic"), Curse = L("Fluch", "Curse"), Disease = L("Krankheit", "Disease"),
        Poison = L("Gift", "Poison") }
end

local function firstLine(text)
    local line = string.match(text or "", "^[^\r\n]*") or ""
    if #line > 60 then
        line = string.sub(line, 1, 57) .. "..."
    end
    return line
end

-- The page ------------------------------------------------------------------------------------------------------------------

local function build(content)
    local S = { button = 1, mods = "", action = "spell", search = "", macro = "", view = "clicks" }
    local Q = { search = "" } -- the quick spell view: search text, the open choice { section, index }, a message
    S.q = Q
    local page = Kit.Page("groupframes.clicks", content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local listRows = Kit.Pool(function() return newRow(child) end)
    local spellRows = Kit.Pool(function() return newRow(child) end)
    local bars = Kit.Pool(function() return Kit.Bar(child) end)
    local tabs = Config.PillRow(child)
    local qSearch = Kit.Edit(child, 300, L("Zauber im Zauberbuch suchen", "Search your spell book"))
    local fields = newFields(child)
    local search = Kit.Edit(child, 300, L("Zauber im Zauberbuch suchen", "Search your spell book"))
    local area = Kit.TextArea(child)
    area.edit:SetMaxLetters(GF.MAX_MACRO)
    -- the limit of the macro is in bytes (the check in Clicks.lua counts bytes), the field above counts characters
    if type(area.edit.SetMaxBytes) == "function" then
        area.edit:SetMaxBytes(GF.MAX_MACRO)
    end
    local formBar = Kit.Bar(child)
    local restoreBar = Kit.Bar(child)
    local counter

    local function refresh()
        page:Refresh()
    end

    local function header(text)
        local h = headers:Next()
        h:Set(text)
        page.flow:Row(h.frame, 38)
    end

    local function note(text, key)
        local item = notes:Next()
        local height = item:Set(text, key, page.flow.inner)
        page.flow:Row(item.frame, height + 4)
        return item
    end

    local function reset()
        S.button, S.mods, S.action, S.search, S.macro = 1, "", "spell", "", ""
        S.spell, S.editing = nil, nil
        search.edit:SetText("")
        area:SetText("")
    end

    local function say(text, key)
        S.message = { text, key or "success" }
    end

    local function store(list, class)
        if GF.SetClickList(class, list) then
            return true
        end
        say(L("Die Belegung konnte nicht gespeichert werden.", "The binding could not be saved."), "danger")
        return false
    end

    local function save(class)
        local entry = { button = S.button, mods = S.mods, action = S.action }
        if S.action == "spell" then
            if not S.spell then
                say(L("Wähle zuerst einen Zauber.", "Choose a spell first."), "danger")
                return refresh()
            end
            entry.spell = S.spell
        elseif S.action == "macro" then
            if string.gsub(S.macro, "%s", "") == "" then
                say(L("Gib zuerst einen Makrotext ein.", "Enter a macro text first."), "danger")
                return refresh()
            end
            entry.macro = S.macro
        end
        local list = GF.ClickList(class)
        local out, placed, replaced = {}, false, false
        for i = 1, #list do
            local e = list[i]
            local same = e.button == entry.button and e.mods == entry.mods
            if i == S.editing or same then
                if same and i ~= S.editing then
                    replaced = true
                end
                if not placed then
                    out[#out + 1] = entry
                    placed = true
                end
            else
                out[#out + 1] = e
            end
        end
        if not placed then
            if #out >= GF.MAX_CLICKS then
                say(string.format(L("Die Liste ist voll (höchstens %d Belegungen).", "The list is full (at most %d bindings)."),
                    GF.MAX_CLICKS), "danger")
                return refresh()
            end
            out[#out + 1] = entry
        end
        if store(out, class) then
            say(replaced and L("Die bisherige Belegung dieser Taste wurde ersetzt.", "The earlier binding of this button was replaced.")
                or L("Die Belegung wurde gespeichert.", "The binding was saved."))
            reset()
        end
        refresh()
    end

    local function edit(i, entry)
        S.editing = i
        S.button, S.mods, S.action = entry.button, entry.mods, entry.action
        S.spell = entry.spell
        S.macro = entry.macro or ""
        S.search = ""
        search.edit:SetText("")
        area:SetText(S.macro)
        S.message = nil
        refresh()
    end

    local function remove(i, class)
        local out = copy(GF.ClickList(class))
        table.remove(out, i)
        if S.editing then
            reset()
        end
        if store(out, class) then
            say(L("Die Belegung wurde entfernt.", "The binding was removed."))
        end
        refresh()
    end

    local function describe(entry, known)
        local names = actionNames()
        if entry.action == "spell" then
            local name = type(entry.spell) == "number" and spellLabel(entry.spell) or tostring(entry.spell)
            local text = names.spell .. ": " .. name
            if not known then
                text = text .. " (" .. L("nicht bekannt", "not known") .. ")"
            end
            return text
        elseif entry.action == "macro" then
            return names.macro .. ": " .. firstLine(entry.macro)
        end
        return names[entry.action]
    end

    local function selectDef(values, current, onPick)
        return { values = values, current = current, onPick = onPick }
    end


    -- The quick spell view ---------------------------------------------------------------------------------------------------

    local LIM = GF.ACTIONS_LIMITS

    -- an editable copy of the stored list of the class
    local function quickList(class)
        local stored = GF.ActionSpellList(class) or {}
        local function copyEntries(list)
            local out = {}
            for i, e in ipairs(list or {}) do
                out[i] = { spell = e.spell, label = e.label, familyKey = e.familyKey }
            end
            return out
        end
        return { fixed = copyEntries(stored.fixed), dispels = copyEntries(stored.dispels), buffs = copyEntries(stored.buffs),
            revive = stored.revive }
    end

    -- stores the list (an empty one removes it): only through the validated way of ActionSpells.lua
    local function quickStore(class, list)
        local out = {}
        if #list.fixed > 0 then out.fixed = list.fixed end
        if #list.dispels > 0 then out.dispels = list.dispels end
        if #list.buffs > 0 then out.buffs = list.buffs end
        out.revive = list.revive
        Q.pick = nil
        Q.message = nil
        if not GF.SetActionSpells(class, next(out) ~= nil and out or nil) then
            Q.message = { L("Die Liste konnte nicht gespeichert werden.", "The list could not be saved."), "danger" }
            return false
        end
        return true
    end

    local function known(id)
        return GF.ResolveSpell(id) ~= nil
    end

    local function listHas(list, id)
        for i = 1, #list do
            if list[i].spell == id then
                return true
            end
        end
        return false
    end

    -- Puts `entry` into `list` (at `index`, else at the end up to `max`); false with a message when it does not fit.
    local function putEntry(list, index, entry, max)
        for i = 1, #list do
            if list[i].spell == entry.spell and i ~= index then
                Q.message = { L("Dieser Zauber steht schon in der Liste.", "This spell is already in the list."), "danger" }
                return false
            end
        end
        if index then
            list[index] = entry
        elseif #list < max then
            list[#list + 1] = entry
        else
            Q.message = { L("Die Liste ist voll.", "The list is full."), "danger" }
            return false
        end
        return true
    end

    local function startPick(section, index)
        Q.pick = { section = section, index = index }
        Q.search = ""
        qSearch.edit:SetText("")
        Q.message = nil
        refresh()
    end

    -- the buffs the character can put on a member by a single target chain: { { key, spell, chain } }, a family with several
    -- chains (blessings) once for every chain it knows
    local function buffChoices()
        local out = {}
        for _, fam in ipairs(GF.MissingBuffs.Families()) do
            if fam.cast then
                out[#out + 1] = { key = fam.key, spell = fam.cast, set = fam.set }
            elseif fam.ambiguous then
                for c = 1, #fam.chainSets do
                    if fam.bests[c] then
                        out[#out + 1] = { key = fam.key, spell = fam.bests[c], set = fam.chainSets[c] }
                    end
                end
            end
        end
        return out
    end

    local function pickSpell(class, pick, id)
        local list = quickList(class)
        local ok
        if pick.section == "fixed" then
            ok = putEntry(list.fixed, nil, { spell = id }, LIM.fixed[2])
        elseif pick.section == "dispel" then
            ok = putEntry(list.dispels, pick.index, { spell = id }, LIM.context[2])
        elseif pick.section == "revive" then
            list.revive, ok = id, true
        end
        if ok then
            quickStore(class, list)
        end
        refresh()
    end

    local function pickBuff(class, pick, choice)
        local list = quickList(class)
        if putEntry(list.buffs, pick.index, { spell = choice.spell, familyKey = choice.key }, LIM.missing[2]) then
            quickStore(class, list)
        end
        refresh()
    end

    local function move(class, name, i, to)
        local list = quickList(class)
        list[name][i], list[name][to] = list[name][to], list[name][i]
        quickStore(class, list)
        refresh()
    end

    local function dropEntry(class, name, i)
        local list = quickList(class)
        if name == "revive" then
            list.revive = nil
        else
            table.remove(list[name], i)
        end
        quickStore(class, list)
        refresh()
    end

    -- one section: header, rows, the button to add; the choice opens below it
    local function section(p, class, name, title, entries, max, rowDef, pickTitle, opts)
        local flow = p.flow
        opts = opts or {}
        header(title)
        if opts.intro then
            note(opts.intro, "muted")
        end
        for i = 1, #entries do
            local def = rowDef(entries[i], i)
            local row = listRows:Next()
            row:Set(def)
            flow:Row(row.frame, ROW_H)
            flow:Gap(4)
        end
        local bar = bars:Next()
        local add = opts.buffs and L("Buff hinzufügen", "Add a buff")
            or max == 1 and L("Zauber wählen", "Choose a spell") or L("Zauber hinzufügen", "Add a spell")
        bar:Set({ { label = add, enabled = #entries < max, run = function() startPick(name, nil) end } })
        flow:Row(bar.frame, Kit.BUTTON_H)
        flow:Gap(8)
        if Q.pick and Q.pick.section == name then
            header(pickTitle)
            -- the way out stands above the choice, beside the search field: the list below it can be long
            local cancel = bars:Next()
            cancel:Set({ { label = L("Abbrechen", "Cancel"), run = function()
                Q.pick = nil
                refresh()
            end } })
            if opts.buffs then
                flow:Row(cancel.frame, Kit.BUTTON_H)
                flow:Gap(8)
                local choices = buffChoices()
                if #choices == 0 then
                    note(L("Dein Charakter kennt keinen passenden Buff.", "Your character knows no suitable buff."), "muted")
                end
                for _, choice in ipairs(choices) do
                    local chosen = false
                    for _, e in ipairs(entries) do
                        chosen = chosen or (e.familyKey == choice.key and choice.set[e.spell] == true)
                    end
                    local row = spellRows:Next()
                    row:Set({ texture = spellIcon(choice.spell), title = spellLabel(choice.spell),
                        status = chosen and L("gewählt", "chosen") or "", statusColor = "accent", tip = choice.spell,
                        buttons = { { label = L("Wählen", "Choose"), enabled = not chosen, run = function()
                            pickBuff(class, Q.pick, choice)
                        end } } })
                    flow:Row(row.frame, ROW_H)
                    flow:Gap(4)
                end
            else
                SP.Fill({ flow = flow, search = qSearch, bar = cancel, text = Q.search, rows = spellRows, note = note,
                    onPick = function(id) pickSpell(class, Q.pick, id) end })
            end
            flow:Gap(8)
        end
    end

    local function buildQuick(p, class)
        local list = quickList(class)
        local dispelNames = DISPEL_NAMES()
        header(string.format(L("Schnellzauber für %s", "Quick spells for %s"), className(class)))
        note(L("Die Liste gilt für Gruppe und Raid.", "The list applies to party and raid."), "muted")
        if Q.message then
            note(Q.message[1], Q.message[2])
        end

        local function status(id)
            return known(id) and "" or L("nicht bekannt", "not known"), known(id) and "muted" or "danger"
        end

        section(p, class, "fixed", string.format(L("Feste Zauber (%d von %d)", "Fixed spells (%d of %d)"), #list.fixed,
            LIM.fixed[2]), list.fixed, LIM.fixed[2], function(e, i)
            local text, color = status(e.spell)
            return { texture = spellIcon(e.spell), title = spellLabel(e.spell), status = text, statusColor = color, tip = e.spell,
                buttons = {
                    { label = L("Hoch", "Up"), enabled = i > 1, run = function() move(class, "fixed", i, i - 1) end },
                    { label = L("Runter", "Down"), enabled = i < #list.fixed, run = function() move(class, "fixed", i, i + 1) end },
                    { label = L("Entfernen", "Remove"), danger = true, run = function() dropEntry(class, "fixed", i) end },
                } }
        end, L("Zauber wählen", "Choose a spell"),
            { intro = L("Die Reihenfolge ist die Reihenfolge in der Zeile.", "The order is the order in the row.") })

        local reviveList = list.revive and { { spell = list.revive } } or {}
        section(p, class, "revive", L("Wiederbeleben", "Resurrect"), reviveList, 1, function(e)
            local text, color = status(e.spell)
            return { texture = spellIcon(e.spell), title = spellLabel(e.spell), status = text, statusColor = color, tip = e.spell,
                buttons = {
                    { label = L("Ändern", "Change"), run = function() startPick("revive", 1) end },
                    { label = L("Entfernen", "Remove"), danger = true, run = function() dropEntry(class, "revive", 1) end },
                } }
        end, L("Wiederbelebungszauber wählen", "Choose a resurrection spell"))

        section(p, class, "dispel", string.format(L("Entbannen (%d von %d)", "Dispel (%d of %d)"), #list.dispels,
            LIM.context[2]), list.dispels, LIM.context[2], function(e, i)
            local text, color = status(e.spell)
            if text == "" then
                local types = GF.DispelTypes(e.spell)
                if types then
                    local names = {}
                    for k = 1, #types do
                        names[k] = dispelNames[types[k]] or types[k]
                    end
                    text = L("Entfernt: ", "Removes: ") .. table.concat(names, ", ")
                else
                    text, color = L("Nicht als Entbannen erkannt", "Not recognised as a dispel"), "danger"
                end
            end
            return { texture = spellIcon(e.spell), title = spellLabel(e.spell), status = text, statusColor = color, tip = e.spell,
                buttons = {
                    { label = L("Ändern", "Change"), run = function() startPick("dispel", i) end },
                    { label = L("Entfernen", "Remove"), danger = true, run = function() dropEntry(class, "dispels", i) end },
                } }
        end, L("Entbannzauber wählen", "Choose a dispel spell"))

        section(p, class, "buff", string.format(L("Fehlende Buffs (%d von %d)", "Missing buffs (%d of %d)"), #list.buffs,
            LIM.missing[2]), list.buffs, LIM.missing[2], function(e, i)
            local text, color = status(e.spell)
            return { texture = spellIcon(e.spell), title = spellLabel(e.spell), status = text, statusColor = color, tip = e.spell,
                buttons = {
                    { label = L("Ändern", "Change"), run = function() startPick("buff", i) end },
                    { label = L("Entfernen", "Remove"), danger = true, run = function() dropEntry(class, "buffs", i) end },
                } }
        end, L("Buff wählen", "Choose a buff"), { buffs = true })
    end

    local function layout(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        listRows:Reset()
        spellRows:Reset()
        local class = GF.ClickClass()
        local function hideForm()
            fields.frame:Hide()
            area.frame:Hide()
            formBar.frame:Hide()
            restoreBar.frame:Hide()
        end
        bars:Reset()
        if not class then
            header(L("Klickbelegung", "Click casting"))
            note(L("Die Klasse deines Charakters ist noch nicht bekannt.", "Your character's class is not known yet."), "muted")
            hideForm()
            tabs.frame:Hide()
            return
        end
        tabs.frame:Show()
        tabs:Set({
            { label = L("Klicks", "Clicks"), selected = S.view == "clicks", run = function()
                S.view = "clicks"
                refresh()
            end },
            { label = L("Schnellzauber", "Quick spells"), selected = S.view == "quick", run = function()
                S.view = "quick"
                refresh()
            end },
        })
        flow:Row(tabs.frame, Kit.BUTTON_H)
        flow:Gap(8)
        if S.view == "quick" then
            hideForm()
            buildQuick(p, class)
            return
        end
        local mouse, mods, actions = mouseNames(), modNames(), actionNames()
        local status, list = GF.ClickStatus(class)

        header(string.format(L("Klickbelegung für %s", "Click casting for %s"), className(class)))
        note(L("Das Frame bestimmt das Ziel. Die Liste gilt für jeden Charakter dieser Klasse in diesem Profil.",
            "The frame supplies the target. The list applies to every character of this class in this profile."),
            "muted")
        note(L("Blizzards eigene Klickbelegungen haben bei gleicher Maustaste und gleichem Umschalter Vorrang.",
            "Blizzard's own click bindings take priority on the same mouse button and modifier."),
            "accent")

        header(string.format(L("Aktuelle Belegungen (%d von %d)", "Current bindings (%d of %d)"), #list, GF.MAX_CLICKS))
        if S.message then
            note(S.message[1], S.message[2])
        end
        if #list == 0 then
            note(L("Ohne eigene Belegung wählt der Linksklick das Ziel und der Rechtsklick öffnet das Menü.",
                "Without bindings of your own, left click selects the target and right click opens the menu."), "muted")
        end
        for i = 1, #list do
            local entry = list[i]
            local known = status[i] ~= false
            local row = listRows:Next()
            local title = entry.mods == "" and mouse[entry.button] or (mods[entry.mods] .. " + " .. mouse[entry.button])
            row:Set({ texture = entry.action == "spell" and type(entry.spell) == "number" and spellIcon(entry.spell) or false,
                title = title, status = describe(entry, known), statusColor = known and "muted" or "danger",
                buttons = {
                    { label = L("Bearbeiten", "Edit"), run = function() edit(i, entry) end },
                    { label = L("Entfernen", "Remove"), danger = true, run = function() remove(i, class) end },
                } })
            flow:Row(row.frame, ROW_H)
            flow:Gap(4)
        end
        flow:Gap(8)

        header(S.editing and L("Belegung bearbeiten", "Edit the binding") or L("Belegung hinzufügen", "Add a binding"))
        fields.frame:Show()
        fields.labels[1]:SetText(L("Maustaste", "Mouse button"))
        fields.labels[2]:SetText(L("Umschalttaste", "Modifier"))
        fields.labels[3]:SetText(L("Aktion", "Action"))
        local mouseValues, modValues, actionValues = {}, {}, {}
        for b = 1, 5 do
            mouseValues[b] = { b, mouse[b] }
        end
        for i, m in ipairs(GF.CLICK_MODS) do
            modValues[i] = { m, mods[m] }
        end
        -- target and menu only work on a plain left or right click (GF.ClickActionAllowed)
        local restricted = false
        for _, a in ipairs(GF.CLICK_ACTIONS) do
            if GF.ClickActionAllowed(S.button, S.mods, a) then
                actionValues[#actionValues + 1] = { a, actions[a] }
            else
                restricted = true
            end
        end
        if not GF.ClickActionAllowed(S.button, S.mods, S.action) then
            S.action = "spell"
        end
        fields.selects[1]:Configure(selectDef(mouseValues, S.button, function(v) S.button = v; refresh() end))
        fields.selects[2]:Configure(selectDef(modValues, S.mods, function(v) S.mods = v; refresh() end))
        fields.selects[3]:Configure(selectDef(actionValues, S.action, function(v) S.action = v; refresh() end))
        flow:Row(fields.frame, 50)
        flow:Gap(8)
        if restricted then
            note(L("Ziel wählen und Menü öffnen gehen nur mit einfachem Links- oder Rechtsklick ohne Umschalttaste.",
                "Select target and Open the menu only work with a plain left or right click without a modifier."),
                "muted")
        end

        area.frame:Hide()
        if S.action == "spell" then
            note(S.spell and string.format(L("Gewählter Zauber: %s", "Chosen spell: %s"), spellLabel(S.spell))
                or L("Noch kein Zauber gewählt.", "No spell chosen yet."), S.spell and "accent" or "muted")
            SP.Fill({ flow = flow, search = search, text = S.search, rows = spellRows, note = note,
                chosen = S.spell, onPick = function(id)
                    S.spell = id
                    refresh()
                end })
        elseif S.action == "macro" then
            note(string.format(L("Makrotext, höchstens %d Zeichen. Für die Einheit unter der Maus: /cast [@mouseover] <Zaubername>",
                "Macro text, at most %d characters. For the unit under the mouse: /cast [@mouseover] <spell name>"),
                GF.MAX_MACRO), "muted")
            area.frame:Show()
            flow:Row(area.frame, 96)
            area:Fit(flow.inner)
            if area:GetText() ~= S.macro then
                area:SetText(S.macro)
            end
            counter = note(string.format(L("%d von %d Zeichen", "%d of %d characters"), #S.macro, GF.MAX_MACRO), "muted")
        end

        flow:Gap(8)
        formBar.frame:Show()
        local buttons = { { label = S.editing and L("Speichern", "Save") or L("Hinzufügen", "Add"), primary = true,
            run = function() save(class) end } }
        if S.editing then
            buttons[2] = { label = L("Abbrechen", "Cancel"), run = function()
                reset()
                S.message = nil
                refresh()
            end }
        end
        formBar:Set(buttons)
        flow:Row(formBar.frame, Kit.BUTTON_H)
        flow:Gap(16)

        restoreBar.frame:Show()
        restoreBar:Set({ { label = L("Standard wiederherstellen", "Restore the default"),
            confirm = L("Alle Belegungen löschen?", "Delete all bindings?"), danger = true, enabled = #list > 0,
            run = function()
                reset()
                if store({}, class) then
                    say(L("Die Standardbelegung ist wiederhergestellt.", "The default bindings are restored."))
                end
                refresh()
            end } })
        flow:Row(restoreBar.frame, Kit.BUTTON_H)
    end

    -- The two search fields stay shown while the pass places them again (SP.Fill): hiding an edit box takes its keyboard
    -- focus, and every letter typed refreshes the page. A field that no part of the pass placed is hidden afterwards.
    page.build = function(p)
        search.placed, qSearch.placed = false, false
        layout(p)
        search.frame:SetShown(search.placed)
        qSearch.frame:SetShown(qSearch.placed)
    end

    area.onChange = function(text)
        if #text > GF.MAX_MACRO then
            -- cut at the last complete UTF-8 character and show the stored text in the field
            local cut = GF.MAX_MACRO
            while cut > 0 do
                local b = string.byte(text, cut + 1)
                if not b or b < 0x80 or b >= 0xC0 then
                    break
                end
                cut = cut - 1
            end
            text = string.sub(text, 1, cut)
            area:SetText(text)
        end
        S.macro = text
        if counter and counter.frame:IsVisible() then
            counter.frame:SetText(string.format(L("%d von %d Zeichen", "%d of %d characters"), #text, GF.MAX_MACRO))
        end
    end
    search.onChange = function(text)
        S.search = text or ""
        refresh()
    end
    page.onShow = function(p)
        p:Listen({ "SPELLS_CHANGED", "ZUI_PROFILE_CHANGED" }, refresh)
    end
    page.onHide = function()
        S.message = nil
        Q.message = nil
    end
    qSearch.onChange = function(text)
        Q.search = text or ""
        refresh()
    end
    page.ui = { listRows = listRows, spellRows = spellRows, notes = notes, bar = formBar, restore = restoreBar,
        fields = fields, search = search, area = area, state = S, quick = Q, bars = bars, tabs = tabs, headers = headers,
        qsearch = qSearch }
    return page
end

Config.RegisterCustomPage("groupframes.clicks", build)
