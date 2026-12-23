local ADDON, ns = ...

local C, DB, L, View = ns.C, ns.DB, ns.L, ns.TankView

-- The aggro overview: one layout item "Aggro-Übersicht" that counts the enemies with a plate by who holds them (mine, held by
-- another member that is not a tank, or by a companion, see Core/Holders.lua), lists the holders and warns a tank when the number of
-- loose enemies rises. It reacts to the threat, plate, fight and group events and works at most every 0.25 s; there is no timer
-- while nothing happens. The holder is found through the group, so the result does not depend on the target of the enemy being
-- readable. Switched off, the module registers no event and runs no timer.
local M = ns.Modules.New("tank", {
    title = L("Aggro-Übersicht", "Aggro overview"),
    desc = L("Zeigt, wie viele Gegner auf dir sind und wer die übrigen hält; warnt bei Aggroverlust.",
        "Shows how many enemies are on you and who holds the rest; warns when you lose aggro."),
    group = "combat",
    default = false,
})
ns.Tank = M

local LAYOUT_ID = "tank"
local PLACE = { point = "RIGHT", anchor = "hud", x = -40, y = -40 }
local INTERVAL = 0.25
local PULL_QUIET = 2 -- seconds after the start of a fight without a warning (the pull)
local MAX_PLATES = 40
local KEY_RUN, KEY_FIRE = "tank.run", "tank.fire"

local PLATES = {}
for i = 1, MAX_PLATES do
    PLATES[i] = "nameplate" .. i
end

local view, holder
local on = false
local syncing = false
local lastRun, pending = -1, false
local editor = false
local fightAt = -math.huge -- GetTime() of the last start of a fight
local lastLoose = 0
local removed -- the plate token that is going away (the client still answers for it during the event)

-- Per run: the members that hold enemies, in the order of the group, how many each holds and whether it is a companion ("pet").
local holders, holdersN = {}, 0
local counts, order, kinds = {}, {}, {}

DB.Adjust.Deny("modules.tank.width")
DB.Adjust.Deny("modules.tank.height")

-- Layout -------------------------------------------------------------------------------------------------------------------

local function lineCount(cfg)
    return 1 + math.min(math.max(cfg.names, 0), ns.TK.MAX_NAMES)
end

local function onHolderSize(w, h)
    local cfg = M.db
    if not cfg then
        return
    end
    local line = math.max(10, math.min(30, math.floor(h / lineCount(cfg) + 0.5)))
    syncing = true
    if math.abs(cfg.width - w) > 0.01 then
        DB.Set("modules.tank.width", w)
    end
    if cfg.height ~= line then
        DB.Set("modules.tank.height", line)
    end
    syncing = false
    if view then
        View.Style(view, cfg)
    end
end

local function holderSpec(cfg)
    return {
        title = L("Aggro-Übersicht", "Aggro overview"), group = "combat",
        size = { cfg.width, View.Height(cfg) },
        default = { point = PLACE.point, anchor = PLACE.anchor, x = PLACE.x, y = PLACE.y },
        resizable = true,
        minSize = { 80, 20 }, maxSize = { 400, 400 },
        protected = false,
        onSize = onHolderSize,
    }
end

local function create()
    if view then
        return
    end
    holder = ns.Layout.Register(LAYOUT_ID, holderSpec(M.db))
    view = View.Create(holder, M.db)
    View.Style(view, M.db)
    ns.Visibility.Attach(LAYOUT_ID, { frame = view.root, read = function()
        return M.db and M.db.visibility or "combat"
    end })
    M.view = view
    local item = ns.Layout.Item(LAYOUT_ID)
    if item and item.appliedW then
        onHolderSize(item.appliedW, item.appliedH)
    end
end

-- Counting -----------------------------------------------------------------------------------------------------------------

-- Players before companions (a player who holds enemies is in danger, a companion usually holds them on purpose), then the most
-- enemies first.
local function byCount(a, b)
    local pa, pb = kinds[a] == "pet", kinds[b] == "pet"
    if pa ~= pb then
        return pb
    end
    local ca, cb = counts[a], counts[b]
    if ca ~= cb then
        return ca > cb
    end
    -- a member that joined during this run has no place yet: it goes last
    return (order[a] or math.huge) < (order[b] or math.huge)
end

-- An enemy that counts: it has a plate, can be attacked, lives and is in a fight. Every answer must be plain.
local function isEnemy(unit)
    if unit == removed or C.plain(UnitExists(unit)) ~= true then
        return false
    end
    return C.plain(UnitCanAttack("player", unit)) == true and C.plain(UnitIsDeadOrGhost(unit)) ~= true
        and C.plain(UnitAffectingCombat(unit)) == true
end

local function resetCounts()
    for i = 1, holdersN do
        counts[holders[i]] = nil
        kinds[holders[i]] = nil
        holders[i] = nil
    end
    holdersN = 0
end

