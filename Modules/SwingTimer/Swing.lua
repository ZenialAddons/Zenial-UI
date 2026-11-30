local ADDON, ns = ...

local C, D, ST = ns.C, ns.D, ns.ST

-- The rows of the swing timer: one bar per hand, made when the first swing of that hand arrives. The client fills the bar
-- (a duration object in StatusBar:SetTimerDuration) and writes the remaining time (a duration text binding); there is no
-- Lua per frame. The only timer is one C_Timer.After per swing that empties the row when no new swing followed.

local Swing = {}
ns.Swing = Swing

local HAND_KEY = { [0] = "main", [1] = "off", [2] = "ranged" } -- Enum.PlayerSwingType
Swing.HAND_KEY = HAND_KEY
local SHOW = { main = "showMain", off = "showOff", ranged = "showRanged" }
local COLOR = { main = "colorMain", off = "colorOff", ranged = "colorRanged" }
local REST_GAP = 0.15 -- seconds after the end of a swing before the row empties (a following swing comes before)
local THIN = 0.35     -- height of the off hand fill in a shared row, as a share of the row

local KEY_TIMER, KEY_TIME = "swing.timer", "swing.time"

-- Feature test: nil when the client can run the module, otherwise the reason (shown with the module).
function Swing.Missing()
    local enum = type(Enum) == "table" and Enum.StatusBarTimerDirection
    if C.has.durationObjects ~= true or C.has.timerDuration ~= true or type(enum) ~= "table"
        or enum.ElapsedTime == nil then
        return ns.L("Dem Spiel fehlen die Zeitleisten-Funktionen.", "The game lacks the timer bar functions.")
    end
end

local function interpolation()
    local e = type(Enum) == "table" and Enum.StatusBarInterpolation
    return e and e.Immediate or 0
end

local formatter
local function getFormatter()
    if not formatter then
        local f = C_StringUtil.CreateSecondsFormatter()
        f:SetDefaultAbbreviation(Enum.SecondsFormatterAbbreviation.OneLetter)
        f:SetMinInterval(Enum.SecondsFormatterInterval.Seconds)
        f:SetDesiredUnitCount(1)
        f:SetMillisecondsThreshold(10)
        formatter = f
    end
    return formatter
end

local function fill(bar, duration)
    bar:SetTimerDuration(duration, interpolation(), Enum.StatusBarTimerDirection.ElapsedTime)
    return true
end

local function bindTime(row, duration)
    local binding = row.binding
    if not binding then
        binding = C_DurationUtil.CreateDurationTextBinding()
        binding:SetFontString(row.time)
        binding:SetFormatter(getFormatter())
        binding:SetUpdateInterval(0.1)
        row.binding = binding
    end
    binding:SetDuration(duration)
    binding:SetEnabled(true)
    return true
end

local function unbindTime(row)
    row.binding:SetEnabled(false)
    return true
end

local function setValue(bar, value)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(value)
    return true
end

-- View -------------------------------------------------------------------------------------------------------------------

-- parent: the layout holder. The view owns one root frame inside it that the rows hang on.
function Swing.Create(parent, cfg)
    local view = { cfg = cfg, rows = {}, inCombat = false, editor = false, hidden = false }
    view.root = CreateFrame("Frame", nil, parent)
    view.root:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    view.root:SetSize(cfg.width, Swing.Height(cfg))
    return view
end

local function rowFor(view, key)
    local row = view.rows[key]
    if row then
        return row
    end
    row = { key = key, gen = 0, seen = false, active = false }
    row.frame = CreateFrame("Frame", nil, view.root)
    row.bar = D.bar(row.frame, {})
    row.bar:SetAllPoints(row.frame)
    row.over = CreateFrame("Frame", nil, row.frame)
    row.over:SetAllPoints(row.frame)
    row.over:SetFrameLevel(row.bar:GetFrameLevel() + 5)
    row.time = D.text(row.over, "number", "small", "theme")
    row.time:SetWordWrap(false)
    row.time:Hide()
    row.frame.zuiTime = row.time
    row.frame:Hide()
    view.rows[key] = row
    return row
