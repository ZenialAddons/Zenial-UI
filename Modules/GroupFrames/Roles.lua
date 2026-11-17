local ADDON, ns = ...

local DB = ns.DB
local GF = ns.GroupFrames

-- Role styles: one coherent set of the group frame settings for a healer, a tank and a damage dealer (KONZEPT
-- section 5). Nothing calls this by itself; a later package wires it to the setup wizard. It writes exactly the keys
-- below through DB.Set, so every change goes through the normal settings path.
--   healer   larger frames, the missing health under the name, power for healers, dispel and own-effect indicators on,
--            a stronger fade out of range
--   tank     compact frames, names only, debuffs on, own effects off
--   damage   the most compact frames, names only, debuffs on, own effects off

local STYLES = {
    HEALER = {
        party = { 170, 52 }, raid = { { 92, 46 }, { 84, 42 }, { 72, 34 } },
        text = "name-deficit", power = "healers", fade = 0.3, dispel = true, debuffs = true, ownBuffs = true,
    },
    TANK = {
        party = { 150, 42 }, raid = { { 82, 38 }, { 74, 34 }, { 64, 28 } },
        text = "name", power = "none", fade = 0.45, dispel = true, debuffs = true, ownBuffs = false,
    },
    DAMAGER = {
        party = { 140, 38 }, raid = { { 78, 36 }, { 70, 32 }, { 62, 26 } },
        text = "name", power = "none", fade = 0.45, dispel = true, debuffs = true, ownBuffs = false,
    },
}

-- The frame sizes of a role as { party = { w, h }, raid = { { w, h } x 3 } } (the live tables, so the layout presets
-- in Presets/Catalog.lua read the one source). nil for an unknown role.
function GF.RoleSizes(role)
    local style = STYLES[role]
    return style and { party = style.party, raid = style.raid } or nil
end

-- The settings of a role style as a list of { path, value } in the order ApplyRoleStyle writes them; nil for an unknown
-- role. The setup wizard writes the list of every possible role as the adjustments of that role.
function GF.RoleStyleList(role)
    local style = STYLES[role]
    if not style then
        return nil
    end
    local base = "modules.groupframes."
    local list = {}
    local function set(kind, key, value)
        list[#list + 1] = { base .. kind .. "." .. key, value }
    end
    for _, kind in ipairs(GF.KINDS) do
        set(kind, "text", style.text)
        set(kind, "power.mode", style.power)
        set(kind, "range.alpha", style.fade)
        set(kind, "dispel.enabled", style.dispel)
        set(kind, "debuffs.enabled", style.debuffs)
        set(kind, "ownBuffs.enabled", style.ownBuffs)
    end
    set("party", "width", style.party[1])
    set("party", "height", style.party[2])
    for i, bracket in ipairs(GF.BRACKETS) do
        set("raid", "sizes." .. bracket .. ".width", style.raid[i][1])
        set("raid", "sizes." .. bracket .. ".height", style.raid[i][2])
    end
    return list
end

-- role: "HEALER" | "TANK" | "DAMAGER". Returns false for another value; nothing is written then.
function GF.ApplyRoleStyle(role)
    local list = GF.RoleStyleList(role)
    if not list then
        return false
    end
    for i = 1, #list do
        DB.Set(list[i][1], list[i][2])
    end
    return true
end
