local ADDON, ns = ...

local C, DB = ns.C, ns.DB
local GF = ns.GroupFrames

local type, pairs, ipairs, getmetatable, rawget = type, pairs, ipairs, getmetatable, rawget
local floor, unpack = math.floor, unpack

-- The spells of the action buttons beside the group members (Geometry.lua describes the row). One list per class, an open
-- map like the click bindings (Clicks.lua):
--   modules.groupframes.actionSpells.<CLASS> = {
--       fixed    = { { spell = <id>, label = "" }, ... }          up to 8, always shown, in this order
--       dispels  = { { spell = <id> } }                           up to 2, one slot each (the kinds it removes: GF.DispelTypes)
--       revive   = <id>                                           the resurrection spell (shown out of combat only)
--       buffs    = { { familyKey = "<BuffData key>", spell = <id> } } up to 3, the spell that casts that buff on a member
--   }
-- A resurrection for combat has no field of its own: the player puts that spell in a fixed slot. A stored `battleRez` of an older
-- profile is dropped by the validator.
-- A stored `types` of an older profile is dropped by the validator: the kinds a dispel removes come from the game data
-- (DispelData.lua), never from the profile.
-- Only numeric spell ids are stored (the rank is the id; a spell by name always means the highest rank). A list belongs
-- to its class: nothing here ever answers with the list of another class. Which spells the character knows is decided
-- when the plan is built (GF.ResolveSpell), never by this file's validator.

GF.ACTION_DISPEL_TYPES = { "Magic", "Curse", "Disease", "Poison" }
GF.MAX_ACTION_LABEL = 40

local MAX_SPELL_ID = 1000000000
local MAX_KEY = 64
local SCAN = 64 -- how many entries of a list the validator looks at at most (a stored list is never this long)
local CLASSES = { "WARRIOR", "PALADIN", "PRIEST", "SHAMAN", "DRUID", "ROGUE", "MAGE", "WARLOCK", "HUNTER" }
local isClass = {}
for _, v in ipairs(CLASSES) do isClass[v] = true end

-- Validation -----------------------------------------------------------------------------------------------------------

-- A plain table: no metatable, so nothing is called while it is read.
local function plain(t)
    return type(t) == "table" and getmetatable(t) == nil
end

-- A secret value is never compared, indexed or stored (a saved list has none; an import or a damaged file might).
local function spellId(v)
    if C.secret(v) then
        return nil
    end
    if type(v) == "number" and v == v and v >= 1 and v <= MAX_SPELL_ID and v == floor(v) then
        return v
    end
end

local function label(v)
    if C.secret(v) or type(v) ~= "string" then
        return nil
    end
    v = string.gsub(string.gsub(v, "%c", ""), "^%s+", ""):gsub("%s+$", "")
    if v == "" or #v > GF.MAX_ACTION_LABEL then
        return nil
    end
    return v
end

local function key(v)
    if not C.secret(v) and type(v) == "string" and #v >= 1 and #v <= MAX_KEY and string.find(v, "^[%w_%-]+$") then
        return v
    end
end

