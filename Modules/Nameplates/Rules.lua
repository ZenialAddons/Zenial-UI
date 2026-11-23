local ADDON, ns = ...

local NP = ns.NP

local type, pairs, ipairs, pcall, tostring, setmetatable = type, pairs, ipairs, pcall, tostring, setmetatable
local concat, sort = table.concat, table.sort

-- Rules: which design of the book a play context gets. Pure: no frame, no event, no client call. A context is a plain table
-- dimension -> value; a key that is missing is unknown. A condition is true, false or unknown, only true matches, a negated
-- unknown stays unknown (contract u3-design.md section 2).
--   NP.Rules.DIMENSIONS      name -> { values = {...}, set = {...} } or { boolean = true }, the one source for checks and editor
--   NP.Rules.Check(rule, known) -> true | false, problemKey
--   NP.Rules.Evaluate(group, context) -> true | false | nil
--   NP.Rules.Resolve(book, context, override) -> designID, ruleID     (no allocation once the book is known)
--   NP.Rules.Explain(book, context, override) -> trace                (editor only, allocates)
--   NP.Rules.Conflicts(book) -> { { kind, rule, other }, ... }
--   NP.Rules.Dimensions(book) -> set of the dimensions enabled, valid rules mention
--   NP.Rules.Problems(book) -> { [position] = problemKey } of the rules that are not part of the active set
-- Whether a design id exists or compiles is asked of the design book (NP.DesignExists / NP.DesignUsable, looked up when called).

local R = {}
NP.Rules = R

R.LIMITS = { rules = 64, groupLevels = 2, items = 16, conditions = 48, id = 40, name = 60, priority = 100 }
local MAX_LEVEL, MAX_ITEMS, MAX_CONDITIONS = R.LIMITS.groupLevels, R.LIMITS.items, R.LIMITS.conditions
local EMPTY = {}

-- Dimensions (contract 1.1) --------------------------------------------------------------------------------------------------

