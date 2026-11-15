local ADDON, ns = ...

local C, D, L, Config, Schema = ns.C, ns.D, ns.L, ns.Config, ns.Schema
local GF = ns.GroupFrames
local Kit = Config.Kit

local max = math.max

-- The click binding editor: one custom page below the group frames page. It lists the bindings of the character's
-- class (mouse button, modifier, action, spell or the first line of the macro; edit, remove) and holds the form to
-- add or change one. A spell is chosen from the character's spell book (searchable by name; no id is typed). Frames
-- are made when the page is first shown; it listens for SPELLS_CHANGED only while it is visible.

Schema.Page({ id = "groupframes.clicks", parent = "groupframes", order = 30, icon = "group", module = "groupframes",
    title = L("Klickbelegung", "Click casting"),
    desc = L("Zauber, Ziel, Fokus und Makros auf Mausklicks der Gruppen- und Raidframes legen.",
        "Put spells, target, focus and macros on mouse clicks of the party and raid frames.") })

local ROW_H = 44
local ICON = 28
local MAX_SPELL_ROWS = 30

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

local function className(class)
    local names = {
        WARRIOR = L("Krieger", "Warrior"), PALADIN = L("Paladin", "Paladin"), PRIEST = L("Priester", "Priest"),
        SHAMAN = L("Schamane", "Shaman"), DRUID = L("Druide", "Druid"), ROGUE = L("Schurke", "Rogue"),
        MAGE = L("Magier", "Mage"), WARLOCK = L("Hexenmeister", "Warlock"), HUNTER = L("Jäger", "Hunter"),
    }
    return names[class] or class
end

-- Spells: names and icons come from the cooldowns module when it is loaded, from the client otherwise. -------------------

local UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

local function spellName(id)
    if ns.CD and ns.CD.Name then
        return ns.CD.Name(id)
    end
    local name = C.guard("groupframes.spellname", function()
        return C_Spell.GetSpellName(id)
    end)
    if type(name) == "string" and name ~= "" and not C.secret(name) then
        return name
    end
    return string.format(L("Zauber %d", "Spell %d"), id)
end

-- The rank text of a spell ("Rank 3"), when the client has one; empty otherwise.
local function spellRank(id)
    if type(C_Spell) ~= "table" or type(C_Spell.GetSpellSubtext) ~= "function" then
        return ""
    end
    local rank = C.guard("groupframes.spellrank", C_Spell.GetSpellSubtext, id)
    if type(rank) == "string" and not C.secret(rank) then
        return rank
    end
    return ""
end

-- The name, followed by the rank in parentheses when there is one.
local function withRank(name, rank)
    if type(rank) == "string" and rank ~= "" and not C.secret(rank) then
        return name .. " (" .. rank .. ")"
    end
    return name
end

local function spellLabel(id)
    return withRank(spellName(id), spellRank(id))
end

local function spellIcon(id)
    if ns.CD and ns.CD.Texture then
        return ns.CD.Texture(id)
    end
    local texture = C.guard("groupframes.spellicon", function()
        return C_Spell.GetSpellTexture(id)
    end)
    if texture == nil or C.secret(texture) then
        return UNKNOWN_ICON
    end
    return texture
end