end

local function thinBar(row)
    if not row.thin then
        row.thin = D.bar(row.frame, {})
        row.thin:SetFrameLevel(row.bar:GetFrameLevel() + 2)
        row.thin:Hide()
    end
    return row.thin
end

local function rgb(cfg, key)
    local c = cfg[COLOR[key]]
    return c[1], c[2], c[3]
end

-- The hand lives in the main row (a thin fill) when the hands share one row. Without the main hand there is no row to share: the
-- off hand then keeps its own row.
local function shared(cfg, key)
    return key == "off" and cfg.oneRow == true and cfg.showMain == true
end

-- A row is wanted when its hand is switched on and a swing of the hand came (the editor shows an example instead).
local function wanted(view, key)
    local cfg, row = view.cfg, view.rows[key]
    if cfg[SHOW[key]] ~= true or shared(cfg, key) then
        return false
    end
    return view.editor or (row ~= nil and row.seen)
end

-- Rows the settings reserve (not the rows that already had a swing): main, off (a thin fill inside the main row when shared)
-- and ranged, at least one.
function Swing.Rows(cfg)
    local n = (cfg.showMain == true and 1 or 0) + ((cfg.showOff == true and not shared(cfg, "off")) and 1 or 0)
        + (cfg.showRanged == true and 1 or 0)
    return math.max(n, 1)
end

-- Height of the whole element: the rows and the gaps between them. cfg.height stays the height of one row.
function Swing.Height(cfg)
    local n = Swing.Rows(cfg)
    return n * cfg.height + (n - 1) * cfg.spacing
end

-- Height of one row for a given element height (the inverse of Swing.Height).
function Swing.RowHeight(cfg, total)
    local n = Swing.Rows(cfg)
    return (total - (n - 1) * cfg.spacing) / n
end

local function rootShown(view)
    if view.hidden then
        return false
    end
    return true -- visibility in and out of combat is ns.Visibility (alpha of the root)
end

local function offThinWanted(view)
    local cfg, off = view.cfg, view.rows.off
    return shared(cfg, "off") and cfg.showOff == true and (view.editor or (off ~= nil and off.seen))
end

local function styleRow(view, row)
    local cfg = view.cfg
    row.frame:SetSize(cfg.width, cfg.height)
    D.barColor(row.bar, rgb(cfg, row.key))
    row.time:ClearAllPoints()
    row.time:SetPoint("RIGHT", row.frame, "RIGHT", -4, 0)
    if cfg.showTime ~= true then
        row.time:Hide()
    end
    if row.thin then
        row.thin:ClearAllPoints()
        row.thin:SetPoint("BOTTOMLEFT", row.frame, "BOTTOMLEFT", 0, 0)
        row.thin:SetPoint("BOTTOMRIGHT", row.frame, "BOTTOMRIGHT", 0, 0)
        row.thin:SetHeight(math.max(2, math.floor(cfg.height * THIN + 0.5)))
        D.barColor(row.thin, rgb(cfg, "off"))
    end
end

-- Places the wanted rows below each other in the order main hand, off hand, ranged.
function Swing.Layout(view)
    local cfg = view.cfg
    view.root:SetSize(cfg.width, Swing.Height(cfg))
    view.root:SetShown(rootShown(view))
    local main = view.rows.main
    if main and main.thin == nil and offThinWanted(view) then
        thinBar(main)
    end
    local up = cfg.grow == "up"
    local y = 0
    for _, key in ipairs(ST.HANDS) do
        local row = view.rows[key]
        if row then
            if wanted(view, key) then
                styleRow(view, row)
                row.frame:ClearAllPoints()
                if up then -- main hand at the bottom, further rows above
                    row.frame:SetPoint("BOTTOMLEFT", view.root, "BOTTOMLEFT", 0, y)
                else
                    row.frame:SetPoint("TOPLEFT", view.root, "TOPLEFT", 0, -y)
                end
                row.frame:Show()
                y = y + cfg.height + cfg.spacing
            else
                row.frame:Hide()
            end
        end
    end
    if main and main.thin then
        main.thin:SetShown(offThinWanted(view) and main.frame:IsShown())
    end
