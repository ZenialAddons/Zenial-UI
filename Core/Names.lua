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
