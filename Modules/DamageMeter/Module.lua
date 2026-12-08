local ADDON, ns = ...

local C, E, DB, L = ns.C, ns.E, ns.DB, ns.L
local DM = ns.DM
local Data, Window, Popups = DM.Data, DM.Window, DM.Popups

-- The damage meter module: up to three windows (Window.lua), each one layout item, fed by C_DamageMeter (Data.lua). It switches
-- the client's own meter off by CVar while it runs and puts the CVar back when it is switched off. In combat it reads at most
-- every 1 or 2 seconds (animation level), out of combat on the next frame after an event; there is no timer without events.
-- In combat the amounts are secret and only handed to the window; the timer of the current fight then runs on a plain clock.
local M = ns.Modules.New("damagemeter", {
    title = L("Schadensmesser", "Damage meter"),
    desc = L("Eigener Schadensmesser mit bis zu drei Fenstern. Ersetzt den Schadensmesser des Spiels.",
        "Own damage meter with up to three windows. Replaces the game's damage meter."),
    group = "combat",
    default = false,
})
DM.Module = M

local IDS = { "damagemeter", "damagemeter2", "damagemeter3" }
local PLACES = { -264, -520, -776 }
local MAX_WINDOWS = 3
local KEY_REFRESH, KEY_CVAR, KEY_CVAR_BACK = "zui_dm_refresh", "zui_dm_cvar", "zui_dm_cvar_back"
local KEY_CVAR_CHECK = "zui_dm_cvar_check"
local CVAR = "damageMeterEnabled"

M.windows, M.views = {}, {}
local holders = {}
local on = false
local lastRun, pending = -1, false
local gen = 0                 -- bumped to drop a waiting timer
local fightStart = nil          -- GetTime() at the start of the fight (plain clock for the timer of the current fight)
local lastInstance = nil

-- CVar ---------------------------------------------------------------------------------------------------------------------

local function getRaw()
    local api = _G.C_CVar
    local fn = api and api.GetCVar or _G.GetCVar
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, CVAR)
    if ok and value ~= nil then
        return tostring(value)
    end
    return nil
end

local function setRaw(value)
    local api = _G.C_CVar
    local fn = api and api.SetCVar or _G.SetCVar
    if type(fn) ~= "function" then
        return false
    end
    local ok, result = pcall(fn, CVAR, value)
    return ok and result ~= false
end

-- The client's meter goes off; the value it had is kept (once) and put back when the module is switched off. The CVar is
-- account-wide, so the value is kept account-wide too (ZenialUIDB.global): a character with the module off puts it back at the
-- next world entry (checkCvar). It has its own field: the damage text module restores everything in cvarOriginals.
local function store()
    local db = _G.ZenialUIDB
    local global = type(db) == "table" and db.global
    if type(global) ~= "table" then
        return nil
    end
    return global
end

local function writeCvar()
    local current = getRaw()
    local global = store()
    if current == nil or current == "0" or not global then
        return
    end
    if global.damageMeterCvarOriginal == nil then
        global.damageMeterCvarOriginal = current
    end
    setRaw("0")
end

local function restoreCvar()
    local global = store()
    local saved = global and global.damageMeterCvarOriginal
    if saved == nil then
        return
    end
    local current = getRaw()
    if current == nil or current == saved or setRaw(saved) then
        global.damageMeterCvarOriginal = nil
    end
end

-- Windows ------------------------------------------------------------------------------------------------------------------

local function count()
    return math.min(math.max(math.floor(tonumber(M.db and M.db.windows) or 1), 1), MAX_WINDOWS)
end

local function widthFor(i)
    if i == 1 and ns.Stack then
        local column = ns.Stack.WidthOf("damagemeter")
        if type(column) == "number" and not C.secret(column) then
            return column
        end
    end
    return M.db.width
end

local function savedView(i)
    local kind = M.db["session" .. i]
    if kind == "overall" then
        return { kind = "overall" }
    end
    return { kind = "current" }
end

local function titleFor(i)
    if i == 1 then
        return L("Schadensmesser", "Damage meter")
    end
    return L("Schadensmesser ", "Damage meter ") .. i
end

local function holderSpec(i, width)
    local cfg = M.db
    return {
        title = titleFor(i), group = "combat",
        size = { width, Window.Height(Window.Rows(cfg.rows), cfg.rowHeight) },
        default = { point = "BOTTOMRIGHT", anchor = "screen", x = PLACES[i], y = 125 },
        resizable = false,
        protected = false,
    }
end

local function typeOf(i)
    return M.db["type" .. i]
end

