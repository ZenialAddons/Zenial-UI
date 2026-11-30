local ADDON, ns = ...

local C, E, L, Dots = ns.C, ns.E, ns.L, ns.Dots

local GetTime = GetTime
local Tracker, Cast, Learn, Spells = Dots.Tracker, Dots.Cast, Dots.Learn, Dots.Spells

-- The DoT forecast service: remembers the own DoTs per enemy and tells the displays (ZUI_DOTS) when a forecast changed. It owns
-- no visible frame. The two frames it makes are event receivers: one for the own casts, one for the short window after a cast in
-- which a miss can take the dot back. A disabled module makes neither and registers nothing.
local M = ns.Modules.New("dots", {
    title = L("DoT-Prognose", "DoT forecast"),
    desc = L("Zeigt an gegnerischen Lebensbalken, wie viel Schaden deine DoTs noch verursachen.",
        "Shows on enemy health bars how much damage your DoTs will still deal."),
    group = "combat",
    default = true,
})
Dots.M = M

local KEY_TICK, KEY_FIRE = "dots.tick", "dots.fire"
local TICK = 0.25
local CAST_EVENTS = { "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_UPDATE",
    "UNIT_SPELLCAST_CHANNEL_STOP" }

local state = { castFrame = nil, avoidFrame = nil, ticking = false }

function M.State()
    return state
end

function Dots.Active()
    return M.active == true
end

local function fire()
    E.Fire("ZUI_DOTS")
end

-- The displays re-evaluate "enabled", style and content. Enable and disable only take effect for Active() after the hook
-- returns, so those two ask for it on the next frame.
local KEY_RESTYLE = "dots.restyle"

local function restyle()
    local W = Dots.Widget
    if W then
        W.Restyle()
    end
end

local function tick()
    local changed, remain = Tracker.Pass(GetTime())
    if changed then
        E.NextFrame(KEY_FIRE, fire)
    end
    if not remain then
        state.ticking = false
        E.Cancel(KEY_TICK)
    end
end

-- The tracker reports a change: the message goes out once per frame, and the ticker runs while entries exist.
local function onChange()
    E.NextFrame(KEY_FIRE, fire)
    if not state.ticking and Tracker.Count() > 0 then
        state.ticking = true
        E.Every(KEY_TICK, TICK, tick)
    end
end

local function onCombatStart()
    -- buffs of before the pull (elixir, flask, aura) changed the power: read it once more (a secret value keeps the old one)
    Learn.RefreshPower()
    Learn.StartSession()
    Learn.MarkRunning(GetTime())
end

local function onCombatEnd()
    Learn.CloseRunning(GetTime())
    Learn.RefreshPower()
    Learn.Schedule()
end

local function onEquipment()
    if not C.fighting() then
        Learn.RefreshPower()
    end
end

local function onWorld()
    Tracker.Reset()
    if not C.fighting() then
        Learn.RefreshPower()
    end
end

-- Only while some entry is bound to a token (unreadable guid) the events that unbind tokens are registered.
local TOKEN_EVENTS = { { "PLAYER_TARGET_CHANGED", nil }, { "PLAYER_FOCUS_CHANGED", nil },
    { "NAME_PLATE_UNIT_ADDED", nil }, { "NAME_PLATE_UNIT_REMOVED", nil } }

local function onTarget()
    Cast.ClearToken("target")
    Tracker.Unbind("target")
end

local function onFocus()
    Cast.ClearToken("focus")
    Tracker.Unbind("focus")
end

local function onSpellText(_, spellID)
    spellID = C.plain(spellID)
    if type(spellID) == "number" then
        Spells.Forget(spellID)
    end
end

-- The spell book changed: the cache is made again, but not in the middle of a fight.
local function onSpells()
    E.AfterCombat("dots.spells", Spells.Wipe)
end

-- The level values of the cache (tick and direct part per level) are made again after a level up as well.
local function onLevelUp()
    onSpells()
end

local function onPlate(_, token)
    if type(token) == "string" and not C.secret(token) then
        Cast.ClearToken(token)
        Tracker.Unbind(token)
    end
end

local function tokenEvents(on)
    for i = 1, #TOKEN_EVENTS do
        local event, fn = TOKEN_EVENTS[i][1], TOKEN_EVENTS[i][2]
        if on then
            E.On(event, fn, M.id)
        else
            E.Off(event, fn)
        end
    end
end

TOKEN_EVENTS[1][2], TOKEN_EVENTS[2][2] = onTarget, onFocus
TOKEN_EVENTS[3][2], TOKEN_EVENTS[4][2] = onPlate, onPlate

function M:OnEnable()
    Tracker.RefreshSettings()
    if not state.castFrame then
        state.castFrame = CreateFrame("Frame")
        state.avoidFrame = CreateFrame("Frame")
    end
    E.UnitEvents(state.castFrame, M.id, "player", CAST_EVENTS, Cast.OnCast)
    Cast.Attach(state.avoidFrame)
    Tracker.SetBindHook(tokenEvents)
    Tracker.SetNotify(onChange)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    self:On("PLAYER_REGEN_ENABLED", onCombatEnd)
    self:On("PLAYER_ENTERING_WORLD", onWorld)
    self:On("SPELLS_CHANGED", onSpells)
    self:On("PLAYER_LEVEL_UP", onLevelUp)
    self:On("SPELL_TEXT_UPDATE", onSpellText)
    self:On("PLAYER_EQUIPMENT_CHANGED", onEquipment)
    if not C.fighting() then
        Learn.RefreshPower()
    end
    Dots.Refresh.Apply(true)
    E.NextFrame(KEY_RESTYLE, restyle)
end

function M:OnDisable()
    Dots.Refresh.Apply(false)
    E.Cancel(KEY_TICK)
    state.ticking = false
    Learn.Cancel()
    Tracker.SetNotify(nil)
    Cast.Detach()
    if state.castFrame then
        E.ReleaseUnitFrame(state.castFrame)
    end
    Tracker.Reset()
    Tracker.SetBindHook(nil)
    fire()
    E.NextFrame(KEY_RESTYLE, restyle)
end

-- Caution changed: the kill values of every entry are made again.
function M:OnSettings()
    Tracker.RefreshSettings()
    Tracker.Recompute(GetTime())
    E.NextFrame(KEY_FIRE, fire)
    Dots.Refresh.Apply()
    restyle()
end
