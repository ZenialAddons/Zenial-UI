local ADDON, ns = ...

local C, D, E, L, ST = ns.C, ns.D, ns.E, ns.L, ns.ST

-- The rows of the swing timer: one bar per hand, made when the first swing of that hand arrives. The client fills the bar
-- (a duration object in StatusBar:SetTimerDuration) and writes the remaining time (a duration text binding); there is no
-- Lua per frame. The only timer is one C_Timer.After per swing that empties the row when no new swing followed.
-- Every row names its hand (a short word, a letter on a narrow element) at its left end and shows its time at the right end, so
-- the hands differ by name, place and colour. In one shared row the off hand has its name and its own time at the left end, the
-- main hand its name and time at the right end.
-- Visual design family (made in the layout, never per swing): a row of at least PLATE_MIN px wears the compact plate of the
-- family; a thinner row has no room for the corners of a plate (8 px each) and the inner line would lie on the fill, so it gets
-- a 1 px contour in the line colour of the family instead (reduced). The end of the family closes the bar on the right: the cut
-- end piece of a family that has one (params.castEnd, as on the cast bar), else a 2 px end strip in the line colour; Modern and
-- Minimal have none, nor the performance profile. Without a design (legacy) the rows stay as they were: no outline, no end.

local Swing = {}
ns.Swing = Swing

local HAND_KEY = { [0] = "main", [1] = "off", [2] = "ranged" } -- Enum.PlayerSwingType
Swing.HAND_KEY = HAND_KEY
local SHOW = { main = "showMain", off = "showOff", ranged = "showRanged" }
local COLOR = { main = "colorMain", off = "colorOff", ranged = "colorRanged" }
local REST_GAP = 0.15 -- seconds after the end of a swing before the row empties (a following swing comes before)
local THIN = 0.35     -- height of the off hand fill in a shared row, as a share of the row
local PLATE_MIN = 16  -- a row this high takes the compact plate (two corners of 8 px)
local LABEL_MIN = 8   -- lower rows carry no name of the hand
local WORDS_MIN = 140 -- narrower elements name the hand with a letter
local SHARED_MIN = 90 -- narrower shared rows leave out the name and time of the off hand
local TIME_W = 30     -- fixed width of a time text that another text is anchored to (no wobble while it counts)
local NAME = {
    main = { L("Haupt", "Main"), L("H", "M") },
    off = { L("Neben", "Off"), L("N", "O") },
    ranged = { L("Fern", "Ranged"), L("F", "R") },
}
local EXAMPLE_TIME = { main = 1.3, off = 0.8, ranged = 2.1 }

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

local function bindTo(row, field, fs, duration)
    local binding = row[field]
    if not binding then
        binding = C_DurationUtil.CreateDurationTextBinding()
        binding:SetFontString(fs)
        binding:SetFormatter(getFormatter())
        binding:SetUpdateInterval(0.1)
        row[field] = binding
    end
    binding:SetDuration(duration)
    binding:SetEnabled(true)
    return true
end

local function bindTime(row, duration)
    return bindTo(row, "binding", row.time, duration)
end

-- the time of the off hand in the shared row (its own text in the main row)
local function bindOffTime(row, duration)
    return bindTo(row, "offBinding", row.offTime, duration)
end

local function unbindTime(row)
    row.binding:SetEnabled(false)
    return true
end

local function unbindOffTime(row)
    row.offBinding:SetEnabled(false)
    return true
end

local function setValue(bar, value)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(value)
    return true
end

-- View -------------------------------------------------------------------------------------------------------------------

