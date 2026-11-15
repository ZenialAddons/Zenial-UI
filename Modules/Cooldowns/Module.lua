local ADDON, ns = ...

local C, E, DB, L, CD = ns.C, ns.E, ns.DB, ns.L, ns.CD

-- The cooldown module: up to four cooldown groups and the central proc display. No secure frames, so the module
-- switches off without a reload: OnDisable hides everything and the module registry removes every event.
local M = ns.Modules.New("cooldowns", {
    title = L("Cooldowns und Procs", "Cooldowns and procs"),
    desc = L("Cooldown-Gruppen mit Zauber-Symbolen, Klassenvorlagen und eine zentrale Anzeige für Procs.",
        "Cooldown groups with spell icons, class templates and a central display for procs."),
    group = "combat",
    default = true,
})
ns.Cooldowns = M

local KEY_PASS, KEY_SPELLS, KEY_WORLD = "zui_cooldowns_pass", "zui_cooldowns_spells", "zui_cooldowns_world"

-- Everything the module owns lives here; tests read it through M.State().
local state = { active = false, dormant = false, editorOpen = false, previewing = false, procEvents = false }
function M.State()
    return state
end

-- Updates ------------------------------------------------------------------------------------------------------------------

-- One pass over every visible icon, at most once per frame however many events came in.
local function pass()
    if state.active then
        CD.UpdateGroups()
    end
end

local function onCooldown()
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

-- The spell book or the talents changed: templates may apply now, the known spells are asked again.
local function refreshSpells()
    if not state.active then
        return
    end
    initClass()
    for n = 1, CD.GROUPS do
        local g = CD.groups[n]
        if g and g.on then
            CD.RebuildGroup(g)
        end
    end
end

local function onSpells()
    E.NextFrame(KEY_SPELLS, refreshSpells)
end

local function refreshWorld()
    if not state.active then
        return
    end
    refreshSpells()
    if CD.ProcState.on then
        CD.ProcsRebuild()
    end
end

local function onWorld()
    E.NextFrame(KEY_WORLD, refreshWorld)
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
end

-- Combat starts: the samples go away at once, in the handler itself.
local function onCombatStart()
    syncPreview()
    alphaAll()
end

local function onCombatEnd()
    syncPreview()
    alphaAll()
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
    for _, event in ipairs(COOLDOWN_EVENTS) do
        self:On(event, onCooldown)
    end
    for _, event in ipairs(SPELL_EVENTS) do
        self:On(event, onSpells)
    end
    self:On("PLAYER_ENTERING_WORLD", onWorld)
    self:On("ZUI_EDITOR", onEditor)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    self:On("PLAYER_REGEN_ENABLED", onCombatEnd)
    state.editorOpen = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true or false
    syncPreview()
    CD.UpdateGroups()
end

function M:OnDisable()
    state.active = false
    state.previewing = false
    state.procEvents = false
    CD.SetGroupPreview(false)
    CD.SetProcPreview(false)
    CD.StopGroups()
    CD.ProcsStop()
end

-- Settings ---------------------------------------------------------------------------------------------------------------------

local function fullRefresh()
    initClass()
    CD.StartGroups()
    syncProcs()
    if CD.ProcState.on then
        CD.ProcsStyle()
    end
    syncPreview()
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
        return
    end
    key = string.match(path, "^modules%.cooldowns%.procs%.(.+)$")
    if key == "enabled" then
        syncProcs()
    elseif key == "hideOutOfCombat" then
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
