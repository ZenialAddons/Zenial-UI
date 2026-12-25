local ADDON, ns = ...

local C, DB, L, List = ns.C, ns.DB, ns.L, ns.ThreatList

-- The threat module: one layout item "Bedrohung" with the list of the group (Modules/Threat/List.lua) and an optional
-- warning. It reacts to the threat events and to changes of target, group and fight, and works at most every 0.25 s; there is
-- no timer while nothing happens. Shares may be secret: the warning then falls back to the coarse state
-- (UnitThreatSituation, 2 = about to pull, 3 = holds), and nothing secret is ever compared. Switched off, the module registers
-- no event and runs no timer.
local M = ns.Modules.New("threat", {
    title = L("Bedrohung", "Threat"),
    desc = L("Liste der Gruppe mit dem Anteil an der Bedrohung auf dein Ziel, auf Wunsch mit Warnung.",
        "List of the group with the share of the threat on your target, with an optional warning."),
    group = "combat",
    default = false,
})
ns.Threat = M

local LAYOUT_ID = "threat"
local PLACE = { point = "RIGHT", anchor = "hud", x = -40, y = -120 }
local INTERVAL = 0.25
local KEY_READ, KEY_FIRE = "threat.own", "threat.fire"

local view, holder
local on = false
local syncing = false
local lastRun, pending = -1, false
local editor = false
local targetGen, armedGen = 0, nil -- the warning is armed for the target that has this generation

DB.Adjust.Deny("modules.threat.width")
DB.Adjust.Deny("modules.threat.height")

-- Layout -------------------------------------------------------------------------------------------------------------------

local function rowHeightFor(total, cfg)
    local n = math.min(math.max(cfg.rows, 1), ns.TH.MAX_ROWS)
    return math.floor((total - (n - 1) * cfg.spacing) / n + 0.5)
end

local function onHolderSize(w, h)
    local cfg = M.db
    if not cfg then
        return
    end
    local rowHeight = math.max(8, math.min(40, rowHeightFor(h, cfg)))
    syncing = true
    if math.abs(cfg.width - w) > 0.01 then
        DB.Set("modules.threat.width", w)
    end
    if cfg.height ~= rowHeight then
        DB.Set("modules.threat.height", rowHeight)
    end
    syncing = false
    if view then
        List.Style(view, cfg)
    end
end

local function holderSpec(cfg)
    return {
        title = L("Bedrohung", "Threat"), group = "combat",
        size = { cfg.width, List.Height(cfg) },
        default = { point = PLACE.point, anchor = PLACE.anchor, x = PLACE.x, y = PLACE.y },
        resizable = true,
        minSize = { 80, 20 }, maxSize = { 600, 600 },
        protected = false,
        onSize = onHolderSize,
    }
end

local function create()
    if view then
        return
    end
    holder = ns.Layout.Register(LAYOUT_ID, holderSpec(M.db))
    view = List.Create(holder, M.db)
    -- Alpha of the root only; the content (no attackable target) hides through List.SetWanted, independent of it.
    ns.Visibility.Attach(LAYOUT_ID, { frame = view.root, read = function()
        return M.db and M.db.visibility or "combat"
    end })
    M.view = view
    local item = ns.Layout.Item(LAYOUT_ID)
    if item and item.appliedW then
        onHolderSize(item.appliedW, item.appliedH)
    end
end

-- Reading ------------------------------------------------------------------------------------------------------------------

-- A target the list is about: it exists and can be attacked.
local function hasTarget()
    return UnitExists("target") and C.plain(UnitCanAttack("player", "target")) == true
        and C.plain(UnitIsDeadOrGhost("target")) ~= true
end

-- Somebody else can hold the target: a group or an own companion. Alone the list would only say that the player has 100 %.
local function hasCompany()
    return IsInGroup() == true or C.plain(UnitExists("pet")) == true
end

local function listWanted()
    if editor then
        return true
    end
    return hasCompany() and hasTarget()
end

-- Warning -----------------------------------------------------------------------------------------------------------------

local function readOwn()
    local tanking, _, scaled = UnitDetailedThreatSituation("player", "target")
    return tanking, scaled, UnitThreatSituation("player", "target")
end

