local ADDON, ns = ...

local D, L, Config, CD, DB = ns.D, ns.L, ns.Config, ns.CD, ns.DB
local Kit = Config.Kit

local max = math.max

-- The spell list editor: one custom page per cooldown group. It shows the stored list of the character's class
-- (icon, name, known or not, move up, move down, remove), the add list taken from the character's spell book
-- (searchable by name), and the two template buttons. No spell id is ever typed. Frames are made when the page is
-- first shown; the page listens for SPELLS_CHANGED only while it is visible (Kit.Page removes the listeners on hide).

local ROW_H = 44
local ICON = 28
local MAX_ADD_ROWS = 40

-- A spell row: icon, name, a status line and right-aligned buttons.
local SpellRow = {}
SpellRow.__index = SpellRow

function SpellRow:Set(def)
    local f = self.frame
    self.icon:SetTexture(def.texture or CD.UNKNOWN_ICON)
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
    self.name:ClearAllPoints()
    self.name:SetPoint("TOPLEFT", f, "TOPLEFT", ICON + 20, -7)
    self.name:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(x + 6), -7)
    self.status:ClearAllPoints()
    self.status:SetPoint("TOPLEFT", f, "TOPLEFT", ICON + 20, -24)
    self.status:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(x + 6), -24)
end

local function newRow(parent)
    local r = setmetatable({ buttons = {} }, SpellRow)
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

-- The page -----------------------------------------------------------------------------------------------------------------

local function className(class)
    local names = {
        WARRIOR = L("Krieger", "Warrior"), PALADIN = L("Paladin", "Paladin"), PRIEST = L("Priester", "Priest"),
        SHAMAN = L("Schamane", "Shaman"), DRUID = L("Druide", "Druid"), ROGUE = L("Schurke", "Rogue"),
        MAGE = L("Magier", "Mage"), WARLOCK = L("Hexenmeister", "Warlock"), HUNTER = L("Jäger", "Hunter"),
    }
    return names[class] or class
end

local function indexOf(list, id)
    for i = 1, #list do
        if list[i] == id then
            return i
        end
    end
end

local function copy(list)
    local out = {}
    for i = 1, #(list or {}) do
        out[i] = list[i]
    end
    return out
end

