local ADDON, ns = ...

local C, E, L, RM = ns.C, ns.E, ns.L, ns.RM
local Ev, Bars, GroupButton = RM.Eval, RM.Bars, RM.GroupButton

local type, pairs, tonumber = type, pairs, tonumber

-- The reminder module (REMINDERS-PLAN.md): what is missing or about to run out, on four bars. Event driven and bundled: events
-- mark the state dirty, one short delay bundles them into one evaluation, and a single wake-up waits for the next moment
-- something can change (a buff entering its warning time, the weapon poll, the group refresh). No clock per icon: the time
-- left runs in the cooldown widget. In combat the auras are not read (no aura reminder then); weapons and tracking stay.
-- Without an entry that is on, nothing runs except the look at the player's own auras and casts that switches a used
-- consumable on. Switched off, the module registers no event and shows no frame. ZenialUI.Owns("reminders") is true while it
-- runs: ZENIAL Utility then leaves its warning bars off.
local M = ns.Modules.New("reminders", {
    title = L("Erinnerungen", "Reminders"),
    desc = L("Zeigt, was fehlt oder gleich abläuft: Stärkungen, Waffenverzauberungen und Gifte, Aufspüren und Verbrauchsmaterial.",
        "Shows what is missing or about to run out: buffs, weapon enchantments and poisons, tracking and consumables."),
    wizard = L("Erinnert an fehlende Stärkungen, Gifte und Verbrauchsmaterial.",
        "Reminds you of missing buffs, poisons and consumables."),
    group = "combat",
    default = true,
})
ns.Reminders = M

local DEBOUNCE = 0.2        -- seconds that bundle events into one evaluation
local WEAPON_POLL = 5       -- seconds between two looks at the weapons (an enchant running out has no event)
local GROUP_INTERVAL = 3    -- at most one group count per three seconds from group aura events
local GROUP_REFRESH = 10    -- range has no event: a group gets a fresh count every so often
local LOCK_RETRY = 1        -- the secret state of the auras can outlast combat, and its end has no event
local STONE_WAIT, FRESH = 1, 5
local KEY_DEBOUNCE, KEY_WAKE = "reminders.debounce", "reminders.wake"

local state = {
    active = false, ctx = Ev.NewContext(), dirty = false, debouncing = false, wakeAt = nil,
    groupDirty = true, groupAt = nil, groupEvents = false,
    ignored = {}, fired = {}, seen = {},
    stoneAt = nil, stoneBefore = { main = nil, off = nil }, stoneFrom = { main = nil, off = nil },
    editorOpen = false, previewing = false, updates = 0, frame = nil,
}
M.state = state

local INFO = {} -- the info table of the notification (reused, no spell: the per-spell switches belong to the old reminder)

local function reader()
    return state.ctx.read
end

local function now()
    return reader().now()
end

local function fighting()
    return reader().fighting()
end

local function catalog()
    return (RM.Catalog(RM.Class()))
end

-- Scheduling --------------------------------------------------------------------------------------------------------------

local update

local function onDebounce()
    E.Cancel(KEY_DEBOUNCE)
    state.debouncing = false
    update()
end

local function onWake()
    E.Cancel(KEY_WAKE)
    state.wakeAt = nil
    update()
end

-- Marks the state dirty; one evaluation follows after a short delay, however many events come in.
local function request()
    if not state.active then
        return
    end
    state.dirty = true
    if not state.debouncing then
        state.debouncing = true
        E.Every(KEY_DEBOUNCE, DEBOUNCE, onDebounce)
    end
end
M.Request = request

local function markGroup()
    state.groupDirty = true
    request()
end

-- One wake-up at `at` (or none): a wake-up that is already due about then stays.
local function wakeAt(at)
    if not at then
        if state.wakeAt then
            state.wakeAt = nil
            E.Cancel(KEY_WAKE)
        end
        return
    end
    local t = now()
    if at < t + DEBOUNCE then
        at = t + DEBOUNCE
    end
    if state.wakeAt and state.wakeAt <= at + 0.05 and state.wakeAt >= t then
        return
    end
    state.wakeAt = at
    E.Every(KEY_WAKE, at - t, onWake)
