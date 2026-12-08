local ADDON, ns = ...

local L = ns.L

-- Plain names of the situations and roles; one source for the core and the settings pages.
local Names = {}
ns.Names = Names

function Names.Situation(situation)
    if situation == "raid" then
        return L("Raid", "Raid")
    elseif situation == "party" then
        return L("Gruppe", "Group")
    elseif situation == "dungeon" then
        return L("Dungeon", "Dungeon")
    elseif situation == "pvp" then
        return "PvP"
    end
    return L("Solo", "Solo")
end

function Names.Role(role)
    if role == "TANK" then
        return L("Tank", "Tank")
    elseif role == "HEALER" then
        return L("Heiler", "Healer")
    end
    return L("Schaden", "Damage")
end

-- Lower case and umlaut-free, so "Größe", "groesse" and "GROSSE"-style variants meet (settings search, bag search).
local TRANSCRIBE = {
    ["\195\164"] = "ae", ["\195\182"] = "oe", ["\195\188"] = "ue",
    ["\195\132"] = "ae", ["\195\150"] = "oe", ["\195\156"] = "ue", ["\195\159"] = "ss",
}

function Names.Fold(text)
    if type(text) ~= "string" then
        return ""
    end
    text = string.gsub(text, "\195[\132\150\156\159\164\182\188]", TRANSCRIBE)
    return string.lower(text)
end
