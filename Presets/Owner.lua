local ADDON, ns = ...

local Presets, DB, L = ns.Presets, ns.DB, ns.L

-- "KennoBes Einstellungen": the settings of the owner as START VALUES of a setup (#33). The assistant offers them behind
-- "Anpassen" (WizardSteps.lua, the step of the arrangement); Presets.OwnerStart takes the design (Presets.OWNER_DESIGN,
-- "Signature"), the density (Presets.OWNER_DENSITY, "Erweitert"), Smart Layout (on, with the right bars and the micro menu
-- block) and the module switches into the pending choice, where every later deliberate change of the player wins
-- (choice.picked). Presets.Plan(choice) with owner = true plans the other values below in a fixed order (Apply.lua): the
-- template, then these values, then what the player chose (density, module switches, design, Smart Layout); nothing of it
-- is written before "Fertig". The density owns its paths: an owner value on one of them is left out when the density was
-- picked. The smart.* values of the list follow Smart Layout: switched off in the assistant, they are left out. The layouts
-- and auto stay as they are; a choice without owner = true never writes any of it.
-- Not part of it: positions and every size the layout editor sets (cast bars, unit frames, swing timer, DoT bars, tank and
-- threat panels, data bars), class spells (cooldowns, notifications, proc effects, quick spells) and the single reminders, the
-- chat font size, the buttons the minimap keeps, HUD width and the performance level, character data.

-- Settings of the profile: { path, value }, written through DB.Set.
Presets.OWNER_SETTINGS = {
    -- look
    { "theme.fontFace", "russo" },
    { "theme.portrait", "model" },
    { "theme.frameStyle", "blade" },
    { "general.animLevel", 3 },
    -- player, auras
    { "modules.unitframes.player.power.fiveSecond", true },
    { "modules.auras.pvpEmphasis", true },
    -- party
    { "modules.groupframes.party.width", 148 },
    { "modules.groupframes.party.height", 50 },
    { "modules.groupframes.party.power.mode", "healers" },
    { "modules.groupframes.party.ownBuffs.enabled", false },
    { "modules.groupframes.party.actions.enabled", true },
    { "modules.groupframes.party.memberCast.enabled", true },
    { "modules.groupframes.party.memberTarget.enabled", true },
    -- raid
    { "modules.groupframes.raid.power.mode", "healers" },
    { "modules.groupframes.raid.range.alpha", 0.6 },
    { "modules.groupframes.raid.sizes.large.width", 62 },
    { "modules.groupframes.raid.sizes.large.height", 26 },
    { "modules.groupframes.raid.sizes.medium.width", 70 },
    { "modules.groupframes.raid.sizes.medium.height", 32 },
    { "modules.groupframes.raid.sizes.small.width", 78 },
    { "modules.groupframes.raid.sizes.small.height", 36 },
    -- nameplates (the design book follows below)
    { "modules.nameplates.friendly.style", "bar" },
    { "modules.nameplates.friendly.instance", "name" },
    { "modules.nameplates.playerBorder", true },
    -- notifications, reminders
    { "notify.intensity", 3 },
    { "notify.fixClick", true },
    { "modules.reminders.mounted", true },
    -- modules
    { "modules.bags.enabled", true },
    { "modules.lootroll.enabled", true },
    { "modules.threat.enabled", true },
    { "modules.tank.enabled", true },
    { "modules.swingtimer.enabled", true },
    { "modules.damagetext.enabled", true },
    { "modules.damagetext.evDodge", false },
    { "modules.damagetext.evReduction", false },
    { "modules.damagetext.selfShow", false },
    { "modules.damagetext.worldGravity", -0.5 },
    { "modules.procfx.enabled", true },
    { "modules.procfx.cards.enabled", true },
    { "modules.procfx.cards.anim", "slam" },
    { "modules.procfx.cards.sources.spell", true },
    { "modules.killstreak.enabled", true },
    { "modules.killstreak.targets", "players" },
    { "modules.radial.enabled", true },
    { "modules.damagemeter.enabled", true },
    { "modules.dotbars.enabled", true },
    { "modules.skins.character", true },
    { "modules.skins.micromenuButtons", true },
    { "modules.skins.bagbarButtons", true },
    { "modules.skins.trackerColors", true },
    { "modules.tooltip.anchor", "cursor" },
    { "modules.tooltip.hideInCombat", true },
    { "modules.chat.hideButtons", true },
    { "modules.minimap.hideDial", true },
    { "modules.minimap.collectButtons", true },
    -- Smart Layout (left out when Smart Layout is switched off in the assistant)
    { "smart.density", "compact" },
    { "smart.meterBottom", true },
    { "smart.barsStacked", true },
}

-- The healer adjustments (Core/Adjust.lua, lane "roles"): { path, value }, written through DB.Adjust.Set("roles", "HEALER", ...).
-- An entry with `variant = true` needs the places of the healer variant of the template (the party as a row): it is written
-- only together with a healer exception on that variant (Presets.MakeException writes the same value then), never into the
-- shared default, where the party is a column.
Presets.OWNER_HEALER = {
    { "modules.groupframes.party.height", 52 },
    { "modules.groupframes.party.width", 170 },
    { "modules.groupframes.party.growth", "RIGHT", variant = true },
    { "modules.groupframes.party.ownBuffs.enabled", true },
    { "modules.groupframes.party.power.mode", "healers" },
    { "modules.groupframes.party.range.alpha", 0.3 },
    { "modules.groupframes.party.text", "name-deficit" },
    { "modules.groupframes.raid.ownBuffs.enabled", true },
    { "modules.groupframes.raid.power.mode", "healers" },
    { "modules.groupframes.raid.range.alpha", 0.3 },
    { "modules.groupframes.raid.text", "name-deficit" },
    { "modules.groupframes.raid.sizes.large.width", 72 },
    { "modules.groupframes.raid.sizes.large.height", 34 },
    { "modules.groupframes.raid.sizes.medium.width", 84 },
    { "modules.groupframes.raid.sizes.medium.height", 42 },
    { "modules.groupframes.raid.sizes.small.width", 92 },
    { "modules.groupframes.raid.sizes.small.height", 46 },
    { "modules.unitframes.player.power.text", "current-percent" },
    { "modules.unitframes.target.health.text", "deficit" },
}

-- The nameplate design book of the owner, as saved: his edits of the templates Blade, Double cut and Modern, and the fallback
-- "tpl.blade" (NP.StandardDesign), so the plates are drawn with the edit of Blade. The names of the templates are the ones of
-- Templates.lua in the language of the client. It
-- holds no class- or character-specific content (no spell ids, no names). Written as one value of the open path, so the
-- design book validates it.
Presets.OWNER_BOOK_PATH = "modules.nameplates.designBook"
Presets.OWNER_BOOK = {
    fallback = "tpl.blade",
    schemaVersion = 4,
    templateEdits = {
        ["tpl.blade"] = {
            id = "tpl.blade",
            name = L("Klinge", "Blade"),
            revision = 21,
            schemaVersion = 2,
            widgets = {
                {
                    bounds = {
                        hit = "xy",
                    },
                    height = 16,
                    id = "health",
                    kind = "health",
                    options = {
                        look = "global",
                        style = "blade",
                        target = true,
                        targetArrows = "both",
                        targetThickness = 2,
                        textJustify = "RIGHT",
                    },
                    placement = {
                        mode = "fixed",
                    },
                    point = "BOTTOMLEFT",
                    relativePoint = "BOTTOMLEFT",
                    relativeTo = "plate",
                    width = 130,
                    x = 0,
                    y = 0,
                },
                {
                    id = "name",
                    kind = "name",
                    options = {
                        justify = "LEFT",
                        rankIcon = false,
                    },
                    priority = 10,
                    width = 102,
                },
                {
                    height = 14,
                    id = "level",
                    kind = "level",
                    options = {
                        justify = "RIGHT",
                    },
                    placement = {
                        mode = "fixed",
                    },
                    point = "BOTTOMRIGHT",
                    relativePoint = "TOPRIGHT",
                    relativeTo = "health",
                    width = 28,
                    x = 0,
                    y = 2,
                },
                {
                    id = "castbar",
                    kind = "castbar",
                    options = {
                        shield = "icon",
                    },
                    placement = {
                        align = "start",
                        gap = 7,
                        mode = "zone",
                        offset = 0,
                        zone = "below",
                    },
                    width = 123,
                },
                {
                    id = "auras",
                    kind = "auras",
                    options = {
                        ownSize = 19,
                        perRow = 7,
                        purge = false,
                        rowWidth = 130,
                        size = 16,
                        steal = false,
                    },
                    placement = {
                        align = "start",
                        gap = 5,
                        mode = "zone",
                        offset = 0,
                        zone = "above",
                    },
                    priority = 20,
                    width = 130,
                },
                {
                    id = "crowdControl",
                    kind = "crowdControl",
                    priority = 10,
                },
                {
                    height = 20,
                    id = "raidMarker",
                    kind = "raidMarker",
                    placement = {
                        align = "center",
                        gap = 2,
                        mode = "zone",
                        offset = 0,
                        zone = "above",
                    },
                    priority = 40,
                    width = 20,
                },
                {
                    id = "questMark",
                    kind = "questMark",
                    placement = {
                        align = "center",
                        gap = 2,
                        mode = "zone",
                        offset = 0,
                        zone = "left",
                    },
                    priority = 20,
                },
                {
                    height = 10,
                    id = "comboPoints",
                    kind = "comboPoints",
                    options = {
                        others = true,
                    },
                    placement = {
                        align = "center",
                        gap = 2,
                        mode = "zone",
                        zone = "above",
                    },
                    priority = 30,
                    sized = true,
                    width = 131,
                },
            },
            zones = {
                above = {
                    start = 2,
                },
                below = {
                    start = 0,
                },
            },
        },
        ["tpl.double"] = {
            id = "tpl.double",
            name = L("Doppelschnitt", "Double cut"),
            revision = 2,
            schemaVersion = 2,
            widgets = {
                {
                    bounds = {
                        hit = "xy",
                    },
                    height = 16,
                    id = "health",
                    kind = "health",
                    options = {
                        look = "global",
                        style = "double",
                        target = true,
                        targetThickness = 2,
                        textJustify = "RIGHT",
                    },
                    placement = {
                        mode = "fixed",
                    },
                    point = "BOTTOMLEFT",
                    relativePoint = "BOTTOMLEFT",
                    relativeTo = "plate",
                    width = 130,
                    x = 0,
                    y = 0,
                },
                {
                    height = 14,
                    id = "name",
                    kind = "name",
                    options = {
                        rankIcon = false,
                    },
                    placement = {
                        align = "start",
                        gap = 0,
                        mode = "zone",
                        offset = 0,
                        zone = "above",
                    },
                    priority = 0,
                    width = 130,
                },
                {
                    bounds = {
                        visual = "x",
                    },
                    height = 16,
                    id = "level",
                    kind = "level",
                    options = {
                        justify = "RIGHT",
                    },
                    point = "BOTTOMRIGHT",
                    relativePoint = "BOTTOMLEFT",
                    relativeTo = "health",
                    width = 20,
                },
                {
                    height = 10,
                    id = "castbar",
                    kind = "castbar",
                    placement = {
                        align = "start",
                        gap = 3,
                        mode = "zone",
                        offset = 0,
                        zone = "below",
                    },
                    priority = 0,
                    width = 130,
                },
                {
                    id = "auras",
                    kind = "auras",
                    options = {
                        ownSize = 19,
                        perRow = 7,
                        purge = false,
                        rowWidth = 130,
                        size = 16,
                        steal = false,
                    },
                    placement = {
                        align = "start",
                        gap = 0,
                        mode = "zone",
                        offset = 0,
                        zone = "above",
                    },
                    priority = 20,
                    width = 130,
                },
                {
                    height = 32,
                    id = "crowdControl",
                    kind = "crowdControl",
                    placement = {
                        align = "center",
                        gap = 4,
                        mode = "zone",
                        offset = 0,
                        zone = "left",
                    },
                    priority = 10,
                    width = 32,
                },
                {
                    height = 20,
                    id = "raidMarker",
                    kind = "raidMarker",
                    placement = {
                        align = "center",
                        gap = 2,
                        mode = "zone",
                        offset = 0,
                        zone = "above",
                    },
                    priority = 40,
                    width = 20,
                },
                {
                    bounds = {
                        stack = "y",
                        visual = "xy",
                    },
                    height = 14,
                    id = "questMark",
                    kind = "questMark",
                    placement = {
                        align = "center",
                        gap = 2,
                        mode = "zone",
                        offset = 0,
                        zone = "left",
                    },
                    priority = 0,
                    width = 8,
                },
            },
            zones = {
                above = {
                    start = 2,
                },
                below = {
                    start = 0,
                },
                left = {
                    start = 38,
                },
            },
        },
        ["tpl.modern"] = {
            id = "tpl.modern",
            name = "Modern",
            revision = 53,
            schemaVersion = 2,
            widgets = {
                {
                    bounds = {
                        hit = "xy",
                    },
                    height = 16,
                    id = "health",
                    kind = "health",
                    options = {
                        look = "global",
                        target = true,
                    },
                    relativePoint = "BOTTOMLEFT",
                    width = 130,
                },
                {
                    id = "name",
                    kind = "name",
                    options = {
                        rankIcon = false,
                    },
                    placement = {
                        mode = "fixed",
                    },
                    priority = 10,
                    relativePoint = "BOTTOMLEFT",
                    width = 102,
                    y = 17,
                },
                {
                    id = "castbar",
                    kind = "castbar",
                    placement = {
                        align = "start",
                        gap = 3,
                        mode = "zone",
                        offset = 0,
                        zone = "below",
                    },
                    priority = 30,
                    width = 130,
                },
                {
                    id = "auras",
                    kind = "auras",
                    options = {
                        ownSize = 19,
                        perRow = 7,
                        purge = false,
                        rowWidth = 130,
                        size = 16,
                        steal = false,
                    },
                    placement = {
                        mode = "fixed",
                    },
                    priority = 20,
                    relativePoint = "BOTTOMLEFT",
                    width = 130,
                    y = 30,
                },
                {
                    height = 32,
                    id = "crowdControl",
                    kind = "crowdControl",
                    placement = {
                        align = "center",
                        gap = 4,
                        mode = "zone",
                        offset = 0,
                        zone = "left",
                    },
                    priority = 10,
                    width = 32,
                },
                {
                    height = 20,
                    id = "raidMarker",
                    kind = "raidMarker",
                    placement = {
                        mode = "fixed",
                    },
                    priority = 30,
                    relativePoint = "BOTTOMLEFT",
                    width = 20,
                    x = 55,
                    y = 70,
                },
                {
                    bounds = {
                        stack = "y",
                        visual = "xy",
                    },
                    height = 14,
                    id = "questMark",
                    kind = "questMark",
                    placement = {
                        align = "center",
                        gap = 2,
                        mode = "zone",
                        offset = 0,
                        zone = "left",
                    },
                    priority = 0,
                    width = 8,
                },
                {
                    height = 5,
                    id = "powerBar",
                    kind = "powerBar",
                    placement = {
                        align = "center",
                        mode = "zone",
                        zone = "below",
                    },
                    priority = 10,
                    width = 130,
                },
                {
                    height = 15,
                    id = "comboPoints",
                    kind = "comboPoints",
                    options = {
                        others = true,
                        spacing = 6,
                        style = "diamonds",
                    },
                    priority = 20,
                    sized = true,
                    width = 130,
                },
                {
                    id = "level",
                    kind = "level",
                    x = 102,
                },
            },
            zones = {
                above = {
                    start = 2,
                },
                below = {
                    start = 0,
                },
            },
        },
    },
}

-- The design the owner plays, as the start value of the choice (VisualDesigns.lua).
Presets.OWNER_DESIGN = "v1.signature"

-- The density the owner plays (Density.lua), as the start value of the choice.
Presets.OWNER_DENSITY = "extended"

-- Smart Layout of the owner, as the start value of the choice: on, with these members on (the side and the other members
-- stay those of the suggestion).
Presets.OWNER_SMART_MEMBERS = { bars = true, menuBlock = true }

local ROLES = { "TANK", "HEALER", "DAMAGER" }

-- The module id when `path` is the switch of a registered module ("modules.<id>.enabled"), else nil.
local function moduleSwitch(path)
    local id = string.match(path, "^modules%.([%w_]+)%.enabled$")
    if id and ns.Modules and ns.Modules.Get(id) then
        return id
    end
    return nil
end
Presets.OwnerModuleSwitch = moduleSwitch

-- The module switches of the owner values: { [module id] = boolean }.
function Presets.OwnerModules()
    local out = {}
    for i = 1, #Presets.OWNER_SETTINGS do
        local entry = Presets.OWNER_SETTINGS[i]
        local id = moduleSwitch(entry[1])
        if id then
            out[id] = entry[2]
        end
    end
    return out
end

-- Takes the start values of the owner into a pending choice (on) or gives them back (off), without touching what the
-- player picked on purpose (`choice.picked.visualDesign`, `.density`, `.smart`, `choice.picked.modules[id]`): the design, the
-- density, Smart Layout and every module switch of the owner values that the player did not pick follow, off they return to
-- `base` (the values of the suggestion: { visualDesign, visualDesignKeep, density, smart, modules }). `choice.modules` and
-- `choice.smart` are replaced by copies (a caller may compare against the old table, `base` may hold it). Returns the choice.
function Presets.OwnerStart(choice, on, base)
    if type(choice) ~= "table" then
        return choice
    end
    on = on == true
    base = base or {}
    local picked = type(choice.picked) == "table" and choice.picked or {}
    local pickedModules = type(picked.modules) == "table" and picked.modules or {}
    choice.owner = on or nil
    if not picked.visualDesign then
        if on then
            choice.visualDesign, choice.visualDesignKeep = Presets.OWNER_DESIGN, nil
        else
            choice.visualDesign, choice.visualDesignKeep = base.visualDesign, base.visualDesignKeep
        end
    end
    if not picked.density then
        if on then
            choice.density = Presets.OWNER_DENSITY
        elseif base.density ~= nil then
            choice.density = base.density
        end
    end
    if not picked.smart and not on and type(base.smart) ~= "table" then
        choice.smart = base.smart
    elseif not picked.smart then
        local from = type(base.smart) == "table" and base.smart or {}
        local smart = { enabled = from.enabled, side = from.side, members = {} }
        for key, value in pairs(type(from.members) == "table" and from.members or {}) do
            smart.members[key] = value
        end
        if on then
            smart.enabled = true
            for key, value in pairs(Presets.OWNER_SMART_MEMBERS) do
                smart.members[key] = value
            end
        end
        choice.smart = smart
    end
    local modules = {}
    for id, value in pairs(choice.modules or {}) do
        modules[id] = value
    end
    local baseModules = type(base.modules) == "table" and base.modules or {}
    for id, value in pairs(Presets.OwnerModules()) do
        if not pickedModules[id] then
            if on then
                modules[id] = value
            else
                modules[id] = baseModules[id]
            end
        end
    end
    choice.modules = modules
    return choice
end

-- Plans the owner values into a plan (Apply.lua, step "owner"): `p` is the planner of Presets.Plan with
--   p:set(path, value, group, tag)        a setting of the profile (unknown paths are noted as skipped)
--   p:adjust(role, path, value, group, tag) a role adjustment (nil removes it)
--   p:adjusted(role, path)                the planned adjustment of a role, nil without one
--   p.densityOwned[path], p.densityPicked a path the chosen density writes (left out here when the density was picked)
--   p.choiceModules[id]                   a module switch the choice decides (left out here: the player's choice wins)
--   p.variant.HEALER                      true when the plan gives the healer an exception on the healer variant
--   p:value("smart.enabled")              Smart Layout as planned: off, the smart.* owner values are left out
-- Leaves out and names in p.ownerDropped = { { path, why } } what another part of the plan decides.
function Presets.PlanOwner(p)
    p.ownerDropped = p.ownerDropped or {}
    local function drop(path, why)
        p.ownerDropped[#p.ownerDropped + 1] = { path = path, why = why }
    end
    -- the owner values are the ones of the profile: a role adjustment on the same path (the role styles planned a moment ago,
    -- an older one) would hide them for that role, so it goes; the healer values below are the only adjustments
    for i = 1, #Presets.OWNER_SETTINGS do
        local path = Presets.OWNER_SETTINGS[i][1]
        if DB.Adjust.Allowed(path) then
            for r = 1, #ROLES do
                if p:adjusted(ROLES[r], path) ~= nil then
                    p:adjust(ROLES[r], path, nil, "owner")
                end
            end
        end
    end
    for i = 1, #Presets.OWNER_HEALER do
        local path = Presets.OWNER_HEALER[i][1]
        for r = 1, #ROLES do
            if p:adjusted(ROLES[r], path) ~= nil then
                p:adjust(ROLES[r], path, nil, "owner")
            end
        end
    end
    for i = 1, #Presets.OWNER_SETTINGS do
        local entry = Presets.OWNER_SETTINGS[i]
        local path, id = entry[1], moduleSwitch(entry[1])
        if id and p.choiceModules[id] then
            drop(path, "choice")
        elseif string.sub(path, 1, 6) == "smart." and p:value("smart.enabled") == false then
            drop(path, "smart")
        elseif p.densityOwned[path] and p.densityPicked then
            drop(path, "density")
        else
            p:set(path, entry[2], "owner", "owner")
        end
    end
    p:set(Presets.OWNER_BOOK_PATH, DB.util.deepCopy(Presets.OWNER_BOOK), "owner", "owner")
    for i = 1, #Presets.OWNER_HEALER do
        local entry = Presets.OWNER_HEALER[i]
        if entry.variant and not (p.variant and p.variant.HEALER) then
            drop("adjust.roles.HEALER." .. entry[1], "variant")
        elseif DB.Adjust.Allowed(entry[1]) then
            p:adjust("HEALER", entry[1], entry[2], "owner", "ownerHealer")
        else
            drop("adjust.roles.HEALER." .. entry[1], "path")
        end
    end
end