local function build(n, content)
    local S = { search = "" }
    local page = Kit.Page("cooldowns.list" .. n, content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local listRows = Kit.Pool(function() return newRow(child) end)
    local addRows = Kit.Pool(function() return newRow(child) end)
    local bar = Kit.Bar(child)
    local search = Kit.Edit(child, 300, L("Zauber im Zauberbuch suchen", "Search your spell book"))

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
    end

    local function store(list, class, message)
        local ok = CD.SetList(n, list, class)
        S.message = ok and message or { L("Die Liste konnte nicht gespeichert werden.", "The list could not be saved."),
            "danger" }
        refresh()
    end

    local function listButtons(list, class, i)
        return {
            { label = L("Hoch", "Up"), enabled = i > 1, run = function()
                local out = copy(list)
                out[i - 1], out[i] = out[i], out[i - 1]
                store(out, class, nil)
            end },
            { label = L("Runter", "Down"), enabled = i < #list, run = function()
                local out = copy(list)
                out[i + 1], out[i] = out[i], out[i + 1]
                store(out, class, nil)
            end },
            { label = L("Entfernen", "Remove"), danger = true, run = function()
                local out = copy(list)
                table.remove(out, i)
                store(out, class, nil)
            end },
        }
    end

    local function addButton(list, class, id)
        local full = #list >= CD.MAX_SPELLS
        local inList = indexOf(list, id) ~= nil
        return { { label = inList and L("Enthalten", "Included") or L("Hinzufügen", "Add"),
            enabled = not inList and not full, run = function()
                local out = copy(list)
                out[#out + 1] = id
                store(out, class, { string.format(L("„%s“ wurde zur Liste hinzugefügt.", "\"%s\" was added to the list."),
                    CD.Name(id)), "success" })
            end } }
    end

    -- The template adds what is missing and leaves the entries and their order alone, so nothing is lost and nothing is asked.
    local function templateButton(label, kind)
        return { label = label, run = function()
            local r = CD.ApplyTemplate(n, kind)
            if r == nil then
                S.message = { L("Dein Charakter kennt keinen Zauber dieser Vorlage. Die Liste bleibt unverändert.",
                    "Your character does not know any spell of this template. The list stays unchanged."), "danger" }
            elseif r == false then
                S.message = { L("Die Liste konnte nicht gespeichert werden.", "The list could not be saved."), "danger" }
            elseif r.added > 0 and r.skipped > 0 then
                S.message = { string.format(L("Aus der Vorlage hinzugefügt: %d. Weitere passen nicht mehr in die Liste (höchstens %d).",
                    "Added from the template: %d. More do not fit in the list (at most %d)."), r.added, CD.MAX_SPELLS), "muted" }
            elseif r.added > 0 then
                S.message = { string.format(L("Aus der Vorlage hinzugefügt: %d.", "Added from the template: %d."), r.added),
                    "success" }
            elseif r.skipped > 0 then
                S.message = { string.format(L("Die Liste ist voll (höchstens %d). Weitere Zauber der Vorlage passen nicht mehr.",
                    "The list is full (at most %d). More spells of the template do not fit."), CD.MAX_SPELLS), "muted" }
            else
                S.message = { L("Die Liste enthält die Zauber der Vorlage schon.",
                    "The list already holds the spells of the template."), "muted" }
            end
            refresh()
        end }
    end

    local function clearButton(list, class)
        return { label = L("Liste leeren", "Clear list"), confirm = L("Liste leeren?", "Clear the list?"),
            enabled = #list > 0, run = function()
                store({}, class, { L("Die Liste wurde geleert.", "The list was cleared."), "success" })
            end }
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        listRows:Reset()
        addRows:Reset()
        local class = CD.Class()
        if not class then
            header(L("Zauberliste", "Spell list"))
            note(L("Die Klasse deines Charakters ist noch nicht bekannt.", "Your character's class is not known yet."),
                "muted")
            bar.frame:Hide()
            search.frame:Hide()
            return
        end
        bar.frame:Show()
        search.frame:Show()
        local source = CD.Source(n)
        if source ~= "own" then
            -- the group follows Blizzard's list: it is shown, not edited; it can become the player's own list
            local shownList, origin = CD.Effective(n, class)
            local ids = copy(shownList)
            header(string.format(L("Zauberliste für %s", "Spell list for %s"), className(class)))
            note(string.format(L("Diese Gruppe zeigt Blizzards Liste „%s“.", "This group shows Blizzard's \"%s\" list."),
                CD.BlizzardListName(source)), "muted")
            if origin == "fallback" then
                note(L("Blizzards Liste ist leer oder nicht lesbar. Bis dahin zeigt die Gruppe die Klassenvorlage.",
                    "Blizzard's list is empty or unreadable. Until then the group shows the class template."), "muted")
            end
            bar:Set({
                { label = L("Als eigene Liste übernehmen", "Copy as own list"), enabled = true, run = function()
                    if CD.SetList(n, ids, class) == true
                        and DB.Set("modules.cooldowns.groups." .. CD.KEY[n] .. ".source", "own") then
                        S.message = { L("Die Liste ist jetzt deine eigene.", "The list is now your own."), "success" }
                    else
                        S.message = { L("Die Liste konnte nicht gespeichert werden.", "The list could not be saved."),
                            "danger" }
                    end
                    refresh()
                end },
            })
            flow:Row(bar.frame, Kit.BUTTON_H)
            flow:Gap(8)
            if S.message then
                note(S.message[1], S.message[2])
            end
            header(string.format(L("Aktuelle Zauber (%d von %d)", "Current spells (%d of %d)"), #ids, CD.MAX_SPELLS))
            for i = 1, #ids do
                local id = ids[i]
                local known = CD.Known(id)
                local row = listRows:Next()
                row:Set({ texture = CD.Texture(id), title = CD.Name(id),
                    status = known and L("bekannt", "known") or L("nicht bekannt", "not known"),
                    statusColor = known and "success" or "muted", buttons = {} })
                flow:Row(row.frame, ROW_H)
                flow:Gap(4)
            end
            search.frame:Hide()
            return
        end
        local list = copy(CD.List(n, class))

        header(string.format(L("Zauberliste für %s", "Spell list for %s"), className(class)))
        note(L("Die Liste gilt für alle Charaktere dieser Klasse in diesem Profil. Unbekannte Zauber erscheinen nicht in der Gruppe.",
            "The list applies to all characters of this class in this profile. Unknown spells do not show in the group."),
            "muted")
        bar:Set({
            templateButton(L("Vorlage Offensiv", "Template offensive"), "offensive"),
            templateButton(L("Vorlage Defensiv", "Template defensive"), "defensive"),
            clearButton(list, class),
        })
        flow:Row(bar.frame, Kit.BUTTON_H)
        flow:Gap(8)
        if S.message then
            note(S.message[1], S.message[2])
        end

        header(string.format(L("Aktuelle Zauber (%d von %d)", "Current spells (%d of %d)"), #list, CD.MAX_SPELLS))
        if #list == 0 then
            note(L("Die Liste ist leer. Füge unten Zauber hinzu oder nimm eine Vorlage.",
                "The list is empty. Add spells below or take a template."), "muted")
        end
        for i = 1, #list do
            local id = list[i]
            local known = CD.Known(id)
            local row = listRows:Next()
            row:Set({ texture = CD.Texture(id), title = CD.Name(id),
                status = known and L("bekannt", "known") or L("nicht bekannt", "not known"),
                statusColor = known and "success" or "muted", buttons = listButtons(list, class, i) })
            flow:Row(row.frame, ROW_H)
            flow:Gap(4)
        end
        flow:Gap(8)

        header(L("Zauber hinzufügen", "Add spells"))
        note(L("Ohne Suchtext erscheinen Zauber mit längerer Abklingzeit. Mit Suchtext erscheinen alle Zauber, deren Name passt.",
            "Without search text, spells with a longer cooldown appear. With search text, every spell whose name matches appears."),
            "muted")
        search.frame:ClearAllPoints()
        search.frame:SetPoint("TOPLEFT", child, "TOPLEFT", Kit.PAD, -flow.y)
        flow.y = flow.y + 26 + 8
        local found, ok = CD.BookList(S.search)
        if not ok then
            note(L("Das Zauberbuch lässt sich im Moment nicht lesen.", "The spell book cannot be read right now."),
                "danger")
        elseif #found == 0 then
            note(L("Kein passender Zauber gefunden.", "No matching spell found."), "muted")
        end
        for i = 1, math.min(#found, MAX_ADD_ROWS) do
            local spell = found[i]
            local row = addRows:Next()
            local inList = indexOf(list, spell.id) ~= nil
            row:Set({ texture = spell.texture, title = spell.name,
                status = inList and L("bereits in der Liste", "already in the list") or "",
                statusColor = "accent", buttons = addButton(list, class, spell.id) })
            flow:Row(row.frame, ROW_H)
            flow:Gap(4)
        end
        if #found > MAX_ADD_ROWS then
            note(string.format(L("Es gibt %d Treffer, die ersten %d werden gezeigt. Grenze die Suche ein.",
                "There are %d matches and the first %d are shown. Narrow the search."), #found, MAX_ADD_ROWS), "muted")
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
    page.ui = { listRows = listRows, addRows = addRows, notes = notes, bar = bar, search = search, state = S }
    return page
end

-- The list page of a tracked element (Verfolgte Stärkungseffekte, Verfolgte Leisten): with the source "own" the stored list of
-- the class (move up, move down, remove) and, below it, the effects the class can track (add). With Blizzard's arrangement the
-- list is shown, not edited, and can become the player's own. No spell id is ever typed.
local function buildTracked(kind, pageId, content)
    local S = {}
    local page = Kit.Page(pageId, content)
    local child = page.scroll.child
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local listRows = Kit.Pool(function() return newRow(child) end)
    local addRows = Kit.Pool(function() return newRow(child) end)
    local bar = Kit.Bar(child)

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
    end

    local function store(list, class, message)
        local ok = CD.SetTrackedList(kind, list, class)
        S.message = ok and message or { L("Die Liste konnte nicht gespeichert werden.", "The list could not be saved."),
            "danger" }
        refresh()
    end

    -- the choice that answers to a spell id (its own, an override or a linked one)
    local function choiceOf(choices, id)
        for i = 1, #choices do
            if choices[i].spellID == id then
                return choices[i]
            end
            for j = 1, #choices[i].ids do
                if choices[i].ids[j] == id then
                    return choices[i]
                end
            end
        end
    end

    page.build = function(p)
        local flow = p.flow
        headers:Reset()
        notes:Reset()
        listRows:Reset()
        addRows:Reset()
        local class = CD.Class()
        if not class then
            header(L("Liste", "List"))
            note(L("Die Klasse deines Charakters ist noch nicht bekannt.", "Your character's class is not known yet."),
                "muted")
            bar.frame:Hide()
            return
        end
        bar.frame:Show()
        local choices = CD.TrackedChoices(kind)
        header(string.format(L("Liste für %s", "List for %s"), className(class)))
        if CD.TrackedSource(kind) ~= "own" then
            local shown = CD.TrackedEl.Resolve(kind)
            local ids = {}
            for i = 1, #shown do
                ids[i] = shown[i].spellID
            end
            note(L("Das Element zeigt Blizzards Anordnung.", "The element shows Blizzard's arrangement."), "muted")
            bar:Set({
                { label = L("Als eigene Liste übernehmen", "Copy as own list"), enabled = true, run = function()
                    if CD.SetTrackedList(kind, ids, class) == true
                        and DB.Set("modules.cooldowns." .. CD.TRACKED_KEY[kind] .. ".source", "own") then
                        S.message = { L("Die Liste ist jetzt deine eigene.", "The list is now your own."), "success" }
                    else
                        S.message = { L("Die Liste konnte nicht gespeichert werden.", "The list could not be saved."),
                            "danger" }
                    end
                    refresh()
                end },
            })
            flow:Row(bar.frame, Kit.BUTTON_H)
            flow:Gap(8)
            if S.message then
                note(S.message[1], S.message[2])
            end
            for i = 1, #ids do
                local row = listRows:Next()
                row:Set({ texture = CD.Texture(ids[i]), title = CD.Name(ids[i]), status = "", buttons = {} })
                flow:Row(row.frame, ROW_H)
                flow:Gap(4)
            end
            return
        end
        local list = copy(CD.TrackedList(kind, class))
        bar:Set({
            { label = L("Liste leeren", "Clear list"), confirm = L("Liste leeren?", "Clear the list?"),
                enabled = #list > 0, run = function()
                    store({}, class, { L("Die Liste wurde geleert.", "The list was cleared."), "success" })
                end },
        })
        flow:Row(bar.frame, Kit.BUTTON_H)
        flow:Gap(8)
        if S.message then
            note(S.message[1], S.message[2])
        end
        header(string.format(L("Aktuelle Effekte (%d von %d)", "Current effects (%d of %d)"), #list, CD.MAX_SPELLS))
        if #list == 0 then
            note(L("Die Liste ist leer. Füge unten Effekte hinzu.", "The list is empty. Add effects below."), "muted")
        end
        for i = 1, #list do
            local id = list[i]
            local known = choiceOf(choices, id) ~= nil or CD.Known(id)
            local row = listRows:Next()
            row:Set({ texture = CD.Texture(id), title = CD.Name(id),
                status = known and L("bekannt", "known") or L("nicht bekannt", "not known"),
                statusColor = known and "success" or "muted",
                buttons = {
                    { label = L("Hoch", "Up"), enabled = i > 1, run = function()
                        local out = copy(list)
                        out[i - 1], out[i] = out[i], out[i - 1]
                        store(out, class, nil)
                    end },
                    { label = L("Runter", "Down"), enabled = i < #list, run = function()
                        local out = copy(list)
                        out[i + 1], out[i] = out[i], out[i + 1]
                        store(out, class, nil)
                    end },
                    { label = L("Entfernen", "Remove"), danger = true, run = function()
                        local out = copy(list)
                        table.remove(out, i)
                        store(out, class, nil)
                    end },
                } })
            flow:Row(row.frame, ROW_H)
            flow:Gap(4)
        end
        flow:Gap(8)
        header(L("Effekte hinzufügen", "Add effects"))
        if #choices == 0 then
            note(L("Dein Charakter hat keine verfolgbaren Effekte.", "Your character has no effects to track."), "muted")
        end
        local full = #list >= CD.MAX_SPELLS
        for i = 1, #choices do
            local entry = choices[i]
            local inList = false
            for j = 1, #list do
                if choiceOf({ entry }, list[j]) then
                    inList = true
                end
            end
            local row = addRows:Next()
            row:Set({ texture = CD.Texture(entry.spellID), title = CD.Name(entry.spellID),
                status = inList and L("bereits in der Liste", "already in the list") or "", statusColor = "accent",
                buttons = { { label = inList and L("Enthalten", "Included") or L("Hinzufügen", "Add"),
                    enabled = not inList and not full, run = function()
                        local out = copy(list)
                        out[#out + 1] = entry.spellID
                        store(out, class, { string.format(L("„%s“ wurde zur Liste hinzugefügt.",
                            "\"%s\" was added to the list."), CD.Name(entry.spellID)), "success" })
                    end } } })
            flow:Row(row.frame, ROW_H)
            flow:Gap(4)
        end
    end

    page.onShow = function(p)
        p:Listen({ "SPELLS_CHANGED", "ZUI_PROFILE_CHANGED" }, refresh)
    end
    page.onHide = function()
        S.message = nil
    end
    page.ui = { listRows = listRows, addRows = addRows, notes = notes, bar = bar, state = S }
    return page
end

for n = 1, CD.GROUPS do
    Config.RegisterCustomPage("cooldowns.list" .. n, function(content)
        return build(n, content)
    end)
end

for _, kind in ipairs(CD.TRACKED) do
    local pageId = kind == "buffs" and "cooldowns.trackedbuffslist" or "cooldowns.trackedbarslist"
    Config.RegisterCustomPage(pageId, function(content)
        return buildTracked(kind, pageId, content)
    end)
end