local DIMENSIONS = {}
local ORDER = {}
local function enum(name, ...)
    local values, set = { ... }, {}
    for i = 1, #values do
        set[values[i]] = true
    end
    DIMENSIONS[name] = { values = values, set = set }
    ORDER[#ORDER + 1] = name
end
local function flag(name)
    DIMENSIONS[name] = { boolean = true }
    ORDER[#ORDER + 1] = name
end
enum("instance", "world", "party", "raid", "pvp", "arena", "scenario")
enum("group", "solo", "party", "raid")
enum("role", "TANK", "HEALER", "DAMAGER")
flag("worldPvp")
enum("reaction", "hostile", "friendly")
enum("unitType", "player", "npc")
enum("classification", "normal", "elite", "rare", "boss")
flag("quest")
flag("combat")
flag("target")
flag("focus")
flag("mouseover")
R.DIMENSIONS = DIMENSIONS
R.ORDER = ORDER

-- Checking one rule ----------------------------------------------------------------------------------------------------------

local function validId(id)
    return type(id) == "string" and #id >= 1 and #id <= R.LIMITS.id and id:match("^[%w_]+$") ~= nil
end

local function designForm(id)
    if type(id) ~= "string" then
        return false
    end
    return id == "legacy" or validId(id) or (#id <= R.LIMITS.id and id:match("^tpl%.%w+$") ~= nil)
end

-- A group on `level` (the top group is level 1). Returns a problem key or nil.
local function checkGroup(group, level, state)
    if level > MAX_LEVEL then
        return "when.depth"
    end
    local op, items = group.op, group.items
    if op ~= "all" and op ~= "any" then
        return "when.op"
    end
    if type(items) ~= "table" then
        return "when.items"
    end
    local n = #items
    local seen = 0
    for _ in pairs(items) do
        seen = seen + 1
    end
    if seen ~= n then
        return "when.items"
    end
    if n > MAX_ITEMS then
        return "when.count"
    end
    for i = 1, n do
        local item = items[i]
        if type(item) ~= "table" then
            return "when.item"
        end
        if item.op ~= nil then
            local problem = checkGroup(item, level + 1, state)
            if problem then
                return problem
            end
        else
            state.conditions = state.conditions + 1
            if state.conditions > MAX_CONDITIONS then
                return "when.count"
            end
            local dimension = DIMENSIONS[item.dim]
            if type(item.dim) ~= "string" or dimension == nil then
                return "when.dim"
            end
            local is = item.is
            if dimension.boolean then
                if type(is) ~= "boolean" then
                    return "when.value"
                end
            elseif dimension.set[is] ~= true then
                return "when.value"
            end
            if item.negate ~= nil and type(item.negate) ~= "boolean" then
                return "when.negate"
            end
        end
    end
    return nil
end

local function checkRule(rule, known)
    if type(rule) ~= "table" then
        return "rule"
    end
    if not validId(rule.id) then
        return "id"
    end
    local name = rule.name
    if name ~= nil and (type(name) ~= "string" or #name > R.LIMITS.name) then
        return "name"
    end
    if rule.enabled ~= nil and type(rule.enabled) ~= "boolean" then
        return "enabled"
    end
    local priority = rule.priority
    if priority ~= nil then
        local top = R.LIMITS.priority
        if type(priority) ~= "number" or priority ~= priority or priority < -top or priority > top or priority % 1 ~= 0 then
            return "priority"
        end
    end
    local design = rule.design
    if not designForm(design) then
        return "design"
    end
    if known ~= nil and design ~= "legacy" then
        local exists
        if type(known) == "function" then
            exists = known(design)
        elseif type(known) == "table" then
            exists = known[design]
        end
        if not exists then
            return "design"
        end
    end
    local when = rule.when
    if type(when) ~= "table" then
        return "when"
    end
    return checkGroup(when, 1, { conditions = 0 })
end

-- ok, problemKey. `known` is a function(id) -> boolean or a set { [id] = true } that says whether a design id exists (nil: only the
-- form of the id is checked). Never raises.
function R.Check(rule, known)
    local ok, problem = pcall(checkRule, rule, known)
    if not ok then
        return false, "rule"
    end
    if problem then
        return false, problem
    end
    return true
end

-- Evaluation -----------------------------------------------------------------------------------------------------------------

local function evalGroup(group, context, level)
    local op, items = group.op, group.items
    local isAll
    if op == "all" then
        isAll = true
    elseif op == "any" then
        isAll = false
    else
        return nil
    end
    if type(items) ~= "table" or level > 8 then
        return nil
    end
    local unknown = false
    for i = 1, #items do
        local item = items[i]
        local value
        if type(item) == "table" then
            if item.op ~= nil then
                value = evalGroup(item, context, level + 1)
            else
                local got = context[item.dim]
                if got ~= nil then
                    value = got == item.is
                    if item.negate == true then
                        value = not value
                    end
                end
            end
        end
        if value == nil then
            unknown = true
        elseif isAll then
            if value == false then
                return false
            end
        elseif value == true then
            return true
        end
    end
    if unknown then
        return nil
    end
    return isAll
end

function R.Evaluate(group, context)
    if type(group) ~= "table" then
        return nil
    end
    return evalGroup(group, context or EMPTY, 1)
end

-- A book -------------------------------------------------------------------------------------------------------------------------
-- What is known about the rules of one book table is kept per table (a write to the profile hands out a new table, so the entry
-- of an old one just goes away); a book table is not modified after it has been handed to the resolver.

local infos = setmetatable({}, { __mode = "k" })

local function newerBook(book)
    local version = book.schemaVersion
    return type(version) == "number" and version > NP.BOOK_SCHEMA
end

local function infoOf(book)
    if type(book) ~= "table" then
        return nil
    end
    local info = infos[book]
    if info then
        return info
    end
    info = { problems = {}, n = 0, ignored = newerBook(book) }
    infos[book] = info
    local rules = book.rules
    if info.ignored or type(rules) ~= "table" then
        return info
    end
    local known = function(id)
        return NP.DesignExists(book, id)
    end
    local seen = {}
    info.n = #rules
    for i = 1, info.n do
        local rule = rules[i]
        local ok, problem = R.Check(rule, known)
        if ok and seen[rule.id] then
            ok, problem = false, "id"
        end
        if type(rule) == "table" and type(rule.id) == "string" then
            seen[rule.id] = true
        end
        if not ok then
            info.problems[i] = problem
        end
    end
    return info
end

function R.Problems(book)
    local info = infoOf(book)
    return info and info.problems or EMPTY
end

-- Resolution ---------------------------------------------------------------------------------------------------------------------

local function override(book, given)
    if given == nil then
        given = book.manualOverride
    end
    return given or nil
end

-- designID, ruleID. `overrideID` replaces the book's own manual override; false switches it off.
function R.Resolve(book, context, overrideID)
    local info = infoOf(book)
    if info == nil or info.ignored then
        return "legacy", nil
    end
    local usable = NP.DesignUsable
    local manual = override(book, overrideID)
    if manual ~= nil and usable(book, manual) then
        return manual, nil
    end
    context = context or EMPTY
    local rules, problems = book.rules, info.problems
    local best, bestPriority
    for i = 1, info.n do
        if problems[i] == nil then
            local rule = rules[i]
            if rule.enabled ~= false then
                local priority = rule.priority or 0
                if (best == nil or priority > bestPriority) and evalGroup(rule.when, context, 1) == true
                    and usable(book, rule.design) then
                    best, bestPriority = rule, priority
                end
            end
        end
    end
    if best then
        return best.design, best.id
    end
    local fallback = book.fallback
    if type(fallback) == "string" and usable(book, fallback) then
        return fallback, nil
    end
    return "legacy", nil
end

-- The first condition (depth first) whose dimension the context does not know.
local function firstUnknown(group, context)
    local items = group.items
    if type(items) ~= "table" then
        return nil
    end
    for i = 1, #items do
        local item = items[i]
        if type(item) == "table" then
            if item.op ~= nil then
                local dim = firstUnknown(item, context)
                if dim then
                    return dim
                end
            elseif context[item.dim] == nil then
                return item.dim
            end
        end
    end
    return nil
end

-- trace = {
--   source   = "override" | "rule" | "fallback" | "legacy",   design = id, rule = id | nil (the rule that decided),
--   override = { id, usable } | nil (an override was asked for),
--   rules    = { { index, id, design, state, problem?, unknown? }, ... } in stored order; state is "matched" | "not matched" |
--              "unknown" (unknown = the first unknown dimension) | "disabled" | "invalid" (problem = key) | "design missing",
--   winner   = the id of the rule the rules alone choose (also when an override masks it) | nil,
--   others   = { { id, index, tie = "priority" | "order" }, ... } the other rules that matched, and why the winner went first,
--   fallback = { id, usable, used },
--   ignored  = true for a book of a newer version }
function R.Explain(book, context, overrideID)
    local trace = { rules = {}, others = {} }
    local info = infoOf(book)
    if info == nil or info.ignored then
        trace.source, trace.design, trace.ignored = "fallback", "legacy", info ~= nil or nil
        trace.fallback = { id = "legacy", usable = true, used = true }
        return trace
    end
    context = context or EMPTY
    local usable = NP.DesignUsable
    local rules, problems = book.rules, info.problems
    local bestIndex, bestPriority
    for i = 1, info.n do
        local rule = rules[i]
        local entry = { index = i }
        trace.rules[i] = entry
        if type(rule) == "table" then
            entry.id = type(rule.id) == "string" and rule.id or nil
            entry.design = rule.design
        end
        if problems[i] then
            entry.state, entry.problem = "invalid", problems[i]
        elseif rule.enabled == false then
            entry.state = "disabled"
        else
            local value = evalGroup(rule.when, context, 1)
            if value == nil then
                entry.state, entry.unknown = "unknown", firstUnknown(rule.when, context)
            elseif value == false then
                entry.state = "not matched"
            elseif usable(book, rule.design) then
                entry.state = "matched"
                local priority = rule.priority or 0
                if bestIndex == nil or priority > bestPriority then
                    bestIndex, bestPriority = i, priority
                end
            else
                entry.state = "design missing"
            end
        end
    end
    if bestIndex then
        trace.winner = trace.rules[bestIndex].id
        for i = 1, info.n do
            if i ~= bestIndex and trace.rules[i].state == "matched" then
                local priority = rules[i].priority or 0
                trace.others[#trace.others + 1] = { id = trace.rules[i].id, index = i,
                    tie = priority < bestPriority and "priority" or "order" }
            end
        end
    end
    local manual = override(book, overrideID)
    if manual ~= nil then
        trace.override = { id = type(manual) == "string" and manual or nil, usable = usable(book, manual) }
    end
    local fallbackID = book.fallback
    if fallbackID == nil then
        fallbackID = "legacy"
    end
    local fallbackUsable = type(fallbackID) == "string" and usable(book, fallbackID)
    trace.fallback = { id = type(fallbackID) == "string" and fallbackID or nil, usable = fallbackUsable, used = false }
    if trace.override and trace.override.usable then
        trace.source, trace.design = "override", manual
    elseif bestIndex then
        trace.source, trace.design, trace.rule = "rule", rules[bestIndex].design, trace.winner
    elseif fallbackUsable then
        trace.source, trace.design, trace.fallback.used = "fallback", fallbackID, true
    else
        trace.source, trace.design = "legacy", "legacy"
    end
    return trace
end

-- Static findings -----------------------------------------------------------------------------------------------------------------

-- Canonical text of a group (items sorted, repeated items once) and, for the plain case (an `all` group of conditions only),
-- the set of its conditions.
local function canon(group)
    local parts, set, flat = {}, {}, group.op == "all"
    for i = 1, #group.items do
        local item = group.items[i]
        local text
        if item.op ~= nil then
            text, flat = canon(item), false
        else
            text = tostring(item.dim) .. (item.negate == true and "!=" or "=") .. tostring(item.is)
            set[text] = true
        end
        parts[#parts + 1] = text
    end
    sort(parts)
    local out, last = {}, nil
    for i = 1, #parts do
        if parts[i] ~= last then
            out[#out + 1] = parts[i]
            last = parts[i]
        end
    end
    return "(" .. group.op .. ":" .. concat(out, ",") .. ")", flat and set or nil
end

local function isSubset(small, big)
    for key in pairs(small) do
        if not big[key] then
            return false
        end
    end
    return true
end

-- Two enabled, valid rules with the same conditions; and a rule that can never win because a rule that goes before it (higher
-- priority, or the same priority and earlier) matches whenever it matches: the same condition set, or an `all` group whose
-- conditions are a superset. Every such rule is named once, with the first rule that beats it. Nothing is claimed beyond that.
-- { kind = "identical" | "shadowed", rule = the one that never wins, other = the one that beats it }
function R.Conflicts(book)
    local out = {}
    local info = infoOf(book)
    if info == nil or info.ignored then
        return out
    end
    local rules, active = book.rules, {}
    for i = 1, info.n do
        local rule = rules[i]
        if info.problems[i] == nil and rule.enabled ~= false then
            local text, set = canon(rule.when)
            active[#active + 1] = { index = i, rule = rule, priority = rule.priority or 0, text = text, set = set }
        end
    end
    for b = 1, #active do
        local loser = active[b]
        for a = 1, #active do
            local winner = active[a]
            if a ~= b and (winner.priority > loser.priority or (winner.priority == loser.priority and winner.index < loser.index)) then
                local kind
                if winner.text == loser.text then
                    kind = "identical"
                elseif winner.set and loser.set and isSubset(winner.set, loser.set) then
                    kind = isSubset(loser.set, winner.set) and "identical" or "shadowed"
                end
                if kind then
                    out[#out + 1] = { kind = kind, rule = loser.rule.id, other = winner.rule.id }
                    break
                end
            end
        end
    end
    return out
end

local function collect(group, set)
    for i = 1, #group.items do
        local item = group.items[i]
        if item.op ~= nil then
            collect(item, set)
        else
            set[item.dim] = true
        end
    end
end

-- The dimensions the enabled, valid rules mention.
function R.Dimensions(book)
    local set = {}
    local info = infoOf(book)
    if info == nil or info.ignored then
        return set
    end
    for i = 1, info.n do
        local rule = book.rules[i]
        if info.problems[i] == nil and rule.enabled ~= false then
            collect(rule.when, set)
        end
    end
    return set
end