local function openType(i)
    local win = M.windows[i]
    local items = {}
    for _, entry in ipairs(Data.Types()) do
        items[#items + 1] = { value = entry.key, label = entry.label, active = entry.key == typeOf(i) }
    end
    Popups.Pick(win.head, items, function(key)
        M.SetType(i, key)
    end)
end

local function sameView(a, b)
    return a.kind == b.kind and (a.kind ~= "id" or a.id == b.id)
end

local function clock(seconds)
    seconds = math.floor(seconds)
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function openFight(i)
    local win = M.windows[i]
    local view = M.views[i]
    local items = {
        { value = "current", label = L("Aktueller Kampf", "Current fight"), active = view.kind == "current" },
        { value = "overall", label = L("Gesamt", "Overall"), active = view.kind == "overall" },
        "-",
    }
    for _, fight in ipairs(Data.Fights()) do
        items[#items + 1] = { value = fight.id, label = fight.name, right = fight.duration and clock(fight.duration) or nil,
            active = view.kind == "id" and view.id == fight.id }
    end
    Popups.Pick(win.head, items, function(value)
        if value == "current" or value == "overall" then
            M.SetFight(i, { kind = value })
        else
            M.SetFight(i, { kind = "id", id = value })
        end
    end)
end

-- A window faded out by its visibility (alpha only, Core/Visibility.lua) still takes the mouse: its rows then show no tip and
-- open nothing. In mouse-over mode the window is faded until the mouse is there, so it answers.
local function hidden(win)
    if M.db and M.db.visibility == "mouseover" then
        return false
    end
    local frame = win.frame
    local get = frame.GetEffectiveAlpha or frame.GetAlpha
    local alpha = get and get(frame)
    return type(alpha) == "number" and not C.secret(alpha) and alpha < 0.05
end

local function create(i)
    if M.windows[i] then
        return M.windows[i]
    end
    local width = widthFor(i)
    local holder = ns.Layout.Register(IDS[i], holderSpec(i, width))
    holders[i] = holder
    local win = Window.New(i, holder)
    win.frame:ClearAllPoints()
    win.frame:SetAllPoints(holder)
    win.onType = function()
        if not hidden(win) then
            openType(i)
        end
    end
    win.onFight = function()
        if not hidden(win) then
            openFight(i)
        end
    end
    win.onReset = function()
        if not hidden(win) then
            Data.Reset()
        end
    end
    win.onRowEnter = function(row, src)
        if not hidden(win) then
            DM.Tip.Show(row, M.views[i], typeOf(i), src)
        end
    end
    win.onRowLeave = function() DM.Tip.Hide() end
    win.onRowClick = function(src)
        if not hidden(win) then
            DM.Detail.Open(M.views[i], typeOf(i), src)
        end
    end
    M.windows[i] = win
    M.views[i] = M.views[i] or savedView(i)
    return win
end

-- The visibility steers a shown window only; a closed or switched-off window is given back.
local function attach(i)
    if not ns.Visibility.Attached(IDS[i]) then
        ns.Visibility.Attach(IDS[i], { frame = M.windows[i].frame, read = function()
            return M.db and M.db.visibility or "always"
        end })
    end
end

local function detach(i)
    if ns.Visibility.Attached(IDS[i]) then
        ns.Visibility.Detach(IDS[i])
    end
end

-- Sizes, texts and visibility of the windows by the settings.
local function applyAll()
    if not M.db then
        return
    end
    local n = count()
    for i = 1, MAX_WINDOWS do
        if i <= n then
            local win = create(i)
            local width = widthFor(i)
            win:Apply(M.db, width)
            ns.Layout.Register(IDS[i], holderSpec(i, width))
            ns.Layout.SetExtent(IDS[i], nil, nil, true)
            win.frame:Show()
            attach(i)
        else
            if M.windows[i] or i == 1 then
                ns.Layout.SetExtent(IDS[i], nil, nil, false)
            end
            if M.windows[i] then
                M.windows[i].frame:Hide()
                detach(i)
            end
        end
    end
end

-- Reading ------------------------------------------------------------------------------------------------------------------

local function checkViews()
    for i = 1, MAX_WINDOWS do
        local view = M.views[i]
        if view and view.kind == "id" and not Data.HasFight(view.id) then
            M.views[i] = { kind = "current" }
        end
    end
end

local function durationFor(view)
    if view.kind == "current" and fightStart ~= nil then
        return GetTime() - fightStart
    end
    return Data.Duration(view)
end

local function run()
    lastRun = GetTime()
    pending = false
    if not on then
        return
    end
    checkViews()
    for i = 1, count() do
        local win = M.windows[i]
        if win then
            local view, typeKey = M.views[i], typeOf(i)
            local list, sorted = Data.Sources(view, typeKey)
            win:Show(view, typeKey, list, sorted, Data.LocalIndex(list) or 0, durationFor(view))
        end
    end
end

local function interval()
    return (ns.Perf and ns.Perf.k and ns.Perf.k.animLevel == 0) and 2 or 1
end

local function onPending(mine)
    if mine ~= gen then
        return
    end
    pending = false
    if on then
        run()
    end
end

-- In combat at most one run per interval; a run that is too early waits for the rest. Out of combat on the next frame.
local function request()
    if not on then
        return
    end
    if not C.inCombat() and fightStart == nil then
        E.NextFrame(KEY_REFRESH, run)
        return
    end
    if pending then
        return
    end
    local wait = lastRun + interval() - GetTime()
    if wait <= 0 then
        run()
        return
    end
    pending = true
    local mine = gen
    C_Timer.After(wait, function() onPending(mine) end)
end

function M.Refresh()
    run()
end

function M.Request()
    request()
end

function M.SetType(i, key)
    DB.Set("modules.damagemeter.type" .. i, key)
end

function M.SetFight(i, view)
    M.views[i] = view
    if view.kind == "current" or view.kind == "overall" then
        DB.Set("modules.damagemeter.session" .. i, view.kind)
    end
    run()
end

-- Events -------------------------------------------------------------------------------------------------------------------

local function onUpdated()
    request()
end

local function onReset()
    DM.Detail.Close()
    checkViews()
    request()
end

local function onCombatStart()
    fightStart = GetTime()
    DM.Detail.OnCombatStart()
    DM.Tip.Hide()
    Popups.Close()
    lastRun = -1
    request()
end

local function onCombatEnd()
    fightStart = nil
    pending = false
    gen = gen + 1
    DM.Detail.OnCombatEnd()
    E.NextFrame(KEY_REFRESH, run)
end

local function instanceId()
    return (C.guard("damagemeter.instance", function()
        return (select(8, GetInstanceInfo()))
    end))
end

local function onWorld(_, isLogin, isReload)
    local inInstance = IsInInstance() == true
    local id = inInstance and instanceId() or nil
    local isNew = inInstance and id ~= nil and id ~= lastInstance
    if inInstance and id ~= nil then
        lastInstance = id
    end
    if isNew and isLogin ~= true and isReload ~= true and not C.inCombat() and #Data.Fights() > 0 then
        local mode = M.db and M.db.resetOnInstance
        if mode == "always" then
            Data.Reset()
        elseif mode == "ask" then
            Popups.Ask(L("Neue Instanz. Schadensmesser zurücksetzen?", "New instance. Reset the damage meter?"),
                L("Zurücksetzen", "Reset"), L("Behalten", "Keep"), Data.Reset)
        end
    end
    request()
end

-- Module -------------------------------------------------------------------------------------------------------------------

local function releaseSkin()
    local system = ns.Systems and ns.Systems.Get("damagemeter")
    if system then
        system.Refresh()
    end
end

-- Every world entry: with the module not running, a kept value while the client's meter is off goes back (another character
-- switched the module off, or it did not start). Registered outside the module, so it also runs while the module is off.
local function checkCvar()
    if M.active or DM.holding then
        return
    end
    local global = store()
    if global and global.damageMeterCvarOriginal ~= nil then
        if getRaw() == "0" then
            restoreCvar()
        else
            global.damageMeterCvarOriginal = nil -- the user switched the client's meter on themselves: keep their choice
        end
    end
