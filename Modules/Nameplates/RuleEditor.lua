local ADDON, ns = ...

local D, L, Config, Schema, NP = ns.D, ns.L, ns.Config, ns.Schema, ns.NP
local Kit = Config.Kit
local R = NP.Rules

local format, concat = string.format, table.concat

-- The settings page "Situationen" below the nameplates page: why a plate gets the design it gets (an example unit
-- in an example place, answered by NP.Rules.Explain), the list of rules and the editor of one rule. A rule is only stored by one
-- write of the whole list (NP.SetRules in DesignBook.lua); what the editor holds before is a private draft.

Schema.Page({ id = "nameplates.rules", parent = "nameplates", order = 20, icon = "nameplate", module = "nameplates",
    title = L("Situationen", "Situations"),
    desc = L("Wechselt das Design je nach Ort, Gruppe, Rolle und Gegner.",
        "Switches the design by place, group, role and enemy.") })

-- Words -------------------------------------------------------------------------------------------------------------------------
-- One table for the summary line of a rule, the editor and the explanation: what a dimension and a value are called.

local W = {}
NP.RuleWords = W

local DIMENSION = {
    instance = L("Ort", "Place"), group = L("Deine Gruppe", "Your group"), role = L("Deine Rolle", "Your role"),
    worldPvp = L("PvP in der offenen Welt", "PvP in the open world"), reaction = L("Haltung", "Reaction"),
    unitType = L("Art", "Type"), classification = L("Rang", "Rank"), quest = L("Gehört zu einer Quest", "Belongs to a quest"),
    combat = L("Im Kampf", "In combat"), target = L("Ist dein Ziel", "Is your target"),
    focus = L("Ist dein Fokus", "Is your focus"), mouseover = L("Unter der Maus", "Under the mouse"),
}

-- the same as a statement that is not true (a yes / no dimension that is "No" or negated)
local NOT = {
    worldPvp = L("kein PvP in der offenen Welt", "no PvP in the open world"),
    quest = L("gehört zu keiner Quest", "belongs to no quest"),
    combat = L("nicht im Kampf", "not in combat"),
    target = L("ist nicht dein Ziel", "is not your target"),
    focus = L("ist nicht dein Fokus", "is not your focus"),
    mouseover = L("nicht unter der Maus", "not under the mouse"),
}

-- the word in front of a value in the summary where the value alone would not say what it is about (every other value is clear)
local PREFIX = { role = L("Rolle", "Role"), classification = L("Rang", "Rank") }

local VALUE = {
    instance = { world = L("Offene Welt", "Open world"), party = L("Dungeon", "Dungeon"), raid = L("Schlachtzug", "Raid"),
        pvp = L("Schlachtfeld", "Battleground"), arena = L("Arena", "Arena"), scenario = L("Szenario", "Scenario") },
    group = { solo = L("Allein", "Alone"), party = L("In einer Gruppe", "In a group"), raid = L("Im Schlachtzug", "In a raid") },
    reaction = { hostile = L("Feindlich", "Hostile"), friendly = L("Freundlich", "Friendly") },
    unitType = { player = L("Spieler", "Player"), npc = "NPC" },
    classification = { normal = "Normal", elite = "Elite", rare = L("Selten", "Rare"), boss = "Boss" },
}

local UNKNOWN = L("Unbekannt", "Unknown")

function W.Dimension(dim)
    return DIMENSION[dim] or UNKNOWN
end

function W.Value(dim, value)
    local def = R.DIMENSIONS[dim]
    if def and def.boolean then
        if value == true then
            return L("Ja", "Yes")
        elseif value == false then
            return L("Nein", "No")
        end
        return UNKNOWN
    elseif dim == "role" then
        return def.set[value] and Kit.RoleName(value) or UNKNOWN
    end
    local words = VALUE[dim]
    return words and words[value] or UNKNOWN
end

-- One condition in words: "Dungeon", "Rolle Tank", "Im Kampf", "nicht Rolle Tank", "nicht im Kampf".
function W.Condition(cond)
    local def = type(cond) == "table" and R.DIMENSIONS[cond.dim]
    if not def then
        return L("unbekannte Bedingung", "unknown condition")
    end
    local text
    if def.boolean then
        if type(cond.is) ~= "boolean" then
            return DIMENSION[cond.dim] .. ": " .. UNKNOWN
        end
        local holds = (cond.is == true) ~= (cond.negate == true)
        return holds and DIMENSION[cond.dim] or NOT[cond.dim]
    end
    text = W.Value(cond.dim, cond.is)
    if PREFIX[cond.dim] then
        text = PREFIX[cond.dim] .. " " .. text
    end
    if cond.negate == true then
        text = L("nicht ", "not ") .. text
    end
    return text
end

-- A group in words: at most `shown` of its entries (a nested group counts as one, in brackets), then "und n weitere".
local SHOWN_TOP, SHOWN_NESTED = 3, 2

