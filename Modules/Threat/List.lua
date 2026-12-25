local ADDON, ns = ...

local C, D, TH = ns.C, ns.D, ns.TH

local secret = C.secret

-- The threat list: the members of the group, the player and the own companion with their share of the threat against the target, one
-- bar per row. A share (scaledPct of UnitDetailedThreatSituation(unit, "target")) may be secret: it is then only given to
-- SetValue and SetFormattedText, never compared or calculated with, and the rows keep the fixed order of the group.
-- Only when every share is a plain number are the rows sorted, the highest share first.

local List = {}
ns.ThreatList = List

local KEY = "threat.read"
local EXAMPLE = { 100, 72, 40, 25, 15, 10, 8, 6, 4, 2 }
local EXAMPLE_CLASS = { "WARRIOR", "SHAMAN", "MAGE", "HUNTER", "ROGUE", "PRIEST", "DRUID", "PALADIN", "WARLOCK", "MAGE" }

-- Data -------------------------------------------------------------------------------------------------------------------

-- Tables of the run are reused (a run is up to four times per second): the returned lists are valid until the next call.
local unitsBuf, unitsN = { "player" }, 1
local entriesBuf, entriesN, entryPool = {}, 0, {}
local TOKENS = { party = {}, raid = {} } -- "party1", "raid12", ... made once
for i = 1, 40 do
    TOKENS.party[i] = "party" .. i
    TOKENS.raid[i] = "raid" .. i
end

local function cut(list, from, to)
    for i = from, to do
        list[i] = nil
    end
end

-- The tokens in a fixed order: the player first, then the members, the own companion last (while the shares are secret the list is
-- not sorted, and a full group then keeps its rows).
function List.Units()
    local n = 1
    unitsBuf[1] = "player"
    if IsInGroup() then
        local raid = IsInRaid() == true
        local tokens = raid and TOKENS.raid or TOKENS.party
        local count = raid and GetNumGroupMembers() or (GetNumGroupMembers() - 1)
        for i = 1, count do
            local unit = tokens[i] or ((raid and "raid" or "party") .. i)
            if UnitExists(unit) and not UnitIsUnit(unit, "player") then
                n = n + 1
                unitsBuf[n] = unit
            end
        end
    end
    if C.plain(UnitExists("pet")) == true then
        n = n + 1
        unitsBuf[n] = "pet"
    end
    cut(unitsBuf, n + 1, unitsN)
    unitsN = n
    return unitsBuf
end

local function readOne(unit)
    local tanking, status, scaled = UnitDetailedThreatSituation(unit, "target")
    return tanking, status, scaled
end

-- The entries { unit =, scaled =, order = } of the units that are on the threat list of the target. `sorted` is true when
-- every share was readable (the entries are then sorted); `scaled` of an entry may be a secret value otherwise.
local function byShare(a, b)
    if a.scaled ~= b.scaled then
        return a.scaled > b.scaled
    end
    return a.order < b.order
end

function List.Collect(max)
    local plain, n = true, 0
    local units = List.Units()
    for i = 1, unitsN do
        local unit = units[i]
        local _, _, scaled = C.guard(KEY, readOne, unit)
        local isSecret = secret(scaled)
        if isSecret or type(scaled) == "number" then
            if isSecret then
                plain = false
            end
            n = n + 1
            local entry = entryPool[n]
            if not entry then
                entry = {}
                entryPool[n] = entry
            end
            entry.unit, entry.scaled, entry.order = unit, scaled, i
            entriesBuf[n] = entry
        end
    end
    cut(entriesBuf, n + 1, entriesN)
    entriesN = n
    if plain then
        table.sort(entriesBuf, byShare)
    end
    if n > max then
        cut(entriesBuf, max + 1, n)
        entriesN = max
    end
    return entriesBuf, plain
end

-- View -------------------------------------------------------------------------------------------------------------------

function List.Create(parent, cfg)
    local view = { cfg = cfg, rows = {}, editor = false, hidden = false, wanted = false }
    view.root = CreateFrame("Frame", nil, parent)
    view.root:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    return view
end

local function rowFor(view, i)
    local row = view.rows[i]
    if row then
        return row
    end
    row = {}
    row.frame = CreateFrame("Frame", nil, view.root)
    row.bar = D.bar(row.frame, {})
    row.bar:SetAllPoints(row.frame)
    row.over = CreateFrame("Frame", nil, row.frame)
    row.over:SetAllPoints(row.frame)
    row.over:SetFrameLevel(row.bar:GetFrameLevel() + 5)
    -- visual design family: the compact plate (edge and inner line) as the frame of the bar, above the fill; the body of the plate is the
    -- background of the bar, so the panel itself draws no fill (alpha 0). Nothing under legacy and modern. Made once with the row.
    D.panel(row.over, { surface = "bg", shadow = false, alpha = 0 })
    ns.Kit.FamilyTrack(row.over, { compact = true })
    row.mark = row.over:CreateTexture(nil, "OVERLAY")
    row.mark:SetPoint("TOPLEFT", row.frame, "TOPLEFT", 0, 0)
    row.mark:SetPoint("BOTTOMLEFT", row.frame, "BOTTOMLEFT", 0, 0)
    row.mark:SetWidth(2)
    row.mark:Hide()
    row.name = D.text(row.over, "body", "small", "theme")
    row.name:SetWordWrap(false)
    row.name:SetJustifyH("LEFT")
    row.value = D.text(row.over, "number", "small", "theme")
    row.value:SetWordWrap(false)
    row.frame:Hide()
    view.rows[i] = row
    return row
