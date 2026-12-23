local ADDON, ns = ...

-- Applying a setup: Presets.Suggest() prefills a choice from the detected situation, Presets.Plan(choice) is the one
-- decision about it and Presets.Apply(choice) writes exactly that plan. The summary of the wizard, the block "this will be
-- overwritten", the preview key, the writing and the final report all read the same plan (#33, #47): which ONE layout is
-- created or based anew on the shared template, which settings change to which value, which modules end up on or off, what
-- stays, which mappings are touched (normally none) and the problems of the room check with the planned sizes.
-- Apply writes through DB.Set, DB.Adjust.Set and the layout operations; whatever is protected is handled by the modules
-- after the combat. It never deletes a layout or a profile of the player and never writes into another layout. It checks the
-- plan before the first write and rolls everything back (settings, layouts, profile choice, a profile it created) when a
-- later step fails; the report says whether that rollback was complete (#37).
--
-- The layout model (#47): a profile has ONE shared default layout for every situation and role. The setup bases it on the
-- shared template ("<style>:all[:<density>]", Layouts.lua) and creates no layouts per situation or role and no entries in
-- `auto`. An exception for a role is made only on request (choice.exceptions, Presets.MakeException).

local Presets, DB, L = ns.Presets, ns.DB, ns.L

local HUD_ASPECTS = { ["16:9"] = true, ["21:9"] = true, full = true }
local PERF = { performance = true, balanced = true, visual = true }
local MODES = { solo = true, party = true, raid = true, pvp = true }
local APPLY_MODES = { default = true, layout = true }
local EXCEPTION_SITUATIONS = { all = true, solo = true, party = true, dungeon = true, raid = true, pvp = true }
local DEFAULT_LAYOUT = "Default"
local GROWTH = "modules.groupframes.party.growth"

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
-- writes them as settings of the profile. The growth of the party frames is no role setting: it belongs to the places of
-- the layout (Presets.PartyGrowth of the template; the healer row only with a healer exception, Presets.MakeException).
Presets.ROLE_SETTINGS = {
    TANK = {
        { "modules.unitframes.player.health.text", "current-percent" }, -- large own health with the percentage
        { "modules.unitframes.player.threat", true },
        { "modules.unitframes.target.threat", true },
        { "modules.unitframes.targettarget.enabled", true, keep = true }, -- target of target always shown, also with a density
        { "modules.nameplates.threat.enabled", true },
        { "modules.nameplates.threat.role", "TANK" },                   -- enemy plates coloured by aggro
        { "modules.cooldowns.groups.1.enabled", true },                 -- the defensive group
    },
    HEALER = {
        { "modules.unitframes.target.health.text", "deficit" },        -- missing health instead of the percentage
        { "modules.unitframes.player.power.text", "current-percent" },
        { "modules.nameplates.threat.role", "auto" },
        { "modules.auras.debuffs.dispelBorder", true },
    },
    DAMAGER = {
        { "modules.unitframes.target.health.text", "current-percent" },
        { "modules.auras.target.ownFirst", true },                      -- own debuffs on the target first and large
        { "modules.classbar.visibility", "always" },                    -- the class resource stays central
        { "modules.cooldowns.procs.enabled", true },
        { "modules.nameplates.threat.role", "auto" },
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

-- The roles that get role settings: those the class can take plus the chosen one; only the chosen one for a class with
-- a single possible role. (Layouts are no longer made per role: every role uses the one shared default.)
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

-- The name of an arrangement (a style of the templates) as the wizard shows it.
local STYLE_NAMES = {
    modern = L("Standard", "Standard"), minimal = L("Freie Sicht", "Clear view"), tactical = L("PvP-Fokus", "PvP focus"),
    raid = L("Raid-Fokus", "Raid focus"), classic = L("Original-nah", "Near original"),
}

function Presets.StyleName(style)
    return STYLE_NAMES[style] or tostring(style)
end

-- A finished name for any template key, in both languages, with the title of the style as the layouts page shows it:
-- "default" (the fallback base), the keys of version 1 and 2 ("ZENIAL Modern, Gruppe, Heiler, Kompakt") and those of the
-- shared template, neutral ("ZENIAL Modern, alle Rollen, Kompakt") or as the variant of one role ("ZENIAL Modern, Heiler").
-- An unknown key returns itself as text.
function Presets.Label(key)
    if key == "default" then
        return L("Standard", "Default")
    end
    local style, situation, role, density = Presets.Parse(key)
    if not style then
        return tostring(key)
    end
    local theme = ns.Themes and ns.Themes.presets and ns.Themes.presets[style]
    local parts = { theme and theme.title or Presets.StyleName(style) }
    if situation == Presets.SHARED then
        parts[#parts + 1] = role and ns.Names.Role(role) or L("alle Rollen", "every role")
    else
        parts[#parts + 1] = layoutNames()[situation] or situation
        parts[#parts + 1] = ns.Names.Role(role)
    end
    if density then
        for _, def in ipairs(Presets.DENSITIES or {}) do
            if def.key == density then
                parts[#parts + 1] = def.title
            end
        end
    end
    return table.concat(parts, ", ")
end

-- The key of the shared template a choice plans: the neutral one of its style and density.
function Presets.ChoiceKey(choice)
    return Presets.Key(choice.style, Presets.SHARED, nil, choice.density)
end

-- The choice from the detected role, class, situation and screen, with the module switches and Smart Layout.
-- The density is "standard" on the first run (the setup was never done) and the one the settings show afterwards; a
-- profile that matches none of the three reads as "own" (`densityCustom`) and also starts at "standard".
-- `apply` "default" (the shared default is based on the template; "layout": saved as an own layout), `keepCopy` (a copy of
-- an adjusted default stays) and `picked` (what the player chose on purpose, see Presets.OwnerStart) start empty.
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
        visualDesign = ns.VisualDesigns and ns.VisualDesigns.Effective() or nil,
        apply = "default", keepCopy = true, picked = {} }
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
    -- never propose a size at which the planned layout is not valid
    local step = choice.sizeStep
    while step > 1 and not Presets.CheckChoice(choice, step) do
        step = step - 1
    end
    choice.sizeStep = step
    return choice
end

-- True when the shared template the choice plans (Presets.ChoiceKey) is valid at the screen for the size step (default:
-- the choice's), for every role it is used by.
function Presets.CheckChoice(choice, step)
    local pw, ph = choice.width or 1920, choice.height or 1080
    return Presets.Check(Presets.ChoiceKey(choice), pw, ph, choice.hudAspect or "16:9", step or choice.sizeStep or 2) == true
end

local function validate(c)
    if type(c) ~= "table" then
        return false, "choice"
    end
    if not Presets.isStyle[c.style] then
        return false, "style"
    elseif not Presets.isRole[c.role] then
        return false, "role"
    elseif c.mode ~= nil and not MODES[c.mode] then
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
    if c.apply ~= nil and not APPLY_MODES[c.apply] then
        return false, "apply"
    end
    if c.apply == "layout" and c.target == "newProfile" then
        return false, "apply" -- a new profile has no default yet: it always gets the template as its default
    end
    if c.keepCopy ~= nil and type(c.keepCopy) ~= "boolean" then
        return false, "keepCopy"
    end
    if c.keepExceptions ~= nil and type(c.keepExceptions) ~= "boolean" then
        return false, "keepExceptions"
    end
    if c.layoutName ~= nil and not ns.Layout.CleanName(c.layoutName) then
        return false, "layoutName"
    end
    if c.exceptions ~= nil then
        if type(c.exceptions) ~= "table" or c.apply == "layout" then
            return false, "exceptions"
        end
        for role, value in pairs(c.exceptions) do
            if not Presets.isRole[role] or not (value == true or value == false or EXCEPTION_SITUATIONS[value]) then
                return false, "exceptions"
            end
        end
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
-- writing: style (theme or design, size, performance level; with owner = true also the owner values), density (the
-- elements of the density), role (the settings of the role; as adjustments per role when the class can take several),
-- class (class bar switches, only for classes with an entry), pvp (the PvP emphasis: style tactical or situation PvP),
-- layouts (the default layout gets the template; a requested exception), modules (the module switches of the choice that
-- differ from the profile), smart (Smart Layout of the choice, when it differs from the profile). A new profile replaces
-- nothing of the current one; "save as an own layout" (apply = "layout") replaces nothing either. Writes nothing.
function Presets.Overwrites(choice)
    local out = {}
    if type(choice) ~= "table" or choice.target == "newProfile" or choice.apply == "layout" then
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
Presets.LAYOUT_LIMIT = LAYOUT_LIMIT
local MAX_NAME = 32

-- `text` cut to `bytes` on a character boundary (a UTF-8 continuation byte is never the first one dropped).
local function cut(text, bytes)
    if #text <= bytes then
        return text
    end
    local keep = bytes
    while keep > 0 do
        local nextByte = string.byte(text, keep + 1)
        if nextByte and nextByte >= 0x80 and nextByte <= 0xBF then
            keep = keep - 1
        else
            break
        end
    end
    return string.sub(text, 1, keep)
end

-- A free layout name: `name` (cut to the limit), else "<name> 2", "<name> 3" ... `taken` is a set of names.
local function freeName(taken, name)
    local plain = cut(name, MAX_NAME)
    if not taken[plain] then
        return plain
    end
    local n = 2
    while true do
        local suffix = " " .. n
        local candidate = cut(name, MAX_NAME - #suffix) .. suffix
        if not taken[candidate] then
            return candidate
        end
        n = n + 1
    end
end
Presets.FreeLayoutName = freeName

-- The name a new profile gets, from what the wizard shows the player: the design that was chosen ("ZENIAL Horde",
-- "ZENIAL Signature"), with the previous look (or no design) the arrangement ("ZENIAL Standard", "ZENIAL Freie Sicht").
-- "ZENIAL" stands in front once; numbered when taken ("ZENIAL Standard 2").
function Presets.NewProfileName(style, design)
    local VD = ns.VisualDesigns
    local def = design and design ~= "legacy" and VD and VD.Get(design)
    local base = def and def.title or (STYLE_NAMES[style] and Presets.StyleName(style))
    if not base then
        local preset = ns.Themes.presets[style]
        base = preset and preset.title or tostring(style)
    end
    local title = string.find(base, "^ZENIAL") and base or ("ZENIAL " .. base)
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

-- True when design `id` needs a portrait for its shape (a portrait in its identity and not params.portraitOptional: not legacy,
-- modern, raid or minimal) while the player frame shows none:
-- the theme says "none" and the player frame follows the theme (or has no value of its own). Reads only; `get` reads a
-- setting (default DB.Get; the plan passes its planned values).
function Presets.PortraitMissing(id, get)
    get = get or DB.Get
    local design = ns.VisualDesigns.Get(id)
    local identity = design and design.params and design.params.identity
    if not (identity and identity.P and identity.P.portrait) or design.params.portraitOptional then
        return false
    end
    local own = get("modules.unitframes.player.portrait")
    if own ~= nil and own ~= "theme" then
        return false
    end
    return get("theme.portrait") == "none"
end

-- The planner -----------------------------------------------------------------------------------------------------------------

-- Plans the writes of a choice without writing: a list of operations in the order Apply runs them, with the values every
-- path has after the earlier ones (`fresh`: a new profile, where every setting starts at its default and no adjustment
-- exists). The operations are { kind = "set", path, value } (DB.Set), { kind = "adjust", role, path, value } (DB.Adjust.Set
-- of the lane "roles"; nil removes), { kind = "design" } (the design or theme of the choice) and { kind = "role", role }
-- (the pinned role); `group` names the part of the plan, `phase` "pre" runs before the layouts are written.
local NONE = {} -- a planned removal of an adjustment

local Planner = {}
Planner.__index = Planner

local function newPlanner(fresh)
    return setmetatable({ fresh = fresh, base = {}, adj = { TANK = {}, HEALER = {}, DAMAGER = {} }, ops = {}, skipped = {},
        densityOwned = {}, choiceModules = {}, variant = {} }, Planner)
end

-- The value of a setting of the profile as planned so far.
function Planner:value(path)
    local v = self.base[path]
    if v ~= nil then
        return v
    end
    if self.fresh then
        return DB.util.deepCopy(DB.util.defaultAt(DB.util.split(path)))
    end
    return DB.Base(path)
end

-- The adjustment of a role as planned so far (nil: none).
function Planner:adjusted(role, path)
    local lane = self.adj[role]
    local v = lane and lane[path]
    if v == NONE then
        return nil
    elseif v ~= nil then
        return v
    elseif self.fresh or not Presets.isRole[role] then
        return nil
    end
    return DB.Adjust.Get("roles", role, path)
end

function Planner:set(path, value, group, tag)
    if DB.Get(path) == nil then
        self.skipped[#self.skipped + 1] = path -- not a setting of this version
        return false
    end
    self.ops[#self.ops + 1] = { kind = "set", path = path, value = value, group = group, tag = tag, phase = self.phase }
    self.base[path] = value
    return true
end

function Planner:adjust(role, path, value, group, tag)
    self.ops[#self.ops + 1] = { kind = "adjust", role = role, path = path, value = value, group = group, tag = tag }
    self.adj[role][path] = value == nil and NONE or value
end

function Planner:op(op)
    op.phase = op.phase or self.phase
    self.ops[#self.ops + 1] = op
end

-- The settings of a role as its adjustments. A value equal to the setting of the profile is not stored (and removes an
-- older adjustment of the path); a path that cannot differ per role stays a setting of the profile, for the chosen role.
local function planRoleList(p, c, role, list)
    for i = 1, #list do
        local path, value = list[i][1], list[i][2]
        local base = p:value(path)
        if base == nil then
            p.skipped[#p.skipped + 1] = path
        elseif not DB.Adjust.Allowed(path) then
            if role == c.role then
                p:set(path, value, "role")
            end
        elseif DB.util.deepEqual(value, base) then
            if p:adjusted(role, path) ~= nil then
                p:adjust(role, path, nil, "role")
            end
        else
            p:adjust(role, path, value, "role", "role")
        end
    end
end

-- The module switches a choice ends up with: `planned` = the switches it writes (the owner values unless the choice names
-- the module, then the choice), `values` = every registered module after the apply (unnamed ones keep the profile's, a new
-- profile starts them at their default), the counts and the ids that change against the active profile.
local function planModules(c, fresh)
    local planned = {}
    if c.owner == true then
        for id, value in pairs(Presets.OwnerModules()) do
            planned[id] = value
        end
    end
    for id, value in pairs(c.modules or {}) do
        planned[id] = value
    end
    local out = { planned = planned, values = {}, on = 0, off = 0, offIds = {}, changed = {} }
    for _, m in ipairs(ns.Modules.List()) do
        local value = planned[m.id]
        local now = DB.Get("modules." .. m.id .. ".enabled")
        if type(now) ~= "boolean" then
            now = m.default
        end
        if value == nil then
            value = fresh and m.default or now
        end
        out.values[m.id] = value
        if value then
            out.on = out.on + 1
        else
            out.off = out.off + 1
            if planned[m.id] == false then
                out.offIds[#out.offIds + 1] = m.id
            end
        end
        if value ~= now then
            out.changed[#out.changed + 1] = m.id
        end
    end
    return out
end

-- True when `role` keeps a layout of its own in a group situation (an exception still in force, or one the plan makes):
-- the party growth adjustment of that role belongs to that layout and stays.
local function keepsOwnLayout(c, plan, role)
    if c.exceptions and c.exceptions[role] then
        return true
    end
    if plan.fresh then
        return false
    end
    for _, situation in ipairs({ "party", "dungeon", "pvp" }) do
        local name, reason = ns.Layout.Effective(situation, role)
        if reason.kind ~= "default" and reason.kind ~= "fallback" and name ~= plan.layout.name then
            return true
        end
    end
    return false
end

-- The writes of the settings in their fixed order: design, size, Smart Layout ("pre", before the layouts), the density, the
-- role and class tables, the party growth of the template, the owner values (start values) and last what the player chose
-- in the steps: the module switches, the portrait the design needs and the pinned role. A later write of the same path
-- wins, so the player's choice always ends up in the profile.
local function planSettings(p, c, plan)
    local GF = ns.GroupFrames
    p.phase = "pre"
    p:op({ kind = "design", group = "style" })
    p:set("general.sizeStep", c.sizeStep, "style")
    p:set("general.hudAspect", c.hudAspect, "style")
    p:set("general.perfProfile", c.perfProfile, "style")
    -- the setup puts minimap, quest tracker and damage meter in one column unless the choice says otherwise
    if c.smart then
        if c.smart.enabled ~= nil then
            p:set("smart.enabled", c.smart.enabled, "smart")
        end
        if c.smart.side ~= nil then
            p:set("smart.side", c.smart.side, "smart")
        end
        local keys = {}
        for key in pairs(c.smart.members or {}) do
            keys[#keys + 1] = key
        end
        table.sort(keys)
        for _, key in ipairs(keys) do
            p:set("smart.members." .. key, c.smart.members[key], "smart")
        end
    else
        p:set("smart.enabled", true, "smart")
    end
    p.phase = nil

    -- the density owns its paths: role, class and PvP entries on them are skipped (except entries with keep = true); the
    -- owner start values only when the player picked the density on purpose (choice.picked.density)
    p.densityPicked = type(c.picked) == "table" and c.picked.density == true
    if c.density then
        for _, v in ipairs(Presets.DensityValues(c.density)) do
            p:set(v[1], v[2], "density")
            p.densityOwned[v[1]] = true
        end
    end
    local roles = layoutRoles(c)
    plan.roles = roles
    if #roles > 1 then
        for _, role in ipairs(roles) do
            local style = GF and GF.RoleStyleList and GF.RoleStyleList(role)
            if style then
                planRoleList(p, c, role, style)
            end
            if role == c.role then
                plan.groupStyle = style ~= nil
            end
            planRoleList(p, c, role, withoutDensityPaths(Presets.ROLE_SETTINGS[role], c.density))
        end
    else
        local style = GF and GF.RoleStyleList and GF.RoleStyleList(c.role)
        plan.groupStyle = style ~= nil
        for _, entry in ipairs(style or {}) do
            p:set(entry[1], entry[2], "role")
        end
        for _, entry in ipairs(withoutDensityPaths(Presets.ROLE_SETTINGS[c.role], c.density)) do
            p:set(entry[1], entry[2], "role")
        end
    end
    for _, entry in ipairs(withoutDensityPaths(Presets.CLASS_SETTINGS[c.class or ns.Situation.class] or {}, c.density)) do
        p:set(entry[1], entry[2], "class")
    end
    if c.style == "tactical" or c.mode == "pvp" then
        for _, entry in ipairs(withoutDensityPaths(Presets.PVP_SETTINGS, c.density)) do
            p:set(entry[1], entry[2], "pvp")
        end
    end
    -- the party as the template places it (the shared one: a column for every role); a role adjustment of the growth (an
    -- earlier healer row) goes, unless that role keeps a layout of its own
    p:set(GROWTH, Presets.PartyGrowth(plan.key), "layouts")
    for _, role in ipairs(Presets.ROLES) do
        if p:adjusted(role, GROWTH) ~= nil and not keepsOwnLayout(c, plan, role) then
            p:adjust(role, GROWTH, nil, "layouts")
        end
    end

    if c.owner == true then
        for id in pairs(c.modules or {}) do
            p.choiceModules[id] = true
        end
        Presets.PlanOwner(p)
    end

    -- the player's choice last
    local planned = plan.modules.planned
    for _, m in ipairs(ns.Modules.List()) do
        if planned[m.id] ~= nil then
            p:set("modules." .. m.id .. ".enabled", planned[m.id], "modules")
        end
    end
    -- the design shows its full shape only with a portrait
    if c.visualDesign and Presets.PortraitMissing(c.visualDesign, function(path)
        return p:value(path)
    end) then
        p:set("theme.portrait", "face", "style")
        plan.portrait = true
    end
    -- the pinned role is stored only when the player chose another role than the detected one
    if c.role ~= (c.detectedRole or ns.Situation.role) then
        p:op({ kind = "role", role = c.role, group = "role" })
    end
end

-- The values of a plan after all its writes: { key = { kind, path, role, value, group } } and the keys in order of their
-- last write.
local function finals(ops)
    local map, order = {}, {}
    for _, op in ipairs(ops) do
        if op.kind == "set" or op.kind == "adjust" then
            local key = op.kind == "set" and ("set:" .. op.path) or ("adjust:" .. op.role .. ":" .. op.path)
            if not map[key] then
                order[#order + 1] = key
            end
            map[key] = op
        end
    end
    return map, order
end

-- What changes: { { path, role (adjustments only), from, to, group } } for every planned value that differs from the one
-- the profile has now (a new profile: from the default).
local function changesOf(plan)
    local map, order = finals(plan.ops)
    local out = {}
    for _, key in ipairs(order) do
        local op = map[key]
        local from
        if op.kind == "set" then
            from = plan.fresh and DB.util.defaultAt(DB.util.split(op.path)) or DB.Base(op.path)
        else
            from = (not plan.fresh) and DB.Adjust.Get("roles", op.role, op.path) or nil
        end
        if not DB.util.deepEqual(from, op.value) then
            out[#out + 1] = { path = op.path, role = op.role, from = from, to = op.value, group = op.group }
        end
    end
    return out
end

local exceptionLayout -- Exceptions (#47), below

-- The layout an exception of `role` in `situation` names now when it can be used anew for the variant `variant`: it is on
-- that variant and holds nothing of the player, i.e. no own deviation at all or exactly what Presets.MakeException would
-- make from the default `std` (named `stdName`) now. A layout the player changed is never used anew (nil: a new one is made
-- under a free name).
local function reusableException(std, stdName, role, situation, variant)
    local auto = DB.profile and DB.profile.auto
    local roles = type(auto) == "table" and type(auto.roles) == "table" and auto.roles
    local map = roles and type(roles[role]) == "table" and roles[role]
    local name = map and map[situation]
    local layout = type(name) == "string" and name ~= "" and name ~= DEFAULT_LAYOUT and DB.profile.layouts[name]
    if not layout or layout.base ~= variant or name == stdName or Presets.Trial.Is(name) then
        return nil
    end
    if next(layout.items or {}) == nil then
        return name
    end
    local made = exceptionLayout(std, role, situation)
    if made.base == variant and DB.util.deepEqual(made.items, layout.items) then
        return name
    end
    return nil
end

-- The layout part of a plan: plan.layout = { name, base, action = "replace" (the default gets the template; its own
-- deviations go) | "keep" (it is on the template already, untouched) | "create" (a new own layout), previous = { base,
-- custom } (the default before), copy = name (a copy of the adjusted default that stays) }, plan.layouts = the
-- layouts touched ({ name, base, created, kind = "default" | "copy" | "own" | "exception", role, situation }),
-- plan.exceptions and plan.created. False and the error when the choice cannot be planned.
local function planLayout(c, plan)
    local fresh = plan.fresh
    local key = plan.key
    local taken = {}
    local layouts = (not fresh) and DB.profile.layouts or {}
    for name in pairs(layouts) do
        taken[name] = true
    end
    taken[DEFAULT_LAYOUT] = true
    local trial = Presets.Trial.Name()
    plan.layouts, plan.exceptions = {}, {}
    if plan.mode == "layout" then
        local name
        if c.layoutName then
            name = ns.Layout.CleanName(c.layoutName)
            if taken[name] then
                return false, "layoutName"
            end
        else
            name = freeName(taken, Presets.StyleName(c.style))
        end
        taken[name] = true
        plan.layout = { name = name, base = key, action = "create" }
        plan.layouts[#plan.layouts + 1] = { name = name, base = key, created = true, kind = "own" }
    else
        local stdName = DEFAULT_LAYOUT
        if not fresh and type(DB.profile.activeLayout) == "string" and layouts[DB.profile.activeLayout] then
            stdName = DB.profile.activeLayout
        end
        local std = layouts[stdName] or { base = "default", items = {} }
        local own = next(std.items or {}) ~= nil
        -- adjusted: own deviations, or a base no shared template gives back (an older template or one of the player);
        -- an untouched shared template is chosen again in a moment and needs no copy
        local custom = own or (std.base ~= "default" and std.base ~= key and not Presets.IsShared(std.base))
        local action = (std.base == key and not own) and "keep" or "replace"
        plan.layout = { name = stdName, base = key, action = action, previous = { base = std.base, custom = custom } }
        if custom and c.keepCopy ~= false and action == "replace" then
            local copy = freeName(taken, string.format(L("%s (vorher)", "%s (before)"), stdName))
            taken[copy] = true
            plan.layout.copy = copy
            plan.layouts[#plan.layouts + 1] = { name = copy, base = std.base, created = true, kind = "copy" }
        end
        plan.layouts[#plan.layouts + 1] = { name = stdName, base = key, created = false, kind = "default", action = action }
        for _, role in ipairs(Presets.ROLES) do
            local want = c.exceptions and c.exceptions[role]
            if want then
                local situation = want == true and "all" or want
                local variant = Presets.Key(c.style, Presets.SHARED, role, c.density)
                -- the same choice again: the layout of this exception is used anew while it holds nothing of the player
                local name = (not fresh) and reusableException(std, stdName, role, situation, variant)
                local reuse = name ~= nil and name ~= false
                if not reuse then
                    name = freeName(taken, ns.Names.Role(role))
                    taken[name] = true
                end
                plan.exceptions[#plan.exceptions + 1] = { role = role, situation = situation, name = name, base = variant,
                    reuse = reuse }
                plan.layouts[#plan.layouts + 1] = { name = name, base = variant, created = not reuse, kind = "exception",
                    role = role, situation = situation }
            end
        end
    end
    plan.created = 0
    for _, l in ipairs(plan.layouts) do
        if l.created then
            plan.created = plan.created + 1
        end
    end
    plan.reused = #plan.layouts - plan.created
    -- the trial layout (Presets.Trial) goes before anything is written: it does not count
    local have = fresh and 1 or (#ns.Layout.Names() - (trial and 1 or 0))
    if have + plan.created > LAYOUT_LIMIT then
        return false, "layoutlimit"
    end
    return true
end

-- How many entries of `auto` name a layout now (the exceptions that keep applying), and whether they are evaluated. With a
-- requested exception while the evaluation is off, `dormant` names the stored entries that would apply again
-- (ns.Layout.DormantExceptions); unless the choice keeps them (choice.keepExceptions), they are set to "use the default" with
-- the apply (`cleared`) and no longer count as kept.
local function mappingOf(plan, c)
    local auto = (not plan.fresh) and DB.profile and DB.profile.auto
    local n = 0
    if type(auto) == "table" then
        for _, key in ipairs({ "solo", "party", "dungeon", "raid", "pvp" }) do
            if type(auto[key]) == "string" and auto[key] ~= "" then
                n = n + 1
            end
        end
        for _, map in pairs(type(auto.roles) == "table" and auto.roles or {}) do
            for _, name in pairs(type(map) == "table" and map or {}) do
                if type(name) == "string" and name ~= "" then
                    n = n + 1
                end
            end
        end
    end
    local touched = #plan.exceptions > 0
    local dormant = {}
    if touched and type(auto) == "table" then
        local skip = {}
        for _, e in ipairs(plan.exceptions) do
            skip["auto.roles." .. e.role .. "." .. e.situation] = true
        end
        dormant = ns.Layout.DormantExceptions(skip)
    end
    local keepOld = c.keepExceptions == true
    local cleared = keepOld and {} or dormant
    return { touched = touched, kept = n - #cleared, enabled = touched or (type(auto) == "table" and auto.enabled == true),
        dormant = dormant, keepOld = keepOld, cleared = cleared }
end

-- The decision about a choice, the single source for the preview, the summary, the block "this will be overwritten", Apply
-- and its report. Fields:
--   ok, error          error: "choice", the name of an invalid field, "layoutName" (taken), "layoutlimit",
--                      "template:<key>" or "size:<key>" (the template is not valid at the screen and size)
--   key                the template key of the layout (Presets.ChoiceKey); the preview shows it
--   fresh, profile     a new profile and the name the settings go into
--   mode               "default" (the default layout gets the template) | "layout" (saved as an own layout; only the
--                      arrangement: no setting, design or module is written, `arrangementOnly`)
--   layout, layouts, created, reused, exceptions   see planLayout; activeLayout = the layout used after the apply
--   mapping            { touched (only with a requested exception), kept (entries of `auto` that keep applying), enabled }
--   ops                the writes in order (see the planner); skipped = paths this version does not have
--   changes            { { path, role, from, to, group } }: every value that changes
--   modules            { planned, values, on, off, offIds, changed } (planModules)
--   design, portrait   the design of the choice; true when the 2D portrait is switched on for it
--   keeps              { font = true when the font stays }
--   owner              with owner = true: { dropped = { { path, why = "density" | "choice" | "variant" | "path" | "smart" } } }
--   overwrites         Presets.Overwrites(choice)
--   problems           the room check of the template with the planned sizes (Presets.Check with opts): a list of texts;
--                      they do not refuse the plan (the catalogue check above does)
-- Writes nothing.
function Presets.Plan(choice)
    local plan = { ok = true, layouts = {}, created = 0, reused = 0, overwrites = {}, exceptions = {}, ops = {}, changes = {},
        problems = {}, keeps = { font = true }, skipped = {} }
    local valid, why = validate(choice)
    if not valid then
        plan.ok, plan.error = false, why
        return plan
    end
    local fresh = choice.target == "newProfile"
    plan.fresh = fresh
    plan.mode = choice.apply == "layout" and "layout" or "default"
    plan.arrangementOnly = plan.mode == "layout"
    plan.key = Presets.ChoiceKey(choice)
    plan.profile = fresh and Presets.NewProfileName(choice.style, choice.visualDesign) or DB.profileName
    plan.design = choice.visualDesign
    local okLayout, layoutError = planLayout(choice, plan)
    if not okLayout then
        plan.ok, plan.error = false, layoutError
        return plan
    end
    plan.activeLayout = plan.layout.name
    plan.mapping = mappingOf(plan, choice)
    plan.overwrites = Presets.Overwrites(choice)
    local pw, ph = choice.width or 1920, choice.height or 1080
    local keys = { plan.key }
    for _, e in ipairs(plan.exceptions) do
        keys[#keys + 1] = e.base
    end
    for _, key in ipairs(keys) do
        -- Presets.Get only reads: looking at a template does not register it with the layout system
        if not Presets.Parse(key) or not Presets.Get(key, pw, ph, choice.hudAspect, choice.sizeStep) then
            plan.ok, plan.error = false, "template:" .. key
            return plan
        elseif not Presets.Check(key, pw, ph, choice.hudAspect, choice.sizeStep) then
            plan.ok, plan.error = false, "size:" .. key
            return plan
        end
    end
    plan.modules = planModules(choice, fresh)
    local p = newPlanner(fresh)
    if plan.mode == "default" then
        for _, e in ipairs(plan.exceptions) do
            p.variant[e.role] = e.situation == "all"
        end
        planSettings(p, choice, plan)
    else
        -- only the arrangement: the profile keeps its modules
        plan.modules = planModules({ modules = {} }, false)
    end
    plan.ops, plan.skipped = p.ops, p.skipped
    plan.changes = changesOf(plan)
    if choice.owner == true and plan.mode == "default" then
        plan.owner = { dropped = p.ownerDropped or {} }
    end
    for _, change in ipairs(plan.changes) do
        if change.path == "theme.fontFace" and change.role == nil then
            plan.keeps.font = false
        end
    end
    -- the room check with the planned sizes of the group frames and the planned rows below the target (#34)
    local settings, off = {}, {}
    local map = finals(plan.ops)
    for _, op in pairs(map) do
        if op.kind == "set" then
            settings[op.path] = op.value
        end
    end
    for id, value in pairs(plan.modules.values) do
        if value == false then
            off[id] = false
        end
    end
    local opts = { settings = settings, modules = off }
    if plan.mode == "layout" then
        opts = { base = "profile" }
    end
    local _, problems = Presets.Check(plan.key, pw, ph, choice.hudAspect, choice.sizeStep, nil, opts)
    plan.problems = problems or {}
    return plan
end

-- Writing ---------------------------------------------------------------------------------------------------------------------

-- Creates the profile the plan names and switches the character to it. The name is recorded as soon as it exists
-- (`report.createdProfile`), so a failed switch can remove it again.
local function newProfile(report, plan)
    local name = plan.profile
    if not DB.NewProfile(name) then
        return false
    end
    report.createdProfile = name
    -- the module switches of the plan go in before the switch: the profile change reconciles every module with the
    -- new profile at once, and an empty one would start the modules the player has off (only values that differ from
    -- the default are stored)
    local modules = {}
    for _, m in ipairs(ns.Modules.List()) do
        local value = plan.modules.planned[m.id]
        if type(value) == "boolean" and value ~= m.default then
            modules[m.id] = { enabled = value }
        end
    end
    if next(modules) ~= nil then
        ZenialUIDB.profiles[name].modules = modules
    end
    if not DB.SetProfile(name) then
        return false
    end
    report.newProfile = name
    return true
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
end

-- Runs one planned write; the report lists what was written and what was refused.
local function run(report, op, choice)
    if op.kind == "set" then
        if DB.Set(op.path, op.value) then
            report.set[#report.set + 1] = op.path
            report.done[#report.done + 1] = op
        else
            report.skipped[#report.skipped + 1] = op.path
        end
    elseif op.kind == "adjust" then
        if DB.Adjust.Set("roles", op.role, op.path, op.value) then
            report.done[#report.done + 1] = op
            if op.value ~= nil and op.tag == "role" then
                report.adjust[op.role] = report.adjust[op.role] or {}
                table.insert(report.adjust[op.role], op.path)
            elseif op.value ~= nil and op.tag == "ownerHealer" then
                table.insert(report.owner.healer, op.path)
            end
        else
            report.skipped[#report.skipped + 1] = "adjust.roles." .. op.role .. "." .. op.path
        end
    elseif op.kind == "design" then
        applyDesign(report, choice)
    elseif op.kind == "role" then
        report.rolePinned = ns.Situation.SetRole(op.role) == true
    end
end

-- Writes the layout part of the plan. False and the error when a layout operation refuses.
local function writeLayout(report, plan)
    local Layout = ns.Layout
    local lay = plan.layout
    report.layout = { name = lay.name, base = lay.base, action = lay.action }
    if lay.copy then
        -- the adjusted default as it is (base and own deviations), under its own name; nothing maps to it
        if not Layout.Create(lay.copy, nil, lay.name) then
            report.error = "layout:" .. lay.copy
            return false
        end
        report.layout.copy = lay.copy
    end
    if lay.action == "create" then
        if not Layout.Create(lay.name, lay.base) then
            report.error = "layout:" .. lay.name
            return false
        end
    elseif lay.action == "replace" then
        if not Layout.HasPreset(lay.base) or not Layout.Commit(lay.name, { base = lay.base, items = {} }) then
            report.error = "layout:" .. lay.name
            return false
        end
    end
    report.layouts = {}
    for _, l in ipairs(plan.layouts) do
        report.layouts[#report.layouts + 1] = { name = l.name, base = l.base, created = l.created, kind = l.kind }
    end
    return true
end

-- What a failed apply puts back: the saved settings of the profile the character used, its profile choice and pinned role.
local function snapshot()
    local char = DB.Char()
    return { name = DB.profileName, profile = DB.util.deepCopy(ZenialUIDB.profiles[DB.profileName]), role = char.role }
end

-- The names of the layouts saved in `saved` (a saved profile).
local function layoutSet(saved)
    local out = {}
    for name in pairs(type(saved) == "table" and type(saved.layouts) == "table" and saved.layouts or {}) do
        out[name] = true
    end
    return out
end

-- Puts the snapshot back: a profile the apply created is removed and the character returns to its profile; the profile
-- it used gets its saved settings (the layouts and their mapping are part of them) and is activated again. Never throws.
-- Every step is checked: report.rolledBack is true only when the profile, its saved settings and the pinned role are those
-- of the snapshot and no created profile is left. Otherwise report.recovery = { profile (the profile active now), previous
-- (the one before), leftovers = { { kind = "profile" | "layout" | "settings" | "role", name } }, canRetry, error } and
-- Presets.Recover(report) tries the same steps again.
local function rollback(snap, report)
    local Layout = ns.Layout
    local created = report.createdProfile
    Layout.suspended = Layout.suspended + 1
    local ran, err = pcall(function()
        if created then
            if DB.profileName ~= snap.name then
                DB.SetProfile(snap.name)
            end
            if DB.profileName == snap.name and ZenialUIDB.profiles[created] then
                DB.DeleteProfile(created)
            end
        else
            ZenialUIDB.profiles[snap.name] = DB.util.deepCopy(snap.profile)
            DB.SetProfile(snap.name)
        end
        if DB.profileName == snap.name then
            DB.Char().profile = snap.name
        end
        if DB.Char().role ~= snap.role then
            ns.Situation.SetRole(snap.role)
        end
    end)
    Layout.suspended = Layout.suspended - 1
    local leftovers = {}
    if created and ZenialUIDB.profiles[created] then
        leftovers[#leftovers + 1] = { kind = "profile", name = created }
    else
        report.newProfile = nil
    end
    if not created and not DB.util.deepEqual(ZenialUIDB.profiles[snap.name], snap.profile) then
        local before = layoutSet(snap.profile)
        for name in pairs(layoutSet(ZenialUIDB.profiles[snap.name])) do
            if not before[name] then
                leftovers[#leftovers + 1] = { kind = "layout", name = name }
            end
        end
        leftovers[#leftovers + 1] = { kind = "settings", name = snap.name }
    end
    if DB.Char().role ~= snap.role then
        leftovers[#leftovers + 1] = { kind = "role", name = tostring(DB.Char().role) }
    end
    local complete = ran and DB.profileName == snap.name and #leftovers == 0
    report.rolledBack = complete
    if complete then
        report.recovery = nil
    else
        report.recovery = { profile = DB.profileName, previous = snap.name, leftovers = leftovers, canRetry = true,
            error = (not ran) and tostring(err) or nil, snapshot = snap }
    end
    return complete
end

-- Another try to put back what a failed apply left (report.recovery): the same steps as the rollback. Returns true when
-- everything is back now; the report is updated.
function Presets.Recover(report)
    local rec = type(report) == "table" and report.recovery
    if not (rec and rec.snapshot) then
        return report ~= nil and report.rolledBack == true
    end
    local done = rollback(rec.snapshot, report)
    ns.Layout.Reevaluate()
    return done
end

-- Writes the choice. Returns false (with report.error) when a step failed; the caller rolls back.
local function execute(report, choice, plan)
    if plan.fresh and not newProfile(report, plan) then
        report.ok, report.error = false, "profile"
        return false
    end
    report.profile = DB.profileName
    for _, op in ipairs(plan.ops) do
        if op.phase == "pre" then
            run(report, op, choice)
        end
    end

    -- the automatic switch waits until everything is written; the counter is lowered even when one of the calls in
    -- between fails
    local Layout = ns.Layout
    Layout.suspended = Layout.suspended + 1
    local ran, written = pcall(function()
        if not writeLayout(report, plan) then
            return false
        end
        for _, op in ipairs(plan.ops) do
            if op.phase ~= "pre" then
                run(report, op, choice)
            end
        end
        report.exceptions = {}
        -- earlier exceptions that were switched off stay off unless the choice keeps them (plan.mapping.cleared)
        report.clearedExceptions = ns.Layout.DropExceptions(plan.mapping.cleared)
        for _, e in ipairs(plan.exceptions) do
            local name, info = Presets.MakeException(e.role, e.situation, { name = e.name, from = plan.layout.name,
                replace = e.reuse, keepOld = true })
            if not name then
                report.error = "exception:" .. e.role
                return false
            end
            report.exceptions[#report.exceptions + 1] = { role = e.role, situation = e.situation, name = name, info = info }
        end
        return true
    end)
    Layout.suspended = Layout.suspended - 1
    if not ran then
        error(written, 0)
    end
    return written
end

-- Uses the layout of the plan. "default": it is the default of the profile (Layout.SetDefault); when an exception would
-- hide it right now it is held as well, so the player sees what was set up (the exception applies again at the next change
-- of the situation). "layout": the new layout is held, the default stays. A replaced layout that is in use is applied anew.
-- In combat the switch waits for its end: report.pending. Returns false and the reason when the layout system refuses.
local function activate(report, plan)
    local Layout = ns.Layout
    local name = plan.layout.name
    local ok, why
    if plan.mode == "layout" then
        ok, why = Layout.Hold(name)
    else
        ok, why = Layout.SetDefault(name)
        if ok then
            -- an exception that existed before would hide the new default right now; one this plan made is meant to show
            local effective = Layout.Effective()
            local own = false
            for _, e in ipairs(plan.exceptions) do
                own = own or e.name == effective
            end
            if effective ~= name and not own then
                ok, why = Layout.Hold(name)
            elseif Layout.held and Layout.held ~= name then
                Layout.Release()
            end
        end
    end
    if not ok then
        return false, why
    end
    if plan.layout.action == "replace" and Layout.active == name and Layout.owner == DB.profile then
        Layout.Refresh()
    end
    local status = Layout.Status()
    report.activeLayout = name
    report.held = status.held
    report.pending = status.pending ~= nil or ns.C.inCombat() == true
    return true
end

-- Compares every planned value with the profile after the writing: report.mismatches = { { path, role, expected, actual } },
-- report.verified. The counts of the report (modules on and off, the font) come from the profile as it is now.
local function verify(report, plan)
    local map, order = {}, {}
    for _, op in ipairs(report.done) do
        local key = op.kind == "set" and ("set:" .. op.path) or ("adjust:" .. op.role .. ":" .. op.path)
        if not map[key] then
            order[#order + 1] = key
        end
        map[key] = op
    end
    report.mismatches = {}
    for _, key in ipairs(order) do
        local op = map[key]
        local expected, actual = op.value, nil
        if type(expected) == "number" then
            expected = DB.util.clamp(op.path, expected)
        end
        if op.kind == "set" then
            if DB.util.openIndex(DB.util.split(op.path)) then
                actual = DB.Get(op.path)
            else
                actual = DB.Base(op.path)
            end
        else
            actual = DB.Adjust.Get("roles", op.role, op.path)
        end
        if not DB.util.deepEqual(expected, actual) then
            report.mismatches[#report.mismatches + 1] = { path = op.path, role = op.role, expected = expected, actual = actual }
        end
    end
    report.verified = #report.mismatches == 0
    report.modulesOff = {}
    report.modules = { on = 0, off = 0 }
    for _, m in ipairs(ns.Modules.List()) do
        local on = DB.Get("modules." .. m.id .. ".enabled")
        if on == false then
            report.modules.off = report.modules.off + 1
            if plan.modules.planned[m.id] == false then
                report.modulesOff[#report.modulesOff + 1] = m.id
            end
        else
            report.modules.on = report.modules.on + 1
        end
    end
    report.font = DB.Get("theme.fontFace")
end

-- Applies a choice: runs Presets.Plan(choice) and writes exactly that plan. Returns a report: { ok, error, plan, profile,
-- newProfile, layout = { name, base, action, copy }, layouts, activeLayout, held, pending (the switch waits for the end of
-- combat; a valid result), exceptions, set = { paths }, skipped = { paths }, adjust = { [role] = { paths } } (the role
-- adjustments of a class with several roles), owner = { healer = { paths } }, rolePinned, density, design, theme,
-- modulesOff = { module ids the choice switched off that are off }, modules = { on, off }, font, mismatches, verified,
-- rolledBack, recovery }.
-- Nothing is written when the plan refuses. A failure after the first write (error "profile", "layout:<name>",
-- "exception:<role>", "activate" with report.reason, or a thrown error, which is thrown on) rolls back: the settings of the
-- profile, the profile choice and the pinned role, and a profile created for the choice is removed. report.rolledBack says
-- whether that was complete; report.recovery names what is left otherwise (see rollback). A running trial
-- (Presets.Trial) is ended first. The choice is not changed.
function Presets.Apply(choice)
    local report = { ok = true, set = {}, skipped = {}, adjust = {}, done = {}, exceptions = {} }
    local plan = Presets.Plan(choice)
    report.plan = plan
    if not plan.ok then
        report.ok, report.error = false, plan.error
        return report
    end
    if Presets.Trial.Name() then
        Presets.Trial.Cancel()
    end
    report.density = choice.density
    report.groupStyle = plan.groupStyle
    -- a class with several roles: one list per role, also when it stays empty (as before)
    if plan.mode == "default" and #(plan.roles or {}) > 1 then
        for _, role in ipairs(plan.roles) do
            report.adjust[role] = {}
        end
    end
    if choice.owner == true and plan.mode == "default" then
        report.owner = { healer = {} }
    end
    for _, path in ipairs(plan.skipped) do
        report.skipped[#report.skipped + 1] = path
    end
    local snap = snapshot()
    local ran, done = pcall(execute, report, choice, plan)
    if ran and done then
        local activated, okActivate, why = pcall(activate, report, plan)
        if not activated then
            ran, done = false, okActivate
        elseif not okActivate then
            done = false
            report.error, report.reason = "activate", why
        end
    end
    if not ran or not done then
        rollback(snap, report)
        ns.Layout.Reevaluate()
        if not ran then
            error(done, 0)
        end
        report.ok = false
        return report
    end
    verify(report, plan)
    return report
end

-- Exceptions (#47) ---------------------------------------------------------------------------------------------------------

-- The layout of an exception for `role` from the default `std` ({ base, items }): on a shared template it stands on the role
-- variant and takes every own deviation of the default except those of the role-typical items (Presets.RoleDiff), so those
-- come from the variant and everything else stays exactly as in the default. Outside "all" the party growth cannot follow
-- the role (it is a role adjustment), so the party keeps the default's place then. On any other base it is a plain copy.
function exceptionLayout(std, role, situation)
    local diff = Presets.RoleDiff(std.base, role)
    if not diff then
        return DB.util.deepCopy(std), { variant = nil, changed = {}, settings = {} }
    end
    local typical = {}
    for _, id in ipairs(diff.ids) do
        typical[id] = true
    end
    local settings = diff.settings
    if situation ~= "all" and #settings > 0 then
        typical.party = nil
        settings = {}
    end
    local items, kept = {}, {}
    for id, item in pairs(std.items or {}) do
        if not typical[id] then
            items[id] = DB.util.deepCopy(item)
            kept[#kept + 1] = id
        end
    end
    table.sort(kept)
    local changed = {}
    for _, id in ipairs(diff.ids) do
        if typical[id] then
            changed[#changed + 1] = id
        end
    end
    return { base = diff.variant, items = items }, { variant = diff.variant, changed = changed, settings = settings, kept = kept }
end

-- Makes an exception for `role` in `situation` ("all" = every situation of the role, the default) on request: a copy of the
-- adjusted default (opts.from, else the default of the profile) where only the role-typical items come from the role variant
-- of the template, under a free plain name (opts.name, else the role: "Heiler", "Heiler 2"), mapped through
-- Layout.SetException; the automatic switch is turned on (that is what makes the exception count). The settings the variant
-- needs (the party as a row for the healer) are written as adjustments of the role when the exception covers the whole role.
-- Switching the evaluation on never brings back earlier exceptions silently: while it is off, the other stored entries
-- (ns.Layout.DormantExceptions) are set to "use the default" unless opts.keepOld is true; info.cleared names them.
-- opts.replace: `opts.name` is an existing layout that is used anew (Presets.Plan decides that only for a layout that holds
-- nothing of the player); a failure puts it back as it was.
-- The way back: Layout.SetException(role, situation, "") (the layout stays). Returns the name and { variant, changed (ids
-- from the variant), kept (own deviations of the default that stay), settings, cleared }, or false and a reason.
function Presets.MakeException(role, situation, opts)
    opts = opts or {}
    situation = situation or "all"
    local Layout = ns.Layout
    if not Presets.isRole[role] then
        return false, L("Unbekannte Rolle.", "Unknown role.")
    end
    if not EXCEPTION_SITUATIONS[situation] then
        return false, L("Unbekannte Situation.", "Unknown situation.")
    end
    local layouts = DB.profile and DB.profile.layouts
    if not layouts then
        return false, L("Die Layouts sind noch nicht geladen.", "The layouts are not loaded yet.")
    end
    local from = opts.from
    if not (from and layouts[from]) then
        from = layouts[DB.profile.activeLayout] and DB.profile.activeLayout or DEFAULT_LAYOUT
    end
    local taken = {}
    for name in pairs(layouts) do
        taken[name] = true
    end
    local name = opts.name and Layout.CleanName(opts.name) or freeName(taken, ns.Names.Role(role))
    if not name then
        return false, L("Ungültiger Layoutname.", "Invalid layout name.")
    end
    local previous = opts.replace and name ~= DEFAULT_LAYOUT and layouts[name] and DB.util.deepCopy(layouts[name]) or nil
    if taken[name] and not previous then
        return false, L("Ein Layout mit diesem Namen existiert bereits.", "A layout with this name already exists.")
    end
    if not previous and #Layout.Names() >= LAYOUT_LIMIT then
        return false, L("Es sind höchstens 50 Layouts möglich.", "At most 50 layouts are possible.")
    end
    local layout, info = exceptionLayout(layouts[from], role, situation)
    info.cleared = {}
    local ok, why = true, nil
    Layout.suspended = Layout.suspended + 1
    local ran, err = pcall(function()
        ok, why = Layout.Commit(name, layout)
        if not ok then
            return
        end
        ok, why = Layout.SetException(role, situation, name)
        if ok then
            for _, entry in ipairs(info.settings) do
                DB.Adjust.Set("roles", role, entry[1], entry[2])
            end
            if DB.Get("auto.enabled") ~= true and not opts.keepOld then
                local own = {}
                own["auto.roles." .. role .. "." .. situation] = true
                info.cleared = ns.Layout.DropExceptions(ns.Layout.DormantExceptions(own))
            end
            DB.Set("auto.enabled", true)
        else
            Layout.Commit(name, previous) -- nothing half: the layout goes again (a layout used anew is put back)
        end
    end)
    Layout.suspended = Layout.suspended - 1
    Layout.Reevaluate()
    if not ran then
        error(err, 0)
    end
    if not ok then
        return false, why
    end
    return name, info
end

-- Trying a template in the game (#47 "direkt ausprobiert") -----------------------------------------------------------------

-- Presets.Trial shows the arrangement of a choice in the real HUD without changing the default, the mappings or any setting:
-- ONE provisional layout under a reserved name, used through Layout.Hold. The trial is the arrangement only: taking it over
-- is "Als Standard übernehmen" of the gallery (Setup.Gallery.ApplyDefault), the one way for that. A trial left over (reload,
-- crash, profile change) is removed at the next load or profile change, before a list can show it; it never counts as a
-- layout of the player (Presets.Trial.Is).
-- The mark lives in the saved variables (global.presetTrial = { profile, name, base }), the choice only in the session.
local Trial = {}
Presets.Trial = Trial

local function mark()
    local global = ZenialUIDB and ZenialUIDB.global
    local m = type(global) == "table" and global.presetTrial
    if type(m) == "table" and type(m.profile) == "string" and type(m.name) == "string" then
        return m
    end
    return nil
end

local function setMark(m)
    if type(ZenialUIDB) == "table" and type(ZenialUIDB.global) == "table" then
        ZenialUIDB.global.presetTrial = m
    end
end

-- The name of the trial layout of the active profile, nil without one.
function Trial.Name()
    local m = mark()
    if m and m.profile == DB.profileName and DB.profile and DB.profile.layouts and DB.profile.layouts[m.name] then
        return m.name
    end
    return nil
end

-- True when `name` is the trial layout of the active profile (lists of the layouts leave it out).
function Trial.Is(name)
    return name ~= nil and Trial.Name() == name
end

-- Removes the trial layout where the mark says it is and the mark: in the active profile always through the layout system
-- (Layout.Release, Layout.Delete), in another profile in its saved table. A mark of a profile that no longer exists only goes
-- (renaming a profile moves the mark along, DB.RenameProfile): no other profile is searched, a layout of the same name there
-- belongs to the player. True when nothing is left.
local function removeTrial()
    local m = mark()
    if not m then
        return true
    end
    local Layout = ns.Layout
    if m.profile == DB.profileName then
        if DB.profile and DB.profile.layouts and DB.profile.layouts[m.name] then
            if Layout.held == m.name then
                Layout.Release()
            end
            if not Layout.Delete(m.name) then
                return false
            end
        end
    else
        local saved = ZenialUIDB.profiles and ZenialUIDB.profiles[m.profile]
        if type(saved) == "table" and type(saved.layouts) == "table" then
            saved.layouts[m.name] = nil
            if saved.activeLayout == m.name then
                saved.activeLayout = nil
            end
        end
    end
    setMark(nil)
    return true
end

-- Starts (or moves) the trial: the layout of `choice` (Presets.Plan, only its arrangement) under the reserved name, held. Returns
-- { ok, name, base, pending (in combat the switch waits for its end), arrangementOnly = true, plan } or { ok = false, error }.
function Trial.Start(choice)
    local plan = Presets.Plan(choice)
    if not plan.ok then
        return { ok = false, error = plan.error, plan = plan }
    end
    local Layout = ns.Layout
    local name = Trial.Name()
    if name then
        if not Layout.SetBase(name, plan.key) then
            return { ok = false, error = "layout", plan = plan }
        end
    else
        removeTrial() -- a mark of another profile
        if #Layout.Names() >= LAYOUT_LIMIT then
            return { ok = false, error = "layoutlimit", plan = plan }
        end
        local taken = {}
        for n in pairs(DB.profile.layouts) do
            taken[n] = true
        end
        name = freeName(taken, L("ZENIAL Probe", "ZENIAL trial"))
        -- the mark first: a crash right after the creation still leaves a layout that the next load removes
        setMark({ profile = DB.profileName, name = name, base = plan.key })
        if not Layout.Create(name, plan.key) then
            setMark(nil)
            return { ok = false, error = "layout", plan = plan }
        end
    end
    mark().base = plan.key
    Trial.choice = DB.util.deepCopy(choice)
    if not Layout.Hold(name) then
        removeTrial()
        return { ok = false, error = "hold", plan = plan }
    end
    return { ok = true, name = name, base = plan.key, pending = Layout.Status().pending ~= nil, arrangementOnly = true,
        plan = plan }
end

-- Ends the trial without a trace: the layout goes, the hold is released. True when nothing is left.
function Trial.Cancel()
    Trial.choice = nil
    return removeTrial()
end

-- A trial left over from an earlier session or another profile is removed as soon as a profile becomes active (also at the
-- login); the choice of this session ends with a profile change.
ns.E.On("ZUI_PROFILE_CHANGED", function()
    local m = mark()
    if not m then
        Trial.choice = nil
        return
    end
    if m.profile ~= DB.profileName or not Trial.choice or not ns.Layout.held then
        Trial.choice = nil
        removeTrial()
    end
end, "presets_trial")
