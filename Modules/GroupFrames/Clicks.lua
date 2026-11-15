local ADDON, ns = ...

local C, E, DB = ns.C, ns.E, ns.DB
local GF = ns.GroupFrames

local type, pairs, ipairs, pcall, tostring = type, pairs, ipairs, pcall, tostring

-- Click casting on the group frames (and, when asked, on the single unit frames). The bindings are stored per class:
--   modules.groupframes.clicks.<CLASS> = { { button = 1..5, mods = "" | "shift" | ... | "alt-ctrl-shift",
--       action = "target" | "menu" | "focus" | "assist" | "spell" | "macro", spell = <id or name>, macro = <text> }, ... }
-- and translated into the attributes SecureUnitButtonTemplate reads (SecureTemplates.lua):
--   <mods>-type<button>      the action; mods are written in the order alt-ctrl-shift (SecureButton_GetModifierPrefix)
--   <mods>-spell<button>     the spell: the id as a number when the binding stores one (SECURE_ACTIONS.spell casts
--                            numbers through CastSpellByID, so the rank of the stored spell is kept; a name always means
--                            the highest rank), the name as a string when the binding stores a name
--   <mods>-macrotext<button> the macro text. SECURE_ACTIONS.macro (SecureTemplates.lua:450-464) ignores the button's
--                            unit: a macro acts on the current target unless it names the unit itself, for example
--                            /cast [@mouseover] <spell>
-- The attribute lookup tries the exact name first and then `*type<button>`; every button keeps the wildcard
-- defaults `*type1 = target`, `*type2 = togglemenu`, so an unlisted plain left or right click always has its default
-- meaning. Blizzard's own click bindings (C_ClickBindings) are checked by the template first and win on the same
-- button and modifier. SecureUnitButton_OnClick (SecureTemplates.lua:841-871) also returns without acting when the
-- resolved type is target, menu or togglemenu and C_ClickBindings.GetBindingType(button, modifiers) is None, which
-- is the case for every combination without an interaction binding. By default only the plain left and right click
-- have one, so "target" and "menu" are only valid there (GF.ClickActionAllowed); the wildcard defaults do not help on
-- other buttons or with modifiers.
--
-- Protected frames: the attributes go onto the existing buttons out of combat (ns.E.AfterCombat) and into numbered
-- attributes of every header (zuiClickCount, zuiClickName<i>, zuiClickValue<i>) that the header's configuration
-- snippet copies onto buttons created later, also in combat (Header.lua, SNIPPET).

GF.CLICK_MODS = { "", "shift", "ctrl", "alt", "ctrl-shift", "alt-shift", "alt-ctrl", "alt-ctrl-shift" }
GF.CLICK_ACTIONS = { "target", "menu", "focus", "assist", "spell", "macro" }
GF.MAX_CLICKS = 40
GF.MAX_MACRO = 255

local MAX_SPELL_ID = 1000000000
local MAX_SPELL_NAME = 80
local CLASSES = { "WARRIOR", "PALADIN", "PRIEST", "SHAMAN", "DRUID", "ROGUE", "MAGE", "WARLOCK", "HUNTER" }
local isClass, isMods, isAction = {}, {}, {}
for _, v in ipairs(CLASSES) do isClass[v] = true end
for _, v in ipairs(GF.CLICK_MODS) do isMods[v] = true end
for _, v in ipairs(GF.CLICK_ACTIONS) do isAction[v] = true end

-- the action type the template expects for each action
local TYPE = { target = "target", menu = "togglemenu", focus = "focus", assist = "assist", spell = "spell",
    macro = "macro" }

-- Validation --------------------------------------------------------------------------------------------------------

local function trim(s)
    return (string.gsub(s, "^%s+", ""):gsub("%s+$", ""))
end

local function validSpell(v)
    if type(v) == "number" then
        return v == v and v >= 1 and v <= MAX_SPELL_ID and v == math.floor(v)
    end
    return type(v) == "string" and v ~= "" and #v <= MAX_SPELL_NAME
end

-- "target" and "menu" only work on a plain left or a plain right click (see the header comment); every other action works
-- on any button and modifier.
function GF.ClickActionAllowed(button, mods, action)
    if action == "target" or action == "menu" then
        return mods == "" and (button == 1 or button == 2)
    end
    return true
end

