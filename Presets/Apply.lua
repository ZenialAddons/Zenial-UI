local ADDON, ns = ...

-- Applying a setup: Presets.Suggest() prefills a choice from the detected situation, Presets.Apply(choice) writes it.
-- Apply only writes settings and layouts through DB.Set and the layout operations; whatever is protected is handled
-- by the modules after the combat. It never deletes or overwrites a layout or a profile.

local Presets, DB, L = ns.Presets, ns.DB, ns.L

local HUD_ASPECTS = { ["16:9"] = true, ["21:9"] = true, full = true }
local PERF = { performance = true, balanced = true, visual = true }
local MODES = { solo = true, party = true, raid = true, pvp = true }

-- Role settings, one table per role (paths below `modules.`; only keys that exist in the defaults are written).
-- The group frames get the sizes and texts of GroupFrames.ApplyRoleStyle(role) on top.
Presets.ROLE_SETTINGS = {
    TANK = {
        { "modules.unitframes.player.health.text", "current-percent" }, -- large own health with the percentage
        { "modules.unitframes.player.threat", true },
        { "modules.unitframes.target.threat", true },
        { "modules.unitframes.targettarget.enabled", true },            -- target of target always shown
        { "modules.nameplates.threat.enabled", true },
        { "modules.nameplates.threat.role", "TANK" },                   -- enemy plates coloured by aggro
        { "modules.cooldowns.groups.1.enabled", true },                 -- the defensive group
        { "modules.groupframes.party.orientation", "vertical" },        -- the party frames as a column at the left
    },
    HEALER = {
        { "modules.unitframes.target.health.text", "deficit" },        -- missing health instead of the percentage
        { "modules.unitframes.player.power.enabled", true },           -- mana stays prominent
        { "modules.unitframes.player.power.text", "current-percent" },
        { "modules.nameplates.threat.role", "auto" },
        { "modules.auras.debuffs.dispelBorder", true },
        { "modules.groupframes.party.orientation", "horizontal" },     -- the party frames as a row above the bars
    },
    DAMAGER = {
        { "modules.unitframes.target.health.text", "current-percent" },
        { "modules.auras.target.ownFirst", true },                      -- own debuffs on the target first and large
        { "modules.classbar.hideOutOfCombat", false },                  -- the class resource stays central
        { "modules.cooldowns.procs.enabled", true },
        { "modules.nameplates.threat.role", "auto" },
        { "modules.groupframes.party.orientation", "vertical" },        -- the party frames as a column at the left
    },
}

-- Switches of the class bar and the data bars that belong to a class (set to on; every module shows a component
-- only for the class it applies to).
Presets.CLASS_SETTINGS = {
    ROGUE = { { "modules.classbar.combo.enabled", true } },
    DRUID = { { "modules.classbar.combo.enabled", true }, { "modules.classbar.mana.enabled", true } },
    SHAMAN = { { "modules.classbar.totems.enabled", true }, { "modules.classbar.mana.enabled", true } },
    HUNTER = { { "modules.classbar.happiness.enabled", true }, { "modules.databars.pet.enabled", true } },
    WARLOCK = { { "modules.classbar.shards.enabled", true } },
    PALADIN = { { "modules.classbar.mana.enabled", true } },
    PRIEST = { { "modules.classbar.mana.enabled", true } },
    MAGE = { { "modules.classbar.mana.enabled", true } },
}

-- The PvP emphasis switches (style tactical or mode pvp).
Presets.PVP_SETTINGS = {
    { "modules.castbars.emphasizeEnemy", true },
    { "modules.auras.pvpEmphasis", true },
    { "modules.nameplates.pvpAuras", true },
}

-- The cautious start: these modules stay with the Blizzard interface until they are switched on at the dashboard.
-- Only modules that are registered count.
Presets.CAUTIOUS_OFF = { "actionbars", "groupframes", "nameplates", "auras" }