-- Returns mine, loose of the enemies with a plate; fills holders (sorted) and counts.
local function count()
    resetCounts()
    local Holders = ns.Holders
    local members, memberN = Holders.Members()
    for i = 1, memberN do
        order[members[i]] = i
    end
    local mine, loose = 0, 0
    for i = 1, MAX_PLATES do
        local unit = PLATES[i]
        if isEnemy(unit) then
            local kind, token = Holders.Of(unit)
            if kind == "me" then
                mine = mine + 1
            elseif (kind == "other" or kind == "pet") and type(token) == "string" then
                loose = loose + 1
                if counts[token] then
                    counts[token] = counts[token] + 1
                else
                    counts[token] = 1
                    kinds[token] = kind
                    holdersN = holdersN + 1
                    holders[holdersN] = token
                end
            end
        end
    end
    if holdersN > 1 then
        table.sort(holders, byCount)
    end
    return mine, loose
end

-- Warning ------------------------------------------------------------------------------------------------------------------

local function fire()
    local notify = ns.Notify
    if type(notify) == "table" and type(notify.Fire) == "function" then
        notify.Fire("aggroLost", view and view.root or nil, {})
    end
end

-- The number of loose enemies rose since the last run: a tank in a group, in a fight, not in the first seconds of the pull.
-- The value is carried on in every case.
local function checkWarning(cfg, loose)
    local rose = loose > lastLoose
    lastLoose = loose
    if not rose or cfg.warn ~= true or not C.fighting() or not IsInGroup() or ns.Situation.role ~= "TANK" then
        return
    end
    if GetTime() - fightAt < PULL_QUIET then
        return
    end
    C.guard(KEY_FIRE, fire)
end

-- Refresh ------------------------------------------------------------------------------------------------------------------

local function evaluate(cfg)
    local mine, loose = count()
    if mine + loose > 0 then
        View.Show(view, mine, loose, holders, holdersN, counts, kinds)
        View.SetWanted(view, true)
    else
        View.SetWanted(view, false)
    end
    checkWarning(cfg, loose)
end

local function run()
    lastRun = GetTime()
    if not on or not view then
        return
    end
    local cfg = M.db
    if editor then
        View.ShowExample(view)
        View.SetWanted(view, true)
        return
    end
    C.guard(KEY_RUN, evaluate, cfg)
    removed = nil
end

local function onPending()
    pending = false
    if on then
        run()
    end
end

-- At most one run per 0.25 s; a run that is too early waits for the rest of the interval. No timer without an event.
local function request()
    if not on or pending then
        return
    end
    local wait = lastRun + INTERVAL - GetTime()
    if wait <= 0 then
        run()
        return
    end
    pending = true
    C_Timer.After(wait, onPending)
end

-- Events -------------------------------------------------------------------------------------------------------------------

local function onChange()
    request()
end

local function onPlateAdded(_, unit)
    if unit == removed then
        removed = nil
    end
    request()
end

local function onPlateRemoved(_, unit)
    if type(unit) == "string" and not C.secret(unit) then
        removed = unit
    end
    request()
end

local function onFightStart()
    fightAt = GetTime()
    lastLoose = 0
    request()
end

local function onFightEnd()
    lastLoose = 0
    request()
end

local function onEditor(_, open)
    editor = open == true
    request()
end

-- Module ------------------------------------------------------------------------------------------------------------------

function M:OnEnable()
    if not self:On("UNIT_THREAT_LIST_UPDATE", onChange) then
        error(L("Dem Spiel fehlt das Ereignis für die Bedrohungsliste.", "The game lacks the threat list event."), 0)
    end
    create()
    on = true
    View.SetHidden(view, false)
    self:On("UNIT_THREAT_SITUATION_UPDATE", onChange)
    self:On("NAME_PLATE_UNIT_ADDED", onPlateAdded)
    self:On("NAME_PLATE_UNIT_REMOVED", onPlateRemoved)
    self:On("PLAYER_REGEN_DISABLED", onFightStart)
    self:On("PLAYER_REGEN_ENABLED", onFightEnd)
    self:On("GROUP_ROSTER_UPDATE", onChange)
    self:On("ZUI_ROLE_CHANGED", onChange)
    self:On("ZUI_EDITOR", onEditor)
    editor = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true
    lastLoose = 0
    request()
end

function M:OnDisable()
    on = false
    pending = false
    editor = false
    lastRun = -1
    lastLoose = 0
    removed = nil
    if view then
        View.SetWanted(view, false)
        View.SetHidden(view, true)
    end
end

function M:OnSettings(path)
    if syncing or not view then
        return
    end
    local cfg = M.db
    if path == "modules.tank.width" or path == "modules.tank.height" or path == "modules.tank.names" then
        if ns.Layout.Set then
            ns.Layout.Set(LAYOUT_ID, { w = cfg.width, h = View.Height(cfg) })
        end
    end
    View.Style(view, cfg)
    lastRun = -1
    request()
end

function M:OnTheme()
    if view then
        View.Style(view, M.db)
        lastRun = -1
        request()
    end
end
