local ADDON, ns = ...

local DB, CD = ns.DB, ns.CD

local type, ipairs = type, ipairs

-- Class templates: per class the signature cooldowns of Classic, once for offensive and once for defensive use. The data
-- is generated from the game's tables by _dev/tools/zui_cd_data.py (TemplateData.lua): per class and kind a list of rank
-- families, each one the ids of all ranks of one spell, ascending. A template is only ever applied through the "is known"
-- check (CD.Known): of a family the highest rank the character knows is taken, a family it knows nothing of is skipped.
CD.templates = CD.TemplateData.classes

-- The template kind group n gets on a first enable: the first group follows the role (tanks start defensive), the
-- second one is the other kind; further groups have no template.
function CD.TemplateKind(n, role)
    local tank = role == "TANK"
    if n == 1 then
        return tank and "defensive" or "offensive"
    elseif n == 2 then
        return tank and "offensive" or "defensive"
    end
    return nil
end

-- The highest known rank of a family, or nil.
local function topKnown(family)
    for i = #family, 1, -1 do
        if CD.Known(family[i]) then
            return family[i]
        end
    end
    return nil
end

-- The ids of a template the character knows (the highest known rank of each family), in the order of the template (a new
-- table).
function CD.KnownTemplate(class, kind)
    local out = {}
    local set = CD.templates[class]
    local list = set and set[kind]
    if not list then
        return out
    end
    for _, family in ipairs(list) do
        local id = topKnown(family)
        if id and #out < CD.MAX_SPELLS then
            out[#out + 1] = id
        end
    end
    return out
end

local function inList(list, family)
    for _, id in ipairs(family) do
        for i = 1, #list do
            if list[i] == id then
                return true
            end
        end
    end
    return false
end

-- Adds the spells of a template that the character knows and that group n does not hold yet (any rank of a spell counts as
-- held) to the end of the list; entries and their order stay as they are. What no longer fits under CD.MAX_SPELLS is not
-- added. Returns nil when the template does not exist or the character knows none of its spells (nothing is written),
-- else a table { added = n, skipped = n (known, but no room), present = n (known and held already) }; false when the
-- list could not be stored.
function CD.ApplyTemplate(n, kind)
    local class = CD.Class()
    if not class or not CD.templates[class] or not CD.templates[class][kind] then
        return nil
    end
    local out = {}
    for _, id in ipairs(CD.List(n, class) or {}) do
        out[#out + 1] = id
    end
    local known, added, skipped, present = 0, 0, 0, 0
    for _, family in ipairs(CD.templates[class][kind]) do
        local id = topKnown(family)
        if id then
            known = known + 1
            if inList(out, family) then
                present = present + 1
            elseif #out >= CD.MAX_SPELLS then
                skipped = skipped + 1
            else
                out[#out + 1] = id
                added = added + 1
            end
        end
    end
    if known == 0 then
        return nil
    end
    if added > 0 and CD.SetList(n, out, class) ~= true then
        return false
    end
    return { added = added, skipped = skipped, present = present }
end

-- "Take over my main abilities" (page HUD): switches group 1 on and adds the known spells of the offensive and of the
-- defensive template (tanks: defensive first) to its list, the way ApplyTemplate does: held spells and their order stay.
-- Returns nil when the class has no template, false when the list could not be stored, else the number of spells added
-- and the numbers that did not fit and that were held already. When group 1 follows a list of Blizzard's cooldown
-- manager it only switches the group on and writes no template: the result is "blizzard".
function CD.SetupMain()
    if CD.Source(1) ~= "own" then
        DB.Set("modules.cooldowns.groups.1.enabled", true)
        return "blizzard"
    end
    local class = CD.Class()
    if not class or not CD.templates[class] then
        return nil
    end
    local role = ns.Situation and ns.Situation.role
    local kinds = role == "TANK" and { "defensive", "offensive" } or { "offensive", "defensive" }
    local added, skipped, present = 0, 0, 0
    for _, kind in ipairs(kinds) do
        local r = CD.ApplyTemplate(1, kind)
        if r == false then
            return false
        elseif r then
            added, skipped, present = added + r.added, skipped + r.skipped, present + r.present
        end
    end
    DB.Set("modules.cooldowns.groups.1.enabled", true)
    return added, skipped, present
end

-- First enable for a class: group 1 and 2 get a template unless a list is stored already. A group whose template
-- yields nothing yet (nothing learned so far) stays open and is tried again later; the class is marked as
-- initialised once no group is open any more. Never overwrites a list, an empty one included.
-- Returns true when something was written.
function CD.InitClass(role)
    local class = CD.Class()
    local root = CD.Root()
    if not class or not root or not CD.templates[class] or (root.init and root.init[class]) then
        return false
    end
    if not CD.BookReady() then
        return false
    end
    local wrote, open = false, false
    for n = 1, 2 do
        if not CD.List(n, class) then
            local ids = CD.KnownTemplate(class, CD.TemplateKind(n, role))
            if #ids > 0 then
                CD.SetList(n, ids, class)
                wrote = true
            else
                open = true
            end
        end
    end
    if not open then
        DB.Set("modules.cooldowns.init." .. class, true)
        wrote = true
    end
    return wrote
end
