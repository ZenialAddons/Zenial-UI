local ADDON, ns = ...

local C, DB, L = ns.C, ns.DB, ns.L

local ipairs = ipairs

-- Shared base of the skins module (modules.skins): defaults, the registry of its areas and the helpers every area
-- uses. The module restyles Blizzard's quest tracker, micro menu, loot window, alerts, mirror timers, damage meter and
-- bag window. Rules for all
-- of them: restyle, never rebuild or move; post-hooks only (the one exception is the position of the quest tracker and
-- the damage meter: two layout items of Layout/Systems.lua, switched by trackerLayout and damagemeterLayout, independent
-- of the switches of the areas); no Blizzard function is called to change state; every
-- step is guarded. Each area has its own switch and its own circuit breaker (the guard key "skins.<area>"): when it
-- trips, only that area stops, and the failure log of the diagnostics page names it.
local SK = {
    AREAS = { "tracker", "micromenu", "loot", "alerts", "mirror", "damagemeter", "bags", "character", "spells", "professions" },
    areas = {},
}
ns.Skins = SK

SK.defaults = {
    tracker = true,
    trackerBackground = false,
    trackerHeader = true,
    trackerLayout = true,
    trackerZoneFirst = true,
    trackerColors = false,
    trackerSoundObjective = false,
    trackerSoundObjectiveKey = "chime",
    trackerSoundQuest = false,
    trackerSoundQuestKey = "bell",
    trackerAuto = false,
    trackerAutoSkipDone = false,
    trackerAutoSkipLow = false,
    trackerAutoSkipRepeat = false,
    damagemeterLayout = true,
    micromenu = true,
    micromenuPanel = true,
    micromenuButtons = false,
    loot = true,
    alerts = true,
    mirror = true,
    damagemeter = true,
    damagemeterBars = true,
    damagemeterPanel = true,
    bags = true,
    bagbarButtons = false,
    character = false,
    spells = false,
    professions = false,
}

DB.RegisterDefaults("modules.skins", SK.defaults)

-- Which area a setting below modules.skins belongs to.
SK.SETTING_AREA = {
    tracker = "tracker", trackerBackground = "tracker", trackerHeader = "tracker",
    trackerZoneFirst = "tracker", trackerColors = "tracker", trackerSoundObjective = "tracker",
    trackerSoundObjectiveKey = "tracker", trackerSoundQuest = "tracker", trackerSoundQuestKey = "tracker",
    trackerAuto = "tracker", trackerAutoSkipDone = "tracker", trackerAutoSkipLow = "tracker",
    trackerAutoSkipRepeat = "tracker", micromenu = "micromenu", micromenuPanel = "micromenu",
    micromenuButtons = "micromenu", loot = "loot", alerts = "alerts", mirror = "mirror", damagemeter = "damagemeter", damagemeterBars = "damagemeter",
    damagemeterPanel = "damagemeter", bags = "bags", bagbarButtons = "bags",
    character = "character", spells = "spells", professions = "professions",
}

SK.TITLES = {
    tracker = L("Questtracker", "Quest tracker"),
    micromenu = L("Mikromenü", "Micro menu"),
    loot = L("Beutefenster", "Loot window"),
    alerts = L("Meldungen", "Alerts"),
    mirror = L("Spiegel-Timer", "Mirror timers"),
    damagemeter = L("Schadensmesser", "Damage meter"),
    bags = L("Taschen", "Bags"),
    character = L("Charakterfenster", "Character window"),
    spells = L("Zauberbuch und Talente", "Spellbook and talents"),
    professions = L("Berufe und Lehrer", "Professions and trainers"),
}

-- The settings of the module (nil while the profile is not loaded).
function SK.Cfg()
    local profile = DB.profile
    local modules = profile and profile.modules
    return modules and modules.skins
end

function SK.Key(area)
    return "skins." .. area
end

-- The settings while the area is switched on and its breaker is closed, nil otherwise.
function SK.Switch(area)
    if C.broken[SK.Key(area)] then
        return nil
    end
    local cfg = SK.Cfg()
    if cfg and cfg[area] == true then
        return cfg
    end
end

-- The same while the module runs (the registry sets that only after OnEnable returned): every hook of every area
-- starts with this.
function SK.Active(area)
    local M = ns.SkinsMod
    if M and M.active == true then
        return SK.Switch(area)
    end
end

-- Runs fn under the area's own breaker.
function SK.Run(area, fn, ...)
    return C.guard(SK.Key(area), fn, ...)
end

-- Installs one post-hook for an area: hooksecurefunc(target, name, fn) or, without a target, of the global function.
-- The hook does nothing while the area is off or broken, and its errors stay inside the area's breaker.
function SK.Hook(area, target, name, fn)
    C.guard(SK.Key(area) .. ".hook." .. name, function()
        local function hook(...)
            if SK.Active(area) then
                C.guard(SK.Key(area), fn, ...)
            end
        end
        if target then
            _G.hooksecurefunc(target, name, hook)
        else
            _G.hooksecurefunc(name, hook)
        end
        return true
    end)
end

-- A hook that has to be set once per object: the set of what was done lives with the area.
function SK.Once(set, object)
    if set[object] then
        return false
    end
    set[object] = true
    return true
end

-- area definition: { Install = fn() (hooks, once), Apply = fn(cfg) (styles what exists), Restore = fn() (takes back what
-- can be taken back) }. Registered by the area files, run by the module.
function SK.Register(area, def)
    SK.areas[area] = def
end

-- Installs and applies one area; the client's frames it needs are looked up here, so a missing one is a failure of
-- this area alone.
function SK.Setup(area)
    local def = SK.areas[area]
    local cfg = SK.Switch(area)
    if not def or not cfg then
        return false
    end
    return SK.Run(area, function()
        def.Install()
        def.Apply(cfg)
        return true
    end) == true
end

function SK.Restore(area)
    local def = SK.areas[area]
    if def and def.Restore then
        C.guard(SK.Key(area) .. ".restore", def.Restore)
    end
end

-- The area follows its switch: on starts it, off takes back what can be taken back.
function SK.Refresh(area)
    if SK.Switch(area) then
        SK.Setup(area)
    else
        SK.Restore(area)
    end
end

function SK.SetupAll()
    for _, area in ipairs(SK.AREAS) do
        SK.Setup(area)
    end
end
