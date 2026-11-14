local ADDON, ns = ...

local DB, CD = ns.DB, ns.CD

local type, ipairs = type, ipairs

-- Class templates: per class the signature cooldowns of Classic, once for offensive and once for defensive use.
-- The ids are Classic spell ids written down from memory. They have NOT been verified for this game: a wrong or
-- missing id simply never appears, because a template is only ever applied through the "is known" check
-- (CD.Known). Ranked spells carry the id of one rank; a character that only knows another rank does not see it.
CD.templates = {
    WARRIOR = {
        offensive = { 1719, 12292, 2687, 18499, 12328 },    -- Recklessness, Death Wish, Bloodrage, Berserker Rage, Sweeping Strikes
        defensive = { 871, 12975, 20230, 2565, 1161 },      -- Shield Wall, Last Stand, Retaliation, Shield Block, Challenging Shout
    },
    PALADIN = {
        offensive = { 20216, 20473, 853, 20271 },           -- Divine Favor, Holy Shock, Hammer of Justice, Judgement
        defensive = { 642, 633, 1022, 498, 1044 },          -- Divine Shield, Lay on Hands, Blessing of Protection, Divine Protection, Blessing of Freedom
    },
    PRIEST = {
        offensive = { 14751, 10060, 34433, 15286 },         -- Inner Focus, Power Infusion, Shadowfiend, Vampiric Embrace
        defensive = { 586, 8122, 19236, 17 },               -- Fade, Psychic Scream, Desperate Prayer, Power Word: Shield
    },
    SHAMAN = {
        offensive = { 16166, 17364, 16188, 8042 },          -- Elemental Mastery, Stormstrike, Nature's Swiftness, Earth Shock
        defensive = { 8177, 8143, 2062, 20608, 16190 },     -- Grounding Totem, Tremor Totem, Earth Elemental Totem, Reincarnation, Mana Tide Totem
    },
    DRUID = {
        offensive = { 29166, 17116, 5217, 5229, 16979 },    -- Innervate, Nature's Swiftness, Tiger's Fury, Enrage, Feral Charge
        defensive = { 22812, 22842, 5211, 20484, 1850 },    -- Barkskin, Frenzied Regeneration, Bash, Rebirth, Dash
    },
    ROGUE = {
        offensive = { 13750, 13877, 14177, 14185, 408 },    -- Adrenaline Rush, Blade Flurry, Cold Blood, Preparation, Kidney Shot
        defensive = { 5277, 1856, 2983, 1966 },             -- Evasion, Vanish, Sprint, Feint
    },
    MAGE = {
        offensive = { 12042, 12043, 11129, 12472, 11958 },  -- Arcane Power, Presence of Mind, Combustion, Icy Veins, Cold Snap
        defensive = { 45438, 122, 1953, 12051, 11426 },     -- Ice Block, Frost Nova, Blink, Evocation, Ice Barrier
    },
    WARLOCK = {
        offensive = { 18288, 18708, 17962, 17877 },         -- Amplify Curse, Fel Domination, Conflagrate, Shadowburn
        defensive = { 6229, 6789, 5484, 18708 },            -- Shadow Ward, Death Coil, Howl of Terror, Fel Domination
    },
    HUNTER = {
        offensive = { 3045, 19574, 23989, 19577 },          -- Rapid Fire, Bestial Wrath, Readiness, Intimidation
        defensive = { 5384, 19263, 781, 1499, 13809 },      -- Feign Death, Deterrence, Disengage, Freezing Trap, Frost Trap
    },
}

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

-- The ids of a template the character knows, in the order of the template (a new table).
function CD.KnownTemplate(class, kind)
    local out = {}
    local set = CD.templates[class]
    local list = set and set[kind]
    if not list then
        return out
    end
    for _, id in ipairs(list) do
        if CD.Known(id) and #out < CD.MAX_SPELLS then
            out[#out + 1] = id
        end
    end
    return out
end

-- Replaces the list of group n for the player's class by a template. Returns false (and writes nothing) when the
-- character knows none of its spells.
function CD.ApplyTemplate(n, kind)
    local class = CD.Class()
    if not class or not CD.templates[class] or not CD.templates[class][kind] then
        return false
    end
    local ids = CD.KnownTemplate(class, kind)
    if #ids == 0 then
        return false
    end
    return CD.SetList(n, ids, class) == true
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