end

E.On("PLAYER_ENTERING_WORLD", function()
    E.AfterCombat(KEY_CVAR_CHECK, checkCvar)
end, "damagemeter.cvar")

function M:OnEnable()
    DM.holding = true -- before the skin lets go of the layout id (ns.Modules.IsActive is still false in here)
    E.AfterCombat(KEY_CVAR, writeCvar)
    releaseSkin()
    for i = 1, MAX_WINDOWS do
        M.views[i] = savedView(i)
    end
    applyAll()
    on = true
    lastRun, pending, fightStart = -1, false, nil
    if IsInInstance() == true then
        lastInstance = instanceId()
    end
    if C.inCombat() then
        fightStart = GetTime()
    end
    for _, event in ipairs({ "DAMAGE_METER_COMBAT_SESSION_UPDATED", "DAMAGE_METER_CURRENT_SESSION_UPDATED" }) do
        self:On(event, onUpdated)
    end
    self:On("DAMAGE_METER_RESET", onReset)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    self:On("PLAYER_REGEN_ENABLED", onCombatEnd)
    self:On("PLAYER_ENTERING_WORLD", onWorld)
    E.NextFrame(KEY_REFRESH, run)
end

function M:OnDisable()
    on, pending, fightStart = false, false, nil
    gen = gen + 1
    DM.holding = false
    for i = 1, MAX_WINDOWS do
        if M.windows[i] then
            M.windows[i].frame:Hide()
            ns.Layout.SetExtent(IDS[i], nil, nil, false)
            detach(i)
        end
    end
    DM.Tip.Hide()
    DM.Detail.Close()
    Popups.Close()
    if Popups.ask then
        Popups.ask:Hide()
    end
    E.AfterCombat(KEY_CVAR_BACK, restoreCvar)
    releaseSkin()
end

-- The position of the detail window (Detail.lua, two writes per move) does not touch the windows.
local DETAIL_PATHS = { ["modules.damagemeter.detailX"] = true, ["modules.damagemeter.detailY"] = true }

function M:OnSettings(path)
    if not on or DETAIL_PATHS[path] then
        return
    end
    if path == nil then
        for i = 1, MAX_WINDOWS do
            M.views[i] = savedView(i)
        end
    end
    applyAll()
    run()
end

function M:OnTheme()
    if on then
        applyAll()
        run()
    end
end

-- The column's width changed: window 1 follows it (only when the width really differs, so that no loop arises).
function M:OnLayout()
    local win = M.windows[1]
    if on and win and math.abs(win.width - widthFor(1)) > 0.01 then
        applyAll()
        run()
    end
end
