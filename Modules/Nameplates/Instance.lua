local ADDON, ns = ...

local C, E, DB, NP = ns.C, ns.E, ns.DB, ns.NP

-- Friendly players in dungeons and raids. The client keeps their plates forbidden there: no addon can draw on them, what shows
-- is always the game's own plate. Its look follows game settings (CVars), and those are what this file sets while the player is
-- inside, by the setting friendly.instance:
--   game  nothing is written
--   name  the plates are on and show only the name (full plates: the game draws no name on a simplified one, so with only the
--         name nothing at all would be left of it)
--   bar   the game's large health bar ("Modern"): the name in the class colour and the health value in the bar, the level beside it
-- The values from before the first write are kept account-wide like the CVars (DB.global.plateInstance) and go back outside, also
-- after a logout inside. A value the player changed in the game meanwhile is theirs and stays. Writes wait for the end of combat.

local KEY = "zui_plates_instance"
local GUARD = "plates.instance"
local INSIDE = { party = true, raid = true }

local SHOW, ONLY_NAME = "nameplateShowFriendlyPlayers", "nameplateShowOnlyNameForFriendlyPlayerUnits"

local function enum(group, name, fallback)
    local values = type(Enum) == "table" and Enum[group]
    local value = type(values) == "table" and values[name]
    return type(value) == "number" and value or fallback
end

local SIMPLE = { "nameplateSimplifiedTypes", false, enum("NamePlateSimplifiedType", "FriendlyPlayer", 3) }

-- { CVar, value } or { CVar, value, bit of the CVar }
local WANTED = {
    name = {
        { SHOW, true },
        { ONLY_NAME, true },
        SIMPLE,
    },
    bar = {
        { SHOW, true },
        { ONLY_NAME, false },
        { "nameplateStyle", enum("NamePlateStyle", "Modern", 0) },
        { "nameplateUseClassColorForFriendlyPlayerUnitNames", true },
        -- a bar in the class colour would swallow the name in the same colour
        { "nameplateShowFriendlyClassColor", false },
        { "nameplateInfoDisplay", true, enum("NamePlateInfoDisplay", "CurrentHealthValue", 2) },
        { "nameplateInfoDisplay", false, enum("NamePlateInfoDisplay", "CurrentHealthPercent", 1) },
        -- a simplified plate shows neither the size nor the health value
        SIMPLE,
    },
}

-- Reading and writing: every value is kept as text, "1" / "0" for a switch -------------------------------------------------------

local function text(value)
    if value == true then
        return "1"
    elseif value == false then
        return "0"
    end
    return tostring(value)
end

local function getRaw(name)
    local get = (type(C_CVar) == "table" and C_CVar.GetCVar) or GetCVar
    return get(name)
end

local function read(name, bit)
    local raw = C.guard(GUARD, getRaw, name)
    if raw == nil or C.secret(raw) then
        return nil -- the client does not have it
    end
    if bit then
        local on = C.guard(GUARD, GetCVarBitfield, name, bit)
        if type(on) ~= "boolean" or C.secret(on) then
            return nil
        end
        return text(on)
    end
    return text(raw)
end

local function setRaw(name, bit, value)
    if bit then
        SetCVarBitfield(name, bit, value == "1")
    else
        local set = (type(C_CVar) == "table" and C_CVar.SetCVar) or SetCVar
        set(name, value)
    end
    return true
end

local function write(name, bit, value)
    C.guard(GUARD, setRaw, name, bit, value)
    return read(name, bit) == value
end

-- The setting -------------------------------------------------------------------------------------------------------------------------

-- The game has the option (the row is hidden otherwise).
function NP.InstanceAvailable()
    return read(ONLY_NAME) ~= nil
end

local function isInside()
    local inInstance, kind = C.guard(GUARD, IsInInstance)
    if C.secret(inInstance) or C.secret(kind) then
        return false
    end
    return inInstance == true and INSIDE[kind] == true
end

local function wantedStyle()
    local M = NP.M
    if not (M and M.running and M.db) then
        return nil -- the module is off: what another session left behind goes back
    end
    local style = M.db.friendly.instance
    return WANTED[style] and isInside() and style or nil
end

local function restore(saved)
    if type(saved.values) == "table" then
        for _, rec in pairs(saved.values) do
            if type(rec) == "table" and type(rec.name) == "string" and type(rec.from) == "string"
                and read(rec.name, rec.bit) == rec.to then
                write(rec.name, rec.bit, rec.from)
            end
        end
    end
end

local function sync()
    local global = DB.global
    if type(global) ~= "table" then
        return
    end
    local style = wantedStyle()
    local saved = type(global.plateInstance) == "table" and global.plateInstance or nil
    if saved and saved.style == style then
        return -- in place already (a reload or a new login inside)
    end
    if saved then
        restore(saved)
    end
    global.plateInstance = nil
    if not style then
        return
    end
    local values = {}
    for _, entry in ipairs(WANTED[style]) do
        local name, to, bit = entry[1], text(entry[2]), entry[3]
        local from = read(name, bit)
        if from ~= nil and from ~= to and write(name, bit, to) then
            values[#values + 1] = { name = name, bit = bit, from = from, to = to }
        end
    end
    global.plateInstance = { style = style, values = values }
end

-- Brings the game settings in line with the place and the setting.
function NP.SyncInstance()
    E.AfterCombat(KEY, sync)
end

-- Every world entry, registered outside the module: it also gives back what is left while the module is off.
E.On("PLAYER_ENTERING_WORLD", NP.SyncInstance, "nameplates.instance")
