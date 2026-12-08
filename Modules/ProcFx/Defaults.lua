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

-- The proc cards on the nameplates (modules.procfx.cards, Cards/): off until switched on. Values are the ones of ZENIAL Crit.
-- sources: the triggers (extra attacks, procs with a cooldown of their own, a spell proc after a blow). amounts: the damage
-- figures from the combat log (they also need the account-wide consent of the log colours). layout: "row" or "column".
PF.cardDefaults = {
    enabled = false,
    sources = { extra = true, cooldown = true, spell = false },
    icon = true, name = true, amounts = true, group = true,
    layout = "row", x = 8, y = 0, size = 13, scale = 1,
    color = { 1, 0.87, 0.6, 1 }, anim = "fade", duration = 1.4, fade = 0.35,
}
DB.RegisterDefaults("modules.procfx.cards", PF.cardDefaults)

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