-- Runs `each(entry)` over the entries of a list; `each` returns the clean entry or nil. At most `max` entries, no spell twice.
local function entries(list, max, each)
    local out, seen = {}, {}
    if not plain(list) then
        return out
    end
    local n = #list
    for i = 1, n < SCAN and n or SCAN do
        local raw = rawget(list, i)
        if plain(raw) then
            local clean = each(raw)
            if clean and not seen[clean.spell] and #out < max then
                seen[clean.spell] = true
                out[#out + 1] = clean
            end
        end
    end
    return out
end

local function fixedEntry(e)
    local spell = spellId(rawget(e, "spell"))
    if not spell then
        return nil
    end
    return { spell = spell, label = label(rawget(e, "label")) }
end

local function dispelEntry(e)
    local spell = spellId(rawget(e, "spell"))
    if not spell then
        return nil
    end
    return { spell = spell }
end

local function buffEntry(e)
    local spell, family = spellId(rawget(e, "spell")), key(rawget(e, "familyKey"))
    if not spell or not family then
        return nil
    end
    return { spell = spell, familyKey = family }
end

-- One class: the clean table, or nil when nothing valid is left.
local function cleanClass(value)
    if not plain(value) then
        return nil
    end
    local lim = GF.ACTIONS_LIMITS
    local out = {
        fixed = entries(rawget(value, "fixed"), lim.fixed[2], fixedEntry),
        dispels = entries(rawget(value, "dispels"), lim.context[2], dispelEntry),
        buffs = entries(rawget(value, "buffs"), lim.missing[2], buffEntry),
        revive = spellId(rawget(value, "revive")),
    }
    if #out.fixed == 0 then out.fixed = nil end
    if #out.dispels == 0 then out.dispels = nil end
    if #out.buffs == 0 then out.buffs = nil end
    if next(out) == nil then
        return nil
    end
    return out
end

-- The open map class -> list. Unknown classes go away; an empty list is no list (nothing is set up).
function GF.ValidateActionSpells(map)
    local out = {}
    if not plain(map) then
        return out
    end
    for class, value in pairs(map) do
        if type(class) == "string" and isClass[class] then
            local clean = cleanClass(value)
            if clean then
                out[class] = clean
            end
        end
    end
    return out
end

DB.RegisterOpen("modules.groupframes.actionSpells", GF.ValidateActionSpells)

-- The kinds a dispel spell removes ---------------------------------------------------------------------------------------

local kindsOf = {}

-- The kinds of effect the spell removes ("Magic", "Curse", "Disease", "Poison", in that order) as a new list, from the game data
-- of the build (DispelData.lua); nil when the data does not know the spell as a dispel (then no button is ever shown for it).
function GF.DispelTypes(spellID)
    local data = GF.DispelData
    if C.secret(spellID) or type(spellID) ~= "number" or spellID ~= spellID or type(data) ~= "table" or type(data.spells) ~= "table" then
        return nil
    end
    local list = kindsOf[spellID]
    if list == nil then
        list = false
        local text = rawget(data.spells, spellID)
        if type(text) == "string" then
            local kinds = {}
            for name in string.gmatch(text, "[^,]+") do
                kinds[name] = true
            end
            local out = {}
            for i = 1, #GF.ACTION_DISPEL_TYPES do
                if kinds[GF.ACTION_DISPEL_TYPES[i]] then
                    out[#out + 1] = GF.ACTION_DISPEL_TYPES[i]
                end
            end
            list = #out > 0 and out or false
        end
        kindsOf[spellID] = list
    end
    if not list then
        return nil
    end
    return { unpack(list) }
end

-- The stored list --------------------------------------------------------------------------------------------------------

-- The stored list of exactly this class (the profile's table; do not change it), or nil.
function GF.ActionSpellList(class)
    if type(class) ~= "string" or not isClass[class] then
        return nil
    end
    local db = GF.module and GF.module.db
    local map = db and db.actionSpells
    local list = type(map) == "table" and rawget(map, class) or nil
    return type(list) == "table" and list or nil
end

-- Stores the list of one class (nil or an empty list removes it). Returns true when it was accepted.
function GF.SetActionSpells(class, list)
    if type(class) ~= "string" or not isClass[class] then
        return false
    end
    local clean = list ~= nil and cleanClass(list) or nil
    if list ~= nil and clean == nil and plain(list) and next(list) ~= nil then
        -- nothing of it was valid: refuse instead of silently clearing the stored list
        return false
    end
    return DB.Set("modules.groupframes.actionSpells." .. class, clean or {}) == true
end

-- The plan of the player's class: the stored list with every spell resolved by GF.ResolveSpell (nil in `spell` for one the
-- character does not know; the slot keeps its place). It is the list of this character's class only: while the class is not
-- known there is no plan. `sig` changes exactly when something the buttons would show changes.
function GF.ActionPlan(class)
    class = class or GF.ClickClass()
    local list = GF.ActionSpellList(class)
    if not list then
        return nil
    end
    local plan = { class = class, fixed = {}, dispels = {}, buffs = {} }
    local parts = {}
    local function resolve(id)
        return id and GF.ResolveSpell(id) or nil
    end
    local function add(name, ...)
        parts[#parts + 1] = name .. ":" .. table.concat({ ... }, "/")
    end
    for i, e in ipairs(list.fixed or {}) do
        local spell = resolve(e.spell)
        plan.fixed[i] = { spell = spell, id = e.spell, label = e.label }
        add("f", e.spell, spell and "k" or "u")
    end
    for i, e in ipairs(list.dispels or {}) do
        local spell = resolve(e.spell)
        local kinds = GF.DispelTypes(e.spell)
        plan.dispels[i] = { spell = spell, id = e.spell, types = kinds }
        add("d", e.spell, spell and "k" or "u", kinds and table.concat(kinds, ",") or "-")
    end
    for i, e in ipairs(list.buffs or {}) do
        local spell = resolve(e.spell)
        plan.buffs[i] = { spell = spell, id = e.spell, familyKey = e.familyKey }
        add("b", e.spell, spell and "k" or "u", e.familyKey)
    end
    plan.revive = resolve(list.revive)
    add("r", list.revive or 0, plan.revive and "k" or "u")
    plan.sig = class .. "|" .. table.concat(parts, "|")
    return plan
end

-- The settings of the buttons of one kind: the clean row settings (GF.ActionsConfig) or nil while they are off. The same
-- rule as for the geometry: the party's own settings, except that a party in the raid style (the raid header shows it)
-- follows the raid settings. Role and situation adjustments (Core/Adjust.lua) are already part of these values.
function GF.ActionSettings(kind)
    local db = GF.module and GF.module.db
    if not db then
        return nil
    end
    if kind == "party" and db.party.useRaidStyle == true then
        kind = "raid"
    end
    local gs = db[kind]
    return gs and GF.ActionsConfig(kind, gs, {}) or nil
end
