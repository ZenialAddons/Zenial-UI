local ADDON, ns = ...

local C, E = ns.C, ns.E
local L = ns.L

-- Deterministic fake units for the layout editor and the settings previews (ARCHITECTURE "Editor and preview").
-- Every value is plain data. Nothing is random: the same key always returns the same table, and the tables
-- are built on first use, not at file load.
local Preview = { active = nil }
ns.Preview = Preview

local GROUPS = { [0] = true, [5] = true, [10] = true, [25] = true, [40] = true }
local FLAGS = { target = true, focus = true, pet = true, boss = true, casts = true, auras = true }

local state = { target = false, focus = false, pet = false, boss = false, casts = false, auras = false, group = 0 }

local function announce()
    E.Fire("ZUI_PREVIEW", Preview.active)
end

-- Refuses to start in combat. `opts` names the parts to show; missing flags are off, a missing group is 0.
function Preview.Start(opts)
    if C.inCombat() then
        return false
    end
    opts = type(opts) == "table" and opts or {}
    for flag in pairs(FLAGS) do
        state[flag] = opts[flag] == true
    end
    state.group = GROUPS[opts.group] and opts.group or 0
    Preview.active = state
    announce()
    return true
end

function Preview.Stop()
    if not Preview.active then
        return
    end
    Preview.active = nil
    announce()
end

-- Changes one flag or the group size of the running preview; false when nothing runs or the value is invalid.
function Preview.Set(key, value)
    if not Preview.active then
        return false
    end
    if FLAGS[key] then
        if type(value) ~= "boolean" then
            return false
        end
    elseif key == "group" then
        if not GROUPS[value] then
            return false
        end
    else
        return false
    end
    if state[key] ~= value then
        state[key] = value
        announce()
    end
    return true
end

-- Roster ---------------------------------------------------------------------------------------------------------

-- name : class : role. Invented names that read the same in German and English.
local ROSTER = {
    "Ardwyn:MAGE:DAMAGER", "Torvald:WARRIOR:TANK", "Mirelle:PRIEST:HEALER", "Dunkarn:ROGUE:DAMAGER",
    "Selwyn:HUNTER:DAMAGER", "Ysolva:SHAMAN:HEALER", "Brannoch:PALADIN:TANK", "Thalindra:DRUID:HEALER",
    "Grimwal:WARLOCK:DAMAGER", "Eskel:MAGE:DAMAGER", "Halvren:PALADIN:HEALER", "Ormund:DRUID:TANK",
    "Nimrae:PRIEST:HEALER", "Varkos:WARRIOR:DAMAGER", "Fenwick:ROGUE:DAMAGER", "Sunniva:SHAMAN:DAMAGER",
    "Dravik:HUNTER:DAMAGER", "Elowen:DRUID:HEALER", "Kharzul:WARLOCK:DAMAGER", "Pellan:MAGE:DAMAGER",
    "Ilvara:PRIEST:HEALER", "Rothgar:WARRIOR:DAMAGER", "Tamsin:ROGUE:DAMAGER", "Bjarnek:HUNTER:DAMAGER",
    "Cyrelle:PALADIN:DAMAGER", "Mordane:SHAMAN:HEALER", "Wystan:WARLOCK:DAMAGER", "Zerith:MAGE:DAMAGER",
    "Quillon:DRUID:DAMAGER", "Hrodgar:WARRIOR:DAMAGER", "Liraen:PRIEST:HEALER", "Skarn:ROGUE:DAMAGER",
    "Vessa:HUNTER:DAMAGER", "Odrin:PALADIN:DAMAGER", "Neriah:MAGE:DAMAGER", "Taldrek:WARLOCK:DAMAGER",
    "Brisa:SHAMAN:DAMAGER", "Corvane:DRUID:DAMAGER", "Fyrnn:ROGUE:DAMAGER", "Gwenhild:PRIEST:DAMAGER",
}