end

local function minAt(a, b)
    if not a then
        return b
    end
    if b and b < a then
        return b
    end
    return a
end

local function inGroup()
    local read = reader()
    return read.groupUnits(state.ctx.units) > 0
end

local function schedule()
    local ctx = state.ctx
    local t = now()
    local at = ctx.nextWake
    if ctx.pollWeapons then
        at = minAt(at, t + WEAPON_POLL)
    end
    local out = not fighting()
    if ctx.locked and out and state.anyAura then
        at = minAt(at, t + LOCK_RETRY)
    end
    if state.stoneAt and out then
        at = minAt(at, state.stoneAt)
    end
    if state.groupEvents and out and inGroup() then
        local due = (tonumber(state.groupAt) or t) + GROUP_REFRESH
        if t >= due then
            state.groupDirty = true
        end
        if due < t + 1 then
            due = t + 1
        end
        at = minAt(at, due)
    end
    wakeAt(at)
end

-- Used once: stones and oils ----------------------------------------------------------------------------------------------------

local stones = {}
for _, spell in ipairs(ns.BuffData and ns.BuffData.weaponItems or {}) do
    stones[spell] = true
end

local function expiry(slot, t)
    local has, left = reader().weapon(slot)
    return has and t + (tonumber(left) or 0) or nil
end

local function learn(key)
    if RM.MarkUsed(key) then
        E.Fire("ZUI_REMINDERS_USED")
    end
end

-- Which hand got it: the one whose enchant is new or lasts longer than before the cast.
local function learnStone()
    local t = now()
    if not state.stoneAt or t < state.stoneAt then
        return
    end
    state.stoneAt = nil
    local before = state.stoneFrom
    for _, slot in ipairs({ "main", "off" }) do
        local at = expiry(slot, t)
        if at and (not before[slot] or at > before[slot] + FRESH) then
            learn("weapon_" .. slot)
        end
    end
end

local function onCast(_, event, unit, _, spell)
    if C.secret(spell) or not stones[spell] then
        return
    end
    local t = now()
    if event == "UNIT_SPELLCAST_START" then
        state.stoneBefore.main, state.stoneBefore.off = expiry("main", t), expiry("off", t)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        state.stoneAt = t + STONE_WAIT
        state.stoneFrom.main, state.stoneFrom.off = state.stoneBefore.main, state.stoneBefore.off
        state.stoneBefore.main, state.stoneBefore.off = nil, nil
        request()
    elseif event == "UNIT_AURA" then
        request()
    end
end

-- The notification -------------------------------------------------------------------------------------------------------------

-- The sound and effect of "missing" once per missing period of an entry.
local function notify(ctx)
    local seen, fired = state.seen, state.fired
    for key in pairs(seen) do
        seen[key] = nil
    end
    for i = 1, ctx.n do
        local item = ctx.items[i]
        if item.state == "missing" then
            seen[item.key] = true
            if not fired[item.key] then
                fired[item.key] = true
                local N = ns.Notify
                if type(N) == "table" and type(N.Fire) == "function" then
                    pcall(N.Fire, "missing", Bars.IconOf(item.key), INFO)
                end
            end
        end
    end
    for key in pairs(fired) do
        if not seen[key] then
            fired[key] = nil
        end
    end
end

-- Listeners --------------------------------------------------------------------------------------------------------------------

-- Group members' auras only while a group entry is on and only out of combat (UNIT_AURA of the player has its own frame).
local function onUnitAura(_, unit)
    if not state.groupEvents or fighting() or type(unit) ~= "string" or C.secret(unit) then
        return
    end
    if string.find(unit, "^party") or string.find(unit, "^raid") then
        local t = now()
        if not state.groupAt or t - state.groupAt >= GROUP_INTERVAL then
            markGroup()
        end
    end