-- The registered modules of CAUTIOUS_OFF, in that order.
function Presets.CautiousModules()
    local out = {}
    for _, id in ipairs(Presets.CAUTIOUS_OFF) do
        if ns.Modules.Get(id) then
            out[#out + 1] = id
        end
    end
    return out
end

local function layoutNames()
    return { solo = L("Solo", "Solo"), party = L("Gruppe", "Party"), raid = L("Raid", "Raid"), pvp = L("PvP", "PvP") }
end
Presets.LayoutNames = layoutNames

-- True while the addon is a pre-release (the version contains "alpha" or "beta").
local function isPreRelease()
    local version = string.lower(tostring(ns.version or ""))
    return string.find(version, "alpha", 1, true) ~= nil or string.find(version, "beta", 1, true) ~= nil
end

-- The choice from the detected role, class, situation and screen.
function Presets.Suggest()
    local S, P = ns.Situation, ns.Pixel
    local state = P and P.state or {}
    local pw, ph = state.physicalW or 1920, state.physicalH or 1080
    local choice = { style = "modern", role = S.role or "DAMAGER", class = S.class, mode = S.current or "solo",
        sizeStep = ph < 1080 and 1 or 2, hudAspect = "16:9", perfProfile = "balanced", autoSwitch = true,
        target = "current", cautious = isPreRelease(), detectedRole = S.role or "DAMAGER", width = pw, height = ph }
    -- never propose a size at which one of the four layouts is not valid
    local step = choice.sizeStep
    while step > 1 and not Presets.CheckChoice(choice, step) do
        step = step - 1
    end
    choice.sizeStep = step
    return choice
end

-- True when the four layouts of the style and role are valid at the screen for the size step (default: the choice's).
function Presets.CheckChoice(choice, step)
    local pw, ph = choice.width or 1920, choice.height or 1080
    for _, situation in ipairs(Presets.SITUATIONS) do
        local key = choice.style .. ":" .. situation .. ":" .. choice.role
        if not Presets.Check(key, pw, ph, choice.hudAspect or "16:9", step or choice.sizeStep or 2) then
            return false
        end
    end
    return true
end

local function validate(c)
    if type(c) ~= "table" then
        return false, "choice"
    end
    if not Presets.isStyle[c.style] then
        return false, "style"
    elseif not Presets.isRole[c.role] then
        return false, "role"
    elseif not MODES[c.mode] then
        return false, "mode"
    elseif type(c.sizeStep) ~= "number" or c.sizeStep < 1 or c.sizeStep > 4 then
        return false, "sizeStep"
    elseif not HUD_ASPECTS[c.hudAspect] then
        return false, "hudAspect"
    elseif not PERF[c.perfProfile] then
        return false, "perfProfile"
    end
    return true
end

local function write(report, path, value)
    if DB.Get(path) == nil then
        report.skipped[#report.skipped + 1] = path
        return false
    end
    if DB.Set(path, value) then
        report.set[#report.set + 1] = path
        return true
    end
    report.skipped[#report.skipped + 1] = path
    return false
end

local function writeList(report, list)
    for i = 1, #list do
        write(report, list[i][1], list[i][2])
    end
end

-- A free or reusable name: the plain name, else "<name> 2", "<name> 3" ... Returns the name and whether the layout
-- already exists untouched (same base, no overrides) and is reused.
local function pickName(layouts, name, base)
    local candidate, n = name, 1
    while true do
        local layout = layouts[candidate]
        if not layout then
            return candidate, false
        end
        if layout.base == base and next(layout.items) == nil then
            return candidate, true
        end
        n = n + 1
        candidate = name .. " " .. n
    end
end

local function applyLayouts(report, c)
    local names = layoutNames()
    local layouts = DB.profile.layouts
    report.layouts = {}
    for _, situation in ipairs(Presets.SITUATIONS) do
        local base = c.style .. ":" .. situation .. ":" .. c.role
        local name, reuse = pickName(layouts, names[situation], base)
        if not reuse then
            local ok = ns.Layout.Create(name, base)
            if not ok then
                report.ok, report.error = false, "layout:" .. name
                return false
            end
            layouts = DB.profile.layouts
        end
        report.layouts[situation] = { name = name, base = base, created = not reuse }
        write(report, "auto." .. situation, name)
    end
    write(report, "auto.enabled", c.autoSwitch == true)
    local active = report.layouts[c.mode].name
    ns.Layout.Activate(active)
    report.activeLayout = active
    return true
end

-- The name a new profile gets: the style title, numbered when taken ("ZENIAL Modern 2").
function Presets.NewProfileName(style)
    local title = ns.Themes.presets[style].title
    local name, n = title, 1
    local taken = {}
    for _, existing in ipairs(DB.Profiles()) do
        taken[existing] = true
    end
    while taken[name] do
        n = n + 1
        name = title .. " " .. n
    end
    return name
end

-- Creates a profile named after the style and switches the character to it.
local function newProfile(report, c)
    local name = Presets.NewProfileName(c.style)
    if not DB.NewProfile(name) or not DB.SetProfile(name) then
        return false
    end
    report.newProfile = name
    return true
end

-- The enabled flags of the registered modules: the modules of CAUTIOUS_OFF off when `cautious`, every other one (and
-- all of them without cautious) at its default. Only the flags are written; running modules are left to the caller.
-- Returns the ids that stay off, in the order of CAUTIOUS_OFF.
local function applyModules(report, cautious)
    local isOff = {}
    local off = cautious and Presets.CautiousModules() or {}
    for _, id in ipairs(off) do
        isOff[id] = true
    end
    for _, m in ipairs(ns.Modules.List()) do
        write(report, "modules." .. m.id .. ".enabled", not isOff[m.id] and m.default)
    end
    return off
end

-- Applies a choice. Returns a report: { ok, error, profile, newProfile, layouts = { [situation] = { name, base,
-- created } }, activeLayout, set = { paths }, skipped = { paths }, rolePinned, modulesOff = { module ids left off } }.
-- `choice.cautious` (boolean) also sets the enabled flags of the modules; without it they are not touched.
function Presets.Apply(choice)
    local report = { ok = true, set = {}, skipped = {} }
    local valid, why = validate(choice)
    if not valid then
        report.ok, report.error = false, why
        return report
    end
    if choice.target == "newProfile" and not newProfile(report, choice) then
        report.ok, report.error = false, "profile"
        return report
    end
    report.profile = DB.profileName

    ns.Themes.Apply(choice.style)
    report.theme = choice.style
    write(report, "general.sizeStep", choice.sizeStep)
    write(report, "general.hudAspect", choice.hudAspect)
    write(report, "general.perfProfile", choice.perfProfile)

    if not applyLayouts(report, choice) then
        return report
    end

    local GF = ns.GroupFrames
    if GF and GF.ApplyRoleStyle then
        report.groupStyle = GF.ApplyRoleStyle(choice.role) == true
    end
    writeList(report, Presets.ROLE_SETTINGS[choice.role])
    writeList(report, Presets.CLASS_SETTINGS[choice.class or ns.Situation.class] or {})
    if choice.style == "tactical" or choice.mode == "pvp" then
        writeList(report, Presets.PVP_SETTINGS)
    end
    report.modulesOff = {}
    if type(choice.cautious) == "boolean" then
        report.modulesOff = applyModules(report, choice.cautious)
    end
    -- the pinned role is stored only when the player chose another role than the detected one
    if choice.role ~= (choice.detectedRole or ns.Situation.role) then
        report.rolePinned = ns.Situation.SetRole(choice.role) == true
    end
    return report
end