local views = setmetatable({}, { __mode = "k" }) -- every view (the module's and the one of the settings page) follows the design

-- parent: the layout holder. The view owns one root frame inside it that the rows hang on.
function Swing.Create(parent, cfg)
    local view = { cfg = cfg, rows = {}, inCombat = false, editor = false, hidden = false }
    view.root = CreateFrame("Frame", nil, parent)
    view.root:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    view.root:SetSize(cfg.width, Swing.Height(cfg))
    views[view] = true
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
    row.label = D.text(row.over, "body", "tiny", "theme")
    row.label:SetWordWrap(false)
    row.label:Hide()
    -- the frame of the family (no fill: the background of the bar stays), drawn by familyRow
    row.panel = D.panel(row.over, { surface = "bg", shadow = false, alpha = 0 })
    row.panel:SetBodyShown(false)
    row.frame:Hide()
    view.rows[key] = row
    return row
end

-- The thin off hand bar in the main row and the name and time of the off hand that go with it (made once).
local function thinBar(row)
    if not row.thin then
        row.thin = D.bar(row.frame, {})
        row.thin:SetFrameLevel(row.bar:GetFrameLevel() + 2)
        row.thin:Hide()
        row.offLabel = D.text(row.over, "body", "tiny", "theme")
        row.offLabel:SetWordWrap(false)
        row.offLabel:Hide()
        row.offTime = D.text(row.over, "number", "small", "theme")
        row.offTime:SetWordWrap(false)
        row.offTime:SetJustifyH("LEFT")
        row.offTime:Hide()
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

-- The name of a hand for the element: a short word, a letter on a narrow element.
local function handName(cfg, key)
    return NAME[key][(cfg.width or 0) >= WORDS_MIN and 1 or 2]
end

local function labelsOn(cfg)
    return (cfg.height or 0) >= LABEL_MIN
end

-- The end of the family on the right of a row (see the head of the file); hidden when there is none.
local function familyEnd(row, view, spec, h)
    local cap = row.cap
    local cut, tint = ns.Identity.CastEnd(view) -- (the piece of a chosen frame style, in a colour of the family)
    local wanted = spec ~= nil and not spec.reduced and view.family ~= "modern" and view.family ~= "minimal"
    if not wanted then
        if cap then
            cap:Hide()
        end
        return
    end
    if not cap then
        cap = row.over:CreateTexture(nil, "OVERLAY", nil, 1)
        row.cap = cap
    end
    cap:ClearAllPoints()
    if cut and type(cut.texture) == "string" then
        -- the cut end of the family outside the bar, as wide as ratio x height so the angle stays (Modules/Castbars/Cast.lua)
        cap:SetTexture(cut.texture)
        cap:SetTexCoord(0, 1, 0, 1)
        cap:SetVertexColor(tint and tint[1] or 1, tint and tint[2] or 1, tint and tint[3] or 1, D.surfaceAlpha(ns.Theme.borderAlpha))
        cap:SetPoint("TOPLEFT", row.frame, "TOPRIGHT", 0, 0)
        cap:SetPoint("BOTTOMLEFT", row.frame, "BOTTOMRIGHT", 0, 0)
        cap:SetWidth(math.max(1, math.floor(h * (cut.ratio or 0.5) + 0.5)))
    else
        local e = spec.edge
        if not e then
            cap:Hide()
            return
        end
        cap:SetColorTexture(e[1], e[2], e[3], e[4] or 1)
        cap:SetPoint("TOPRIGHT", row.frame, "TOPRIGHT", 0, 0)
        cap:SetPoint("BOTTOMRIGHT", row.frame, "BOTTOMRIGHT", 0, 0)
        cap:SetWidth(ns.Pixel.px(2))
    end
    cap:Show()
end

-- The frame of the family on one row: plate, reduced contour or nothing (legacy). Cheap when nothing changed.
local function familyRow(view, row)
    local VD = ns.VisualDesigns
    local fam = VD and VD.ViewFor({ preview = view.preview == true }) or nil
    local h = view.cfg.height or 0
    local reduced = ns.Perf and ns.Perf.profile == "performance" or false
    if row.famView == (fam or false) and row.famH == h and row.famReduced == reduced and row.famAlpha == ns.Theme.borderAlpha then
        return
    end
    row.famView, row.famH, row.famReduced, row.famAlpha = fam or false, h, reduced, ns.Theme.borderAlpha
    local panel = row.panel
    if not fam then
        if panel.plate ~= nil then
            panel:SetFamilyPlate(nil)
        end
        panel:SetFamilyEdge(nil)
        panel:SetBorderColor(nil)
        panel:SetBodyShown(false)
        familyEnd(row, nil, nil, h)
        return
    end
    local spec = VD.Style(fam, "borderCompact", "normal")
    panel:SetBodyShown(true)
    panel:SetFamilyEdge(nil)
    if spec and not spec.native and h >= PLATE_MIN and type(spec.plate) == "table" then
        panel:SetBorderColor(nil)
        panel:SetFamilyPlate(spec, {})
        panel:SetFamilyLineColor(nil)
    else
        if panel.plate ~= nil then
            panel:SetFamilyPlate(nil)
        end
        local e = spec and spec.edge
        if e then
            panel:SetBorderColor(e[1], e[2], e[3], e[4] or 1)
        else
            panel:SetBorderColor(nil) -- Modern: the plain outline of the panel
        end
    end
    familyEnd(row, fam, spec, h)
end

local function styleRow(view, row)
    local cfg = view.cfg
    row.frame:SetSize(cfg.width, cfg.height)
    D.barColor(row.bar, rgb(cfg, row.key))
    local sharedRow = row.key == "main" and offThinWanted(view)
    row.time:ClearAllPoints()
    row.time:SetPoint("RIGHT", row.frame, "RIGHT", -4, 0)
    if cfg.showTime ~= true then
        row.time:Hide()
    end
    row.label:ClearAllPoints()
    if sharedRow then
        -- shared row: the main hand names itself right before its time
        row.label:SetPoint("RIGHT", row.frame, "RIGHT", -(4 + (cfg.showTime == true and TIME_W + 3 or 0)), 0)
    else
        row.label:SetPoint("LEFT", row.frame, "LEFT", 4, 0)
    end
    row.label:SetText(handName(cfg, row.key))
    row.label:SetTextColor(D.color("text"))
    row.label:SetShown(labelsOn(cfg))
    if row.thin then
        row.thin:ClearAllPoints()
        row.thin:SetPoint("BOTTOMLEFT", row.frame, "BOTTOMLEFT", 0, 0)
        row.thin:SetPoint("BOTTOMRIGHT", row.frame, "BOTTOMRIGHT", 0, 0)
        row.thin:SetHeight(math.max(2, math.floor(cfg.height * THIN + 0.5)))
        D.barColor(row.thin, rgb(cfg, "off"))
        -- name and time of the off hand at the left end of the shared row
        local offShown = sharedRow and labelsOn(cfg) and cfg.width >= SHARED_MIN
        row.offLabel:ClearAllPoints()
        row.offLabel:SetPoint("LEFT", row.frame, "LEFT", 4, 0)
        row.offLabel:SetText(handName(cfg, "off"))
        row.offLabel:SetTextColor(D.color("text"))
        row.offLabel:SetShown(offShown)
        row.offTime:ClearAllPoints()
        row.offTime:SetPoint("LEFT", row.offLabel, "RIGHT", 3, 0)
        row.offTime:SetWidth(TIME_W)
        row.offShown = offShown
        if not offShown or cfg.showTime ~= true then
            row.offTime:Hide()
        end
    end
    familyRow(view, row)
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

-- The off hand of a shared row rests: its fill empties, its time goes.
local function restOff(owner)
    if owner.thin then
        C.guard(KEY_TIMER, setValue, owner.thin, 0)
    end
    if owner.offBinding then
        C.guard(KEY_TIME, unbindOffTime, owner)
    end
    if owner.offTime then
        owner.offTime:Hide()
    end
end

local function rest(row)
    row.active = false
    C.guard(KEY_TIMER, setValue, row.bar, 0)
    if row.thin then
        restOff(row)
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
    elseif cfg.showTime == true and owner.offShown and C.guard(KEY_TIME, bindOffTime, owner, object) == true then
        owner.offTime:Show() -- the off hand's own time in the shared row
    elseif owner.offTime then
        owner.offTime:Hide()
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
                restOff(row.dueOwner)
            end
        end
        row.restFn[kind] = fn
    end
    row.dueTarget = row.dueTarget or {}
    row.dueTarget[kind] = target
    row.dueOwner = owner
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
    local times = view.editor and cfg.showTime == true
    for _, key in ipairs(ST.HANDS) do
        local row = view.rows[key]
        if row and not row.active then
            local example = view.editor and 0.5 or 0
            C.guard(KEY_TIMER, setValue, row.bar, example)
            -- an example time where the time of the hand stands (the binding writes the real one in the game)
            row.time:SetFormattedText("%.1f", EXAMPLE_TIME[key])
            row.time:SetShown(times)
            if row.thin then
                C.guard(KEY_TIMER, setValue, row.thin, example)
                row.offTime:SetFormattedText("%.1f", EXAMPLE_TIME.off)
                row.offTime:SetShown(times and row.offShown == true)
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

-- A new design, style or performance profile: every view takes the frame of the family again (the rows of the module also
-- through Swing.Style; nothing is drawn twice).
E.On("ZUI_THEME_CHANGED", function()
    for view in pairs(views) do
        for _, row in pairs(view.rows) do
            familyRow(view, row)
        end
    end
end, "swing.family")
