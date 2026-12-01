local ADDON, ns = ...

local DB = ns.DB

-- Kill streak module (modules.killstreak): several kills in quick succession show a text and play a sound. The text look and motion
-- are the shared engine (ns.CombatText), the kills come from ns.CombatEvents. The files of the folder hang their parts on ns.KS.
local KS = {}
ns.KS = KS
ns.KillStreak = KS -- the name Damage Text asks (ReplacesKill)

KS.defaults = {
    -- the streak
    window = 8, -- seconds between two kills that still belong together (2-30)
    steps = "2, 3, 4, 5, 8", -- the kill counts at which a new step begins
    texts = "DOUBLE KILL!/TRIPLE KILL!/ULTRA KILL!/MEGA KILL!/MONSTER KILL!", -- one line per step, in order
    targets = "all", -- "all" or "players"
    escalate = true,
    replaceKill = true,
    text = true,
    sound = true,
    place = "fixed", -- "fixed" or "nameplate"
    -- style
    font = "heavy",
    color = { 1, 0.18, 0.12, 1 },
    gradient = true,
    color2 = { 1, 0.75, 0.1, 1 },
    size = 1.35,
    anim = "slam",
    duration = 1.6,
    alpha = 1,
    flash = false,
    -- sound
    soundMode = "single", -- "single" plays the first choice, "random" one of the list
    sounds = "announcer", -- the choices, separated by commas
    soundChannel = "Master",
    files = "", -- own files below Interface\ZenialSounds, separated by commas
    -- situations
    world = true, dungeon = true, raid = true, pvp = true,
}

DB.RegisterDefaults("modules.killstreak", KS.defaults)

-- The settings while the module runs (from the start of OnEnable to the end of OnDisable), nil otherwise.
KS.running = false
function KS.Cfg()
    local profile = DB.profile
    local modules = profile and profile.modules
    return modules and modules.killstreak
end

function KS.Active()
    if KS.running then
        return KS.Cfg()
    end
end
