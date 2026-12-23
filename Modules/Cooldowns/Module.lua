local ADDON, ns = ...

local C, E, L, CD = ns.C, ns.E, ns.L, ns.CD

-- The cooldown module: up to four cooldown groups and the alert row (procs and short-lived hints). No secure frames, so the module
-- switches off without a reload: OnDisable hides everything and the module registry removes every event.
local M = ns.Modules.New("cooldowns", {
    title = L("Cooldowns und Procs", "Cooldowns and procs"),
    desc = L("Cooldown-Gruppen mit Zauber-Symbolen, Klassenvorlagen und eine Hinweisreihe für Procs und Resets.",
        "Cooldown groups with spell icons, class templates and an alert row for procs and resets."),
    wizard = L("Zauber-Symbole mit ihren Abklingzeiten und eine Hinweisreihe für Procs.",
        "Spell icons with their cooldowns and an alert row for procs."),
    group = "combat",
    default = true,
})
ns.Cooldowns = M

local KEY_PASS, KEY_REFRESH = "zui_cooldowns_pass", "zui_cooldowns_refresh"
local KEY_TALENTS, KEY_BLIZZ = "zui_cooldowns_talents", "zui_cooldowns_blizzlists"
local WORLD_SETTLE = 5      -- seconds after entering the world in which talent events are noise

-- Everything the module owns lives here; tests read it through M.State().
local state = { active = false, dormant = false, editorOpen = false, previewing = false, procEvents = false,
    castFrame = nil }
function M.State()
    return state
end

-- Updates ------------------------------------------------------------------------------------------------------------------

-- One pass over every visible icon, at most once per frame however many events came in. The alerts go first: a reset
-- is known by the time an icon reports ready.
local function pass()
    if state.active then
        CD.AlertsPass()
        CD.UpdateGroups()
    end
end

-- The one handler of both cooldown events.
local function onCooldown()
    E.NextFrame(KEY_PASS, pass)
end

-- UNIT_SPELLCAST_SUCCEEDED of the player (unit event on a frame of its own, so no other unit reaches it).
local function onCast(...)
    CD.AlertsCast(...)
    E.NextFrame(KEY_PASS, pass)
end