-- Hand-picked states by roster index.
local LOW = { [9] = 0.12, [14] = 0.42, [17] = 0.27, [24] = 0.31, [33] = 0.19 }
local DEAD, OFFLINE, OUT_OF_RANGE = 28, 35, 22
local THREAT = { [1] = 1, [2] = 3, [7] = 2, [12] = 1, [14] = 1, [19] = 3, [23] = 2 }
local MARKS = { [2] = 1, [3] = 2, [7] = 3, [12] = 4, [4] = 5, [5] = 6, [14] = 7, [21] = 8 }
local DISPEL = { [4] = "Magic", [9] = "Curse", [15] = "Disease", [20] = "Poison", [30] = "Magic" }
local HEAL = { [2] = 0.1, [9] = 0.2, [14] = 0.25, [17] = 0.3, [24] = 0.18, [33] = 0.15 }

local ICON = "Interface\\Icons\\"
local ICONS = {
    fortitude = ICON .. "Spell_Holy_WordFortitude", renew = ICON .. "Spell_Holy_Renew",
    rejuvenation = ICON .. "Spell_Nature_Rejuvenation", shield = ICON .. "Spell_Holy_PowerWordShield",
    armor = ICON .. "Spell_Magic_MageArmor", bleed = ICON .. "Ability_Rogue_Rupture",
    Magic = ICON .. "Spell_Shadow_ShadowWordPain", Curse = ICON .. "Spell_Shadow_CurseOfTounges",
    Disease = ICON .. "Spell_Shadow_CallofBone", Poison = ICON .. "Spell_Nature_CorrosiveBreath",
    dot = ICON .. "Spell_Shadow_CurseOfSargeras", enrage = ICON .. "Ability_Druid_Enrage",
    shadowBolt = ICON .. "Spell_Shadow_ShadowBolt", frostbolt = ICON .. "Spell_Frost_FrostBolt02",
    fireball = ICON .. "Spell_Fire_FlameBolt",
}

local function aura(icon, duration, count, dispel, harmful, own)
    return { icon = icon, duration = duration, count = count, dispel = dispel, harmful = harmful, own = own }
end

