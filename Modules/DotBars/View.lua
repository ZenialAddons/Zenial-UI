local ADDON, ns = ...

local C, D, DT, Dots, L = ns.C, ns.D, ns.DotBarsCfg, ns.Dots, ns.L

local type, floor, ceil, max, min = type, math.floor, math.ceil, math.max, math.min
local UnitHealth = UnitHealth

-- The DoT bars: per enemy a line with its name and below it one bar per own DoT with the remaining time. The data is the DoT
-- forecast (Modules/DotForecast/Tracker.lua), which is made from the own casts: procs, weapon poisons and the DoTs of others are
-- not in it. Channelled spells are left out, the cast bar shows them. A row keeps plain copies of what it shows, never a dot:
-- the tracker uses its dots again. The name of an enemy and its health may be secret: they only go to a font string and to the
-- limit of a status bar.
local View = {}
ns.DotBarsView = View

local KEY_KILL = "dotbars.kill"
local EDGES = { "top", "bottom", "left", "right" }

-- Seconds and schools of the example; names in German and English.
local EXAMPLE = {
    { name = { "Defias-Plünderer", "Defias Pillager" }, target = true, enough = true, dots = {
        { name = { "Verderbnis", "Corruption" }, school = 32, left = 11, total = 18 },
        { name = { "Feuerbrand", "Immolate" }, school = 4, left = 8, total = 15 },
    } },
    { name = { "Defias-Magier", "Defias Magician" }, dots = {
        { name = { "Verderbnis", "Corruption" }, school = 32, left = 1.4, total = 18, renew = true },
        { name = { "Fluch der Pein", "Curse of Agony" }, school = 32, left = 14, total = 24 },
    } },
}

local function clamped(value, default, lo, hi)
    if type(value) ~= "number" or value ~= value then
        value = default
    end
    return max(lo, min(hi, floor(value)))
end

function View.Lines(cfg)
    return clamped(cfg.lines, DT.defaults.lines, DT.MIN_LINES, DT.MAX_LINES)
end

local function enemyCount(cfg)
    return clamped(cfg.enemies, DT.defaults.enemies, 1, DT.MAX_ENEMIES)
end

-- Height of the whole list for the settings: the lines and the gaps between them.
function View.Height(cfg)
    local n = View.Lines(cfg)
    return n * cfg.height + (n - 1) * cfg.spacing
end

-- Data -------------------------------------------------------------------------------------------------------------------

local buf, bufN = {}, 0
local sortTarget

local function before(a, b)
    if a == sortTarget or b == sortTarget then
        return a == sortTarget and b ~= sortTarget
    end
    return a.seq < b.seq
end

local function hasBar(e)
    for i = 1, e.n do
        if not e.dots[i].channel then
            return true
        end
    end
    return false
end

-- The entries to show, the target first, the others in the order in which they got their first DoT; how many of them may show;
-- the entry of the target. The list is reused.
function View.Collect(cfg)
    local n = 0
    local target
    if Dots.Active() then
        local list, count = Dots.Tracker.Entries()
        target = count > 0 and Dots.For("target") or nil
        for i = 1, count do
            local e = list[i]
            if (e == target or cfg.targetOnly ~= true) and hasBar(e) then
                n = n + 1
                buf[n] = e
            end
        end
    end
    for i = n + 1, bufN do
        buf[i] = nil
    end
    bufN = n
    sortTarget = target
    if n > 1 then
        table.sort(buf, before)
    end
    return buf, min(n, enemyCount(cfg)), target
end

-- Frames -----------------------------------------------------------------------------------------------------------------

function View.Create(parent, cfg)
    local view = { cfg = cfg, heads = {}, rows = {}, nHeads = 0, nRows = 0, hidden = false, wanted = false, ver = 1 }
    view.root = CreateFrame("Frame", nil, parent)
    view.root:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    view.root:Hide()
    return view
end

local function newHead(view)
    local head = {}
    local f = CreateFrame("Frame", nil, view.root)
    head.frame = f
    head.mark = f:CreateTexture(nil, "ARTWORK")
    head.mark:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -2)
    head.mark:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 2)
    head.mark:SetWidth(2)
    head.name = D.text(f, "body", "small", "theme")
    head.name:SetWordWrap(false)
    head.name:SetJustifyH("LEFT")
    local win, kbar = Dots.Widget.KillWindow(f, f:GetFrameLevel() + 2)
    win:SetPoint("RIGHT", f, "RIGHT", 0, 0)
    head.window, head.kbar = win, kbar
    head.enough = D.text(win, "body", "small", "theme")
    head.enough:SetWordWrap(false)
    head.enough:SetText(L("reicht", "enough"))
    head.enough:SetPoint("RIGHT", kbar:GetStatusBarTexture(), "RIGHT", -2, 0)
    head.skull = win:CreateTexture(nil, "ARTWORK")
    D.setIcon(head.skull, "dead")
    head.skull:SetPoint("RIGHT", head.enough, "LEFT", -3, 0)
    return head
end

