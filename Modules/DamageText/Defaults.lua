local ADDON, ns = ...

local DB, L = ns.DB, ns.L

-- Shared base of the damage text module (modules.damagetext): defaults, the lists of choices and the table that says which
-- setting lives in which client setting (CVar). The other files of the folder hang their functions on ns.DT.
--
-- Two things are changed, both only through what addon code may touch (docs: _dev/addons/ZenialUI/DAMAGE-TEXT.md):
--   the numbers over enemies (drawn by the engine): the font file (DAMAGE_TEXT_FONT) and client settings (CVars);
--   the combat text on the player (Blizzard_CombatText): the font object CombatTextFont and post-hooks on its two functions.
-- No table of Blizzard's combat text is ever written (taint): the hooks only call widget methods of the font strings.
local DT = {
    -- Blizzard's own values (CombatTextConstants, CombatTextTypeInfo): the module reads none of them at run time, the defaults
    -- below equal them so that "all at default" means "no hook does anything".
    BLIZZARD = { messageHeight = 25, critMin = 30, critPop = 2, scaleTime = 0.05, shrinkTime = 0.2,
        physical = { 1, 0.1, 0.1 }, spell = { 0.79, 0.3, 0.85 }, heal = { 0.1, 1, 0.1 } },
    COLOR_TOLERANCE = 0.01,
}
ns.DT = DT

-- The size of a crit text: the size of the combat text on the player times 1.2, rounded (25 gives 30). The saved "critSize" is not read.
function DT.CritSize(cfg)
    return math.floor(cfg.selfSize * 1.2 + 0.5)
end

DT.defaults = {
    -- numbers over enemies
    worldFont = "keep",
    worldScale = 1,
    worldGravity = 0.5,
    worldDuration = 1,
    showDamage = true,
    showHealing = true,
    showPeriodic = true,
    showPet = true,
    -- combat text on the player
    selfShow = true,
    selfFont = "keep",
    selfOutline = "keep",
    selfShadow = "keep",
    selfMonochrome = false,
    selfSize = 25,
    critSize = 30,
    critPop = 2,
    critColorOn = false,
    critColor = { 1, 0.85, 0.2, 1 },
    colorsOn = false,
    colorPhysical = { 1, 0.1, 0.1, 1 },
    colorSpell = { 0.79, 0.3, 0.85, 1 },
    colorHeal = { 0.1, 1, 0.1, 1 },
    evDodge = true,
    evReduction = true,
    evAuras = false,
    evCombat = false,
    evReactives = true,
    evEnergy = false,
    evLowHealth = true,
    floatMode = "up",
    -- crit, heal crit and kill texts (Texts.lua). Off until the master switch is on; the lines of a text list are separated by line breaks.
    texts = {
        enabled = false,
        place = "nameplate",
        plateSize = 1,
        maxEffects = 3,
        spacing = 60,
        combine = false,
        world = true, dungeon = true, raid = true, pvp = true,
        crit = { show = true, font = "standard", color = { 0.98, 0.8, 0.12, 1 }, gradient = false,
            color2 = { 1, 0.45, 0.1, 1 }, size = 1, anim = "pop", duration = 0.85, alpha = 1,
            text = "CRIT HAPPENS!\nIN YOUR FACE!\nTHAT'S GOTTA HURT!\nGET BONKED!\nBOOM!\nRIGHT IN THE FACE!\nCRITICAL DAMAGE!"
                .. "\nSMACKDOWN!\nTAKE THAT!\nFULL FORCE!" },
        heal = { show = false, font = "standard", color = { 0.45, 0.9, 0.54, 1 }, gradient = false,
            color2 = { 0.8, 1, 0.6, 1 }, size = 1, anim = "rise", duration = 0.85, alpha = 1,
            text = "HEAL CRIT!\nBIG HEAL!\nTOPPED UP!" },
        kill = { show = true, font = "standard", color = { 1, 0.36, 0.06, 1 }, gradient = false,
            color2 = { 1, 0.8, 0.1, 1 }, size = 1, anim = "pop", duration = 0.85, alpha = 1, flash = false,
            text = "BACK TO ORGRIMMAR!\nGO TAKE A SHOWER!\nNIGHT NIGHT!\nSKILL ISSUE!\nBACK TO THE GRAVEYARD!\nGG, GET REKT!"
                .. "\nRESPAWN SIMULATOR!\nNO MORE LAG FOR YOU!\nLOOT PINATA!\nSIT DOWN!" },
    },
}