-- The cooldown widget says a swipe ran out (the same way Blizzard's cooldown viewer notices it).
function CD.OnCooldownDone()
    if state.active then
        E.NextFrame(KEY_PASS, pass)
    end
end

local function initClass()
    CD.InitClass(ns.Situation and ns.Situation.role)
end

-- True when an enabled group follows a list of Blizzard's cooldown manager.
local function followsBlizzard()
    for n = 1, CD.GROUPS do
        local g = CD.groups[n]
        if g and g.on and CD.Source(n) ~= "own" then
            return true
        end
    end
    return CD.TrackedEl.FollowsBlizzard()
end

-- The spell book or the talents changed: templates may apply now, the known spells are asked again.
local refreshSpells
refreshSpells = function()
    if not state.active then
        return
    end
    initClass()
    -- Blizzard's lists are read out of combat only; in combat the cache answers and the read follows after combat
    if C.inCombat() then
        if followsBlizzard() then
            E.AfterCombat(KEY_BLIZZ, refreshSpells)
        end
    else
        CD.BlizzardRead()
    end
    CD.TrackedEl.Sync()
    local changed = false
    for n = 1, CD.GROUPS do
        local g = CD.groups[n]
        -- a spell book event that left the known spells of the list as they were (stance and form changes) rebinds nothing
        if g and g.on and (g.sig == nil or g.sig ~= CD.GroupSig(g)) then
            CD.RebuildGroup(g)
            changed = true
        end
    end
    if changed and CD.ProcState.on then
        CD.ProcsRebuild()
    end
    CD.Watch.Refresh()
    CD.AlertsDirty()
end

-- The client's cooldown manager has its data (static, class and specialisation).
local function refreshViewer()
    if state.active then
        CD.Watch.Refresh()
    end
end

-- The spell book, Blizzard's lists, the world and the manager's data: every event of a frame lands in one refresh, which
-- reads the lists once and adds what each kind of event needs on top. due holds what the coming refresh has to do.
local due = { spells = false, lists = false, world = false, viewer = false }

local function refreshDue()
    local spells, lists, world, viewer = due.spells, due.lists, due.world, due.viewer
    due.spells, due.lists, due.world, due.viewer = false, false, false, false
    if not state.active then
        return
    end
    local ran = false
    if spells or world then
        refreshSpells()
        ran = true
        -- entering the world: the procs are built again whether the groups changed or not
        if world and CD.ProcState.on then
            CD.ProcsRebuild()
        end
    end
    -- Blizzard's lists are read out of combat: at once (once only, when the spell book was not asked already), else
    -- after combat
    if lists then
        if C.inCombat() then
            E.AfterCombat(KEY_BLIZZ, refreshSpells)
        elseif not ran then
            refreshSpells()
            ran = true
        end
    end
    -- the full refresh asks the watch again already
    if viewer and not ran then
        refreshViewer()
    end
end

local function request(what)
    due[what] = true
    E.NextFrame(KEY_REFRESH, refreshDue)
end

-- Blizzard's lists may have changed (data loaded, hotfix, the settings window of the manager closed): read them again,
-- bundled per frame and run out of combat.
local function onBlizzLists()
    request("lists")
end

local function onSpells()
    request("spells")
end

local function onWorld()
    -- cooldowns may have been reset by the zone change: nothing running before counts
    state.worldAt = GetTime()
    CD.AlertsReset()
    request("world")
end

-- A talent or specialisation change may have shortened cooldowns: the learned durations go, the abilities stay. The
-- burst of these events around entering the world is not a change.
local TALENT_EVENTS = { "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE", "ACTIVE_PLAYER_SPECIALIZATION_CHANGED" }

local function dropDurations()
    if state.active and (not state.worldAt or GetTime() - state.worldAt > WORLD_SETTLE) then
        CD.Watch.ForgetDurations()
        CD.AlertsReset()
    end
end

local function onTalents()
    E.NextFrame(KEY_TALENTS, dropDurations)
end

-- notify.* changed (the proc of a spell switched off, icon states, notifications on or off).
local function onSettingChanged(_, path)
    if state.active and type(path) == "string" and string.find(path, "^notify") then
        CD.StatesSync()
        if CD.ProcState.on then
            CD.ProcsReconcile()
        end
    end
end

local function onViewer()
    request("viewer")
    request("lists")
end

-- The settings window of the manager closed (EventRegistry; OnDataChanged is not used: it fires while the player edits).
local function hookSettingsWindow()
    if state.registry or type(EventRegistry) ~= "table" or type(EventRegistry.RegisterCallback) ~= "function" then
        return
    end
    state.registry = C.guard("cooldowns.registry", function()
        EventRegistry:RegisterCallback("CooldownViewerSettings.OnHide", onBlizzLists, "ZenialUICooldowns")
        return true
    end) == true
end

local function onAddonLoaded(_, name)
    if name == "Blizzard_CooldownViewer" then
        hookSettingsWindow()
        CD.BlizzBars.Sync()
        onBlizzLists()
    end
end

-- Procs ---------------------------------------------------------------------------------------------------------------------

local function syncProcs()
    local cfg = CD.Procs()
    local want = cfg ~= nil and cfg.enabled == true and state.active
    if want then
        if not CD.ProcState.on then
            CD.ProcsStart()
            CD.ProcsRebuild()
        end
        if not state.procEvents then
            state.procEvents = true
            E.On("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", CD.ProcShow, M.id)
            E.On("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", CD.ProcHide, M.id)
        end
    else
        if state.procEvents then
            state.procEvents = false
            E.Off("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", CD.ProcShow)
            E.Off("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", CD.ProcHide)
        end
        if CD.ProcState.on then
            CD.ProcsStop()
        end
    end
end

-- Preview and editor --------------------------------------------------------------------------------------------------------

-- Sample icons while the layout editor is open (out of combat only), so the groups and the procs can be placed.
local function syncPreview()
    local want = state.active and state.editorOpen and not C.fighting()
    if want ~= state.previewing then
        state.previewing = want
        CD.SetGroupPreview(want)
        CD.SetProcPreview(want)
        CD.TrackedEl.SetPreview(want)
    end
end

local function onEditor(_, open)
    state.editorOpen = open == true
    syncPreview()
end

local function alphaAll()
    for n = 1, CD.GROUPS do
        local g = CD.groups[n]
        if g and g.on then
            CD.ApplyAlpha(g)
        end
    end
    CD.ProcsAlpha()
    CD.TrackedEl.Alpha()
end

-- Combat starts: the samples go away at once, in the handler itself.
local function onCombatStart()
    syncPreview()
    alphaAll()
end

local function onCombatEnd()
    syncPreview()
    alphaAll()
    CD.TrackedEl.Complete()
end

-- Enable and disable ----------------------------------------------------------------------------------------------------------

local COOLDOWN_EVENTS = { "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_CHARGES" }
local SPELL_EVENTS = { "SPELLS_CHANGED", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED",
    "PLAYER_SPECIALIZATION_CHANGED", "ACTIVE_PLAYER_SPECIALIZATION_CHANGED" }

-- A client without the spell cooldown API cannot show cooldowns; the module then stays dormant: no frame, no layout item,
-- no event (capability test, not a version check).
local function hasSpellApi()
    return type(C_Spell) == "table" and type(C_Spell.GetSpellCooldown) == "function"
end

function M:OnEnable()
    state.dormant = not hasSpellApi()
    if state.dormant then
        return
    end
    state.active = true
    initClass()
    CD.StartGroups()
    syncProcs()
    CD.AlertsStart()
    CD.StatesStart()
    CD.Watch.Refresh()
    CD.TrackedEl.Sync()
    for _, event in ipairs(COOLDOWN_EVENTS) do
        self:On(event, onCooldown)
    end
    for _, event in ipairs(SPELL_EVENTS) do
        self:On(event, onSpells)
    end
    -- unknown events are refused quietly (pcall inside the registration)
    self:On("COOLDOWN_VIEWER_DATA_LOADED", onViewer)
    self:On("COOLDOWN_VIEWER_TABLE_HOTFIXED", onBlizzLists)
    self:On("ADDON_LOADED", onAddonLoaded)
    self:On("ADDON_RESTRICTION_STATE_CHANGED", CD.TrackedEl.Complete)
    hookSettingsWindow()
    self:On("ZUI_WATCH_CHANGED", CD.AlertsDirty)
    self:On("ZUI_SETTING_CHANGED", onSettingChanged)
    for _, event in ipairs(TALENT_EVENTS) do
        self:On(event, onTalents)
    end
    if not state.castFrame then
        state.castFrame = CreateFrame("Frame")
    end
    E.UnitEvents(state.castFrame, M.id, "player", { "UNIT_SPELLCAST_SUCCEEDED" }, onCast)
    self:On("PLAYER_ENTERING_WORLD", onWorld)
    self:On("ZUI_EDITOR", onEditor)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    self:On("PLAYER_REGEN_ENABLED", onCombatEnd)
    state.editorOpen = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true or false
    syncPreview()
    CD.UpdateGroups()
    CD.BlizzBars.Sync()
end

function M:OnDisable()
    state.active = false
    state.previewing = false
    state.procEvents = false
    CD.SetGroupPreview(false)
    CD.SetProcPreview(false)
    CD.StopGroups()
    CD.StatesStop()
    CD.ProcsStop()
    CD.HintsClear()
    CD.AlertsStop()
    CD.Watch.Clear()
    CD.TrackedEl.Stop()
    -- Blizzard's bars come back (after combat when it is combat now)
    CD.BlizzBars.Sync()
end

-- Settings ---------------------------------------------------------------------------------------------------------------------

local function fullRefresh()
    initClass()
    CD.StartGroups()
    CD.StatesSync()
    CD.Watch.Refresh()
    CD.TrackedEl.Sync()
    syncProcs()
    if CD.ProcState.on then
        CD.ProcsStyle()
    end
    syncPreview()
    CD.BlizzBars.Sync()
end

function M:OnSettings(path)
    if not state.active then
        return
    end
    if not path then
        fullRefresh()
        return
    end
    local n, key = string.match(path, "^modules%.cooldowns%.groups%.(%d)%.([^%.]+)")
    if n then
        CD.GroupSetting(tonumber(n), key)
        if key == "enabled" or key == "spells" or key == "source" then
            CD.Watch.Refresh()
        end
        if key == "enabled" or key == "source" then
            CD.BlizzBars.Sync() -- Blizzard's bar is hidden only while a group shows its list
        end
        if key == "source" and CD.ProcState.on then
            CD.ProcsRebuild()
        end
        return
    end
    if path == "modules.cooldowns.hideBlizzard" then
        CD.BlizzBars.Sync()
        return
    end
    if string.find(path, "^modules%.cooldowns%.tracked%u%a*%.") then
        CD.TrackedEl.Sync()
        return
    end
    key = string.match(path, "^modules%.cooldowns%.procs%.(.+)$")
    if key == "enabled" then
        syncProcs()
    elseif key == "visibility" then
        CD.ProcsAlpha()
    elseif key and CD.ProcState.on then
        CD.ProcsStyle()
    end
end

function M:OnTheme()
    if state.active then
        CD.RestyleGroups()
        CD.ProcsStyle()
    end
end

function M:OnPerf()
    if state.active then
        CD.RestyleGroups()
        CD.ProcsStyle()
    end
end
