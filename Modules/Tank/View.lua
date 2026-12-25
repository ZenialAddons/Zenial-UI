local ADDON, ns = ...

local C, D, TK = ns.C, ns.D, ns.TK

-- The view of the aggro overview: a header line "Aggro mine/all" and up to five lines with the member that holds enemies and the
-- number of them. The name of a member may be secret: it only goes to SetText and is never compared or joined to a string.
-- Every line has three places that do not mix: the status column on the left (the same column as the status of the header), the
-- name, and the number of enemies in its own column on the right. A line of a player who holds enemies (gefährdet) shows a
-- warning sign, a mark on its left edge, a tinted band and the number in the danger colour, and it stands before the lines of
-- companions; a companion line shows none of it and is dimmed. So the endangered line differs by shape, place and colour.
-- Visual design family: the plate of the family on the panel (Kit.FamilyTrack) and the head of the family on the header
-- (Kit.FamilyHeadTrack: the material of the family or its line); both follow the design by themselves. Nothing here moves.

local View = {}
ns.TankView = View

-- example lines: class, number of enemies, companion (sorted as the module sorts: players first)
local EXAMPLE = { { "PRIEST", 2, false }, { "HUNTER", 1, true }, { "WARLOCK", 1, true }, { "SHAMAN", 1, true }, { "MAGE", 1, true } }
local EDGE = 3        -- room the plate of a family takes on each side (the band and the mark stay inside it)
local BAND_ALPHA = 0.16
local DIM = 0.72      -- companion lines
local COMPACT = 36    -- below this height the panel takes the compact plate (VisualDesigns PARAMS compactHeight)
local HEAD_DROP = 2

local function nameCount(cfg)
    local n = cfg.names
    if type(n) ~= "number" then
        n = TK.defaults.names
    end
    return math.min(math.max(math.floor(n), 0), TK.MAX_NAMES)
end

-- Height of the whole overview: the header and the lines of the holders. The layout item keeps it; the panel on the screen is only
-- as high as the lines in use (fit), so a fight with every enemy on the player shows the header alone.
function View.Height(cfg)
    return (1 + nameCount(cfg)) * cfg.height
end

-- Size of a status sign for a line height: fits the line with 2 px above and below, 8 to 14 px.
local function signSize(height)
    return math.max(8, math.min(14, math.floor(height - 4)))
end

-- The header follows the head of the family: a light material (parchment, book, caption) gives its ink to the text, the status
-- sign keeps its colour and its shape.
local function onHead(view, kind, ink)
    view.ink = kind == "material" and ink or nil
    if view.mine then
        View.PaintHeader(view, view.mine, view.loose)
    end
end

function View.Create(parent, cfg)
    local view = { cfg = cfg, lines = {}, hidden = false, wanted = false }
    view.root = CreateFrame("Frame", nil, parent)
    view.root:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    D.panel(view.root, { surface = "bg", shadow = false })
    view.family = {} -- the options of the plate (Kit.FamilyTrack keeps the table; Style sets `compact`)
    -- the head: a frame of its own so the head of the family can lie behind the text
    view.head = CreateFrame("Frame", nil, view.root)
    view.head:EnableMouse(false)
    view.header = D.text(view.head, "body", "small", "theme")
    view.header:SetWordWrap(false)
    view.header:SetJustifyH("LEFT")
    view.headSign = view.head:CreateTexture(nil, "OVERLAY")
    view.headSign:Hide()
    view.headOpts = { text = view.header, after = function(kind, ink)
        onHead(view, kind, ink)
    end }
    view.root:Hide()
    return view
end

local function lineFor(view, i)
    local line = view.lines[i]
    if line then
        return line
    end
    line = {}
    local root = view.root
    -- band and mark lie under the texts; made once per line and reused on every run
    line.band = root:CreateTexture(nil, "ARTWORK", nil, -2)
    line.band:Hide()
    line.mark = root:CreateTexture(nil, "ARTWORK", nil, 1)
    line.mark:SetWidth(2)
    line.mark:Hide()
    line.sign = root:CreateTexture(nil, "OVERLAY")
    D.setIcon(line.sign, "warning")
    line.sign:Hide()
    line.name = D.text(root, "body", "small", "theme")
    line.name:SetWordWrap(false)
    line.name:SetJustifyH("LEFT")
    line.count = D.text(root, "number", "small", "theme")
    line.count:SetWordWrap(false)
    line.count:SetJustifyH("RIGHT")
    view.lines[i] = line
    return line
end

local function place(view, line, i)
    local cfg = view.cfg
    local y = -i * cfg.height
    local root, size = view.root, signSize(cfg.height)
    line.band:ClearAllPoints()
    line.band:SetPoint("TOPLEFT", root, "TOPLEFT", EDGE, y)
    line.band:SetPoint("TOPRIGHT", root, "TOPRIGHT", -EDGE, y)
    line.band:SetHeight(cfg.height)
    line.mark:ClearAllPoints()
    line.mark:SetPoint("TOPLEFT", root, "TOPLEFT", EDGE, y - 1)
    line.mark:SetHeight(math.max(1, cfg.height - 2))
    line.sign:ClearAllPoints()
    line.sign:SetPoint("LEFT", root, "TOPLEFT", EDGE + 4, y - cfg.height / 2)
    line.sign:SetSize(size, size)
    line.count:ClearAllPoints()
    line.count:SetPoint("TOPRIGHT", root, "TOPRIGHT", -6, y)
    line.count:SetHeight(cfg.height)
    line.name:ClearAllPoints()
    line.name:SetPoint("TOPLEFT", root, "TOPLEFT", EDGE + 4 + size + 3, y)
    line.name:SetPoint("RIGHT", line.count, "LEFT", -6, 0)
    line.name:SetHeight(cfg.height)