local function rosterAuras(i, role)
    local list = { aura(ICONS.fortitude, 1800, 1, nil, false, false) }
    if i % 2 == 0 then
        list[#list + 1] = aura(ICONS.rejuvenation, 12, 1, nil, false, i % 3 == 0)
    end
    if role == "TANK" then
        list[#list + 1] = aura(ICONS.shield, 20, 3, nil, false, false)
    elseif role == "HEALER" then
        list[#list + 1] = aura(ICONS.renew, 15, 1, nil, false, true)
    end
    if i % 5 == 0 then
        list[#list + 1] = aura(ICONS.armor, 0, 2, nil, false, false)
    end
    if i % 7 == 0 then
        list[#list + 1] = aura(ICONS.bleed, 9, 2, nil, true, false)
    end
    local kind = DISPEL[i]
    if kind then
        list[#list + 1] = aura(ICONS[kind], 18, 1, kind, true, false)
    end
    return list
end

local function fake(fields)
    fields.level = fields.level or 60
    fields.role = fields.role or "NONE"
    fields.powerType = fields.powerType or "MANA"
    fields.classification = fields.classification or "normal"
    fields.dead = fields.dead == true
    fields.offline = fields.offline == true
    fields.inRange = fields.inRange ~= false
    fields.threat = fields.threat or 0
    fields.incomingHeal = fields.incomingHeal or 0
    fields.auras = fields.auras or {}
    return fields
end

local units, lists

local function buildRoster()
    local raid = {}
    for i = 1, #ROSTER do
        local name, class, role = string.match(ROSTER[i], "^([^:]+):([^:]+):([^:]+)$")
        local powerType = "MANA"
        if class == "WARRIOR" or (class == "DRUID" and role == "TANK") then
            powerType = "RAGE"
        elseif class == "ROGUE" then
            powerType = "ENERGY"
        end
        local health = 0.55 + ((i * 13) % 40) / 100
        if i == 1 then
            health = 0.86
        end
        health = LOW[i] or health
        local power = 0.25 + ((i * 29) % 70) / 100
        local dead = i == DEAD
        if dead then
            health, power = 0, 0
        end
        raid[i] = fake({
            name = name, class = class, role = role, powerType = powerType,
            health = health, power = power, dead = dead, offline = i == OFFLINE,
            inRange = i ~= OUT_OF_RANGE and i ~= OFFLINE,
            threat = THREAT[i], raidTarget = MARKS[i], dispel = DISPEL[i],
            incomingHeal = not dead and HEAL[i] or 0, auras = rosterAuras(i, role),
        })
    end
    return raid
end

local function build()
    units = {}
    local raid = buildRoster()
    for i = 1, #raid do
        units["raid" .. i] = raid[i]
    end
    units.player = raid[1]
    for i = 1, 4 do
        units["party" .. i] = raid[i + 1]
    end
    units.targettarget = raid[2]
    units.focustarget = raid[3]

    units.target = fake({
        name = "Gorvath", class = "WARRIOR", level = 62, health = 0.64, power = 0.4, powerType = "RAGE",
        threat = 2, raidTarget = 8, classification = "elite", hostile = true,
        cast = { name = L("Schattenblitz", "Shadow Bolt"), icon = ICONS.shadowBolt, duration = 2.5, progress = 0.4,
            interruptible = true },
        auras = { aura(ICONS.dot, 15, 1, nil, true, true), aura(ICONS.Magic, 12, 1, nil, true, true),
            aura(ICONS.enrage, 10, 1, "Magic", false, false) },
    })
    units.focus = fake({
        name = "Ilvaren", class = "MAGE", level = 61, health = 0.9, power = 0.7, classification = "rare",
        hostile = true,
        cast = { name = L("Frostblitz", "Frostbolt"), icon = ICONS.frostbolt, duration = 3, progress = 0.75,
            interruptible = false },
        auras = { aura(ICONS.armor, 0, 1, "Magic", false, false) },
    })
    units.pet = fake({
        name = "Kralle", class = "HUNTER", health = 0.8, power = 0.55, powerType = "FOCUS",
        auras = { aura(ICONS.rejuvenation, 12, 1, nil, false, true) },
    })

    local bosses = {
        { "Vexmor", 1, "MANA", true }, { "Kharon Glutatem", 0.82, "RAGE", false },
        { "Thessaly die Wächterin", 0.55, "MANA", true }, { "Oruun", 0.3, "ENERGY", false },
        { "Malgrim Aschenkrone", 0.07, "MANA", false },
    }
    for i = 1, #bosses do
        local b = bosses[i]
        units["boss" .. i] = fake({
            name = b[1], class = i % 2 == 0 and "WARRIOR" or "MAGE", level = -1, health = b[2], power = 0.5,
            powerType = b[3], classification = "worldboss", hostile = true, threat = i == 1 and 3 or 0,
            cast = b[4] and { name = i == 1 and L("Feuerball", "Fireball") or L("Schattenblitz", "Shadow Bolt"),
                icon = i == 1 and ICONS.fireball or ICONS.shadowBolt, duration = 3.5, progress = 0.2 * i,
                interruptible = i ~= 1 } or nil,
            auras = { aura(ICONS.enrage, 0, 1, nil, false, false) },
        })
    end
    lists = {}
end

-- The fake unit for a unit key, or nil for an unknown key. Always the same table for the same key.
function Preview.Unit(key)
    if not units then
        build()
    end
    return units[key]
end

-- The unit keys of `kind` ("party" or "raid") at the active group size: party1..party4 for a group of 5,
-- raid1..raidN for 10, 25 and 40, nothing otherwise. The returned list is shared and read only.
function Preview.Units(kind)
    local size = Preview.active and Preview.active.group or 0
    local count = 0
    if kind == "party" and size == 5 then
        count = 4
    elseif kind == "raid" and size >= 10 then
        count = size
    end
    local key = kind == "party" and "party" or "raid"
    if not units then
        build()
    end
    local id = key .. count
    local list = lists[id]
    if not list then
        list = {}
        for i = 1, count do
            list[i] = key .. i
        end
        lists[id] = list
    end
    return list
end

-- Preview ends before the lockdown starts: protected frames may still be changed inside this handler.
E.On("PLAYER_REGEN_DISABLED", function()
    Preview.Stop()
end, "preview")
