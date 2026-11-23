local ADDON, ns = ...

local C, E, DB = ns.C, ns.E, ns.DB
local DT = ns.DT

-- The client settings (CVars) behind the settings of the module. While the module runs the profile is the source of truth and
-- the CVars follow it; the first time a profile runs the module it takes over what the client has instead, so that switching
-- the module on changes nothing visible. The value a CVar had before the module first wrote it is kept per character
-- (DB.Char().cvarOriginals) and put back when the module is switched off. A setting without any existing CVar is skipped, a
-- CVar that does not exist is never written. Writes wait for the end of combat.
local CV = {}
DT.CVars = CV

local KEY = "zui_damagetext_cvars"
local abs, tonumber, type, pcall = math.abs, tonumber, type, pcall

-- Reading and writing ----------------------------------------------------------------------------------------------------------------

-- The value of a CVar as a string, nil when the client does not know it.
local function getRaw(name)
    local api = _G.C_CVar
    local fn = api and api.GetCVar or _G.GetCVar
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, name)
    if ok and value ~= nil then
        return tostring(value)
    end
    return nil
end

local function setRaw(name, value)
    local api = _G.C_CVar
    local fn = api and api.SetCVar or _G.SetCVar
    if type(fn) ~= "function" then
        return false
    end
    local ok, result = pcall(fn, name, value)
    if not ok then
        DT.Fail("cvar." .. name, result)
        return false
    end
    if result == false then
        DT.Fail("cvar." .. name, "the client refused " .. tostring(value))
        return false
    end
    return true
end

local names = {} -- setting -> { existing CVar names } (the client does not gain CVars during a session)

-- The CVars of a setting that exist in this client: "<name>_v2" before "<name>", every base in turn.
function CV.Names(setting)
    local list = names[setting]
    if list then
        return list
    end
    list = {}
    local def = DT.CVARS[setting]
    for i = 1, #def.bases do
        local base = def.bases[i]
        local candidates = { base .. "_v2", base }
        for j = 1, #candidates do
            if getRaw(candidates[j]) ~= nil then
                list[#list + 1] = candidates[j]
            end
        end
    end
    names[setting] = list
    return list
end

function CV.Available(setting)
    return #CV.Names(setting) > 0
end

-- Conversion ---------------------------------------------------------------------------------------------------------------------------

local function truthy(text)
    return text == "1" or text == "true"
end

-- The text the client takes for a value of the setting.
function CV.ToCvar(setting, value)
    local kind = DT.CVARS[setting].kind
    if kind == "number" then
        return tostring(math.floor((tonumber(value) or 0) * 1000 + 0.5) / 1000)
    elseif kind == "mode" then
        return DT.MODE_TO_CVAR[value] or "1"
    end
    return value == true and "1" or "0"
end

local function same(setting, current, wanted)
    local kind = DT.CVARS[setting].kind
    if kind == "number" then
        local a, b = tonumber(current), tonumber(wanted)
        return a ~= nil and b ~= nil and abs(a - b) < 0.0005
    elseif kind == "bool" then
        return truthy(current) == truthy(wanted)
    end
    return current == wanted
end

-- The value of the setting for what the client holds now, nil when the client's values cannot be told (a toggle over several
-- CVars whose values differ, or a text that means nothing).
local function fromClient(setting)
    local list = CV.Names(setting)
    if #list == 0 then
        return nil
    end
    local kind = DT.CVARS[setting].kind
    if kind == "number" then
        local number = tonumber(getRaw(list[1]))
        return number and math.floor(number * 1000 + 0.5) / 1000 or nil
    elseif kind == "mode" then
        return DT.MODE_FROM_CVAR[getRaw(list[1])]
    end
    local first
    for i = 1, #list do
        local on = truthy(getRaw(list[i]))
        if first == nil then
            first = on
        elseif first ~= on then
            return nil
        end
    end
    return first
end

-- Taking over -----------------------------------------------------------------------------------------------------------------------------

local function adoptedMap()
    local global = DB.global
    if type(global) ~= "table" then
        return nil
    end
    if type(global.damageTextAdopted) ~= "table" then
        global.damageTextAdopted = {}
    end
    return global.damageTextAdopted
end

-- The first time a profile runs the module: the settings that still hold their default take the client's values. A setting the
-- user changed already keeps its value (it is the wish). Does nothing for a profile that did this before.
function CV.Adopt()
    local adopted = adoptedMap()
    local profile = DB.profileName
    if adopted == nil or profile == nil or adopted[profile] == true then
        return false
    end
    adopted[profile] = true
    for i = 1, #DT.CVAR_ORDER do
        local setting = DT.CVAR_ORDER[i]
        local path = "modules.damagetext." .. setting
        if CV.Available(setting) and DB.IsDefault(path) then
            local value = fromClient(setting)
            if value ~= nil then
                DB.Set(path, value)
            end
        end
    end
    return true
end

-- Writing -----------------------------------------------------------------------------------------------------------------------------------

local function originals()
    local char = DB.Char()
    if type(char.cvarOriginals) ~= "table" then
        char.cvarOriginals = {}
    end
    return char.cvarOriginals
end

local function write(setting, cfg)
    local wanted = CV.ToCvar(setting, cfg[setting])
    local list = CV.Names(setting)
    for i = 1, #list do
        local name = list[i]
        local current = getRaw(name)
        if current ~= nil and not same(setting, current, wanted) then
            local saved = originals()
            if saved[name] == nil then
                saved[name] = current
            end
            setRaw(name, wanted)
        end
    end
end

local function syncNow(only)
    local cfg = DT.Active()
    if cfg == nil then
        return
    end
    if only then
        if DT.CVARS[only] then
            write(only, cfg)
        end
        return
    end
    for i = 1, #DT.CVAR_ORDER do
        write(DT.CVAR_ORDER[i], cfg)
    end
end

-- Brings the client in line with the profile (one setting or all). In combat the whole pass runs after it.
function CV.Sync(only)
    if C.inCombat() then
        E.AfterCombat(KEY, function()
            syncNow(nil)
        end)
        return
    end
    syncNow(only)
end

local function restoreNow()
    local char = DB.Char()
    local saved = char.cvarOriginals
    if type(saved) ~= "table" then
        return
    end
    local keep = false
    for name, value in pairs(saved) do
        local current = getRaw(name)
        if current == nil or current == value or setRaw(name, value) then
            saved[name] = nil
        else
            keep = true
        end
    end
    if not keep then
        char.cvarOriginals = nil
    end
end

-- The values the client had before the module wrote them go back; what was never written stays as it is.
function CV.Restore()
    if C.inCombat() then
        E.AfterCombat(KEY, restoreNow)
        return
    end
    restoreNow()
end