-- Every active spell of the spell book whose name contains `search` (all when it is empty): { { id, name, texture } }.
-- The cooldowns module's list serves a search text; without one it would hold back spells with short cooldowns, so
-- the whole book is walked here (a minimal copy of that walk).
local function walkBook(search)
    local out = {}
    local book = C_SpellBook
    if type(book) ~= "table" or type(book.GetNumSpellBookSkillLines) ~= "function"
        or type(book.GetSpellBookSkillLineInfo) ~= "function" or type(book.GetSpellBookItemInfo) ~= "function" then
        return out, false
    end
    local lines = book.GetNumSpellBookSkillLines()
    if type(lines) ~= "number" or C.secret(lines) then
        return out, false
    end
    local enum = Enum
    local player = type(enum) == "table" and type(enum.SpellBookSpellBank) == "table" and enum.SpellBookSpellBank.Player or 0
    local SPELL = type(enum) == "table" and type(enum.SpellBookItemType) == "table" and enum.SpellBookItemType.Spell or 1
    local needle = string.lower(search or "")
    local seen = {}
    for line = 1, lines do
        local info = book.GetSpellBookSkillLineInfo(line)
        if type(info) == "table" and not info.shouldHide and not info.isGuild and not info.offSpecID then
            local first, num = info.itemIndexOffset, info.numSpellBookItems
            if type(first) == "number" and type(num) == "number" then
                for slot = first + 1, first + num do
                    local item = book.GetSpellBookItemInfo(slot, player)
                    local id = type(item) == "table" and item.spellID or nil
                    if type(id) == "number" and not C.secret(id) and item.itemType == SPELL and not item.isPassive
                        and not item.isOffSpec and not seen[id]
                        and not (type(book.IsSpellBookItemLowRank) == "function"
                            and book.IsSpellBookItemLowRank(slot, player) == true) then
                        seen[id] = true
                        local name = item.name
                        if type(name) ~= "string" or C.secret(name) then
                            name = spellName(id)
                        end
                        if needle == "" or string.find(string.lower(name), needle, 1, true) then
                            out[#out + 1] = { id = id, name = name, rank = item.subName, texture = item.iconID or UNKNOWN_ICON }
                        end
                    end
                end
            end
        end
    end
    return out, true
end

local function spellList(search)
    if search ~= "" and ns.CD and ns.CD.BookList then
        return ns.CD.BookList(search)
    end
    return walkBook(search)
end

-- A row: icon, title, a status line and right-aligned buttons. -------------------------------------------------------------

local Row = {}
Row.__index = Row

function Row:Set(def)
    local f = self.frame
    self.icon:SetTexture(def.texture or UNKNOWN_ICON)
    self.icon:SetShown(def.texture ~= false)
    self.name:SetText(def.title or "")
    self.status:SetText(def.status or "")
    Kit.SetColor(self.status, def.statusColor or "muted")
    local list = def.buttons or {}
    for i = 1, max(#list, #self.buttons) do
        local b = self.buttons[i]
        if i <= #list then
            if not b then
                b = Kit.Button(f)
                self.buttons[i] = b
            end
            b:Configure(list[i])
            b.frame:Show()
        elseif b then
            b.frame:Hide()
        end
    end
    local x = 10
    for i = #list, 1, -1 do
        local b = self.buttons[i]
        b.frame:ClearAllPoints()
        b.frame:SetPoint("RIGHT", f, "RIGHT", -x, 0)
        x = x + (b.frame:GetWidth() or 80) + 6
    end
    local left = def.texture ~= false and ICON + 20 or 12
    self.name:ClearAllPoints()
    self.name:SetPoint("TOPLEFT", f, "TOPLEFT", left, -7)
    self.name:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(x + 6), -7)
    self.status:ClearAllPoints()
    self.status:SetPoint("TOPLEFT", f, "TOPLEFT", left, -24)
    self.status:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(x + 6), -24)
end