-- One entry as a clean table (only the fields its action uses), or nil.
local function cleanEntry(e)
    if type(e) ~= "table" then
        return nil
    end
    local button, mods, action = e.button, e.mods, e.action
    if type(button) ~= "number" or button ~= math.floor(button) or button < 1 or button > 5 then
        return nil
    end
    if type(mods) ~= "string" or not isMods[mods] or type(action) ~= "string" or not isAction[action] then
        return nil
    end
    if not GF.ClickActionAllowed(button, mods, action) then
        return nil
    end
    if action == "spell" then
        local spell = e.spell
        if type(spell) == "string" then
            spell = trim(spell)
        end
        if not validSpell(spell) then
            return nil
        end
        return { button = button, mods = mods, action = action, spell = spell }
    elseif action == "macro" then
        local text = e.macro
        if type(text) ~= "string" or trim(text) == "" or #text > GF.MAX_MACRO then
            return nil
        end
        return { button = button, mods = mods, action = action, macro = text }
    end
    return { button = button, mods = mods, action = action }
end

-- One class list: valid entries only, one per button and modifier combination (a later duplicate is dropped), at most
-- GF.MAX_CLICKS.
local function cleanList(list)
    local out, seen = {}, {}
    if type(list) ~= "table" then
        return out
    end
    for i = 1, #list do
        local entry = cleanEntry(list[i])
        if entry then
            local key = entry.mods .. "/" .. entry.button
            if not seen[key] and #out < GF.MAX_CLICKS then
                seen[key] = true
                out[#out + 1] = entry
            end
        end
    end
    return out
end
GF.CleanClicks = cleanList

-- The open map class -> list. Unknown classes go away; an empty list is no list (the default applies).
function GF.ValidateClicks(map)
    local out = {}
    if type(map) ~= "table" then
        return out
    end
    for class, list in pairs(map) do
        if type(class) == "string" and isClass[class] then
            local clean = cleanList(list)
            if #clean > 0 then
                out[class] = clean
            end
        end
    end
    return out
end

DB.RegisterOpen("modules.groupframes.clicks", GF.ValidateClicks)

-- Spells -------------------------------------------------------------------------------------------------------------------

local function known(id)
    local book = C_SpellBook
    if type(book) == "table" and type(book.IsSpellKnown) == "function" then
        return book.IsSpellKnown(id) == true
    end
    if type(IsSpellKnown) == "function" then
        return IsSpellKnown(id) == true
    end
    return false
end

-- The spell attribute of a binding, or nil when the character does not know the spell. A spell stored by id stays the
-- id (a number: SECURE_ACTIONS.spell then calls CastSpellByID, which casts exactly that rank and does not depend on the
-- client language); a name stays a name.
function GF.ResolveSpell(spell)
    if type(spell) == "number" then
        if not C.guard("groupframes.spellknown", known, spell) then
            return nil
        end
        return spell
    end
    if type(C_Spell) == "table" and type(C_Spell.GetSpellInfo) == "function" then
        -- a name: the client only answers for spells the character has
        local info = C.guard("groupframes.spellinfo", C_Spell.GetSpellInfo, spell)
        if type(info) ~= "table" then
            return nil
        end
    end
    return spell
end

-- Plan --------------------------------------------------------------------------------------------------------------------

-- The class whose list applies; nil while it is not known.
function GF.ClickClass()
    local class = ns.Situation and ns.Situation.class
    if type(class) ~= "string" or C.secret(class) then
        local _, token = C.guard("groupframes.class", UnitClass, "player")
        class = C.plain(token)
    end
    if type(class) == "string" and isClass[class] then
        return class
    end
end

-- The stored list of a class (the profile's table; do not change it) and the options.
function GF.ClickList(class)
    local db = GF.module and GF.module.db
    local map = db and db.clicks
    return type(map) == "table" and class and map[class] or {}
end

-- Stores the list of one class (an empty list removes it: the default applies). Returns true when it was accepted.
function GF.SetClickList(class, list)
    if not isClass[class] then
        return false
    end
    return DB.Set("modules.groupframes.clicks." .. class, cleanList(list)) == true
end

function GF.ClickOptions()
    local db = GF.module and GF.module.db
    local cfg = db and db.clickcast
    return cfg and cfg.enabled ~= false, cfg and cfg.unitFrames == true
end

-- The attributes of a list: plan.n, plan.name[i], plan.value[i], plan.set[name], plan.sig; `status[i]` is false for an
-- entry that was skipped (a spell the character does not know). A name that two entries produce is written once.
function GF.BuildClicks(list, units)
    local plan = { n = 0, name = {}, value = {}, set = {}, status = {}, units = units == true }
    local parts = {}
    local function add(name, value)
        if plan.set[name] == nil then
            plan.n = plan.n + 1
            plan.name[plan.n], plan.value[plan.n] = name, value
            parts[plan.n] = name .. "=" .. value
        end
        plan.set[name] = value
    end
    for i = 1, #list do
        local e = list[i]
        local prefix = e.mods == "" and "" or e.mods .. "-"
        local suffix = tostring(e.button)
        local ok = true
        if e.action == "spell" then
            local spell = GF.ResolveSpell(e.spell)
            if spell then
                add(prefix .. "type" .. suffix, "spell")
                add(prefix .. "spell" .. suffix, spell)
            else
                ok = false
            end
        elseif e.action == "macro" then
            add(prefix .. "type" .. suffix, "macro")
            add(prefix .. "macrotext" .. suffix, e.macro)
        else
            add(prefix .. "type" .. suffix, TYPE[e.action])
        end
        plan.status[i] = ok
    end
    plan.sig = (units and "u" or "g") .. table.concat(parts, "\n")
    return plan
end

-- Applying -----------------------------------------------------------------------------------------------------------------

local appliedGroup, appliedUnits = {}, {}
GF.clickPlan, GF.clickSig = nil, nil

-- Writes the plan onto one button: the names of the earlier plan that this one does not have are cleared.
local function applyTo(button, plan, applied)
    for name in pairs(applied) do
        if plan.set[name] == nil then
            button:SetAttribute(name, nil)
        end
    end
    for i = 1, plan.n do
        button:SetAttribute(plan.name[i], plan.value[i])
    end
end

-- The numbered attributes of a header, which its configuration snippet copies onto new buttons. Out of combat.
function GF.WriteHeaderClicks(header)
    local plan = GF.clickPlan
    if not plan then
        return
    end
    local old = header.zuiClickCount or 0
    header:SetAttribute("_ignore", "attributeChanges")
    for i = 1, plan.n do
        header:SetAttribute("zuiClickName" .. i, plan.name[i])
        header:SetAttribute("zuiClickValue" .. i, plan.value[i])
    end
    for i = plan.n + 1, old do
        header:SetAttribute("zuiClickName" .. i, nil)
        header:SetAttribute("zuiClickValue" .. i, nil)
    end
    header:SetAttribute("zuiClickCount", plan.n)
    header:SetAttribute("_ignore", nil)
    header.zuiClickCount = plan.n
end

-- Puts the current plan on every header and button. Out of combat only.
function GF.ApplyClicks()
    local plan = GF.clickPlan
    if not plan then
        return
    end
    GF.EachHeader(nil, GF.WriteHeaderClicks)
    GF.EachChild(nil, function(child)
        applyTo(child, plan, appliedGroup)
    end)
    appliedGroup = plan.set
    local singles = ns.UF and ns.UF.singles
    if singles then
        local empty = { n = 0, set = {} }
        local unitPlan = plan.units and plan or empty
        for i = 1, #singles do
            applyTo(singles[i], unitPlan, appliedUnits)
        end
        appliedUnits = unitPlan.set
    end
    GF.clickSig = plan.sig
end

-- A single unit frame was created (UF.Spawn, out of combat): it gets the bindings when they are asked for.
local function onSpawn(frame)
    local plan = GF.clickPlan
    if plan and plan.units then
        applyTo(frame, plan, appliedUnits)
        for name, value in pairs(plan.set) do
            appliedUnits[name] = value
        end
    end
end

-- Settings, class, spec, spells or profile changed: the plan is recomputed (no frame is touched) and, when it
-- differs from what the frames have, applied after combat.
function GF.ClicksChanged()
    if not GF.module or not GF.module.db then
        return
    end
    local enabled, units = GF.ClickOptions()
    local list = enabled and GF.ClickList(GF.ClickClass()) or {}
    local plan = GF.BuildClicks(list, units)
    GF.clickPlan = plan
    if plan.sig ~= GF.clickSig then
        E.AfterCombat("zui_gf_clicks", GF.ApplyClicks)
    end
end

function GF.StartClicks()
    if ns.UF then
        ns.UF.OnSpawn = onSpawn
    end
    local m = GF.module
    m:On("SPELLS_CHANGED", GF.ClicksChanged)
    m:On("ACTIVE_TALENT_GROUP_CHANGED", GF.ClicksChanged)
    m:On("PLAYER_SPECIALIZATION_CHANGED", GF.ClicksChanged)
    m:On("PLAYER_ENTERING_WORLD", GF.ClicksChanged)
    GF.ClicksChanged()
end

-- What the editor needs to show about the stored entries: the plan of the class with a status per entry.
function GF.ClickStatus(class)
    local list = GF.ClickList(class)
    return GF.BuildClicks(list, false).status, list
end
