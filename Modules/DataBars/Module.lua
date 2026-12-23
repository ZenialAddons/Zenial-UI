local ADDON, ns = ...

local C, E, DB, L = ns.C, ns.E, ns.DB, ns.L
local DBars = ns.DBars
local Bars, Src, Blizzard = DBars.Bars, DBars.Sources, DBars.Blizzard

-- The data bars module: own bars for experience, reputation and (hunters) pet experience on top of Blizzard's
-- status tracking bars, which are silenced once an own bar works. The bars are plain frames (never protected) in
-- layout holders of their own (xpbar, repbar, petxpbar). Updates are event driven and coalesced per bar.
local M = ns.Modules.New("databars", {
    title = L("Statusleisten", "Status bars"),
    desc = L("Eigene Leisten für Erfahrung, Ruf und Begleiter-Erfahrung.",
        "Own bars for experience, reputation and pet experience."),
    group = "interface",
    default = true,
    conflicts = { "ElvUI" },
})
ns.DataBars = M

-- event -> bars that read it
local EVENTS = {
    PLAYER_XP_UPDATE = { "xp" }, UPDATE_EXHAUSTION = { "xp" }, PLAYER_LEVEL_UP = { "xp", "pet" },
    PLAYER_MAX_LEVEL_UPDATE = { "xp" }, ENABLE_XP_GAIN = { "xp" }, DISABLE_XP_GAIN = { "xp" },
    UPDATE_FACTION = { "rep" }, UNIT_PET_EXPERIENCE = { "pet" }, UNIT_PET = { "pet" },
    PLAYER_ENTERING_WORLD = { "xp", "rep", "pet" },
}

local state = { editorOpen = false, syncing = false, petAvailable = false }
function M.State()
    return state
end

