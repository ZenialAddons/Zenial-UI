local ADDON, ns = ...

-- Notifications: kinds, defaults and the question whether a notification applies (NOTIFICATIONS-PLAN.md, N-01).
local C, DB = ns.C, ns.DB

local Notify = {}
ns.Notify = Notify

Notify.KINDS = { "reset", "ready", "charge", "proc", "stack", "expire", "missing" }
Notify.CATEGORIES = { "cooldowns", "procs", "auras" }
Notify.CATEGORY = {
    reset = "cooldowns", ready = "cooldowns", charge = "cooldowns",
    proc = "procs", stack = "procs",
    expire = "auras", missing = "auras",
}

local MAX_STACKS = 99

-- Reset and proc are the events worth hearing; a charge is a quiet one; the rest stays silent by default.
DB.RegisterDefaults("notify", {
    enabled = true,
    intensity = 2,
    cooldowns = { mode = "both" },
    procs = { mode = "both" },
    auras = { mode = "visual" },
    kinds = {
        reset = { on = true, sound = "chime", text = false },
        ready = { on = true, sound = "none", text = false },
        charge = { on = true, sound = "drop", text = false },
        proc = { on = true, sound = "bell", text = false },
        stack = { on = true, sound = "none", text = false },
        expire = { on = true, sound = "none", text = false },
        missing = { on = true, sound = "none", text = false },
    },
    expireAt = 5,
    iconStates = true,
})

-- notify.spells.<CLASS>.<spellID> = { off = true, stacks = n }: only deviations from the default are stored.
-- Spell ids are string keys (the settings paths are strings).
local function validateSpells(map)
    local out = {}
    for class, spells in pairs(map) do
        if type(class) == "string" and type(spells) == "table" then
            local list
            for id, entry in pairs(spells) do
                local key = type(id) == "number" and id > 0 and id == math.floor(id) and tostring(id)
                    or (type(id) == "string" and id:match("^%d+$") and id) or nil
                if key and type(entry) == "table" then
                    local clean
                    if entry.off == true then
                        clean = { off = true }
                    end
                    if type(entry.stacks) == "number" and entry.stacks >= 1 and entry.stacks == entry.stacks then
                        clean = clean or {}
                        clean.stacks = math.min(MAX_STACKS, math.floor(entry.stacks))
                    end
                    if clean then
                        list = list or {}
                        list[key] = clean
                    end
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

-- The stored deviations of a spell for the class of the player (or `class`); nil when there are none.
function Notify.Spell(spellID, class)
    local db = settings()
    class = class or classToken()
    spellID = C.plain(spellID)
    if not db or not class or type(spellID) ~= "number" then
        return nil
    end
    local spells = db.spells and db.spells[class]
    return spells and spells[tostring(spellID)] or nil
end

-- Switches one spell of the player's class off or on again. Fires the usual setting-changed message.
function Notify.SetSpellOff(spellID, off, class)
    class = class or classToken()
    spellID = C.plain(spellID)
    if not class or type(spellID) ~= "number" or spellID <= 0 or spellID ~= math.floor(spellID) then
        return false
    end
    local entry = {}
    local current = Notify.Spell(spellID, class)
    if current then
        for key, value in pairs(current) do
            entry[key] = value
        end
    end
    entry.off = off and true or nil
    local path = "notify.spells." .. class .. "." .. spellID
    if next(entry) == nil then
        return DB.Set(path, nil)
    end
    return DB.Set(path, entry)
end

-- Does a notification of this kind apply: globally, for its category, for the kind and for the spell.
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
    if spellID ~= nil then
        local spell = Notify.Spell(spellID)
        if spell and spell.off == true then
            return false
        end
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
    local key = entry.sound
    if type(key) ~= "string" or key == "" or key == "none" then
        return nil
    end
    return key
end
