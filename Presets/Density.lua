local ADDON, ns = ...

local DB, L, Presets = ns.DB, ns.L, ns.Presets

local type = type

-- Density: how much of the interface is on screen. Three ready-made sets of settings: every density writes the same list
-- of paths, so it gives the same state whatever was set before.
--   Presets.DENSITIES          the list { key, title, desc } in the order of the picker
--   Presets.DensityValues(key) the list { path, value } of a density
--   Presets.ApplyDensity(key)  writes the set (DB.Set per path; the modules apply protected changes after combat) and moves
--                              the layouts on a template of version 2 to the density (after combat when in combat)
--   Presets.DensityOf()        the key of the density whose values all hold in the profile right now, else nil ("own")
-- "extended" is the default of every path, so a profile nobody changed reads as "extended" and existing players see
-- no change. Not part of the set: module switches and everything that needs a reload; the density only shows or
-- hides elements that exist. The reading uses DB.Base: an adjustment of a role or situation does not change it.

local BARS = 8

-- The paths of the set, in a fixed order.
local PATHS = {}
for n = 1, BARS do
    PATHS[#PATHS + 1] = "modules.actionbars.bar" .. n .. ".enabled"
end
for n = 1, BARS do
    PATHS[#PATHS + 1] = "modules.actionbars.bar" .. n .. ".showEmpty"
end
for _, path in ipairs({
    "modules.cooldowns.groups.1.enabled", "modules.cooldowns.groups.1.visibility",
    "modules.cooldowns.groups.2.enabled",
    "modules.cooldowns.procs.visibility", "modules.classbar.visibility",
    "modules.unitframes.targettarget.enabled", "modules.unitframes.focustarget.enabled",
    "modules.databars.xp.enabled", "modules.databars.rep.enabled",
    "modules.actionbars.micromenu.visibility", "modules.actionbars.bagbar.visibility",
}) do
    PATHS[#PATHS + 1] = path
end

-- What a density sets away from the default. "extended" sets nothing: its values are the defaults.
local function bars(count)
    local out = {}
    for n = 1, BARS do
        out["modules.actionbars.bar" .. n .. ".enabled"] = n <= count
        out["modules.actionbars.bar" .. n .. ".showEmpty"] = false
    end
    return out
end

local function merge(base, over)
    for k, v in pairs(over) do
        base[k] = v
    end
    return base
end

local CHANGES = {
    compact = merge(bars(1), {
        ["modules.cooldowns.groups.1.enabled"] = true, ["modules.cooldowns.groups.1.visibility"] = "combat",
        ["modules.cooldowns.groups.2.enabled"] = false,
        ["modules.cooldowns.procs.visibility"] = "combat", ["modules.classbar.visibility"] = "combat",
        ["modules.unitframes.targettarget.enabled"] = false, ["modules.unitframes.focustarget.enabled"] = false,
        ["modules.databars.xp.enabled"] = false, ["modules.databars.rep.enabled"] = false,
        ["modules.actionbars.micromenu.visibility"] = "mouseover", ["modules.actionbars.bagbar.visibility"] = "mouseover",
    }),
    standard = merge(bars(2), {
        ["modules.cooldowns.groups.1.enabled"] = true, ["modules.cooldowns.groups.1.visibility"] = "always",
        ["modules.cooldowns.groups.2.enabled"] = false,
        ["modules.cooldowns.procs.visibility"] = "always", ["modules.classbar.visibility"] = "always",
        ["modules.unitframes.targettarget.enabled"] = true, ["modules.unitframes.focustarget.enabled"] = false,
        ["modules.databars.xp.enabled"] = true, ["modules.databars.rep.enabled"] = false,
        ["modules.actionbars.micromenu.visibility"] = "always", ["modules.actionbars.bagbar.visibility"] = "always",
    }),
    extended = {},
}

Presets.DENSITIES = {
    { key = "compact", title = L("Kompakt", "Compact"),
        desc = L("Kompakt zeigt eine Aktionsleiste und eine Cooldown-Gruppe, Klassenleiste und Hinweise nur im Kampf.",
            "Compact shows one action bar and one cooldown group, class bar and alerts in combat only.") },
    { key = "standard", title = L("Standard", "Standard"),
        desc = L("Standard zeigt Spieler, Ziel, Klassenleiste, eine Cooldown-Gruppe und zwei Aktionsleisten.",
            "Standard shows player, target, class bar, one cooldown group and two action bars.") },
    { key = "extended", title = L("Erweitert", "Extended"),
        desc = L("Erweitert zeigt alles, was ZENIAL UI mitbringt: fünf Aktionsleisten, zwei Cooldown-Gruppen, Fokusziel und Ruf.",
            "Extended shows everything ZENIAL UI offers: five action bars, two cooldown groups, focus target and reputation.") },
}

local function defaultOf(path)
    return DB.util.defaultAt(DB.util.split(path))
end

function Presets.DensityValues(key)
    local changes = CHANGES[key]
    if not changes then
        return nil
    end
    local out = {}
    for i = 1, #PATHS do
        local path = PATHS[i]
        local value = changes[path]
        if value == nil then
            value = defaultOf(path)
        end
        out[i] = { path, value }
    end
    return out
end

-- The layouts of the active profile that stand on a template of version 2 (a four-part base) move to the template of
-- the same style, situation and role in the new density. Their own deviations stay (Layout.SetBase drops only those
-- that now equal the new template). Layouts on a template of version 1 (three-part base) are not touched.
local function switchLayouts(key)
    local layouts = DB.profile and DB.profile.layouts
    if type(layouts) ~= "table" or not ns.Layout then
        return
    end
    local todo = {}
    for name, layout in pairs(layouts) do
        local style, situation, role, density = Presets.Parse(type(layout) == "table" and layout.base or nil)
        if density and density ~= key then
            todo[#todo + 1] = { name, Presets.Key(style, situation, role, key) }
        end
    end
    if #todo == 0 then
        return
    end
    table.sort(todo, function(a, b)
        return a[1] < b[1]
    end)
    local Layout = ns.Layout
    Layout.suspended = Layout.suspended + 1
    -- the counter is lowered even when SetBase fails; the error is thrown again afterwards
    local ok, err = pcall(function()
        for i = 1, #todo do
            Layout.SetBase(todo[i][1], todo[i][2])
        end
    end)
    Layout.suspended = Layout.suspended - 1
    if not ok then
        error(err, 0)
    end
    Layout.Reevaluate()
end

-- Writes the set. Every path is written on its own; a value equal to the default removes the saved override. The
-- layouts on a template of version 2 follow the density; in combat that waits for its end, like the other layout switches.
function Presets.ApplyDensity(key)
    local values = Presets.DensityValues(key)
    if not values or not DB.profile then
        return false
    end
    for i = 1, #values do
        DB.Set(values[i][1], values[i][2])
    end
    ns.E.AfterCombat("zui_density_layouts", function()
        switchLayouts(key)
    end)
    return true
end

function Presets.DensityOf()
    if not DB.profile then
        return nil
    end
    for d = 1, #Presets.DENSITIES do
        local key = Presets.DENSITIES[d].key
        local values = Presets.DensityValues(key)
        local all = true
        for i = 1, #values do
            if DB.Base(values[i][1]) ~= values[i][2] then
                all = false
                break
            end
        end
        if all then
            return key
        end
    end
    return nil
end
