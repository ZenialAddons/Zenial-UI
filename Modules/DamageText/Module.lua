local ADDON, ns = ...

local E, DB, L = ns.E, ns.DB, ns.L
local DT = ns.DT

-- The damage text module: font and look of the combat numbers. Off by default; switching it off puts everything back at once
-- (world font global, font object, client settings; the hooks stay installed but do nothing). Docs: _dev/addons/ZenialUI/DAMAGE-TEXT.md
local M = ns.Modules.New("damagetext", {
    title = L("Damage Text", "Damage Text"),
    desc = L("Schrift, Größe und Farben der Kampfzahlen.", "Font, size and colours of the combat numbers."),
    group = "combat",
    default = false,
})
ns.DamageTextMod = M

-- Runs a step so that a failure of one does not stop the others; the failure goes to the log of the addon.
local function step(key, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        DT.Fail(key, err)
    end
end

local function applyAll(cfg)
    step("cvars.adopt", DT.CVars.Adopt)
    cfg = DT.Cfg() or cfg -- adopting writes into the profile; DB.Set keeps the table, this is only a safeguard
    step("world", DT.ApplyWorldFont, cfg.worldFont)
    step("look.refresh", DT.Look.Refresh, cfg)
    step("look.font", DT.Look.ApplyFont, cfg)
    step("cvars.sync", DT.CVars.Sync)
end

function M:OnEnable()
    DT.running = true
    local cfg = DT.Cfg()
    applyAll(cfg)
    step("hook", DT.Look.WaitForClient, self)
    step("texts", DT.Texts.Sync)
end

function M:OnDisable()
    step("look.off", DT.Look.Disable)
    step("world.off", DT.RestoreWorldFont)
    DT.running = false
    step("texts.off", DT.Texts.Sync)
    step("cvars.restore", DT.CVars.Restore)
end

-- path nil: the profile changed, everything is read again. Otherwise only what the setting touches.
function M:OnSettings(path)
    local cfg = DT.Cfg()
    local key = path and string.match(path, "^modules%.damagetext%.(.+)$")
    if cfg == nil then
        return
    end
    if key == nil then
        applyAll(cfg)
        step("texts", DT.Texts.Sync)
    elseif string.find(key, "^texts%.") then
        -- the crit and kill texts read their settings at each event; only the master switch changes what runs
        step("texts", DT.Texts.Sync)
    elseif key == "worldFont" then
        step("world", DT.ApplyWorldFont, cfg.worldFont)
    elseif DT.CVARS[key] then
        step("cvars.sync", DT.CVars.Sync, key)
    else
        step("look.refresh", DT.Look.Refresh, cfg)
        step("look.font", DT.Look.ApplyFont, cfg)
    end
end

-- The earliest moment the font of the profile is known: ADDON_LOADED of this addon. The engine reads DAMAGE_TEXT_FONT at login;
-- the profile of the character is only chosen at PLAYER_LOGIN (DB.Resolve), so the saved overrides of its profile are read straight
-- from the saved variables (DB.Peek). OnEnable assigns the same value again. Without the module in the profile nothing happens.
local function early(_, name)
    if name ~= ADDON then
        return
    end
    E.Off("ADDON_LOADED", early)
    local ok, err = pcall(function()
        local char, profile = DB.Peek()
        local modules = profile and profile.modules
        local saved = type(modules) == "table" and modules.damagetext
        if char and char.setupDone == true and type(saved) == "table" and saved.enabled == true
            and type(saved.worldFont) == "string" then
            DT.ApplyWorldFont(saved.worldFont)
        end
    end)
    if not ok then
        DT.Fail("early", err)
    end
end
E.On("ADDON_LOADED", early, "damagetext.early")