local function groupText(group, level, shown)
    if type(group) ~= "table" or type(group.items) ~= "table" or level > 3 then
        return ""
    end
    local parts = {}
    for i = 1, #group.items do
        local item = group.items[i]
        if type(item) == "table" and item.op ~= nil then
            parts[#parts + 1] = "(" .. groupText(item, level + 1, SHOWN_NESTED) .. ")"
        else
            parts[#parts + 1] = W.Condition(item)
        end
    end
    if #parts == 0 then
        return group.op == "any" and L("nie", "never") or L("immer", "always")
    end
    local join = group.op == "any" and L(" oder ", " or ") or L(" und ", " and ")
    if #parts > shown then
        return concat(parts, join, 1, shown) .. join .. format(L("%d weitere", "%d more"), #parts - shown)
    end
    return concat(parts, join)
end

-- The conditions of a rule as one line, e.g. "Dungeon und Rolle Tank"; at most three of them.
function W.Summary(rule)
    return type(rule) == "table" and groupText(rule.when, 1, SHOWN_TOP) or ""
end

local PROBLEM = {
    rule = L("Die Regel ist unlesbar.", "The rule cannot be read."),
    id = L("Die Regel ist beschädigt. Speichere sie neu.", "The rule is damaged. Save it again."),
    name = L("Der Name hat mehr als 60 Zeichen.", "The name has more than 60 characters."),
    enabled = L("Der Schalter der Regel ist unlesbar.", "The switch of the rule cannot be read."),
    priority = L("Die Priorität muss eine ganze Zahl von -100 bis 100 sein.", "The priority must be a whole number from -100 to 100."),
    design = L("Das Design der Regel ist ungültig.", "The design of the rule is not valid."),
    when = L("Die Bedingungen fehlen.", "The conditions are missing."),
    ["when.op"] = L("Eine Untergruppe ist weder „Alle Bedingungen“ noch „Eine der Bedingungen“.",
        "A subgroup is neither \"All conditions\" nor \"Any of the conditions\"."),
    ["when.items"] = L("Die Bedingungen einer Untergruppe sind unlesbar.", "The conditions of a subgroup cannot be read."),
    ["when.item"] = L("Eine Bedingung ist unlesbar.", "A condition cannot be read."),
    ["when.count"] = L("Zu viele Bedingungen: höchstens 16 je Ebene und 48 je Regel.",
        "Too many conditions: at most 16 per level and 48 per rule."),
    ["when.depth"] = L("Untergruppen lassen sich nur eine Ebene tief verschachteln.", "Subgroups can be nested one level deep only."),
    ["when.dim"] = L("Eine Bedingung gibt es nicht mehr.", "A condition no longer exists."),
    ["when.value"] = L("Eine Bedingung hat einen Wert, der nicht passt.", "A condition has a value that does not fit."),
    ["when.negate"] = L("Das „nicht“ einer Bedingung ist unlesbar.", "The \"not\" of a condition cannot be read."),
    full = L("Mehr als 64 Regeln passen nicht ins Profil.", "A profile holds at most 64 rules."),
    list = L("Die Liste der Regeln ist unlesbar.", "The list of rules cannot be read."),
    book = L("Dieses Profil stammt aus einer neueren Version und lässt sich hier nicht ändern.",
        "This profile comes from a newer version and cannot be changed here."),
    write = L("Die Regeln konnten nicht gespeichert werden.", "The rules could not be saved."),
}

local SHORT = {
    rule = L("Regel", "rule"), id = L("beschädigt", "damaged"), name = L("Name", "name"), enabled = L("Schalter", "switch"),
    priority = L("Priorität", "priority"), design = L("Design", "design"), when = L("Bedingungen", "conditions"),
    ["when.op"] = L("Untergruppe", "subgroup"), ["when.items"] = L("Bedingungen", "conditions"), ["when.item"] = L("Bedingung", "condition"),
    ["when.count"] = L("zu viele Bedingungen", "too many conditions"), ["when.depth"] = L("zu tief verschachtelt", "nested too deep"),
    ["when.dim"] = L("Bedingung", "condition"), ["when.value"] = L("Wert", "value"), ["when.negate"] = L("Bedingung", "condition"),
}

-- The problem of a key of NP.Rules.Check (and of NP.SetRules) in words; `short` gives the few words of a marker.
function W.Problem(key, short)
    if short then
        return SHORT[key] or SHORT.rule
    end
    return PROBLEM[key] or PROBLEM.write
end

-- Rules --------------------------------------------------------------------------------------------------------------------------

local EQUAL, deepCopy, trim, listOf = NP.DeepEqual, NP.DeepCopy, NP.Trim, NP.ListCopy

local function storedRules()
    local rules = NP.Book().rules
    return type(rules) == "table" and rules or {}
end

local function validRuleId(id)
    return type(id) == "string" and #id >= 1 and #id <= R.LIMITS.id and id:match("^[%w_]+$") ~= nil
end

local function indexOfId(rules, id)
    for i = 1, #rules do
        if type(rules[i]) == "table" and rules[i].id == id then
            return i
        end
    end
end

local function freeRuleId(rules)
    local taken = {}
    for i = 1, #rules do
        if type(rules[i]) == "table" and type(rules[i].id) == "string" then
            taken[rules[i].id] = true
        end
    end
    local n = 1
    while taken["r" .. n] do
        n = n + 1
    end
    return "r" .. n
end

local function ruleName(rule)
    local name = type(rule) == "table" and rule.name
    if type(name) == "string" and name ~= "" then
        return name
    end
    return L("Ohne Namen", "Unnamed")
end

-- does a group use a dimension of the list (anywhere in it)
local function uses(group, dims)
    if type(group) ~= "table" or type(group.items) ~= "table" then
        return false
    end
    for i = 1, #group.items do
        local item = group.items[i]
        if type(item) == "table" then
            if item.op ~= nil then
                if uses(item, dims) then
                    return true
                end
            elseif dims[item.dim] then
                return true
            end
        end
    end
    return false
end

local COSTLY = { target = true, mouseover = true }

local function countConditions(group)
    local n = 0
    if type(group) ~= "table" or type(group.items) ~= "table" then
        return n
    end
    for i = 1, #group.items do
        local item = group.items[i]
        if type(item) == "table" then
            if item.op ~= nil then
                n = n + countConditions(item)
            else
                n = n + 1
            end
        end
    end
    return n
end

-- A condition that is added: the first thing the player can change.
local function newCondition()
    return { dim = "instance", is = "party" }
end

local MODES = { all = true, any = true }

-- A group as the editor holds it: a text mode, a list of entries that are tables, levels beyond the limit dropped; everything else
-- the group carries stays.
local function normalGroup(group, level, state)
    local out = {}
    for key, value in pairs(group) do
        if key ~= "items" then
            out[key] = deepCopy(value)
        end
    end
    if not MODES[group.op] or type(group.items) ~= "table" then
        state.damaged = true
    end
    out.op = MODES[group.op] and group.op or "all"
    out.items = {}
    local items = type(group.items) == "table" and group.items or {}
    for i = 1, #items do
        local item = items[i]
        if type(item) == "table" then
            if item.op == nil then
                out.items[#out.items + 1] = deepCopy(item)
            elseif level < R.LIMITS.groupLevels then
                out.items[#out.items + 1] = normalGroup(item, level + 1, state)
            else
                state.damaged = true
            end
        else
            state.damaged = true
        end
    end
    return out
end

-- The example units and places of the explanation ------------------------------------------------------------------------------------

local SAMPLES = {
    { "normal", L("Normaler Gegner", "Normal enemy"), { reaction = "hostile", unitType = "npc", classification = "normal", quest = false } },
    { "elite", L("Elite", "Elite"), { reaction = "hostile", unitType = "npc", classification = "elite", quest = false } },
    { "rare", L("Seltener Gegner", "Rare enemy"), { reaction = "hostile", unitType = "npc", classification = "rare", quest = false } },
    { "boss", L("Boss", "Boss"), { reaction = "hostile", unitType = "npc", classification = "boss", quest = false } },
    { "hostilePlayer", L("Feindlicher Spieler", "Hostile player"), { reaction = "hostile", unitType = "player", classification = "normal", quest = false } },
    { "friendlyPlayer", L("Freundlicher Spieler", "Friendly player"), { reaction = "friendly", unitType = "player", classification = "normal", quest = false } },
    { "quest", L("Questgegner", "Quest enemy"), { reaction = "hostile", unitType = "npc", classification = "normal", quest = true } },
}

local PLACES = { "here", "world", "party", "raid", "pvp", "arena", "scenario" }

local function placeLabel(key)
    if key == "here" then
        return L("Hier und jetzt", "Here and now")
    end
    return W.Value("instance", key)
end

-- The context of an example: the unit's dimensions (plain data, a unit that is not your target, focus or under the mouse and not
-- in combat) with the place; "here and now" takes the live values of the context (one it cannot read stays unknown), another place
-- keeps your group and your role. The place gives the instance; "PvP in the open world" is then the place being the open world and
-- your live PvP flag (three-valued: unknown when the flag cannot be read), whatever instance you really stand in.
function W.Context(sampleKey, placeKey)
    local ctx = { combat = false, target = false, focus = false, mouseover = false }
    for i = 1, #SAMPLES do
        if SAMPLES[i][1] == sampleKey then
            for key, value in pairs(SAMPLES[i][3]) do
                ctx[key] = value
            end
        end
    end
    local read = NP.Context and NP.Context.Read
    local function live(dim)
        if read then
            return read(dim)
        end
    end
    ctx.group, ctx.role = live("group"), live("role")
    if placeKey == "here" then
        ctx.instance, ctx.worldPvp = live("instance"), live("worldPvp")
    else
        ctx.instance = placeKey
        if placeKey == "world" then
            if NP.Context and NP.Context.PvpFlag then
                ctx.worldPvp = NP.Context.PvpFlag()
            end
        else
            ctx.worldPvp = false
        end
    end
    return ctx
end

-- The explanation as lines { text, colorKey } (strings: why the design is the one, what was skipped, what also matches, what
-- cannot win).
function W.Explanation(book, sampleKey, placeKey)
    local lines = {}
    local function add(text, color)
        lines[#lines + 1] = { text, color or "muted" }
    end
    local rules = type(book.rules) == "table" and book.rules or {}
    local function named(entry)
        return ruleName(rules[entry.index])
    end
    local byId = {}
    for i = 1, #rules do
        if type(rules[i]) == "table" and type(rules[i].id) == "string" and byId[rules[i].id] == nil then
            byId[rules[i].id] = rules[i]
        end
    end
    local trace = R.Explain(book, W.Context(sampleKey, placeKey), nil)
    add(format(L("Es gilt: %s", "Applies: %s"), NP.DesignName(trace.design, book)), "text")
    if trace.source == "override" then
        add(L("Ein festes Design für alle Plaketten ist gesetzt.", "One fixed design is set for all plates."))
    elseif trace.source == "rule" then
        add(format(L("Die Regel „%s“ passt und geht vor.", "The rule \"%s\" matches and wins."), ruleName(byId[trace.rule])))
    elseif trace.source == "fallback" and trace.design == "legacy" then
        if NP.DEFAULT_DESIGN == "legacy" then
            add(L("Keine Regel passt. Es gelten deine Einstellungen.", "No rule matches. Your settings apply."))
        else
            add(L("Keine Regel passt.", "No rule matches."))
        end
    elseif trace.source == "fallback" then
        add(L("Keine Regel passt. Es gilt das Standard-Design.", "No rule matches. The standard design applies."))
    else
        if NP.DEFAULT_DESIGN == "legacy" then
            add(L("Das Standard-Design ist nicht nutzbar, es gelten deine Einstellungen.",
                "The standard design is not usable; your settings apply."))
        else
            add(L("Das Standard-Design ist nicht nutzbar.", "The standard design is not usable."))
        end
    end
    for i = 1, #trace.rules do
        local entry = trace.rules[i]
        if entry.state == "unknown" then
            add(format(L("Die Regel „%s“ wurde übersprungen: „%s“ ist gerade nicht lesbar.",
                "The rule \"%s\" was skipped: \"%s\" cannot be read right now."), named(entry), W.Dimension(entry.unknown)),
                "warning")
        elseif entry.state == "design missing" then
            add(format(L("Die Regel „%s“ passt, aber ihr Design fehlt.", "The rule \"%s\" matches, but its design is missing."),
                named(entry)), "warning")
        end
    end
    if trace.source ~= "override" then
        for i = 1, #trace.others do
            local other = trace.others[i]
            add(format(L("Passt ebenfalls, wird aber nicht benutzt: „%s“ (%s).", "Also matches but is not used: \"%s\" (%s)."),
                ruleName(rules[other.index]), other.tie == "priority" and L("niedrigere Priorität", "lower priority")
                or L("steht weiter unten", "further down")))
        end
    end
    local conflicts = R.Conflicts(book)
    for i = 1, #conflicts do
        local c = conflicts[i]
        local loser, winner = ruleName(byId[c.rule]), ruleName(byId[c.other])
        if c.kind == "identical" then
            add(format(L("„%s“ greift nie: „%s“ hat dieselben Bedingungen und geht vor.",
                "\"%s\" never applies: \"%s\" has the same conditions and wins."), loser, winner), "warning")
        else
            add(format(L("„%s“ greift nie: „%s“ deckt sie ab und geht vor.",
                "\"%s\" never applies: \"%s\" covers it and wins."), loser, winner), "warning")
        end
    end
    return lines
end

-- Rows of the editor ----------------------------------------------------------------------------------------------------------------

local ROW_H = 40

local function dimensionValues(cond)
    local values = {}
    for i = 1, #R.ORDER do
        values[i] = { R.ORDER[i], W.Dimension(R.ORDER[i]) }
    end
    if cond and not R.DIMENSIONS[cond.dim] then
        values[#values + 1] = { cond.dim, UNKNOWN }
    end
    return values
end

local function valueValues(cond)
    local def = R.DIMENSIONS[cond.dim]
    local values = {}
    if def and def.boolean then
        values[1], values[2] = { true, W.Value(cond.dim, true) }, { false, W.Value(cond.dim, false) }
    elseif def then
        for i = 1, #def.values do
            values[i] = { def.values[i], W.Value(cond.dim, def.values[i]) }
        end
    end
    local found = false
    for i = 1, #values do
        found = found or values[i][1] == cond.is
    end
    if not found then
        values[#values + 1] = { cond.is, UNKNOWN }
    end
    return values
end

local function firstValue(dim)
    local def = R.DIMENSIONS[dim]
    if def.boolean then
        return true
    end
    return def.values[1]
end

local function newCondRow(parent)
    local r = {}
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    r.frame = f
    r.dim = Kit.Select(f, 170)
    r.dim.frame:SetPoint("LEFT", f, "LEFT", 10, 0)
    r.value = Kit.Select(f, 180)
    r.value.frame:SetPoint("LEFT", r.dim.frame, "RIGHT", 8, 0)
    r.switch = Kit.Switch(f)
    r.switch.frame:SetPoint("LEFT", r.value.frame, "RIGHT", 14, 0)
    r.label = Kit.Text(f, "body", "small", "muted")
    r.label:SetPoint("LEFT", r.switch.frame, "RIGHT", 6, 0)
    r.label:SetText(L("nicht", "not"))
    r.remove = Kit.Button(f)
    r.remove.frame:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    return r
end

-- def: cond, onDim(dim), onValue(value), onNot(bool), onRemove
local function setCondRow(r, def)
    local cond = def.cond
    r.cond = cond
    r.dim:Configure({ values = dimensionValues(cond), current = cond.dim, onPick = def.onDim })
    r.value:Configure({ values = valueValues(cond), current = cond.is, onPick = def.onValue })
    r.switch:Configure({ on = cond.negate == true, onChange = def.onNot })
    r.remove:Configure({ label = L("Entfernen", "Remove"), danger = true, run = def.onRemove })
end

local function newGroupRow(parent)
    local r = {}
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "raised", shadow = false })
    r.frame = f
    r.mode = Kit.Select(f, 220)
    r.mode.frame:SetPoint("LEFT", f, "LEFT", 10, 0)
    r.remove = Kit.Button(f)
    r.remove.frame:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    return r
end

local function setGroupRow(r, def)
    r.group = def.group
    r.mode:Configure({ values = { { "all", L("Alle Bedingungen", "All conditions") },
        { "any", L("Eine der Bedingungen", "Any of the conditions") } }, current = def.group.op, onPick = def.onMode })
    if def.onRemove then
        r.remove:Configure({ label = L("Untergruppe entfernen", "Remove subgroup"), danger = true, run = def.onRemove })
        r.remove.frame:Show()
    else
        r.remove.frame:Hide()
    end
end

-- The page ----------------------------------------------------------------------------------------------------------------------------

local function build(content)
    local S = { sample = "normal", place = "here" }
    local page = Kit.Page("nameplates.rules", content)
    local child = page.scroll.child
    local flow = page.flow
    local headers = Kit.Pool(function() return Kit.Header(child) end)
    local notes = Kit.Pool(function() return Kit.Note(child) end)
    local listRows = Kit.Pool(function() return Kit.ListRow(child) end)
    local groupRows = Kit.Pool(function() return newGroupRow(child) end)
    local condRows = Kit.Pool(function() return newCondRow(child) end)
    local addBars = Kit.Pool(function() return Kit.Bar(child) end)
    local sampleRow = Kit.Setting(child)
    local placeRow = Kit.Setting(child)
    local exampleRow = Kit.Setting(child)
    local designRow = Kit.Setting(child)
    local enabledRow = Kit.Setting(child)
    local nameRow = NP.FieldRow(child)
    local priorityRow = NP.FieldRow(child)
    local newBar = Kit.Bar(child)
    local saveBar = Kit.Bar(child)
    local designBar = Kit.Bar(child)
    local singles = { exampleRow, designRow, designBar, enabledRow, nameRow, priorityRow, newBar, saveBar }
    local anchors = {}

    local function refresh()
        page:Refresh()
    end

    local function header(text, key)
        local h = headers:Next()
        h:Set(text)
        flow:Row(h.frame, 38)
        if key then
            anchors[key] = h.frame
        end
    end

    local function note(text, color)
        local n = notes:Next()
        local height = n:Set(text, color, flow.inner)
        flow:Row(n.frame, height + 4)
    end

    local function blur()
        for _, row in ipairs({ nameRow, priorityRow }) do
            local c = row.control
            if c and c.edit and c.edit:HasFocus() then
                c.edit:ClearFocus()
            end
        end
    end

    local function closeDraft()
        S.draft, S.clean, S.editing, S.base, S.draftError, S.repaired = nil, nil, nil, nil, nil, nil
    end

    -- a write of the book that this page makes itself: no repaint from its message, the action repaints once when it is done
    local function quiet(fn, ...)
        return NP.Quiet(S, fn, ...)
    end

    -- one write of the whole list; the message of a refusal stands where the action was
    local function writeRules(list, success, where)
        local ok, key = quiet(NP.SetRules, list)
        if ok then
            S.message = success and { success, "success", where or "list" } or nil
        else
            S.message = { W.Problem(key), "danger", where or "list" }
        end
        return ok
    end

    -- The draft ----------------------------------------------------------------------------------------------------------------

    local function defaultDesign()
        if NP.Templates and NP.Templates.Get("tpl.modern") then
            return "tpl.modern"
        end
        return "legacy"
    end

    local function blankRule()
        return { name = L("Neue Regel", "New rule"), enabled = false, priority = 0, design = defaultDesign(),
            when = { op = "all", items = {} } }
    end

    -- What the editor holds of a stored rule: a copy that can always be shown (a name that is text, a switch that is on unless it is
    -- off, a number for the priority, a design, groups with a mode and a list of conditions, not deeper than the limit). Whatever
    -- the player does not change is written back as it is; what is damaged is repaired by saving.
    local function draftOf(rule)
        if type(rule) ~= "table" then
            return blankRule()
        end
        local out = deepCopy(rule)
        out.name = type(rule.name) == "string" and rule.name or ""
        -- a field that is absent stays absent until the player changes it; a damaged condition or switch opens the rule switched off
        local state = {}
        if rule.enabled ~= nil and type(rule.enabled) ~= "boolean" then
            state.damaged = true
        end
        if rule.priority ~= nil then
            out.priority = (type(rule.priority) == "number" and rule.priority == rule.priority) and rule.priority or 0
        end
        out.design = type(rule.design) == "string" and rule.design or defaultDesign()
        if type(rule.when) ~= "table" then
            state.damaged = true
        end
        out.when = normalGroup(type(rule.when) == "table" and rule.when or {}, 1, state)
        if state.damaged then
            out.enabled = false
        elseif rule.enabled ~= nil then
            out.enabled = rule.enabled
        end
        return out, state.damaged == true
    end

    local function openNew()
        S.message = nil
        S.draft, S.clean, S.repaired = blankRule(), nil, nil
        S.editing, S.base, S.draftError = nil, nil, nil
        refresh()
    end

    -- A stored rule is addressed by its position in the stored list (and by what it was when it was opened), not by its id: a
    -- rule without a usable id or with the id of another one can be opened as well.
    local function openEdit(index, rule)
        S.message = nil
        S.draft, S.repaired = draftOf(rule)
        S.clean = deepCopy(S.draft)
        S.editing, S.base, S.draftError = index, deepCopy(rule), nil
        refresh()
    end

    local function draftRule()
        local rule = deepCopy(S.draft)
        rule.name = trim(rule.name)
        return rule
    end

    -- Does the draft differ from what the stored rule was when it was opened (the name counts as typed).
    local function dirty()
        return S.draft ~= nil and S.clean ~= nil and not EQUAL(S.draft, S.clean)
    end

    -- The message when the rule that was opened is gone or was changed from elsewhere (profile switch, import), else nil.
    local function staleMessage(rules)
        local index = S.editing
        if rules[index] == nil then
            return L("Die Regel gibt es nicht mehr. Der Entwurf wurde verworfen.", "The rule no longer exists. The draft was dropped.")
        elseif not EQUAL(rules[index], S.base) then
            return L("Die Regel wurde an anderer Stelle geändert. Der Entwurf wurde verworfen.",
                "The rule was changed elsewhere. The draft was dropped.")
        end
    end

    -- the id a saved rule keeps: its own when it is usable and no earlier rule has it, else the first free one
    local function savedId(rules, index, id)
        if validRuleId(id) then
            local clash = false
            for i = 1, index - 1 do
                clash = clash or (type(rules[i]) == "table" and rules[i].id == id)
            end
            if not clash then
                return id
            end
        end
        return freeRuleId(rules)
    end

    local saveButtons

    local function save()
        blur()
        local rule = draftRule()
        local rules = storedRules()
        local list = listOf(rules)
        local text
        if S.editing then
            local stale = staleMessage(rules)
            if stale then
                closeDraft()
                S.message = { stale, "muted", "list" }
                refresh()
                return
            end
            rule.id = savedId(rules, S.editing, rule.id)
            list[S.editing] = rule
            text = format(L("Die Regel „%s“ wurde gespeichert.", "The rule \"%s\" was saved."), ruleName(rule))
        else
            rule.id = freeRuleId(rules)
            list[#list + 1] = rule
            text = format(L("Die Regel „%s“ wurde angelegt.", "The rule \"%s\" was created."), ruleName(rule))
        end
        -- a rule that is still damaged is not "saved" because it equals what is stored (the book does not re-check a rule it holds)
        local ok, key = R.Check(rule)
        if ok then
            ok, key = quiet(NP.SetRules, list)
        end
        if not ok then
            S.draftError = W.Problem(key)
            refresh()
            return
        end
        closeDraft()
        S.message = { text, "success", "list" }
        refresh()
    end

    -- Copying works on the stored rule and is offered while the draft has no unsaved change and the list has room.
    local function canCopy()
        return S.editing ~= nil and not dirty() and #storedRules() < R.LIMITS.rules
    end

    local function copyRule()
        blur()
        local rules = storedRules()
        if not canCopy() then
            refresh()
            return
        end
        local index = S.editing
        local stale = staleMessage(rules)
        if stale then
            closeDraft()
            S.message = { stale, "muted", "list" }
            refresh()
            return
        end
        local rule = deepCopy(rules[index])
        if type(rule) ~= "table" then
            S.draftError = W.Problem("rule")
            refresh()
            return
        end
        rule.id = freeRuleId(rules)
        rule.enabled = false
        rule.name = NP.FitName(ruleName(rule), L(" Kopie", " copy"))
        local list = listOf(rules)
        table.insert(list, index + 1, rule)
        local ok, key = quiet(NP.SetRules, list)
        if not ok then
            S.draftError = W.Problem(key)
            refresh()
            return
        end
        closeDraft()
        S.message = { format(L("Die Kopie „%s“ wurde angelegt und ist ausgeschaltet.",
            "The copy \"%s\" was created and is switched off."), rule.name), "success", "list" }
        refresh()
    end

    local function deleteRule()
        local rules = storedRules()
        local index = S.editing
        if not index or rules[index] == nil then
            return
        end
        local stale = staleMessage(rules)
        if stale then
            closeDraft()
            S.message = { stale, "muted", "list" }
            refresh()
            return
        end
        local name = ruleName(rules[index])
        local list = listOf(rules)
        table.remove(list, index)
        local ok, key = quiet(NP.SetRules, list)
        if not ok then
            S.draftError = W.Problem(key)
            refresh()
            return
        end
        closeDraft()
        S.message = { format(L("Die Regel „%s“ wurde gelöscht.", "The rule \"%s\" was deleted."), name), "success", "list" }
        refresh()
    end

    -- A draft of a rule that is gone or was changed elsewhere (profile switch, import) is dropped.
    local function checkDraft()
        if not S.draft or not S.editing then
            return
        end
        local stale = staleMessage(storedRules())
        if stale then
            closeDraft()
            S.message = { stale, "muted", "list" }
        end
    end

    -- The explanation ----------------------------------------------------------------------------------------------------------

    local function explain(book)
        header(L("Warum dieses Design?", "Why this design?"), "explain")
        local samples = {}
        for i = 1, #SAMPLES do
            samples[i] = { SAMPLES[i][1], SAMPLES[i][2] }
        end
        sampleRow.frame:Show()
        placeRow.frame:Show()
        sampleRow:Set({ title = L("Beispiel-Plakette", "Example plate"), select = { values = samples, current = S.sample,
            onPick = function(value)
                S.sample = value
                refresh()
            end } })
        flow:Row(sampleRow.frame, Kit.ROW_H)
        local places = {}
        for i = 1, #PLACES do
            places[i] = { PLACES[i], placeLabel(PLACES[i]) }
        end
        placeRow:Set({ title = L("Ort", "Place"), select = { values = places, current = S.place, onPick = function(value)
            S.place = value
            refresh()
        end } })
        flow:Row(placeRow.frame, Kit.ROW_H)
        flow:Gap(6)
        S.lines = W.Explanation(book, S.sample, S.place)
        for i = 1, #S.lines do
            note(S.lines[i][1], S.lines[i][2])
        end
        flow:Gap(8)
    end

    -- The list ------------------------------------------------------------------------------------------------------------------

    local function markers(book, rule, problems, index)
        local list, bad = {}, false
        if problems[index] then
            list[#list + 1] = format(L("ungültig: %s", "invalid: %s"), W.Problem(problems[index], true))
            bad = true
        end
        if type(rule) == "table" and type(rule.design) == "string" and problems[index] == nil
            and not NP.DesignUsable(book, rule.design) then
            list[#list + 1] = NP.DesignExists(book, rule.design) and L("Design nicht nutzbar", "Design not usable")
                or L("Design fehlt", "Design missing")
            bad = true
        end
        if type(rule) == "table" and rule.enabled == false then
            table.insert(list, 1, L("aus", "off"))
        end
        return concat(list, ", "), bad
    end

    -- the design a rule shows (a stored "legacy" is the default design) when the designer has it, else nil
    local function designOfRule(design)
        if design == "legacy" and NP.DEFAULT_DESIGN ~= "legacy" then
            design = NP.DEFAULT_DESIGN
        end
        if type(design) == "string" and design ~= "legacy" and NP.DesignExists(NP.Book(), design) then
            return design
        end
    end

    local function rowButtons(rules, index)
        local rule = rules[index]
        local on = type(rule) == "table" and rule.enabled ~= false
        local design = type(rule) == "table" and designOfRule(rule.design)
        local list = {
            { label = on and L("Ausschalten", "Switch off") or L("Einschalten", "Switch on"), enabled = type(rule) == "table",
                run = function()
                    local list = listOf(rules)
                    local changed = deepCopy(rule)
                    changed.enabled = not on
                    list[index] = changed
                    writeRules(list, nil)
                    refresh()
                end },
            { label = L("Bearbeiten", "Edit"), run = function()
                openEdit(index, rule)
            end },
            { label = L("Hoch", "Up"), enabled = index > 1, run = function()
                local list = listOf(rules)
                list[index - 1], list[index] = list[index], list[index - 1]
                writeRules(list, nil)
                refresh()
            end },
            { label = L("Runter", "Down"), enabled = index < #rules, run = function()
                local list = listOf(rules)
                list[index + 1], list[index] = list[index], list[index + 1]
                writeRules(list, nil)
                refresh()
            end },
        }
        if design then
            list[#list + 1] = { label = L("Design bearbeiten", "Edit design"), run = function()
                NP.Designer.Open(design)
            end }
        end
        return list
    end

    local function missingExamples(rules)
        local out = {}
        local examples = NP.Templates and NP.Templates.ExampleRules() or {}
        for i = 1, #examples do
            if not indexOfId(rules, examples[i].id) then
                out[#out + 1] = examples[i]
            end
        end
        return out
    end

    local function ruleList(book)
        local rules = storedRules()
        local problems = R.Problems(book)
        header(L("Regeln", "Rules"), "rules")
        if NP.OverrideActive() then
            note(L("Regeln wirken nicht, solange ein festes Design für alle Plaketten gesetzt ist.",
                "Rules have no effect while one fixed design is set for all plates."), "muted")
        end
        if S.message and S.message[3] == "list" then
            note(S.message[1], S.message[2])
        end
        if #rules == 0 then
            note(L("Noch keine Regel. Lege eine an oder füge ein Beispiel hinzu.",
                "No rule yet. Create one or add an example."), "muted")
        end
        local costly = false
        for i = 1, #rules do
            local rule = rules[i]
            local row = listRows:Next()
            local marker, bad = markers(book, rule, problems, i)
            local sub = W.Summary(rule)
            if type(rule) == "table" and type(rule.design) == "string" then
                sub = sub .. L(", dann ", ", then ") .. NP.DesignName(rule.design, book)
            end
            if type(rule) == "table" and type(rule.priority) == "number" and rule.priority ~= 0 then
                sub = sub .. format(L(", Priorität %d", ", priority %d"), rule.priority)
            end
            row:Set({ title = ruleName(rule), tag = marker ~= "" and marker or nil, tagColor = bad and "danger" or "muted",
                sub = sub, buttons = rowButtons(rules, i) })
            flow:Row(row.frame, Kit.ROW_H)
            flow:Gap(6)
            costly = costly or (type(rule) == "table" and uses(rule.when, COSTLY))
        end
        if costly then
            note(L("Regeln mit „Ist dein Ziel“ oder „Unter der Maus“ bauen die Plakette bei jedem Wechsel neu auf.",
                "Rules with \"Is your target\" or \"Under the mouse\" rebuild the plate on every change."), "muted")
        end
        flow:Gap(4)
        newBar:Set({ { label = L("Neue Regel", "New rule"), primary = true, enabled = #rules < R.LIMITS.rules, run = openNew } })
        newBar.frame:Show()
        flow:Row(newBar.frame, Kit.BUTTON_H)
        flow:Gap(8)
        anchors.new = newBar.frame
        local missing = missingExamples(rules)
        local values = { { "", missing[1] and L("Beispiel wählen", "Choose an example") or L("Keine mehr übrig", "None left") } }
        for i = 1, #missing do
            values[#values + 1] = { missing[i].id, missing[i].name }
        end
        exampleRow:Set({ title = L("Beispiel hinzufügen", "Add an example"),
            select = { values = values, current = "", enabled = #missing > 0 and #rules < R.LIMITS.rules, onPick = function(value)
                for i = 1, #missing do
                    if missing[i].id == value then
                        local list = listOf(rules)
                        list[#list + 1] = missing[i]
                        writeRules(list, format(L("Das Beispiel „%s“ wurde hinzugefügt und ist ausgeschaltet.",
                            "The example \"%s\" was added and is switched off."), missing[i].name))
                        refresh()
                        return
                    end
                end
            end } })
        exampleRow.frame:Show()
        flow:Row(exampleRow.frame, Kit.ROW_H)
        anchors.example = exampleRow.frame
    end

    -- The editor ----------------------------------------------------------------------------------------------------------------

    local function conditionRow(group, i, item, inset)
        local row = condRows:Next()
        setCondRow(row, { cond = item,
            onDim = function(dim)
                if R.DIMENSIONS[dim] and dim ~= item.dim then
                    item.dim, item.is = dim, firstValue(dim)
                end
                refresh()
            end,
            onValue = function(value)
                item.is = value
                refresh()
            end,
            onNot = function(value)
                item.negate = value or nil
                refresh()
            end,
            onRemove = function()
                table.remove(group.items, i)
                refresh()
            end })
        flow:Row(row.frame, ROW_H, inset)
        flow:Gap(4)
    end

    -- A group: its own row (the mode, and removing the group when it is nested), then its items in the order they are stored
    -- (conditions and, one level down, groups), then the buttons that add to it.
    local function groupBlock(group, nested, total, onRemove)
        local row = groupRows:Next()
        setGroupRow(row, { group = group, onRemove = onRemove, onMode = function(value)
            group.op = value
            refresh()
        end })
        local inset = nested and 24 or 0
        flow:Row(row.frame, ROW_H, inset)
        flow:Gap(4)
        for i = 1, #group.items do
            local item = group.items[i]
            if type(item) == "table" and item.op ~= nil then
                if not nested then
                    groupBlock(item, true, total, function()
                        table.remove(group.items, i)
                        refresh()
                    end)
                end
            elseif type(item) == "table" then
                conditionRow(group, i, item, inset)
            end
        end
        local bar = addBars:Next()
        local limit = #group.items >= R.LIMITS.items or total >= R.LIMITS.conditions
        local buttons = { { label = L("Bedingung hinzufügen", "Add condition"), enabled = not limit, run = function()
            group.items[#group.items + 1] = newCondition()
            refresh()
        end } }
        if not nested then
            buttons[2] = { label = L("Untergruppe hinzufügen", "Add subgroup"), enabled = not limit, run = function()
                group.items[#group.items + 1] = { op = "all", items = { newCondition() } }
                refresh()
            end }
        end
        bar:Set(buttons)
        flow:Row(bar.frame, Kit.BUTTON_H, inset)
        flow:Gap(8)
    end

    -- Save, cancel, copy (only while nothing is unsaved) and delete (a stored rule only).
    saveButtons = function()
        local stored = S.editing ~= nil
        return {
            { label = L("Speichern", "Save"), primary = true, run = save },
            { label = L("Abbrechen", "Cancel"), run = function()
                closeDraft()
                refresh()
            end },
            { label = L("Kopieren", "Copy"), enabled = canCopy(), run = copyRule },
            { label = L("Löschen", "Delete"), danger = true, enabled = stored, confirm = L("Wirklich löschen?", "Really delete?"),
                run = deleteRule },
        }
    end

    local function editor(book)
        local draft = S.draft
        header(S.editing and L("Regel bearbeiten", "Edit rule") or L("Neue Regel", "New rule"), "editor")
        if S.repaired then
            note(L("Die Regel war beschädigt und ist ausgeschaltet. Prüfe die Bedingungen und schalte sie wieder ein.",
                "The rule was damaged and is switched off. Check the conditions and switch it on again."), "warning")
        end
        nameRow.frame:Show()
        nameRow:Set("input", { label = L("Name", "Name"), maxLength = 60, get = function()
            return draft.name or ""
        end, set = function(text)
            draft.name = text
            saveBar:Set(saveButtons())
        end })
        flow:Row(nameRow.frame, Kit.ROW_H)
        designRow.frame:Show()
        -- a stored "legacy" is the default design for the player; it stays stored until another design is picked
        local shownDesign = draft.design
        if shownDesign == "legacy" and NP.DEFAULT_DESIGN ~= "legacy" then
            shownDesign = NP.DEFAULT_DESIGN
        end
        designRow:Set({ title = L("Dann dieses Design", "Then this design"), select = {
            values = NP.DesignChoices({ current = shownDesign }), current = shownDesign, onPick = function(value)
                draft.design = value
                refresh()
            end } })
        flow:Row(designRow.frame, Kit.ROW_H)
        local editable = designOfRule(draft.design)
        if editable then
            designBar:Set({ { label = L("Bearbeiten", "Edit"), run = function()
                NP.Designer.Open(editable)
            end } })
            designBar.frame:Show()
            flow:Row(designBar.frame, Kit.BUTTON_H)
            flow:Gap(4)
        end
        priorityRow.frame:Show()
        priorityRow:Set("slider", { label = L("Priorität", "Priority"), min = -R.LIMITS.priority, max = R.LIMITS.priority,
            step = 1, format = "%d", desc = L("Die höhere Zahl gewinnt, bei gleicher Zahl die obere Regel.",
                "The higher number wins; with equal numbers the upper rule."),
            get = function()
                return type(draft.priority) == "number" and draft.priority or 0
            end, set = function(value)
                draft.priority = value
                saveBar:Set(saveButtons())
            end })
        flow:Row(priorityRow.frame, Kit.ROW_H)
        enabledRow.frame:Show()
        enabledRow:Set({ title = L("Regel eingeschaltet", "Rule switched on"), switch = { on = draft.enabled ~= false,
            onChange = function(value)
                draft.enabled = value
                refresh()
            end } })
        flow:Row(enabledRow.frame, Kit.ROW_H)
        flow:Gap(8)

        header(L("Bedingungen", "Conditions"), "conditions")
        if type(draft.when) ~= "table" or type(draft.when.items) ~= "table" then
            draft.when = { op = "all", items = {} }
        end
        if #draft.when.items == 0 then
            note(L("Ohne Bedingung gilt die Regel immer.", "Without a condition the rule always applies."), "muted")
        end
        groupBlock(draft.when, false, countConditions(draft.when))
        if uses(draft.when, COSTLY) then
            note(L("Diese Regel baut die Plakette bei jedem Wechsel neu auf.", "This rule rebuilds the plate on every change."),
                "muted")
        end
        if S.draftError then
            note(S.draftError, "danger")
        end
        saveBar:Set(saveButtons())
        saveBar.frame:Show()
        flow:Row(saveBar.frame, Kit.BUTTON_H)
    end

    page.build = function()
        headers:Reset()
        notes:Reset()
        listRows:Reset()
        groupRows:Reset()
        condRows:Reset()
        addBars:Reset()
        for i = 1, #singles do
            singles[i].frame:Hide()
        end
        checkDraft()
        local book = NP.Book()
        if NP.BookNewer(book) then
            -- a profile of a newer version is only shown: nothing from it is listed, nothing offered
            closeDraft()
            sampleRow.frame:Hide()
            placeRow.frame:Hide()
            header(L("Regeln", "Rules"), "rules")
            note(W.Problem("book"), "muted")
            return
        end
        explain(book)
        if S.draft then
            editor(book)
        else
            ruleList(book)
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
        S.message = nil
    end
    page.items = {
        NP.SearchItem(L("Warum dieses Design?", "Why this design?"),
            L("Zeigt für eine Beispiel-Plakette, welche Regel gilt.", "Shows which rule applies to an example plate."),
            function() return anchors.explain or sampleRow.frame end),
        NP.SearchItem(L("Regeln", "Rules"), nil,
            function() return anchors.rules or sampleRow.frame end),
        NP.SearchItem(L("Neue Regel", "New rule"), nil,
            function() return anchors.new or sampleRow.frame end),
        NP.SearchItem(L("Beispiel hinzufügen", "Add an example"), nil,
            function() return anchors.example or sampleRow.frame end, function() return exampleRow.control end),
    }
    page.ui = { listRows = listRows, groupRows = groupRows, condRows = condRows, addBars = addBars, notes = notes,
        sampleRow = sampleRow, placeRow = placeRow, exampleRow = exampleRow, designRow = designRow, enabledRow = enabledRow,
        nameRow = nameRow, priorityRow = priorityRow, newBar = newBar, saveBar = saveBar, designBar = designBar, state = S }
    return page
end

Config.RegisterCustomPage("nameplates.rules", build)
