local ADDON, ns = ...

local Presets, DB, L = ns.Presets, ns.DB, ns.L

-- "KennoBes Einstellungen": the settings of the owner as one optional addition to the setup. The assistant offers them at
-- the start (WizardSteps.lua, the first step); a choice with owner = true gets them written on top of everything else it
-- writes (Apply.lua), into the target profile it already names. Only the values below are written; every other setting,
-- the layouts, auto and smart stay as they are, and a profile that does not choose them is never touched. The design is the
-- faction token of the selector (visualDesign = "faction", VisualDesigns.lua), which the choice carries in choice.visualDesign.
-- Not part of it: class spells (cooldowns, notifications, procs, action spells), minimap, chat font, positions, the
-- performance level, cast bars and data bars.

-- Settings of the profile: { path, value }, written through DB.Set.
Presets.OWNER_SETTINGS = {
    -- look
    { "theme.fontFace", "russo" },
    { "theme.barStyle", "animated" },
    { "theme.portrait", "face" },
    { "theme.portraitShape", "round" },
    { "theme.portraitRing", "class" },
    { "general.animLevel", 3 },
    -- player
    { "modules.unitframes.player.power.text", "current-percent" },
    { "modules.unitframes.player.power.fiveSecond", true },
    { "modules.unitframes.player.lowHealth.threshold", 0.25 },
    -- target
    { "modules.unitframes.target.powerHeight", 4 },
    { "modules.auras.targetBuffs.position", "below" },
    { "modules.auras.target.ownSize", 30 },
    { "modules.unitframes.targettarget.health.text", "none" },
    -- party
    { "modules.groupframes.party.width", 164 },
    { "modules.groupframes.party.height", 60 },
    { "modules.groupframes.party.text", "name-percent" },
    { "modules.groupframes.party.power.mode", "all" },
    { "modules.groupframes.party.power.height", 5 },
    { "modules.groupframes.party.memberTarget.enabled", true },
    { "modules.groupframes.party.memberCast.enabled", true },
    { "modules.groupframes.party.actions.enabled", true },
    -- raid
    { "modules.groupframes.raid.power.mode", "none" },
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
    { "modules.threat.enabled", true },
    { "modules.swingtimer.enabled", true },
    { "modules.damagetext.enabled", true },
    { "modules.damagetext.texts.enabled", true },
    { "modules.procfx.enabled", true },
    { "modules.procfx.cards.enabled", true },
    { "modules.killstreak.enabled", true },
    { "modules.radial.enabled", true },
    { "modules.skins.character", true },
    { "modules.skins.social", true },
    { "modules.skins.spells", true },
    { "modules.skins.professions", true },
    { "modules.skins.trade", true },
    { "modules.skins.misc", true },
    { "modules.skins.micromenuButtons", true },
    { "modules.skins.bagbarButtons", true },
    { "modules.actionbars.bar1.showEmpty", false },
    { "modules.actionbars.bar2.showEmpty", false },
    { "modules.actionbars.bar3.showEmpty", false },
    { "modules.actionbars.bar4.showEmpty", false },
    { "modules.actionbars.bar5.showEmpty", false },
    { "modules.tooltip.anchor", "cursor" },
    { "modules.tooltip.hideInCombat", true },
}

-- The healer adjustments (Core/Adjust.lua, lane "roles"): { path, value }, written through DB.Adjust.Set("roles", "HEALER", ...).
Presets.OWNER_HEALER = {
    { "modules.groupframes.party.height", 52 },
    { "modules.groupframes.party.width", 170 },
    { "modules.groupframes.party.orientation", "horizontal" },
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
            revision = 122,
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
                    y = 17,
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
                    x = -15.465,
                    y = 1.5,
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
                    y = 17,
                },
                {
                    height = 16,
                    id = "comboPoints",
                    kind = "comboPoints",
                    options = {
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

local ROLES = { "TANK", "HEALER", "DAMAGER" }

local function deepCopy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = deepCopy(v)
    end
    return out
end

-- Writes the values of the owner into the active profile.  is the report of Presets.Apply; every path that cannot be
-- written lands in report.skipped. An error is not caught here: Apply rolls everything back.
function Presets.ApplyOwner(report)
    -- the owner values are the ones of the profile: a role adjustment on the same path (the role styles the setup wrote a moment
    -- ago, an older one) would hide them for that role, so it goes; the healer values below are the only adjustments
    for i = 1, #Presets.OWNER_SETTINGS do
        local path = Presets.OWNER_SETTINGS[i][1]
        if DB.Adjust.Allowed(path) then
            for r = 1, #ROLES do
                DB.Adjust.Set("roles", ROLES[r], path, nil)
            end
        end
    end
    for i = 1, #Presets.OWNER_HEALER do
        for r = 1, #ROLES do
            DB.Adjust.Set("roles", ROLES[r], Presets.OWNER_HEALER[i][1], nil)
        end
    end
    for i = 1, #Presets.OWNER_SETTINGS do
        local entry = Presets.OWNER_SETTINGS[i]
        if DB.Get(entry[1]) ~= nil and DB.Set(entry[1], entry[2]) then
            report.set[#report.set + 1] = entry[1]
        else
            report.skipped[#report.skipped + 1] = entry[1]
        end
    end
    if DB.Set(Presets.OWNER_BOOK_PATH, deepCopy(Presets.OWNER_BOOK)) then
        report.set[#report.set + 1] = Presets.OWNER_BOOK_PATH
    else
        report.skipped[#report.skipped + 1] = Presets.OWNER_BOOK_PATH
    end
    report.owner = { healer = {} }
    for i = 1, #Presets.OWNER_HEALER do
        local entry = Presets.OWNER_HEALER[i]
        local done = DB.Base(entry[1]) ~= nil and DB.Adjust.Allowed(entry[1])
            and DB.Adjust.Set("roles", "HEALER", entry[1], entry[2])
        if done then
            report.owner.healer[#report.owner.healer + 1] = entry[1]
        else
            report.skipped[#report.skipped + 1] = "adjust.roles.HEALER." .. entry[1]
        end
    end
    return true
end
