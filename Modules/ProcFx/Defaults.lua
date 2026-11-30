local ADDON, ns = ...

local DB = ns.DB

-- Defaults and storage rules of the proc effects module (modules.procfx). size is a step from 1 to 3, distance the gap to
-- the figure in root units. procs holds the assignment per class and spell id:
--   procs[CLASS][tostring(id)] = { theme = <theme>, place = <place>, full = boolean }
-- Only values from the lists below are kept; anything else is dropped when the database is loaded or written.
local PF = ns.ProcFx or {}
ns.ProcFx = PF

PF.THEMES = { "thunder", "earth", "water", "arcane", "fire", "frost", "neutral" }
PF.PLACES = { "left", "right", "top", "bottom", "sides", "topbottom" }

local isTheme, isPlace = {}, {}
for _, key in ipairs(PF.THEMES) do
    isTheme[key] = true
end
for _, key in ipairs(PF.PLACES) do
    isPlace[key] = true
end
PF.isTheme, PF.isPlace = isTheme, isPlace

PF.defaults = { size = 2, distance = 110 }
DB.RegisterDefaults("modules.procfx", PF.defaults)

local function cleanEntry(entry)
    if type(entry) ~= "table" then
        return nil
    end
    local out = {}
    if type(entry.full) == "boolean" then
        out.full = entry.full
    end
    if type(entry.theme) == "string" and isTheme[entry.theme] then
        out.theme = entry.theme
    end
    if type(entry.place) == "string" and isPlace[entry.place] then
        out.place = entry.place
    end
    if out.theme == nil and out.place == nil and out.full == nil then
        return nil
    end
    return out
end

-- A map class -> { [tostring(id)] = entry }. Unknown keys and invalid values go away; an empty class goes with them.
local function validateProcs(map)
    local out = {}
    if type(map) ~= "table" then
        return out
    end
    for class, list in pairs(map) do
        if type(class) == "string" and class:match("^%u+$") and type(list) == "table" then
            local kept
            for key, entry in pairs(list) do
                local id = type(key) == "string" and key:match("^%d+$") and tonumber(key)
                if id and id > 0 and tostring(id) == key then
                    local clean = cleanEntry(entry)
                    if clean then
                        kept = kept or {}
                        kept[key] = clean
                    end
                end
            end
            if kept then
                out[class] = kept
            end
        end
    end
    return out
end
PF.ValidateProcs = validateProcs

DB.RegisterOpen("modules.procfx.procs", validateProcs)