end

local function syncListeners()
    local cat, cfg, used = catalog(), RM.Root(), RM.Used()
    state.anyOn = Ev.AnyOn(cat, used)
    local anyAura = false
    for i = 1, #cat do
        local rec = cat[i]
        if rec.data.kind ~= "weapon" and rec.data.kind ~= "tracking" and RM.IsOn(rec, used) then
            anyAura = true
            break
        end
    end
    state.anyAura = anyAura
    local wantGroup = state.active and cfg ~= nil and Ev.WantsGroup(cat, cfg, used) or false
    if wantGroup and not state.groupEvents then
        state.groupEvents = true
        M:On("GROUP_ROSTER_UPDATE", markGroup)
        M:On("UNIT_AURA", onUnitAura)
    elseif not wantGroup and state.groupEvents then
        state.groupEvents = false
        E.Off("GROUP_ROSTER_UPDATE", markGroup)
        E.Off("UNIT_AURA", onUnitAura)
        for k in pairs(state.ctx.groupCounts) do
            state.ctx.groupCounts[k] = nil
        end
    end
end

-- Preview -------------------------------------------------------------------------------------------------------------------------

local function syncPreview()
    local active = ns.Preview and ns.Preview.active
    local want = state.active and (state.editorOpen or active ~= nil) and not C.fighting()
    if want ~= state.previewing then
        state.previewing = want
        Bars.SetPreview(want)
        GroupButton.SetPreview(want)
        Bars.Render(state.ctx, reader())
    end
end

local function onEditor(_, open)
    state.editorOpen = open == true
    syncPreview()
end

-- Update -------------------------------------------------------------------------------------------------------------------------

update = function()
    state.dirty = false
    if not state.active then
        return
    end
    local ctx, cfg = state.ctx, RM.Root()
    if not cfg then
        return
    end
    state.updates = state.updates + 1
    local cat, used = catalog(), RM.Used()
    if not fighting() then
        if Ev.Scan(ctx) and Ev.LearnUsed(ctx, cat, used) then
            syncListeners()
            E.Fire("ZUI_REMINDERS_USED")
        end
        learnStone()
        if state.groupDirty and state.groupEvents then
            state.groupDirty = false
            Ev.RefreshGroup(ctx, cat, cfg, used)
            state.groupAt = now()
        end
    else
        ctx.scanned = false
    end
    if state.anyOn then
        Ev.Run(ctx, cat, cfg, used, state.ignored)
    else
        ctx.n, ctx.pollWeapons, ctx.nextWake, ctx.locked = 0, false, nil, false
    end
    Bars.Render(ctx, reader())
    if not state.previewing then
        notify(ctx)
    end
    schedule()
end
M.Update = function()
    update()
end

-- Combat starts: the aura reminders go at once, in the handler itself (plain frames: nothing protected is touched).
local function onCombatStart()
    syncPreview()
    update()
    Bars.Alpha()
end

local function onCombatEnd()
    syncPreview()
    Bars.Alpha()
    markGroup()
end

-- The right click on an icon: this entry stays away until the next login.
function M.Ignore(key)
    if type(key) ~= "string" then
        return false
    end
    state.ignored[key] = true
    if state.active then
        update()
    end
    return true
end

-- The group buff button took over the group, or gave it back (RM.CountsGroup).
function M.GroupChanged()
    if state.active then
        syncListeners()
        markGroup()
    end
end

function M.IsIgnored(key)
    return state.ignored[key] == true
end

-- For the click buttons (Auras/WarnClick.lua) and the tests: the icon of an entry, what an icon stands for, its tooltip and
-- right click, and whether the player knows a spell (the reader of the evaluation).
M.IconOf = Bars.IconOf
M.IconEntry = Bars.IconEntry
M.ForEachIcon = Bars.ForEachIcon
M.Tooltip = Bars.Tooltip
M.IgnoreIcon = Bars.IgnoreIcon