DB.RegisterDefaults("modules.damagetext", DT.defaults)

-- The settings that live in a client setting. bases: the CVar names without suffix; the module looks for "<name>_v2" first and
-- "<name>" second, reads the first that exists and writes every one that exists. kind: "number", "bool" (any of the bases
-- on counts as on when read; "1" / "0" written) or "mode" (the float direction, values 1 up, 2 down, 3 arc).
DT.CVARS = {
    worldScale = { bases = { "WorldTextScale" }, kind = "number" },
    worldGravity = { bases = { "WorldTextGravity" }, kind = "number" },
    worldDuration = { bases = { "WorldTextRampDuration" }, kind = "number" },
    showDamage = { bases = { "floatingCombatTextCombatDamage" }, kind = "bool" },
    showHealing = { bases = { "floatingCombatTextCombatHealing" }, kind = "bool" },
    showPeriodic = { bases = { "floatingCombatTextCombatLogPeriodicSpells" }, kind = "bool" },
    showPet = { bases = { "floatingCombatTextPetMeleeDamage", "floatingCombatTextPetSpellDamage" }, kind = "bool" },
    selfShow = { bases = { "enableFloatingCombatText" }, kind = "bool" },
    evDodge = { bases = { "floatingCombatTextDodgeParryMiss" }, kind = "bool" },
    evReduction = { bases = { "floatingCombatTextDamageReduction" }, kind = "bool" },
    evAuras = { bases = { "floatingCombatTextAuras" }, kind = "bool" },
    evCombat = { bases = { "floatingCombatTextCombatState" }, kind = "bool" },
    evReactives = { bases = { "floatingCombatTextReactives" }, kind = "bool" },
    evEnergy = { bases = { "floatingCombatTextEnergyGains", "floatingCombatTextPeriodicEnergyGains" }, kind = "bool" },
    evLowHealth = { bases = { "floatingCombatTextLowManaHealth" }, kind = "bool" },
    floatMode = { bases = { "floatingCombatTextFloatMode" }, kind = "mode" },
}
-- The order the settings are walked in (adopting, writing): stable, so that tests and the failure log read the same every time.
DT.CVAR_ORDER = { "worldScale", "worldGravity", "worldDuration", "showDamage", "showHealing", "showPeriodic", "showPet",
    "selfShow", "evDodge", "evReduction", "evAuras", "evCombat", "evReactives", "evEnergy", "evLowHealth", "floatMode" }

DT.OUTLINES = {
    { "keep", L("Nicht ändern", "Don't change") },
    { "none", L("Keine", "None") },
    { "outline", L("Dünn", "Thin") },
    { "thick", L("Dick", "Thick") },
}
DT.SHADOWS = {
    { "keep", L("Nicht ändern", "Don't change") },
    { "none", L("Keiner", "None") },
    { "soft", L("Weich", "Soft") },
    { "strong", L("Stark", "Strong") },
}
DT.FLOAT_MODES = {
    { "up", L("Nach oben", "Upwards") },
    { "down", L("Nach unten", "Downwards") },
    { "arc", L("Im Bogen", "In an arc") },
}
DT.OUTLINE_FLAGS = { none = "", outline = "OUTLINE", thick = "THICKOUTLINE" }
DT.SHADOW_OFFSETS = { none = { 0, 0 }, soft = { 1, -1 }, strong = { 2, -2 } }
DT.MODE_FROM_CVAR = { ["1"] = "up", ["2"] = "down", ["3"] = "arc" }
DT.MODE_TO_CVAR = { up = "1", down = "2", arc = "3" }

-- The settings of the module (nil while the profile is not loaded).
function DT.Cfg()
    local profile = DB.profile
    local modules = profile and profile.modules
    return modules and modules.damagetext
end

-- The settings while the module runs (from the start of OnEnable to the end of OnDisable), nil otherwise.
DT.running = false
function DT.Active()
    if DT.running then
        return DT.Cfg()
    end
end

-- What a client setting reports to the log: the failure log of the addon (diagnostics page).
function DT.Fail(key, err)
    ns.C.LogFailure("damagetext." .. key, err)
end