-- Is the own threat high: from the share when it is readable, otherwise from the coarse state (2 or 3). nil: the player holds it.
local function threatHigh(cfg)
    local tanking, scaled, coarse = C.guard(KEY_READ, readOwn)
    coarse = C.plain(coarse)
    if C.plain(tanking) == true or coarse == 3 then
        return nil
    end
    scaled = C.plain(scaled)
    if type(scaled) == "number" then
        return scaled >= cfg.warnAt
    end
    return type(coarse) == "number" and coarse >= 2
end

local function fire()
    local notify = ns.Notify
    if type(notify) == "table" and type(notify.Fire) == "function" then
        notify.Fire("threat", view and view.root or nil, {})
    end
end

local function checkWarning(cfg)
    if cfg.warn ~= true or not hasTarget() or not C.inCombat() then
        return
    end
    local high = threatHigh(cfg)
    if high == nil then
        return
    end
    if not high then
        armedGen = targetGen -- below the threshold again: the next rise warns once more
    elseif armedGen == targetGen then
        armedGen = nil
        C.guard(KEY_FIRE, fire)
    end
end

-- Refresh ------------------------------------------------------------------------------------------------------------------

local function run()
    lastRun = GetTime()
    if not on or not view then
        return
    end
    local cfg = M.db
    if editor then
        List.ShowExample(view)
        List.SetWanted(view, true)
        return
    end
    if listWanted() then
        List.Show(view, (List.Collect(cfg.rows)))
        List.SetWanted(view, true)
    else
        List.SetWanted(view, false)
    end
    checkWarning(cfg)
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

-- A threat event of another unit than the target does not concern the list.
local function onThreat(_, unit)
    if unit ~= nil and not C.secret(unit) and unit ~= "target" and C.plain(UnitIsUnit(unit, "target")) ~= true then
        return
    end
    request()
end

-- UNIT_THREAT_SITUATION_UPDATE names the unit whose state changed (the player, the companion or a member) or the mob, depending on the client:
-- both count here; the run itself is throttled.
local function onSituation(event, unit)
    if type(unit) == "string" and not C.secret(unit)
        and (unit == "player" or unit == "pet" or unit:find("^party%d+$") or unit:find("^raid%d+$")) then
        request()
        return
    end
    onThreat(event, unit)
end

local function onTarget()
    targetGen = targetGen + 1
    armedGen = targetGen
    request()
end

local function onChange()
    request()
end

local function onPet(_, unit)
    if unit == "player" then
        request()
    end
end

local function onEditor(_, open)
    editor = open == true
    request()
end

-- Module ------------------------------------------------------------------------------------------------------------------

function M:OnEnable()
    if not self:On("UNIT_THREAT_LIST_UPDATE", onThreat) then
        error(L("Dem Spiel fehlt das Ereignis für die Bedrohungsliste.", "The game lacks the threat list event."), 0)
    end
    create()
    on = true
    List.SetHidden(view, false)
    self:On("UNIT_THREAT_SITUATION_UPDATE", onSituation)
    self:On("PLAYER_TARGET_CHANGED", onTarget)
    self:On("PLAYER_REGEN_DISABLED", onChange)
    self:On("PLAYER_REGEN_ENABLED", onChange)
    self:On("GROUP_ROSTER_UPDATE", onChange)
    self:On("UNIT_PET", onPet)
    self:On("PLAYER_ENTERING_WORLD", onTarget)
    self:On("ZUI_EDITOR", onEditor)
    editor = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true
    onTarget()
end

function M:OnDisable()
    on = false
    pending = false
    editor = false
    lastRun = -1
    if view then
        List.SetWanted(view, false)
        List.SetHidden(view, true)
    end
end

function M:OnSettings(path)
    if syncing or not view then
        return
    end
    local cfg = M.db
    if path == "modules.threat.width" or path == "modules.threat.height" or path == "modules.threat.rows"
        or path == "modules.threat.spacing" then
        if ns.Layout.Set then
            ns.Layout.Set(LAYOUT_ID, { w = cfg.width, h = List.Height(cfg) })
        end
    end
    List.Style(view, cfg)
    lastRun = -1
    request()
end

function M:OnTheme()
    if view then
        List.Style(view, M.db)
        lastRun = -1
        request()
    end
end