local function newRow(parent)
    local r = setmetatable({ buttons = {} }, Row)
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    r.frame = f
    r.icon = f:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ICON, ICON)
    r.icon:SetPoint("LEFT", f, "LEFT", 10, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.name = Kit.Text(f, "strong", "label", "text")
    r.name:SetWordWrap(false)
    r.status = Kit.Text(f, "body", "small", "muted")
    r.status:SetWordWrap(false)
    return r
end

-- Three labelled selects in one frame: mouse button, modifier, action.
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

local function firstLine(text)
    local line = string.match(text or "", "^[^\r\n]*") or ""
    if #line > 60 then
        line = string.sub(line, 1, 57) .. "..."
    end
    return line
end

local function copy(list)
    local out = {}
    for i = 1, #list do
        out[i] = list[i]
    end
    return out
end

-- The page ------------------------------------------------------------------------------------------------------------------

local function build(content)
    local S = { button = 1, mods = "", action = "spell", search = "", macro = "" }
    local page = Kit.Page("groupframes.clicks", content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local listRows = Kit.Pool(function() return newRow(child) end)
    local spellRows = Kit.Pool(function() return newRow(child) end)
    local fields = newFields(child)
    local search = Kit.Edit(child, 300, L("Zauber im Zauberbuch suchen", "Search your spell book"))
    local area = Kit.TextArea(child)
    area.edit:SetMaxLetters(GF.MAX_MACRO)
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
                text = text .. " – " .. L("nicht bekannt", "not known")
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

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        listRows:Reset()
        spellRows:Reset()
        local class = GF.ClickClass()
        local function hideForm()
            fields.frame:Hide()
            search.frame:Hide()
            area.frame:Hide()
            formBar.frame:Hide()
            restoreBar.frame:Hide()
        end
        if not class then
            header(L("Klickbelegung", "Click casting"))
            note(L("Die Klasse deines Charakters ist noch nicht bekannt.", "Your character's class is not known yet."), "muted")
            hideForm()
            return
        end
        local mouse, mods, actions = mouseNames(), modNames(), actionNames()
        local status, list = GF.ClickStatus(class)

        header(string.format(L("Klickbelegung für %s", "Click casting for %s"), className(class)))
        note(L("Mit einer Klickbelegung wirkst du einen Zauber oder eine Aktion per Mausklick auf ein Gruppen- oder Raidframe; das Frame bestimmt das Ziel. Ohne eigene Belegung wählt der Linksklick das Ziel und der Rechtsklick öffnet das Menü. Die Liste gilt für jeden Charakter dieser Klasse in diesem Profil.",
            "A click binding casts a spell or runs an action with a mouse click on a party or raid frame; the frame supplies the target. Without your own binding the left click selects the target and the right click opens the menu. The list applies to every character of this class in this profile."),
            "muted")
        note(L("Wichtig: Blizzards eigene Klickbelegungen haben auf derselben Maustaste mit demselben Umschalter Vorrang vor diesen. Du findest sie im Spiel im Zauberbuch unter „Klickbelegung“, sofern dein Client sie anbietet; dort Belegtes überstimmt die Liste hier.",
            "Important: Blizzard's own click bindings take priority over these on the same mouse button with the same modifier. You find them in the game's spell book under \"Click casting\" if your client offers it; whatever is set there overrules this list."),
            "accent")

        header(string.format(L("Aktuelle Belegungen (%d von %d)", "Current bindings (%d of %d)"), #list, GF.MAX_CLICKS))
        if S.message then
            note(S.message[1], S.message[2])
        end
        if #list == 0 then
            note(L("Keine eigenen Belegungen: Linksklick wählt das Ziel, Rechtsklick öffnet das Menü.",
                "No bindings of your own: left click selects the target, right click opens the menu."), "muted")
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
            note(L("Ziel wählen und Menü öffnen sind nur beim einfachen Links- und Rechtsklick ohne Umschalttaste möglich, weil Blizzards Klickbelegung sie für andere Tasten und Umschalter nicht ausführt.",
                "Select target and Open the menu are only available for a plain left or right click without a modifier, because Blizzard's click binding does not run them for other buttons and modifiers."),
                "muted")
        end

        search.frame:Hide()
        area.frame:Hide()
        if S.action == "spell" then
            note(S.spell and string.format(L("Gewählter Zauber: %s", "Chosen spell: %s"), spellLabel(S.spell))
                or L("Noch kein Zauber gewählt. Suche unten einen Zauber aus deinem Zauberbuch.",
                    "No spell chosen yet. Search your spell book below."), S.spell and "accent" or "muted")
            search.frame:Show()
            search.frame:ClearAllPoints()
            search.frame:SetPoint("TOPLEFT", child, "TOPLEFT", Kit.PAD, -flow.y)
            flow.y = flow.y + 26 + 8
            local found, ok = spellList(S.search)
            if not ok then
                note(L("Das Zauberbuch lässt sich im Moment nicht lesen.", "The spell book cannot be read right now."), "danger")
            elseif #found == 0 then
                note(L("Kein passender Zauber gefunden.", "No matching spell found."), "muted")
            end
            for i = 1, math.min(#found, MAX_SPELL_ROWS) do
                local spell = found[i]
                local row = spellRows:Next()
                row:Set({ texture = spell.texture, title = withRank(spell.name, spell.rank),
                    status = spell.id == S.spell and L("gewählt", "chosen") or "", statusColor = "accent",
                    buttons = { { label = L("Wählen", "Choose"), enabled = spell.id ~= S.spell, run = function()
                        S.spell = spell.id
                        refresh()
                    end } } })
                flow:Row(row.frame, ROW_H)
                flow:Gap(4)
            end
            if #found > MAX_SPELL_ROWS then
                note(string.format(L("Es gibt %d Treffer; die ersten %d werden gezeigt. Grenze die Suche ein.",
                    "There are %d matches; the first %d are shown. Narrow the search."), #found, MAX_SPELL_ROWS), "muted")
            end
        elseif S.action == "macro" then
            note(string.format(L("Makrotext (höchstens %d Zeichen). Ein Makro erhält vom Frame keine Einheit und wirkt sonst auf dein aktuelles Ziel: Nenne die Einheit unter der Maus selbst, zum Beispiel /cast [@mouseover] <Zaubername>",
                "Macro text (at most %d characters). A macro gets no unit from the frame and otherwise acts on your current target: name the unit under the mouse yourself, for example /cast [@mouseover] <spell name>"),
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

    area.onChange = function(text)
        if #text > GF.MAX_MACRO then
            text = string.sub(text, 1, GF.MAX_MACRO)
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
    end
    page.ui = { listRows = listRows, spellRows = spellRows, notes = notes, bar = formBar, restore = restoreBar,
        fields = fields, search = search, area = area, state = S }
    return page
end

Config.RegisterCustomPage("groupframes.clicks", build)