local function newEdge(row, side)
    local edge = row.over:CreateTexture(nil, "OVERLAY")
    local f, px = row.frame, ns.Pixel.px(1)
    if side == "top" or side == "bottom" then
        local v = side == "top" and "TOP" or "BOTTOM"
        edge:SetPoint(v .. "LEFT", f, v .. "LEFT", 0, 0)
        edge:SetPoint(v .. "RIGHT", f, v .. "RIGHT", 0, 0)
        edge:SetHeight(px)
    else
        local h = side == "left" and "LEFT" or "RIGHT"
        edge:SetPoint("TOP" .. h, f, "TOP" .. h, 0, 0)
        edge:SetPoint("BOTTOM" .. h, f, "BOTTOM" .. h, 0, 0)
        edge:SetWidth(px)
    end
    edge:Hide()
    return edge
end

local function newRow(view)
    local row = {}
    row.frame = CreateFrame("Frame", nil, view.root)
    row.bar = D.bar(row.frame, {})
    row.bar:SetAllPoints(row.frame)
    row.over = CreateFrame("Frame", nil, row.frame)
    row.over:SetAllPoints(row.frame)
    row.over:SetFrameLevel(row.bar:GetFrameLevel() + 5)
    -- visual design family: the compact plate as the frame of the bar (as in Modules/Threat/List.lua)
    D.panel(row.over, { surface = "bg", shadow = false, alpha = 0 })
    ns.Kit.FamilyTrack(row.over, { compact = true })
    row.name = D.text(row.over, "body", "small", "theme")
    row.name:SetWordWrap(false)
    row.name:SetJustifyH("LEFT")
    row.time = D.text(row.over, "number", "small", "theme")
    row.time:SetWordWrap(false)
    row.time:SetPoint("RIGHT", row.frame, "RIGHT", -4, 0)
    row.name:SetPoint("LEFT", row.frame, "LEFT", 6, 0)
    row.name:SetPoint("RIGHT", row.time, "LEFT", -4, 0)
    -- the frame of "renewing pays off", in the colour of the mark on the action buttons (AB.PaintRefresh)
    row.edges = {}
    for i = 1, #EDGES do
        row.edges[i] = newEdge(row, EDGES[i])
    end
    return row
end

local function styleHead(view, head)
    local cfg = view.cfg
    head.frame:SetSize(cfg.width, cfg.height)
    head.mark:SetColorTexture(D.color("accent"))
    head.name:ClearAllPoints()
    head.name:SetPoint("LEFT", head.frame, "LEFT", 6, 0)
    if cfg.skull == true then
        local size = max(10, min(cfg.height, 20))
        head.skull:SetSize(size, size)
        head.enough:SetTextColor(D.color("success"))
        local text = C.plain(head.enough:GetStringWidth())
        local width = size + 7 + ceil(type(text) == "number" and text > 0 and text or 40)
        Dots.Widget.SizeKillWindow(head.window, head.kbar, width, cfg.height)
        head.name:SetPoint("RIGHT", head.frame, "RIGHT", -(width + 4), 0)
    else
        head.name:SetPoint("RIGHT", head.frame, "RIGHT", -4, 0)
    end
end

local function place(view, frame, line)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", view.root, "TOPLEFT", 0, -(line - 1) * (view.cfg.height + view.cfg.spacing))
    frame:Show()
end

local function headAt(view, i, line)
    local head = view.heads[i]
    if not head then
        head = newHead(view)
        view.heads[i] = head
    end
    if head.ver ~= view.ver then
        head.ver, head.line = view.ver, nil
        styleHead(view, head)
    end
    if head.line ~= line then
        head.line = line
        place(view, head.frame, line)
    end
    return head
end

local function rowAt(view, i, line)
    local row = view.rows[i]
    if not row then
        row = newRow(view)
        view.rows[i] = row
    end
    if row.ver ~= view.ver then
        row.ver, row.line, row.renew = view.ver, nil, nil
        row.frame:SetSize(view.cfg.width, view.cfg.height)
    end
    if row.line ~= line then
        row.line = line
        place(view, row.frame, line)
    end
    return row
end

-- Heads and rows beyond the used ones go.
local function finish(view, heads, rows)
    for i = heads + 1, view.nHeads do
        local head = view.heads[i]
        head.frame:Hide()
        head.entry, head.line = nil, nil
    end
    for i = rows + 1, view.nRows do
        local row = view.rows[i]
        row.frame:Hide()
        row.line = nil
    end
    view.nHeads, view.nRows = heads, rows
end

-- Painting ---------------------------------------------------------------------------------------------------------------

local function paintHead(head, isTarget)
    head.isTarget = isTarget
    head.name:SetTextColor(D.color(isTarget and "accent" or "text"))
    head.mark:SetShown(isTarget)
end

local function paintRenew(row, on)
    if row.renew == on then
        return
    end
    row.renew = on
    local r, g, b = D.color("info")
    local c = not on and Dots.Widget.SchoolColor(row.school)
    if c then
        D.barColor(row.bar, c[1], c[2], c[3])
    elseif on then
        D.barColor(row.bar, r, g, b)
    else
        D.barColor(row.bar, D.color("accent"))
    end
    for i = 1, #row.edges do
        if on then
            row.edges[i]:SetColorTexture(r, g, b, 1)
        end
        row.edges[i]:SetShown(on)
    end