end

local function rest(row)
    row.active = false
    C.guard(KEY_TIMER, setValue, row.bar, 0)
    if row.thin then
        C.guard(KEY_TIMER, setValue, row.thin, 0)
    end
    if row.binding then
        C.guard(KEY_TIME, unbindTime, row)
    end
    row.time:Hide()
end

-- A swing of the hand `key` ("main", "off", "ranged") of `duration` seconds (a plain positive number) started now.
function Swing.Start(view, key, duration)
    local cfg = view.cfg
    if cfg[SHOW[key]] ~= true then
        return false
    end
    local row = rowFor(view, key)
    local first = not row.seen
    row.seen = true
    local owner, target = row, row.bar
    if shared(cfg, key) then
        owner = rowFor(view, "main")
        target = thinBar(owner)
    end
    if first then -- the layout depends on which rows were seen, not on the single swing
        Swing.Layout(view)
    end
    local object = owner.durations and owner.durations[target]
    if not object then
        object = C_DurationUtil.CreateDuration()
        owner.durations = owner.durations or {}
        owner.durations[target] = object
    end
    object:SetTimeFromStart(GetTime(), duration)
    if C.guard(KEY_TIMER, fill, target, object) ~= true then
        return false
    end
    if target == row.bar then
        if cfg.showTime == true and C.guard(KEY_TIME, bindTime, row, object) == true then
            row.time:Show()
        else
            row.time:Hide()
        end
    end
    row.active = true
    row.gen = row.gen + 1
    -- one reusable callback per row and target; an older timer finds `due` in the future (or cleared by Reset) and does nothing
    local kind = target == row.bar and "bar" or "thin"
    row.due = row.due or {}
    row.due[kind] = GetTime() + duration + REST_GAP
    row.restFn = row.restFn or {}
    local fn = row.restFn[kind]
    if not fn then
        fn = function()
            local due = row.due[kind]
            if due == nil or GetTime() + 0.001 < due then
                return
            end
            row.due[kind] = nil
            if kind == "bar" then
                rest(row)
            else
                row.active = false
                C.guard(KEY_TIMER, setValue, row.dueTarget[kind], 0)
            end
        end
        row.restFn[kind] = fn
    end
    row.dueTarget = row.dueTarget or {}
    row.dueTarget[kind] = target
    C_Timer.After(duration + REST_GAP, fn)
    return true
end

-- Settings or theme changed.
function Swing.Style(view, cfg)
    view.cfg = cfg or view.cfg
    if view.editor then
        Swing.SetEditor(view, true) -- lays out too
    else
        Swing.Layout(view)
    end
end

function Swing.SetCombat(view, inCombat)
    view.inCombat = inCombat == true
    view.root:SetShown(rootShown(view))
end

-- Layout editor: every switched-on hand shows a half-full example row.
function Swing.SetEditor(view, open)
    view.editor = open == true
    local cfg = view.cfg
    for _, key in ipairs(ST.HANDS) do
        if cfg[SHOW[key]] == true and not shared(cfg, key) then
            rowFor(view, key)
        end
    end
    Swing.Layout(view)
    for _, key in ipairs(ST.HANDS) do
        local row = view.rows[key]
        if row and not row.active then
            local example = view.editor and 0.5 or 0
            C.guard(KEY_TIMER, setValue, row.bar, example)
            if row.thin then
                C.guard(KEY_TIMER, setValue, row.thin, example)
            end
        end
    end
    view.root:SetShown(rootShown(view))
end

-- Forgets what came (a new world, a disabled module): the rows go until the next swing.
function Swing.Reset(view)
    for _, row in pairs(view.rows) do
        row.gen = row.gen + 1
        row.due = nil
        row.seen = false
        rest(row)
        row.frame:Hide()
    end
end

function Swing.SetHidden(view, hidden)
    view.hidden = hidden == true
    view.root:SetShown(rootShown(view))
end