end

local function rowCount(view)
    local n = view.cfg.rows
    if type(n) ~= "number" or n < 1 then
        n = 1
    end
    return math.min(n, TH.MAX_ROWS)
end

-- Height of the whole list for the settings: the rows and the gaps between them.
function List.Height(cfg)
    local n = math.min(math.max(cfg.rows, 1), TH.MAX_ROWS)
    return n * cfg.height + (n - 1) * cfg.spacing
end

local function styleRow(view, row, i)
    local cfg = view.cfg
    row.frame:SetSize(cfg.width, cfg.height)
    row.frame:ClearAllPoints()
    row.frame:SetPoint("TOPLEFT", view.root, "TOPLEFT", 0, -(i - 1) * (cfg.height + cfg.spacing))
    row.name:ClearAllPoints()
    row.name:SetPoint("LEFT", row.frame, "LEFT", 6, 0)
    row.value:ClearAllPoints()
    row.value:SetPoint("RIGHT", row.frame, "RIGHT", -4, 0)
    row.name:SetPoint("RIGHT", row.value, "LEFT", -4, 0)
    row.value:SetShown(cfg.showValue == true)
end

local function rootShown(view)
    return view.wanted and not view.hidden
end

local function applyRows(view, count)
    for i = 1, TH.MAX_ROWS do
        local row = view.rows[i]
        if i <= count then
            row = rowFor(view, i)
            styleRow(view, row, i)
            row.frame:Show()
        elseif row then
            row.frame:Hide()
        end
    end
end

local function paintRow(row, unit, scaled, own)
    if unit == "pet" then -- the class the client names for a companion says nothing: a neutral bar
        D.barColor(row.bar, D.color("muted"))
    else
        local _, class = UnitClass(unit)
        D.barColor(row.bar, D.classColor(class))
    end
    D.setBar(row.bar, scaled, 100)
    C.SetUnitName(row.name, unit)
    if own then
        row.name:SetTextColor(D.color("accent"))
        row.mark:SetColorTexture(D.color("accent"))
        row.mark:Show()
    else
        row.name:SetTextColor(D.color("text"))
        row.mark:Hide()
    end
    if row.value:IsShown() then
        row.value:SetFormattedText("%.0f%%", scaled)
    end
end

-- Shows the entries (see List.Collect). Rows beyond the entries go.
function List.Show(view, entries)
    local cfg = view.cfg
    view.root:SetSize(cfg.width, List.Height(cfg))
    local count = math.min(#entries, rowCount(view))
    applyRows(view, count)
    for i = 1, count do
        local entry = entries[i]
        paintRow(view.rows[i], entry.unit, entry.scaled, entry.unit == "player")
    end
    view.root:SetShown(rootShown(view))
end

-- Example rows for the layout editor (plain numbers, the class colours of the first classes).
function List.ShowExample(view)
    local cfg = view.cfg
    view.root:SetSize(cfg.width, List.Height(cfg))
    local count = rowCount(view)
    applyRows(view, count)
    for i = 1, count do
        local row = view.rows[i]
        D.barColor(row.bar, D.classColor(EXAMPLE_CLASS[i]))
        D.setBar(row.bar, EXAMPLE[i], 100)
        row.name:SetText(string.format(ns.L("Beispiel %d", "Example %d"), i))
        row.name:SetTextColor(D.color(i == 2 and "accent" or "text"))
        row.mark:SetShown(i == 2)
        if i == 2 then
            row.mark:SetColorTexture(D.color("accent"))
        end
        if row.value:IsShown() then
            row.value:SetFormattedText("%.0f%%", EXAMPLE[i])
        end
    end
    view.root:SetShown(rootShown(view))
end

-- Whether the list shows at all.
function List.SetWanted(view, wanted)
    view.wanted = wanted == true
    view.root:SetShown(rootShown(view))
end

function List.SetHidden(view, hidden)
    view.hidden = hidden == true
    view.root:SetShown(rootShown(view))
end

function List.Style(view, cfg)
    view.cfg = cfg or view.cfg
    view.root:SetSize(view.cfg.width, List.Height(view.cfg))
end