end

local function setRow(row, name, school, start, expires)
    if row.school ~= school then
        row.school, row.renew = school, nil
    end
    row.start, row.expires = start, expires
    row.name:SetText(name or "")
end

-- The remaining time: whole seconds, below three seconds with one decimal. The text is only made when it changes.
local function paintTime(row, now)
    local left = max(0, row.expires - now)
    D.setBar(row.bar, left, max(0.1, row.expires - row.start))
    local short = left < 3
    local shown = short and floor(left * 10) / 10 or ceil(left)
    if row.shownTime ~= shown or row.shownShort ~= short then
        row.shownTime, row.shownShort = shown, short
        row.time:SetFormattedText(short and "%.1f s" or "%d s", shown)
    end
end

-- The bars at `now`. Called many times per second: no tables are made.
function View.Tick(view, now)
    for i = 1, view.nRows do
        paintTime(view.rows[i], now)
    end
end

local function killLimits(head, unit)
    head.kbar:SetMinMaxValues(0, UnitHealth(unit))
    head.kbar:SetValue(head.entry.kill)
    return true
end

-- Are the DoTs enough: only while the enemy can be read (it is the target or the focus or has a nameplate).
local function killShown(view, head)
    local e = head.entry
    if view.cfg.skull ~= true or e.n == 0 or e.kill <= 0 or C.broken[KEY_KILL] then
        return false
    end
    local unit = head.isTarget and "target" or Dots.Tracker.Token(e)
    return unit ~= nil and C.guard(KEY_KILL, killLimits, head, unit) == true
end

-- What depends on casts and health, a few times per second: does renewing pay off, are the DoTs enough.
function View.Check(view, now)
    if view.nRows > 0 then
        local free = Dots.Refresh.FreeAt(now)
        for i = 1, view.nRows do
            local row = view.rows[i]
            paintRenew(row, free >= row.expires - row.window)
        end
    end
    for i = 1, view.nHeads do
        local head = view.heads[i]
        head.window:SetShown(killShown(view, head))
    end
end

local function rootShown(view)
    return view.wanted and not view.hidden
end

-- Draws the entries (View.Collect) and returns how many bars show. An enemy whose name and first bar do not fit any more is left
-- out with all that follow.
function View.Show(view, entries, count, target, now)
    local total = View.Lines(view.cfg)
    local line, heads, rows = 0, 0, 0
    for i = 1, count do
        if line + 2 > total then
            break
        end
        local e = entries[i]
        line, heads = line + 1, heads + 1
        local head = headAt(view, heads, line)
        head.entry = e
        C.SetNameParts(head.name, e.name, e.surname)
        paintHead(head, e == target)
        for j = 1, e.n do
            local d = e.dots[j]
            if not d.channel and line < total then
                line, rows = line + 1, rows + 1
                local row = rowAt(view, rows, line)
                if row.spell ~= d.spell or row.expires ~= d.expires then
                    row.spell, row.window = d.spell, Dots.Refresh.Window(d.spell)
                end
                setRow(row, d.name, d.school, d.start, d.expires)
            end
        end
    end
    finish(view, heads, rows)
    View.Tick(view, now)
    View.Check(view, now)
    return rows
end

-- Example values for the layout editor and the settings page (View.Check must not run on them).
function View.ShowExample(view)
    local cfg = view.cfg
    local total = View.Lines(cfg)
    local enemies = cfg.targetOnly == true and 1 or enemyCount(cfg)
    local line, heads, rows = 0, 0, 0
    for i = 1, min(enemies, #EXAMPLE) do
        if line + 2 > total then
            break
        end
        local e = EXAMPLE[i]
        line, heads = line + 1, heads + 1
        local head = headAt(view, heads, line)
        head.entry = nil
        head.name:SetText(L(e.name[1], e.name[2]))
        paintHead(head, e.target == true)
        head.kbar:SetMinMaxValues(0, 1)
        head.kbar:SetValue(1)
        head.window:SetShown(cfg.skull == true and e.enough == true)
        for j = 1, #e.dots do
            local d = e.dots[j]
            if line < total then
                line, rows = line + 1, rows + 1
                local row = rowAt(view, rows, line)
                row.spell = nil
                setRow(row, L(d.name[1], d.name[2]), d.school, d.left - d.total, d.left)
                paintTime(row, 0)
                paintRenew(row, d.renew == true)
            end
        end
    end
    finish(view, heads, rows)
end

-- Whether the list shows at all.
function View.SetWanted(view, wanted)
    view.wanted = wanted == true
    view.root:SetShown(rootShown(view))
end

function View.SetHidden(view, hidden)
    view.hidden = hidden == true
    view.root:SetShown(rootShown(view))
end

-- New settings or a new theme: every head and row is styled again with the next draw.
function View.Style(view, cfg)
    view.cfg = cfg or view.cfg
    view.ver = view.ver + 1
    view.root:SetSize(view.cfg.width, View.Height(view.cfg))
end
