local ADDON, ns = ...

local C, D, TK = ns.C, ns.D, ns.TK

-- The view of the aggro overview: a header line "Aggro mine/all" and up to five lines with the member that holds enemies and the
-- number of them. The name of a member may be secret: it only goes to SetText and is never compared or joined to a string.

local View = {}
ns.TankView = View

local EXAMPLE_CLASS = { "SHAMAN", "MAGE", "ROGUE", "HUNTER", "PRIEST" }
local EXAMPLE_COUNT = { 2, 1, 1, 1, 1 }

local function nameCount(cfg)
    local n = cfg.names
    if type(n) ~= "number" then
        n = TK.defaults.names
    end
    return math.min(math.max(math.floor(n), 0), TK.MAX_NAMES)
end

-- Height of the whole overview: the header and the lines of the holders.
function View.Height(cfg)
    return (1 + nameCount(cfg)) * cfg.height
end

function View.Create(parent, cfg)
    local view = { cfg = cfg, lines = {}, hidden = false, wanted = false }
    view.root = CreateFrame("Frame", nil, parent)
    view.root:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    D.panel(view.root, { surface = "bg", shadow = false })
    view.header = D.text(view.root, "body", "small", "theme")
    view.header:SetWordWrap(false)
    view.header:SetJustifyH("LEFT")
    view.root:Hide()
    return view
end

local function lineFor(view, i)
    local line = view.lines[i]
    if line then
        return line
    end
    line = {}
    line.name = D.text(view.root, "body", "small", "theme")
    line.name:SetWordWrap(false)
    line.name:SetJustifyH("LEFT")
    line.count = D.text(view.root, "number", "small", "theme")
    line.count:SetWordWrap(false)
    line.count:SetJustifyH("RIGHT")
    view.lines[i] = line
    return line
end

local function place(view, line, i)
    local cfg = view.cfg
    local y = -i * cfg.height
    line.count:ClearAllPoints()
    line.count:SetPoint("TOPRIGHT", view.root, "TOPRIGHT", -6, y)
    line.count:SetHeight(cfg.height)
    line.name:ClearAllPoints()
    line.name:SetPoint("TOPLEFT", view.root, "TOPLEFT", 6, y)
    line.name:SetPoint("RIGHT", line.count, "LEFT", -4, 0)
    line.name:SetHeight(cfg.height)
end

local function rootShown(view)
    return view.wanted and not view.hidden
end

function View.Style(view, cfg)
    view.cfg = cfg or view.cfg
    cfg = view.cfg
    view.root:SetSize(cfg.width, View.Height(cfg))
    view.header:ClearAllPoints()
    view.header:SetPoint("TOPLEFT", view.root, "TOPLEFT", 6, 0)
    view.header:SetPoint("RIGHT", view.root, "RIGHT", -6, 0)
    view.header:SetHeight(cfg.height)
    for i = 1, TK.MAX_NAMES do
        if view.lines[i] then
            place(view, view.lines[i], i)
        end
    end
end

local function paintHeader(view, mine, loose)
    view.header:SetFormattedText(ns.L("Aggro %d/%d", "Aggro %d/%d"), mine, mine + loose)
    view.header:SetTextColor(D.color(loose == 0 and "success" or "danger"))
end

local function showLines(view, count)
    for i = 1, TK.MAX_NAMES do
        local line = view.lines[i]
        if i <= count then
            line = lineFor(view, i)
            place(view, line, i)
            line.name:Show()
            line.count:Show()
        elseif line then
            line.name:Hide()
            line.count:Hide()
        end
    end
end

-- Shows the counts. `holders` and `counts`: the tokens of the members that hold enemies (best first) and the number each holds.
function View.Show(view, mine, loose, holders, holdersN, counts)
    local count = math.min(holdersN, nameCount(view.cfg))
    view.root:SetSize(view.cfg.width, View.Height(view.cfg))
    paintHeader(view, mine, loose)
    showLines(view, count)
    for i = 1, count do
        local token = holders[i]
        local line = view.lines[i]
        local _, class = UnitClass(token)
        line.name:SetText((UnitName(token)))
        line.name:SetTextColor(D.classColor(class))
        line.count:SetFormattedText("%d", counts[token])
        line.count:SetTextColor(D.color("text"))
    end
end

-- Example values for the layout editor and the settings page.
function View.ShowExample(view)
    local count = nameCount(view.cfg)
    view.root:SetSize(view.cfg.width, View.Height(view.cfg))
    paintHeader(view, 3, 4)
    showLines(view, count)
    for i = 1, count do
        local line = view.lines[i]
        line.name:SetFormattedText(ns.L("Beispiel %d", "Example %d"), i)
        line.name:SetTextColor(D.classColor(EXAMPLE_CLASS[i]))
        line.count:SetFormattedText("%d", EXAMPLE_COUNT[i])
        line.count:SetTextColor(D.color("text"))
    end
end

function View.SetWanted(view, wanted)
    view.wanted = wanted == true
    view.root:SetShown(rootShown(view))
end

function View.SetHidden(view, hidden)
    view.hidden = hidden == true
    view.root:SetShown(rootShown(view))
end