end

local function rootShown(view)
    return view.wanted and not view.hidden
end

function View.Style(view, cfg)
    view.cfg = cfg or view.cfg
    cfg = view.cfg
    local height = (1 + math.min(view.count or nameCount(cfg), nameCount(cfg))) * cfg.height
    view.root:SetSize(cfg.width, height)
    local size = signSize(cfg.height)
    -- the head frame reaches HEAD_DROP px into the first line: the line of a family (drawn 2 px above the bottom of the head) then
    -- lies on the border between the header and the lines and not through the letters; the texts stay centred in the header line
    view.head:ClearAllPoints()
    view.head:SetPoint("TOPLEFT", view.root, "TOPLEFT", 1, 0)
    view.head:SetPoint("TOPRIGHT", view.root, "TOPRIGHT", -1, 0)
    view.head:SetHeight(cfg.height + HEAD_DROP)
    view.headSign:ClearAllPoints()
    view.headSign:SetPoint("LEFT", view.head, "LEFT", EDGE + 3, HEAD_DROP / 2)
    view.headSign:SetSize(size, size)
    view.header:ClearAllPoints()
    view.header:SetPoint("LEFT", view.head, "LEFT", EDGE + 3 + size + 3, HEAD_DROP / 2)
    view.header:SetPoint("RIGHT", view.head, "RIGHT", -5, HEAD_DROP / 2)
    view.header:SetHeight(cfg.height)
    for i = 1, TK.MAX_NAMES do
        if view.lines[i] then
            place(view, view.lines[i], i)
        end
    end
    -- visual design family (layout only, never the run): the plate on the panel, the head behind the header
    local Kit = ns.Kit
    if Kit and Kit.FamilyTrack then
        view.family.compact = height < COMPACT
        Kit.FamilyTrack(view.root, view.family)
        Kit.FamilyHeadTrack(view.head, view.headOpts)
    end
end

-- "Aggro mine/all" and the status sign of the header: a check with no loose enemy, the warning sign with one.
function View.PaintHeader(view, mine, loose)
    view.mine, view.loose = mine, loose
    view.header:SetFormattedText(ns.L("Aggro %d/%d", "Aggro %d/%d"), mine, mine + loose)
    local token = loose == 0 and "success" or "danger"
    local ink = view.ink
    if ink then
        view.header:SetTextColor(ink[1], ink[2], ink[3])
    else
        view.header:SetTextColor(D.color(token))
    end
    D.setIcon(view.headSign, loose == 0 and "check" or "warning")
    view.headSign:SetVertexColor(D.color(token))
    view.headSign:Show()
end
local paintHeader = View.PaintHeader

-- The panel ends under the last line in use. A panel lower than COMPACT takes the compact plate; Kit only runs when that changes.
local function fit(view, count)
    local cfg = view.cfg
    local height = (1 + count) * cfg.height
    view.count = count
    view.root:SetSize(cfg.width, height)
    local compact = height < COMPACT
    local Kit = ns.Kit
    if view.family.compact ~= compact and Kit and Kit.FamilyTrack then
        view.family.compact = compact
        Kit.FamilyTrack(view.root, view.family)
    end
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
            line.sign:Hide()
            line.mark:Hide()
            line.band:Hide()
        end
    end
end

-- The status of one line: `pet` true for a companion, otherwise a player who holds enemies (endangered).
local function paintStatus(line, pet)
    line.pet = pet
    if pet then
        line.sign:Hide()
        line.mark:Hide()
        line.band:Hide()
        line.count:SetTextColor(D.color("text"))
        line.name:SetAlpha(DIM)
        line.count:SetAlpha(DIM)
        return
    end
    local r, g, b = D.color("danger")
    line.sign:SetVertexColor(r, g, b, 1)
    line.sign:Show()
    line.mark:SetColorTexture(r, g, b, 1)
    line.mark:Show()
    line.band:SetColorTexture(r, g, b, BAND_ALPHA)
    line.band:Show()
    line.count:SetTextColor(r, g, b)
    line.name:SetAlpha(1)
    line.count:SetAlpha(1)
end

-- Shows the counts. `holders` and `counts`: the tokens of the members that hold enemies (players first, then most enemies) and the
-- number each holds; `kinds[token]` is "pet" for a companion (Core/Holders.lua).
function View.Show(view, mine, loose, holders, holdersN, counts, kinds)
    local count = math.min(holdersN, nameCount(view.cfg))
    fit(view, count)
    paintHeader(view, mine, loose)
    showLines(view, count)
    for i = 1, count do
        local token = holders[i]
        local line = view.lines[i]
        local _, class = UnitClass(token)
        line.name:SetText((UnitName(token)))
        line.name:SetTextColor(D.classColor(class))
        line.count:SetFormattedText("%d", counts[token])
        paintStatus(line, kinds ~= nil and kinds[token] == "pet")
    end
end

-- Example values for the layout editor and the settings page: one endangered player among companions.
function View.ShowExample(view)
    local count = nameCount(view.cfg)
    fit(view, count)
    paintHeader(view, 3, 4)
    showLines(view, count)
    for i = 1, count do
        local line, ex = view.lines[i], EXAMPLE[i]
        if ex[3] then
            line.name:SetFormattedText(ns.L("Begleiter %d", "Companion %d"), i)
        else
            line.name:SetFormattedText(ns.L("Beispiel %d", "Example %d"), i)
        end
        line.name:SetTextColor(D.classColor(ex[1]))
        line.count:SetFormattedText("%d", ex[2])
        paintStatus(line, ex[3])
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
