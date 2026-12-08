local ADDON, ns = ...

-- Applying a setup: Presets.Suggest() prefills a choice from the detected situation, Presets.Apply(choice) writes it.
-- Apply only writes settings and layouts through DB.Set and the layout operations; whatever is protected is handled
-- by the modules after the combat. It never deletes or overwrites a layout or a profile of the player. Presets.Plan(choice)
-- is the one decision about a choice (what is created, what is overwritten, whether it fits); the summary of the wizard,
-- the block "this will be overwritten" and Apply all read it. Apply checks the plan before the first write and rolls
-- everything back (settings, layout mapping, profile choice, a profile it created) when a later step fails.

local Presets, DB, L = ns.Presets, ns.DB, ns.L

local HUD_ASPECTS = { ["16:9"] = true, ["21:9"] = true, full = true }
local PERF = { performance = true, balanced = true, visual = true }
local MODES = { solo = true, party = true, raid = true, pvp = true }

-- With a chosen density the density owns its paths: an entry of the role, class or PvP tables whose path is in the set of
-- the density is not written, unless it carries `keep = true` (the third field of the entry).
local function withoutDensityPaths(list, density)
    if not density then
        return list
    end
    local owned = {}
    for _, v in ipairs(Presets.DensityValues(density) or {}) do
        owned[v[1]] = true
    end
    local out = {}
    for i = 1, #list do
        if not owned[list[i][1]] or list[i].keep == true or list[i][3] == true then
            out[#out + 1] = list[i]
        end
    end
    return out
end

-- Role settings, one table per role (paths below `modules.`; only keys that exist in the defaults are written).
-- The group frames get the sizes and texts of GroupFrames.ApplyRoleStyle(role) on top. A class with several possible
-- roles gets the settings of every one of them as the adjustments of that role (Core/Adjust.lua), a class with one role
-- writes them as settings of the profile.
Presets.ROLE_SETTINGS = {
    TANK = {
        { "modules.unitframes.player.health.text", "current-percent" }, -- large own health with the percentage
        { "modules.unitframes.player.threat", true },
        { "modules.unitframes.target.threat", true },
        { "modules.unitframes.targettarget.enabled", true, keep = true }, -- target of target always shown, also with a density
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
        { "modules.classbar.visibility", "always" },                    -- the class resource stays central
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
    SHAMAN = { { "modules.classbar.totems.enabled", true } },
    HUNTER = { { "modules.classbar.happiness.enabled", true }, { "modules.databars.pet.enabled", true } },
    WARLOCK = { { "modules.classbar.shards.enabled", true } },
}

-- The PvP emphasis switches (style tactical or mode pvp).
Presets.PVP_SETTINGS = {
    { "modules.castbars.emphasizeEnemy", true },
    { "modules.auras.pvpEmphasis", true },
}

-- The members of Smart Layout the choice carries (the keys of smart.members in the defaults).
local function smartMembers()
    return DB.defaults.smart and DB.defaults.smart.members or {}
end

-- `choice.modules` and `choice.smart` as the assistant offers them: the module switches are those of the active profile
-- (an unset one is its default, so a first run keeps what the player chose); Smart Layout is on the right with its
-- default members on a first run and the state of the active profile later.
local function suggestModulesAndSmart(done)
    local modules = {}
    for _, m in ipairs(ns.Modules.List()) do
        -- the stored switch, also on a first run: a flag the player set apart from the default stays (the profile
        -- returns the default for an unset one)
        local value = DB.Get("modules." .. m.id .. ".enabled")
        if type(value) == "boolean" then
            modules[m.id] = value
        else
            modules[m.id] = m.default
        end
    end
    local members = {}
    for key, default in pairs(smartMembers()) do
        local value = nil
        if done then
            value = DB.Get("smart.members." .. key)
        end
        if type(value) == "boolean" then
            members[key] = value
        else
            members[key] = default
        end
    end
    local enabled, side = true, "right"
    if done then
        if type(DB.Get("smart.enabled")) == "boolean" then
            enabled = DB.Get("smart.enabled")
        end
        side = DB.Get("smart.side") == "free" and "free" or "right"
    end
    return modules, { enabled = enabled, side = side, members = members }
end

-- The roles that get layouts: those the class can take plus the chosen one; only the chosen one for a class with
-- a single possible role.
local function layoutRoles(c)
    local possible = ns.Situation.PossibleRoles(c.class or ns.Situation.class)
    if #possible < 2 then
        return { c.role }
    end
    local found = false
    for _, role in ipairs(possible) do
        found = found or role == c.role
    end
    if not found then
        possible[#possible + 1] = c.role
    end
    return possible
end
Presets.LayoutRoles = layoutRoles

local function layoutNames()
    return { solo = L("Solo", "Solo"), party = L("Gruppe", "Party"), raid = L("Raid", "Raid"), pvp = L("PvP", "PvP") }
end
Presets.LayoutNames = layoutNames

-- The choice from the detected role, class, situation and screen, with the module switches and Smart Layout.
-- The density is "standard" on the first run (the setup was never done) and the one the settings show afterwards; a
-- profile that matches none of the three reads as "own" (`densityCustom`) and also starts at "standard".
function Presets.Suggest()
    local S, P = ns.Situation, ns.Pixel
    local state = P and P.state or {}
    local pw, ph = state.physicalW or 1920, state.physicalH or 1080
    local done = DB.Char().setupDone == true
    local current = done and Presets.DensityOf and Presets.DensityOf() or nil
    -- the dungeon has no templates of its own: it is set up as a party
    local choice = { style = "modern", role = S.role or "DAMAGER", class = S.class, mode = S.Base(S.current or "solo"),
        sizeStep = ph < 1080 and 1 or 2, hudAspect = "16:9", perfProfile = "balanced", autoSwitch = true,
        target = "current", detectedRole = S.role or "DAMAGER", width = pw, height = ph,
        density = current or "standard", densityCustom = done and current == nil,
        visualDesign = ns.VisualDesigns and ns.VisualDesigns.Effective() or nil }
    choice.modules, choice.smart = suggestModulesAndSmart(done)
    -- a saved design id this version does not know (a newer version, an import) reads as the previous look; a re-run without a
    -- design choice must not delete it (applyDesign). The wizard clears the mark when a design is chosen (Setup.Choose).
    local VD = ns.VisualDesigns
    local raw = DB.profile and DB.profile.visualDesign
    if VD and type(raw) == "string" and not VD.IsKnown(raw) then
        choice.visualDesignKeep = raw
    end
    if done then
        -- a re-run keeps what the player set: size, HUD width and performance level of the profile
        local size, aspect, perf = DB.Base("general.sizeStep"), DB.Base("general.hudAspect"), DB.Base("general.perfProfile")
        if type(size) == "number" and size >= 1 and size <= 4 then
            choice.sizeStep = size
        end
        if HUD_ASPECTS[aspect] then
            choice.hudAspect = aspect
        end
        if PERF[perf] then
            choice.perfProfile = perf
        end
    end
    -- never propose a size at which one of the planned layouts is not valid
    local step = choice.sizeStep
    while step > 1 and not Presets.CheckChoice(choice, step) do
        step = step - 1
    end
    choice.sizeStep = step
    return choice
end

-- True when the layouts the choice plans (the four situations of every role that gets layouts, see layoutRoles) are valid
-- at the screen for the size step (default: the choice's).
function Presets.CheckChoice(choice, step)
    local pw, ph = choice.width or 1920, choice.height or 1080
    for _, role in ipairs(layoutRoles(choice)) do
        for _, situation in ipairs(Presets.SITUATIONS) do
            local key = Presets.Key(choice.style, situation, role, choice.density)
            if not Presets.Check(key, pw, ph, choice.hudAspect or "16:9", step or choice.sizeStep or 2) then
                return false
            end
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
    elseif c.density ~= nil and not Presets.isDensity[c.density] then
        return false, "density"
    end
    if c.owner ~= nil and type(c.owner) ~= "boolean" then
        return false, "owner"
    end
    if c.visualDesign ~= nil then
        -- a listed design only: the unlisted compatibility design (Raid) and unknown ids are no choice
        local VD = ns.VisualDesigns
        if not VD or not VD.IsKnown(c.visualDesign) or VD.IsUnlisted(c.visualDesign) then
            return false, "visualDesign"
        end
    end
    if c.modules ~= nil then
        if type(c.modules) ~= "table" then
            return false, "modules"
        end
        for _, value in pairs(c.modules) do
            if type(value) ~= "boolean" then
                return false, "modules"
            end
        end
    end
    if c.smart ~= nil then
        local s = c.smart
        if type(s) ~= "table" or (s.enabled ~= nil and type(s.enabled) ~= "boolean")
            or (s.side ~= nil and s.side ~= "right" and s.side ~= "free") then
            return false, "smart"
        end
        if s.members ~= nil then
            if type(s.members) ~= "table" then
                return false, "smart"
            end
            local known = smartMembers()
            for key, value in pairs(s.members) do
                if known[key] == nil or type(value) ~= "boolean" then
                    return false, "smart"
                end
            end
        end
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

-- The settings of a role as its adjustments. A value equal to the setting of the profile is not stored (and removes an
-- older adjustment of the path); a path that cannot differ per role stays a setting of the profile, for the chosen role.
local function adjustList(report, c, role, list)
    local done = report.adjust[role]
    for i = 1, #list do
        local path, value = list[i][1], list[i][2]
        local base = DB.Base(path)
        if base == nil then
            report.skipped[#report.skipped + 1] = path
        elseif not DB.Adjust.Allowed(path) then
            if role == c.role then
                write(report, path, value)
            end
        elseif DB.util.deepEqual(value, base) then
            DB.Adjust.Set("roles", role, path, nil)
        elseif DB.Adjust.Set("roles", role, path, value) then
            done[#done + 1] = path
        else
            report.skipped[#report.skipped + 1] = path
        end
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


-- The ids of the modules whose switch in `choice.modules` differs from the one of the active profile, in the order of
-- Modules.List(); a module the profile does not know is skipped (Apply skips it as well).
function Presets.ModulesDiffering(choice)
    local out = {}
    local modules = type(choice) == "table" and choice.modules
    if type(modules) ~= "table" then
        return out
    end
    for _, m in ipairs(ns.Modules.List()) do
        local value, now = modules[m.id], DB.Get("modules." .. m.id .. ".enabled")
        if type(value) == "boolean" and type(now) == "boolean" and value ~= now then
            out[#out + 1] = m.id
        end
    end
    return out
end

-- True when `choice.smart` differs from Smart Layout of the active profile (enabled, side or a member).
function Presets.SmartDiffers(choice)
    local s = type(choice) == "table" and choice.smart
    if type(s) ~= "table" then
        return false
    end
    local function differs(path, value)
        local now = DB.Get(path)
        return value ~= nil and now ~= nil and value ~= now
    end
    if differs("smart.enabled", s.enabled) or differs("smart.side", s.side) then
        return true
    end
    for key, value in pairs(s.members or {}) do
        if differs("smart.members." .. key, value) then
            return true
        end
    end
    return false
end

-- What Presets.Apply(choice) replaces in the current profile, as the keys of the groups that apply, in the order of the
-- writing: style (theme, colours, size, performance level), density (the elements of the density), role (the settings
-- of the role; as adjustments per role when the class can take several), class (class bar switches, only for classes
-- with an entry), pvp (the PvP emphasis: style tactical or situation PvP), layouts (the mapping of the layouts per
-- situation and role: written with the automatic switch on or off), modules (the module switches of the choice that differ from the
-- profile), smart (Smart Layout of the choice, when it differs from the profile). A new profile replaces nothing of the
-- current one. Writes nothing.
function Presets.Overwrites(choice)
    local out = {}
    if type(choice) ~= "table" or choice.target == "newProfile" then
        return out
    end
    out[#out + 1] = "style"
    if choice.density ~= nil then
        out[#out + 1] = "density"
    end
    out[#out + 1] = "role"
    if Presets.CLASS_SETTINGS[choice.class or ns.Situation.class] then
        out[#out + 1] = "class"
    end
    if choice.style == "tactical" or choice.mode == "pvp" then
        out[#out + 1] = "pvp"
    end
    out[#out + 1] = "layouts"
    if #Presets.ModulesDiffering(choice) > 0 then
        out[#out + 1] = "modules"
    end
    if Presets.SmartDiffers(choice) then
        out[#out + 1] = "smart"
    end
    return out
end

-- Layout.Create refuses from this many layouts on (Layout/LayoutData.lua, MAX_LAYOUTS; the default layout counts).
local LAYOUT_LIMIT = 50

-- The layouts a choice plans, in the order they are created: one per role and situation, each with its name, template
-- and whether it is created or an untouched one is reused. `fresh`: they go into a new profile (nothing exists there).
-- With several roles the names carry the role ("Solo (Tank)"), with one they stay plain. Returns the list and how many
-- are new. Writes nothing.
local function planLayouts(c, fresh)
    local names = layoutNames()
    local known = {}
    if not fresh then
        for name, layout in pairs(DB.profile.layouts) do
            known[name] = { base = layout.base, items = layout.items }
        end
    end
    local roles = layoutRoles(c)
    local list, created = {}, 0
    for _, role in ipairs(roles) do
        for _, situation in ipairs(Presets.SITUATIONS) do
            local base = Presets.Key(c.style, situation, role, c.density)
            local plain = names[situation]
            if #roles > 1 then
                plain = plain .. " (" .. (ns.Names and ns.Names.Role(role) or tostring(role)) .. ")"
            end
            local name, reuse = pickName(known, plain, base)
            if not reuse then
                known[name] = { base = base, items = { used = true } }
                created = created + 1
            end
            list[#list + 1] = { role = role, situation = situation, name = name, base = base, created = not reuse }
        end
    end
    return list, created
end

-- The name a new profile gets: the style title, numbered when taken ("ZENIAL Modern 2"). With a design (choice.visualDesign)
-- the profile is named after it ("ZENIAL Horde"); the previous look and no design name it after the style.
function Presets.NewProfileName(style, design)
    local VD = ns.VisualDesigns
    local def = design and design ~= "legacy" and VD and VD.Get(design)
    local title = def and ("ZENIAL " .. def.title) or ns.Themes.presets[style].title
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

-- With choice.owner = true the settings of the owner (Owner.lua) are written last, on top of what the choice writes, into
-- the same profile; nothing else of the profile changes. choice.visualDesign then usually carries the faction token.
-- The decision about a choice, the single source for the summary, the block "this will be overwritten" and Apply:
-- { ok, error, fresh (a new profile), profile (the name the settings go into), design, layouts = { { role, situation, name,
-- base, created } }, created, reused, overwrites (Presets.Overwrites), mapping = { enabled }, activeLayout }.
-- The checks of everything Apply would write run here, before anything is written: the choice itself, the layout limit
-- (the new profile counts the default layout only), a template for every planned layout and the validity of every planned
-- layout at the screen and size. `error` is "choice", the name of an invalid field, "layoutlimit", "template:<key>" or
-- "size:<key>". Writes nothing.
function Presets.Plan(choice)
    local plan = { ok = true, layouts = {}, created = 0, reused = 0, overwrites = {} }
    local valid, why = validate(choice)
    if not valid then
        plan.ok, plan.error = false, why
        return plan
    end
    local fresh = choice.target == "newProfile"
    plan.fresh = fresh
    plan.profile = fresh and Presets.NewProfileName(choice.style, choice.visualDesign) or DB.profileName
    plan.design = choice.visualDesign
    plan.layouts, plan.created = planLayouts(choice, fresh)
    plan.reused = #plan.layouts - plan.created
    plan.overwrites = Presets.Overwrites(choice)
    plan.mapping = { enabled = choice.autoSwitch == true }
    for _, l in ipairs(plan.layouts) do
        if l.role == choice.role and l.situation == choice.mode then
            plan.activeLayout = l.name
        end
    end
    local have = fresh and 1 or #ns.Layout.Names()
    if have + plan.created > LAYOUT_LIMIT then
        plan.ok, plan.error = false, "layoutlimit"
        return plan
    end
    local pw, ph = choice.width or 1920, choice.height or 1080
    for _, l in ipairs(plan.layouts) do
        -- Presets.Get only reads: looking at a template does not register it with the layout system
        if not Presets.Parse(l.base) or not Presets.Get(l.base, pw, ph, choice.hudAspect, choice.sizeStep) then
            plan.ok, plan.error = false, "template:" .. l.base
            return plan
        elseif not Presets.Check(l.base, pw, ph, choice.hudAspect, choice.sizeStep) then
            plan.ok, plan.error = false, "size:" .. l.base
            return plan
        end
    end
    return plan
end

-- The layouts of the plan, mapped through auto.roles; auto.<situation> and the activated layout follow the chosen role.
local function applyLayouts(report, c, plan)
    local Layout = ns.Layout
    report.layouts, report.roleLayouts = {}, {}
    for _, l in ipairs(plan.layouts) do
        if l.created and not Layout.Create(l.name, l.base) then
            report.ok, report.error = false, "layout:" .. l.name
            return false
        end
        local entry = { name = l.name, base = l.base, created = l.created }
        if l.role == c.role then
            report.layouts[l.situation] = entry
            write(report, "auto." .. l.situation, l.name)
        else
            report.roleLayouts[l.role] = report.roleLayouts[l.role] or {}
            report.roleLayouts[l.role][l.situation] = entry
        end
        write(report, "auto.roles." .. l.role .. "." .. l.situation, l.name)
    end
    write(report, "auto.enabled", c.autoSwitch == true)
    report.activeLayout = report.layouts[c.mode].name
    return true
end

-- Creates the profile the plan names and switches the character to it. The name is recorded as soon as it exists
-- (`report.createdProfile`), so a failed switch can remove it again.
local function newProfile(report, c, plan)
    local name = plan.profile
    if not DB.NewProfile(name) then
        return false
    end
    report.createdProfile = name
    -- the module switches of the choice go in before the switch: the profile change reconciles every module with the
    -- new profile at once, and an empty one would start the modules the player has off (only values that differ from
    -- the default are stored)
    local seed = c.modules
    if type(seed) == "table" then
        local modules = {}
        for _, m in ipairs(ns.Modules.List()) do
            local value = seed[m.id]
            if type(value) == "boolean" and value ~= m.default then
                modules[m.id] = { enabled = value }
            end
        end
        if next(modules) ~= nil then
            ZenialUIDB.profiles[name].modules = modules
        end
    end
    if not DB.SetProfile(name) then
        return false
    end
    report.newProfile = name
    return true
end

-- The enabled flags of the choice: exactly the modules named in `choice.modules` (an id that is not registered is
-- skipped, a module that is not named stays as it is). Only the flags are written; running modules are left to the
-- caller. Returns the ids switched off by the choice, in the order of Modules.List().
local function applyModules(report, modules)
    local off = {}
    for _, m in ipairs(ns.Modules.List()) do
        local value = modules[m.id]
        if value ~= nil then
            write(report, "modules." .. m.id .. ".enabled", value)
            if value == false then
                off[#off + 1] = m.id
            end
        end
    end
    return off
end

-- Smart Layout: exactly what `choice.smart` carries.
local function applySmart(report, smart)
    if smart.enabled ~= nil then
        write(report, "smart.enabled", smart.enabled)
    end
    if smart.side ~= nil then
        write(report, "smart.side", smart.side)
    end
    for key, value in pairs(smart.members or {}) do
        write(report, "smart.members." .. key, value)
    end
end

-- The settings of the choice after the layouts exist: density, role, class, PvP emphasis, module flags, pinned role.
local function writeSettings(report, choice)
    -- the density owns its paths: role, class and PvP entries on them are skipped (except entries with keep = true)
    report.density = choice.density
    if choice.density then
        writeList(report, Presets.DensityValues(choice.density))
    end

    local GF = ns.GroupFrames
    report.adjust = {}
    local roles = layoutRoles(choice)
    if #roles > 1 then
        for _, role in ipairs(roles) do
            report.adjust[role] = {}
            local style = GF and GF.RoleStyleList and GF.RoleStyleList(role)
            if style then
                adjustList(report, choice, role, style)
            end
            if role == choice.role then
                report.groupStyle = style ~= nil
            end
            adjustList(report, choice, role, withoutDensityPaths(Presets.ROLE_SETTINGS[role], choice.density))
        end
    else
        if GF and GF.ApplyRoleStyle then
            report.groupStyle = GF.ApplyRoleStyle(choice.role) == true
        end
        writeList(report, withoutDensityPaths(Presets.ROLE_SETTINGS[choice.role], choice.density))
    end
    writeList(report, withoutDensityPaths(Presets.CLASS_SETTINGS[choice.class or ns.Situation.class] or {}, choice.density))
    if choice.style == "tactical" or choice.mode == "pvp" then
        writeList(report, withoutDensityPaths(Presets.PVP_SETTINGS, choice.density))
    end
    report.modulesOff = {}
    if choice.modules then
        report.modulesOff = applyModules(report, choice.modules)
    end
    -- the pinned role is stored only when the player chose another role than the detected one
    if choice.role ~= (choice.detectedRole or ns.Situation.role) then
        report.rolePinned = ns.Situation.SetRole(choice.role) == true
    end
end

-- The design of the choice: only the key `visualDesign` is written, through the design API; the personal `theme.*` values stay.
-- Without `choice.visualDesign` (a choice of an older caller) the theme of the style is written as before.
-- True when design `id` has a portrait in its identity (not legacy, modern, raid or minimal) while the player frame shows none:
-- the theme says "none" and the player frame follows the theme (or has no value of its own). Reads only.
function Presets.PortraitMissing(id)
    local design = ns.VisualDesigns.Get(id)
    local identity = design and design.params and design.params.identity
    if not (identity and identity.P and identity.P.portrait) then
        return false
    end
    local own = DB.Get("modules.unitframes.player.portrait")
    if own ~= nil and own ~= "theme" then
        return false
    end
    return DB.Get("theme.portrait") == "none"
end

local function applyDesign(report, c)
    local VD = ns.VisualDesigns
    if c.visualDesign == nil then
        ns.Themes.Apply(c.style)
        report.theme = c.style
        return
    end
    local id = c.visualDesign
    if id == "legacy" then
        if c.visualDesignKeep ~= nil and VD.Saved() == c.visualDesignKeep then
            -- no design was chosen and the saved id is unknown here: it stays as it is
        elseif VD.Saved() ~= "legacy" then
            VD.Reset()
        end
    elseif VD.Selected() ~= id or (VD.Saved() == VD.FACTION and id ~= VD.FACTION) then
        -- (a saved faction token gives way to a design chosen on purpose, also to the one it resolves to)
        VD.Preview(id)
        VD.Commit()
    end
    report.design = id
    -- the design shows its full shape only with a portrait; the plan names this line (Setup.SummaryRows)
    if Presets.PortraitMissing(id) then
        write(report, "theme.portrait", "face")
    end
end

-- What a failed apply puts back: the saved settings of the profile the character used, its profile choice and pinned role.
local function snapshot()
    local char = DB.Char()
    return { name = DB.profileName, profile = DB.util.deepCopy(ZenialUIDB.profiles[DB.profileName]), role = char.role }
end

-- Puts the snapshot back: a profile the apply created is removed and the character returns to its profile; the profile
-- it used gets its saved settings (the layouts and their mapping are part of them) and is activated again. Never throws.
local function rollback(snap, report)
    local Layout = ns.Layout
    Layout.suspended = Layout.suspended + 1
    pcall(function()
        local created = report.createdProfile
        if created then
            DB.SetProfile(snap.name)
            DB.DeleteProfile(created)
            report.newProfile = nil
        else
            ZenialUIDB.profiles[snap.name] = DB.util.deepCopy(snap.profile)
            DB.SetProfile(snap.name)
        end
        DB.Char().profile = snap.name
        if DB.Char().role ~= snap.role then
            ns.Situation.SetRole(snap.role)
        end
    end)
    Layout.suspended = Layout.suspended - 1
    report.rolledBack = true
end

-- Writes the choice. Returns false (with report.error) when a step failed; the caller rolls back.
local function execute(report, choice, plan)
    if choice.target == "newProfile" and not newProfile(report, choice, plan) then
        report.ok, report.error = false, "profile"
        return false
    end
    report.profile = DB.profileName

    applyDesign(report, choice)
    write(report, "general.sizeStep", choice.sizeStep)
    write(report, "general.hudAspect", choice.hudAspect)
    write(report, "general.perfProfile", choice.perfProfile)
    -- the setup puts minimap, quest tracker and damage meter in one column unless the choice says otherwise; profiles
    -- that existed before stay as they are
    if choice.smart then
        applySmart(report, choice.smart)
    else
        write(report, "smart.enabled", true)
    end

    -- the automatic switch waits until everything is written, then the layout of the chosen mode is activated; the
    -- counter is lowered even when one of the calls in between fails
    local Layout = ns.Layout
    Layout.suspended = Layout.suspended + 1
    local ran, written = pcall(function()
        if not applyLayouts(report, choice, plan) then
            return false
        end
        writeSettings(report, choice)
        if choice.owner == true then
            Presets.ApplyOwner(report)
        end
        return true
    end)
    Layout.suspended = Layout.suspended - 1
    if not ran then
        error(written, 0)
    end
    return written
end

-- Applies a choice. Returns a report: { ok, error, profile, newProfile, layouts = { [situation] = { name, base,
-- created } }, activeLayout, set = { paths }, skipped = { paths }, adjust = { [role] = { paths } } (the adjustments of a
-- class with several roles), rolePinned, density (the key of `choice.density`), modulesOff = { module ids left off },
-- design (the applied `choice.visualDesign`), rolledBack (a step failed and everything was put back) }.
-- Presets.Plan(choice) runs first and nothing is written when it refuses (error "layoutlimit", "template:<key>",
-- "size:<key>" or the invalid field). A failure after the first write (error "profile" or "layout:<name>", or a thrown
-- error) restores the settings of the profile, the profile choice and the pinned role, and removes a profile created for
-- the choice.
-- `choice.visualDesign` (a listed design id): only the key `visualDesign` is written, the personal `theme.*` values stay;
-- without it the theme of `choice.style` is written as before. `choice.style` is the arrangement of the layouts.
-- `choice.density` ("compact" | "standard" | "extended"): the layouts come from the templates of version 2 (four-part keys)
-- and the settings of the density are written; without it the three-part templates of version 1 and nothing else.
-- `choice.modules` ({ [module id] = boolean }) sets those enabled flags, without it they are not touched; `choice.smart`
-- ({ enabled, side, members }) sets Smart Layout, without it only `smart.enabled = true` is written. The choice is not changed.
function Presets.Apply(choice)
    local report = { ok = true, set = {}, skipped = {} }
    local plan = Presets.Plan(choice)
    if not plan.ok then
        report.ok, report.error = false, plan.error
        return report
    end
    local snap = snapshot()
    local ran, done = pcall(execute, report, choice, plan)
    if not ran or not done then
        rollback(snap, report)
        ns.Layout.Reevaluate()
        if not ran then
            error(done, 0)
        end
        report.ok = false
        return report
    end
    ns.Layout.Activate(report.activeLayout)
    return report
end