function M.Knows(spell)
    return type(spell) == "number" and reader().known(spell) == true
end

local function clicks()
    local Auras = ns.Auras
    return type(Auras) == "table" and Auras.WarnClick or nil
end

-- Enable and disable ----------------------------------------------------------------------------------------------------------------

local EVENTS = { "SPELLS_CHANGED", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_MOUNT_DISPLAY_CHANGED",
    "PLAYER_UPDATE_RESTING", "MINIMAP_UPDATE_TRACKING", "PLAYER_EQUIPMENT_CHANGED", "UNIT_ENTERED_VEHICLE", "UNIT_EXITED_VEHICLE",
    "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" }
local PLAYER_EVENTS = { "UNIT_AURA", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED" }

local function onPlayerEvent(frame, event, unit, a, b)
    if event == "UNIT_AURA" then
        if not fighting() then
            request()
        end
        return
    end
    onCast(frame, event, unit, a, b)
end

function M:OnEnable()
    state.active = true
    state.dirty, state.debouncing, state.wakeAt = false, false, nil
    state.groupDirty, state.groupAt, state.groupEvents = true, nil, false
    Bars.StartAll()
    GroupButton.Enable()
    for _, event in ipairs(EVENTS) do
        self:On(event, request)
    end
    self:On("PLAYER_ENTERING_WORLD", markGroup)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    self:On("PLAYER_REGEN_ENABLED", onCombatEnd)
    self:On("ZUI_EDITOR", onEditor)
    self:On("ZUI_PREVIEW", syncPreview)
    if not state.frame then
        state.frame = CreateFrame("Frame")
    end
    E.UnitEvents(state.frame, M.id, "player", PLAYER_EVENTS, onPlayerEvent)
    syncListeners()
    state.editorOpen = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true or false
    syncPreview()
    update()
    local click = clicks()
    if click then
        click.Enable(self)
    end
    ns.Owns.Changed()
end

function M:OnDisable()
    state.active = false
    state.previewing, state.debouncing, state.dirty = false, false, false
    state.groupEvents = false
    E.Cancel(KEY_DEBOUNCE)
    E.Cancel(KEY_WAKE)
    state.wakeAt = nil
    state.ctx.n = 0
    for k in pairs(state.fired) do
        state.fired[k] = nil
    end
    Bars.StopAll()
    GroupButton.SetPreview(false)
    GroupButton.Disable()
    local click = clicks()
    if click then
        click.Disable()
    end
    ns.Owns.Changed()
end

-- Settings ---------------------------------------------------------------------------------------------------------------------------

function M:OnSettings(path)
    if not state.active then
        return
    end
    if not path then
        -- another profile: everything anew
        Bars.StartAll()
        GroupButton.Changed(true)
        syncListeners()
        syncPreview()
        markGroup()
        return
    end
    local n, key = string.match(path, "^modules%.reminders%.bars%.(%d)%.([^%.]+)")
    if n then
        Bars.Setting(tonumber(n), key)
        Bars.Render(state.ctx, reader())
        return
    end
    if string.find(path, "^modules%.reminders%.groupBuff") then
        GroupButton.Changed()
    elseif string.find(path, "^modules%.reminders%.entries") then
        GroupButton.Changed(true)
    end
    syncListeners()
    markGroup()
end

local function restyle()
    if state.active then
        Bars.Restyle()
        GroupButton.Restyle()
        Bars.Render(state.ctx, reader())
    end
end

-- D.icon restyles itself on the same message (and resets the border): the state colours follow in the next frame.
function M:OnTheme()
    E.NextFrame("reminders.restyle", restyle)
end

function M:OnPerf()
    E.NextFrame("reminders.restyle", restyle)
end

-- The switch of ZENIAL Utility: true while the module runs.
ns.Owns.Register("reminders", function()
    return state.active == true
end)
