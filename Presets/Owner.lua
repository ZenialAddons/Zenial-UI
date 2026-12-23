local ADDON, ns = ...

local Presets, DB, L = ns.Presets, ns.DB, ns.L

-- "KennoBes Einstellungen": the settings of the owner as START VALUES of a setup (#33). The assistant offers them at the start
-- (WizardSteps.lua, the first step); Presets.OwnerStart takes the module switches and the design into the pending choice, where
-- every later deliberate change of the player wins (choice.picked). Presets.Plan(choice) with owner = true plans the other
-- values below in a fixed order (Apply.lua): the template, then these values, then what the player chose (density, module
-- switches, design, Smart Layout); nothing of it is written before "Fertig". The density owns its paths: an owner value on
-- one of them is left out. The layouts, auto and smart stay as they are; a choice without owner = true never writes them.
-- The design is only a start value (Presets.OWNER_DESIGN, "Modern"), the player may pick any other.
-- Not part of it: class spells (cooldowns, notifications, procs, action spells), minimap, chat font, positions, the
-- performance level, cast bars and data bars, Smart Layout.

-- Settings of the profile: { path, value }, written through DB.Set.
Presets.OWNER_SETTINGS = {
    -- look
    { "theme.fontFace", "russo" },
    { "theme.barStyle", "animated" },
    { "theme.portrait", "model" },
    { "theme.portraitShape", "square" },
    { "theme.portraitRing", "class" },
    { "theme.bgAlpha", 0.86 },
    { "general.animLevel", 3 },
    -- player
    { "modules.unitframes.player.power.text", "current-percent" },
    { "modules.unitframes.player.power.fiveSecond", true },
    { "modules.unitframes.player.powerHeight", 9 },
    { "modules.unitframes.player.lowHealth.threshold", 0.25 },
    -- target
    { "modules.unitframes.target.powerHeight", 4 },
    { "modules.auras.targetBuffs.position", "below" },
    { "modules.unitframes.targettarget.health.text", "none" },
    { "modules.auras.target.ownSize", 30 },
    { "modules.auras.buffs.dispelBorder", true },
    { "modules.auras.pvpEmphasis", true },
    -- party
    { "modules.groupframes.party.width", 199 },
    { "modules.groupframes.party.height", 78 },
    { "modules.groupframes.party.text", "name-percent" },
    { "modules.groupframes.party.power.mode", "all" },
    { "modules.groupframes.party.power.height", 5 },
    { "modules.groupframes.party.memberTarget.enabled", true },
    { "modules.groupframes.party.memberCast.enabled", true },
    { "modules.groupframes.party.actions.enabled", true },
    { "modules.groupframes.party.spacing", 0 },
    { "modules.groupframes.party.range.alpha", 0.35 },
    { "modules.groupframes.party.ownBuffs.enabled", false },
    -- raid
    { "modules.groupframes.raid.power.mode", "all" },
    { "modules.groupframes.raid.text", "name-percent" },
    { "modules.groupframes.raid.sizes.large.width", 62 },
    { "modules.groupframes.raid.sizes.large.height", 26 },
    { "modules.groupframes.raid.sizes.medium.width", 70 },
    { "modules.groupframes.raid.sizes.medium.height", 32 },
    { "modules.groupframes.raid.sizes.small.width", 78 },
    { "modules.groupframes.raid.sizes.small.height", 36 },
    -- nameplates (the design book follows below)
    { "modules.nameplates.width", 108 },
    { "modules.nameplates.height", 16 },
    -- modules and bars
    { "modules.bags.enabled", true },
    { "modules.lootroll.enabled", true },
    { "modules.lootroll.scale", 0.8 },
    { "modules.threat.enabled", true },
    { "modules.swingtimer.enabled", true },
    { "modules.damagetext.enabled", true },
    { "modules.damagetext.texts.enabled", false },
    { "modules.damagetext.evDodge", false },
    { "modules.damagetext.evReduction", false },
    { "modules.damagetext.selfShow", false },
    { "modules.damagetext.worldFont", "russo" },
    { "modules.damagetext.worldGravity", -0.5 },
    { "modules.procfx.enabled", true },
    { "modules.procfx.cards.enabled", true },
    { "modules.killstreak.enabled", true },
    { "modules.killstreak.targets", "players" },
    { "modules.radial.enabled", true },
    { "modules.damagemeter.enabled", true },
    { "modules.dotbars.enabled", true },
    { "modules.dots.refresh", true },
    { "modules.skins.character", true },
    { "modules.skins.social", true },
    { "modules.skins.spells", true },
    { "modules.skins.professions", true },
    { "modules.skins.trade", true },
    { "modules.skins.misc", true },
    { "modules.skins.micromenuButtons", true },
    { "modules.skins.bagbarButtons", true },
    { "modules.skins.trackerColors", true },
    { "modules.skins.trackerHeader", false },
    { "modules.actionbars.bar1.showEmpty", false },
    { "modules.actionbars.bar2.showEmpty", false },
    { "modules.actionbars.bar3.showEmpty", false },
    { "modules.actionbars.bar4.showEmpty", false },
    { "modules.actionbars.bar5.showEmpty", false },
    { "modules.tooltip.anchor", "cursor" },
    { "modules.tooltip.hideInCombat", true },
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

-- The nameplate design the owner's plates are drawn with: his edit of the Modern template and the fallback that names it
-- (the second design of his book and its other entries are not used by any plate and stay out). It holds no class- or
-- character-specific content (no spell ids, no names). Written as one value of the open path, so the design book validates it.
Presets.OWNER_BOOK_PATH = "modules.nameplates.designBook"
Presets.OWNER_BOOK = {
    schemaVersion = 3,
    fallback = "tpl.modern",
    templateEdits = {
        ["tpl.modern"] = {
            id = "tpl.modern",
            name = "Modern",
            revision = 129,
            schemaVersion = 2,
            widgets = {
                {
                    bounds = {
                        hit = "xy",
                    },
                    height = 20,
                    id = "health",
                    kind = "health",
                    options = {
                        mouse = true,
                        range = true,
                        target = true,
                        targetArrows = "both",
                        textFormat = "both",
                    },
                    relativePoint = "BOTTOMLEFT",
                    width = 131,
                },
                {
                    id = "name",
                    kind = "name",
                    options = {
                        font = "tiny",
                        rankIcon = false,
                    },
                    placement = {
                        mode = "fixed",
                    },
                    relativePoint = "BOTTOMLEFT",
                    width = 109,
                    x = 22,
                    y = 20,
                },
                {
                    id = "castbar",
                    kind = "castbar",
                    placement = {
                        align = "center",
                        mode = "zone",
                        zone = "below",
                    },
                    priority = 30,
                    width = 131,
                },
                {
                    id = "auras",
                    kind = "auras",
                    options = {
                        perRow = 7,
                        rowWidth = 131,
                        size = 16,
                        steal = false,
                    },
                    placement = {
                        mode = "fixed",
                    },
                    priority = 20,
                    relativePoint = "BOTTOMLEFT",
                    width = 130,
                    y = 32,
                },
                {
                    id = "crowdControl",
                    kind = "crowdControl",
                    placement = {
                        mode = "fixed",
                    },
                    priority = 10,
                    relativePoint = "BOTTOMLEFT",
                    x = -47.465,
                    y = -8,
                },
                {
                    height = 20,
                    id = "raidMarker",
                    kind = "raidMarker",
                    placement = {
                        mode = "fixed",
                    },
                    priority = 40,
                    relativePoint = "BOTTOMLEFT",
                    width = 20,
                    x = 145.091,
                    y = -1.5,
                },
                {
                    id = "questMark",
                    kind = "questMark",
                    relativePoint = "BOTTOMLEFT",
                    x = 127,
                    y = 20,
                },
                {
                    id = "powerBar",
                    kind = "powerBar",
                    placement = {
                        align = "center",
                        mode = "zone",
                        zone = "below",
                    },
                    priority = 10,
                    width = 131,
                },
                {
                    id = "level",
                    kind = "level",
                    relativePoint = "BOTTOMLEFT",
                    y = 20,
                },
                {
                    height = 15,
                    id = "comboPoints",
                    kind = "comboPoints",
                    options = {
                        energy = true,
                        style = "segments",
                    },
                    priority = 20,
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
    },
}

-- The design the owner plays, as the start value of the choice (VisualDesigns.lua).
Presets.OWNER_DESIGN = "v1.modern"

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
-- player picked on purpose (`choice.picked.visualDesign`, `choice.picked.modules[id]`): the design and every module switch of
-- the owner values that the player did not pick follow, off they return to `base` (the values of the suggestion:
-- { visualDesign, visualDesignKeep, modules }). `choice.modules` is replaced by a copy (a caller may compare against the old
-- table). Returns the choice.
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