local function report(key, err)
    C.LogFailure("databars." .. key, err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end

-- True while an own experience or reputation bar is on and reads its data: only then Blizzard's bars give way.
local REPLACING = { "xp", "rep" }

function DBars.Replaced()
    for i = 1, #REPLACING do
        local key = REPLACING[i]
        local b, cfg = Bars.byKey[key], DBars.Cfg(key)
        if b and cfg and cfg.enabled == true and not b.suspended and b.works then
            return true
        end
    end
    return false
end

DBars.OnBarUpdated = function()
    Blizzard.Sync()
end

local function refresh(b)
    Bars.Update(b)
    Blizzard.Sync()
end

-- Sizes ------------------------------------------------------------------------------------------------------------

-- The size of a bar is kept in step with the layout item: no adjustment per role or situation.
DB.Adjust.Deny("modules.databars.*.width")
DB.Adjust.Deny("modules.databars.*.height")

-- The layout settled on a size (editor drag, preset, switch): the settings follow it.
local function onHolderSize(key, w, h)
    local cfg = DBars.Cfg(key)
    if not cfg then
        return
    end
    state.syncing = true
    if math.abs(cfg.width - w) > 0.01 then
        DB.Set("modules.databars." .. key .. ".width", w)
    end
    if math.abs(cfg.height - h) > 0.01 then
        DB.Set("modules.databars." .. key .. ".height", h)
    end
    state.syncing = false
    local b = Bars.byKey[key]
    if b then
        Bars.SetSize(b, w, h)
    end
end

local function applySize(key)
    local cfg = DBars.Cfg(key)
    if cfg and Bars.byKey[key] and ns.Layout.Set then
        ns.Layout.Set(Bars.LayoutId(key), { w = cfg.width, h = cfg.height })
    end
end

-- Creation and switching -------------------------------------------------------------------------------------------

local function available(key)
    return key ~= "pet" or state.petAvailable
end

local function ensure(key)
    local b = Bars.byKey[key]
    if not b then
        b = Bars.Create(key, onHolderSize)
        local item = ns.Layout.Item(Bars.LayoutId(key))
        if item and item.appliedW then
            onHolderSize(key, item.appliedW, item.appliedH)
        end
    end
    b.suspended = nil
    return b
end

local function applyEnabled(key)
    local cfg = DBars.Cfg(key)
    if not cfg or not available(key) then
        return
    end
    if cfg.enabled == true then
        local ok, b = pcall(ensure, key)
        if not ok then
            report(key, b)
            return
        end
        b.preview = state.editorOpen and not C.fighting()
        refresh(b)
    elseif Bars.byKey[key] then
        local b = Bars.byKey[key]
        b.suspended, b.preview = true, false
        refresh(b)
    else
        Blizzard.Sync()
    end
end

-- Events -------------------------------------------------------------------------------------------------------------

local function onEvent(event)
    local keys = EVENTS[event]
    for i = 1, #keys do
        local b = Bars.byKey[keys[i]]
        if b and not b.suspended then
            E.NextFrame(b.qkey, b.run)
        end
    end
end

-- Preview and editor ------------------------------------------------------------------------------------------------------

-- Every enabled bar shows sample values while the editor is open (also at maximum level, without a watched faction).
local function syncPreview()
    local on = state.editorOpen and not C.fighting()
    for i = 1, #Bars.list do
        local b = Bars.list[i]
        if b.preview ~= on then
            b.preview = on
            refresh(b)
        end
    end
end

local function onEditor(_, open)
    state.editorOpen = open == true
    syncPreview()
end

local function onCombatStart()
    for i = 1, #Bars.list do
        local b = Bars.list[i]
        if b.preview then
            b.preview = false
            refresh(b)
        end
    end
end

-- Module -----------------------------------------------------------------------------------------------------------------

-- The bars read the fill texture of a status bar (D.bar); a client without it gets a clear reason on the dashboard
-- instead of a flood of errors (a feature test, as in the castbars module).
local function requireClient()
    local probe = CreateFrame("StatusBar")
    probe:Hide()
    if type(probe.GetStatusBarTexture) ~= "function" then
        error(L("Dem Spiel fehlt StatusBar:GetStatusBarTexture.", "The game lacks StatusBar:GetStatusBarTexture."))
    end
end

function M:OnEnable()
    requireClient()
    state.petAvailable = Src.petAvailable()
    for _, key in ipairs(DBars.KEYS) do
        if available(key) and self.db[key].enabled == true then
            local ok, err = pcall(ensure, key)
            if not ok then
                report(key, err)
            end
        end
    end
    for event, keys in pairs(EVENTS) do
        local wanted = false
        for i = 1, #keys do
            wanted = wanted or available(keys[i])
        end
        if wanted then
            self:On(event, onEvent)
        end
    end
    self:On("ZUI_EDITOR", onEditor)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    state.editorOpen = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true or false
    for i = 1, #Bars.list do
        Bars.list[i].preview = state.editorOpen and not C.fighting()
        refresh(Bars.list[i])
    end
end

-- A full re-read (profile change): the sizes are not pushed into the layout. The layout holds them and gives them to the
-- settings (onHolderSize); only a change of the size setting itself writes into the layout.
local function all()
    for _, key in ipairs(DBars.KEYS) do
        applyEnabled(key)
    end
end

function M:OnSettings(path)
    if state.syncing then
        return
    end
    if not path then
        all()
        return
    end
    local key, rest = string.match(path, "^modules%.databars%.([^%.]+)%.?(.*)$")
    if not key or not DBars.defaults[key] then
        return
    end
    if rest == "" then
        applyEnabled(key)
        applySize(key)
    elseif rest == "enabled" then
        applyEnabled(key)
    elseif rest == "width" or rest == "height" then
        applySize(key)
    elseif Bars.byKey[key] then
        Bars.Style(Bars.byKey[key])
        refresh(Bars.byKey[key])
    end
end

-- Theme (accent, contrast) and performance profile change the colours: read and paint again.
local function restyle()
    for i = 1, #Bars.list do
        Bars.Style(Bars.list[i])
        Bars.Update(Bars.list[i])
    end
end
M.OnTheme = restyle
M.OnPerf = restyle
