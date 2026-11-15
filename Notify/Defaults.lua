local ADDON, ns = ...

-- Notifications: kinds, defaults and the question whether a notification applies (NOTIFICATIONS-PLAN.md, N-01).
local C, DB = ns.C, ns.DB

local Notify = {}
ns.Notify = Notify

Notify.KINDS = { "reset", "ready", "proc", "expire", "missing" }
Notify.CATEGORIES = { "cooldowns", "procs", "auras" }
Notify.CATEGORY = {
    reset = "cooldowns", ready = "cooldowns",
    proc = "procs",
    expire = "auras", missing = "auras",
}

local IS_CATEGORY = { cooldowns = true, procs = true, auras = true }

-- Reset and proc are the events worth hearing; the rest stays silent by default. An expiring aura has no sound at all.
-- Only the alert row of a reset reads `text`.
DB.RegisterDefaults("notify", {
    enabled = true,
    intensity = 2,
    cooldowns = { mode = "both" },
    procs = { mode = "both" },
    auras = { mode = "visual" },
    kinds = {
        reset = { on = true, sound = "chime", text = false },
        ready = { on = true, sound = "none" },
        proc = { on = true, sound = "bell" },
        expire = { on = true },
        missing = { on = true, sound = "none" },
    },
    expireAt = 5,
    iconStates = true,
})

-- notify.spells.<CLASS>.<spellID> = { off = { cooldowns = true, procs = true, auras = true } }: only the areas that
-- are off are stored, an empty entry disappears. Spell ids are string keys (the settings paths are strings).
-- An entry of the old shape (off = true) means "off for all three areas".
local function cleanOff(off)
    if off == true then
        return { cooldowns = true, procs = true, auras = true }
    end
    if type(off) ~= "table" then
        return nil
    end
    local out
    for category in pairs(IS_CATEGORY) do
        if off[category] == true then
            out = out or {}
            out[category] = true
        end
    end
    return out
end

local function validateSpells(map)
    local out = {}
    for class, spells in pairs(map) do
        if type(class) == "string" and type(spells) == "table" then
            local list
            for id, entry in pairs(spells) do
                local key = type(id) == "number" and id > 0 and id == math.floor(id) and tostring(id)
                    or (type(id) == "string" and id:match("^%d+$") and id) or nil
                local off = key and type(entry) == "table" and cleanOff(entry.off) or nil
                if off then
                    list = list or {}
                    list[key] = { off = off }
                end
            end
            if list then
                out[class] = list
            end
        end
    end
    return out
end
DB.RegisterOpen("notify.spells", validateSpells)

local function settings()
    local profile = DB.profile
    return profile and profile.notify
end

local function classToken()
    local class = ns.Situation and ns.Situation.class
    if type(class) == "string" and class ~= "" then
        return class
    end
end

local function plainId(spellID)
    spellID = C.plain(spellID)
    if type(spellID) == "number" and spellID > 0 and spellID == math.floor(spellID) then
        return spellID
    end
end

-- The areas of a spell that are off ({ cooldowns =, procs =, auras = } of true), for the class of the player (or
-- `class`); nil when none is. A fresh table.
local function offAreas(spellID, class)
    local db = settings()
    class = class or classToken()
    spellID = plainId(spellID)
    if not db or not class or not spellID then
        return nil
    end
    local spells = db.spells and db.spells[class]
    local entry = spells and spells[tostring(spellID)]
    return entry and cleanOff(entry.off) or nil
end

-- Is this spell switched off for one area ("cooldowns", "procs", "auras")?
function Notify.SpellOff(spellID, category, class)
    local off = IS_CATEGORY[category] and offAreas(spellID, class)
    return off ~= nil and off ~= false and off[category] == true
end

-- Switches one area of a spell of the player's class (or `class`) off or on again. Fires the usual setting-changed
-- message. An old-shape entry is rewritten in the new shape.
function Notify.SetSpellOff(spellID, category, off, class)
    class = class or classToken()
    spellID = plainId(spellID)
    if not class or not spellID or not IS_CATEGORY[category] then
        return false
    end
    local areas = offAreas(spellID, class) or {}
    areas[category] = off and true or nil
    local path = "notify.spells." .. class .. "." .. spellID
    if next(areas) == nil then
        return DB.Set(path, nil)
    end
    return DB.Set(path, { off = areas })
end

-- Does a notification of this kind apply: globally, for its category, for the kind and for the spell in that category.
function Notify.On(kind, spellID)
    local db = settings()
    local category = Notify.CATEGORY[kind]
    if not db or not category or db.enabled ~= true then
        return false
    end
    local group = db[category]
    if not group or group.mode == "off" then
        return false
    end
    local entry = db.kinds and db.kinds[kind]
    if not entry or entry.on ~= true then
        return false
    end
    if spellID ~= nil and Notify.SpellOff(spellID, category) then
        return false
    end
    return true
end

-- The sound key of a kind; nil when its category is not set to "visual and sound" or the kind has no sound.
function Notify.SoundFor(kind)
    local db = settings()
    local category = Notify.CATEGORY[kind]
    if not db or not category then
        return nil
    end
    local group = db[category]
    local entry = db.kinds and db.kinds[kind]
    if not group or group.mode ~= "both" or not entry then
        return nil
    end
    local key = kind ~= "expire" and entry.sound or nil
    if type(key) ~= "string" or key == "" or key == "none" then
        return nil
    end
    return key
end
