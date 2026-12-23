local ADDON, ns = ...

local D, L, Presets = ns.D, ns.L, ns.Presets

-- The drawings of the setup wizard. Two kinds, both flat pools of textures that are created while the wizard is built
-- (a texture is only added the first time a drawing needs it) and re-pointed by :Set. There is no per-frame work.
--
--   Preview.New(parent, w, h, fill)   the arrangement of a real preset on the screen (Presets.Schematic): every item
--                                     at its true place and size, drawn as a small recognisable miniature.
--                                     At most MAX_ARRANGEMENT textures; an item that no longer fits is drawn as one
--                                     flat block, one that does not fit at all is left out.
--   Preview.NewSample(parent, w, h)   the LOOK of a style (ns.Themes.presets): a player frame, a cast bar and a row of
--                                     action buttons with the theme values of that style. At most MAX_SAMPLE textures.
--   Preview.NewStyle(parent, w, h)    a style card: the arrangement of the style on top (at most MAX_STYLE_ARRANGEMENT
--                                     textures) and a compact sample (no action buttons) below it.
--   Preview.NewDesign(parent, w, h)   the look of a visual design (Design/VisualDesigns.lua): a frame with the body, edge,
--                                     header and marks of the family, a cast bar and buttons. At most MAX_DESIGN textures.
--   Preview.Look(id)                  the colours a design draws with (body, edge, header, marks); the arrangement preview
--                                     takes them through the option `design` of Object:Set, with `modules` (items of a
--                                     module that is off are left out) and `smart` (members of the column get an accent edge).

local Preview = {}
ns.SetupPreview = Preview

local MAX_ARRANGEMENT = 224
local MAX_SAMPLE = 72
local MAX_STYLE_ARRANGEMENT = 120
local MAX_DESIGN = 56
Preview.MAX_ARRANGEMENT, Preview.MAX_SAMPLE, Preview.MAX_DESIGN = MAX_ARRANGEMENT, MAX_SAMPLE, MAX_DESIGN
Preview.MAX_STYLE_ARRANGEMENT = MAX_STYLE_ARRANGEMENT

local MIN_SIDE = 3 -- an item is never drawn smaller than this in one direction (screen units of the drawing)

local floor, max, min, abs, log = math.floor, math.max, math.min, math.abs, math.log

-- Texture pool ----------------------------------------------------------------------------------------------------------

local Canvas = {}
Canvas.__index = Canvas

local function newCanvas(holder, limit)
    return setmetatable({ holder = holder, limit = limit, pool = {}, order = {}, n = 0, used = 0 }, Canvas)
end

function Canvas:take()
    local n = self.n + 1
    if n > self.limit then
        return nil
    end
    self.n = n
    local t = self.pool[n]
    if not t then
        t = self.holder:CreateTexture(nil, "ARTWORK", nil, 1)
        self.pool[n] = t
    end
    return t
end

-- The client draws the textures of one layer and sublevel in no defined order, and the drawings stack (a dark body, a
-- fill on it, marks on the fill). So every rectangle gets the sublevel after the highest one it lies on: BORDER -8 up to
-- ARTWORK 7, 32 steps (the labels are font strings in OVERLAY). `self.order[i]` = { x, y, w, h, depth } of texture i.
local MAX_DEPTH = 31

local function place(self, t, x, y, w, h)
    w, h = max(w, 0.5), max(h, 0.5)
    local order, n, depth = self.order, self.n, 0
    for i = 1, n - 1 do
        local r = order[i]
        if r[5] >= depth and x < r[1] + r[3] and r[1] < x + w and y < r[2] + r[4] and r[2] < y + h then
            depth = r[5] + 1
        end
    end
    if depth > MAX_DEPTH then
        depth = MAX_DEPTH
    end
    local r = order[n]
    if not r then
        r = {}
        order[n] = r
    end
    r[1], r[2], r[3], r[4], r[5] = x, y, w, h, depth
    if depth < 16 then
        t:SetDrawLayer("BORDER", depth - 8)
    else
        t:SetDrawLayer("ARTWORK", depth - 24)
    end
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", self.holder, "TOPLEFT", x, -y)
    t:SetSize(w, h)
    t:Show()
end

-- c = { r, g, b, a }
function Canvas:rect(x, y, w, h, c)
    local t = self:take()
    if not t then
        return
    end
    t:SetTexture(nil)
    t:SetVertexColor(1, 1, 1, 1)
    t:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
    place(self, t, x, y, w, h)
end

-- A bar fill: the texture file of the style tinted with c; a flat style is a plain rectangle.
function Canvas:bar(x, y, w, h, path, c)
    if not path or path == D.tex.Flat then
        return self:rect(x, y, w, h, c)
    end
    local t = self:take()
    if not t then
        return
    end
    t:SetTexture(path)
    t:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
    place(self, t, x, y, w, h)
end

function Canvas:finish()
    for i = self.n + 1, #self.pool do
        self.pool[i]:Hide()
    end
    self.used = self.n
end

-- Colours ---------------------------------------------------------------------------------------------------------------

local function col(key, a)
    local r, g, b = D.color(key)
    return { r, g, b, a or 1 }
end

local function mix(c, toKey, t, a)
    local r, g, b = D.color(toKey)
    return { c[1] + (r - c[1]) * t, c[2] + (g - c[2]) * t, c[3] + (b - c[3]) * t, a or c[4] or 1 }
end

-- Class and reaction colours as bar fills are blended toward the panel (like theme.classTint).
local function tint(c)
    return mix(c, "panel", 0.25, 1)
end

local function scaled(c, f)
    return { c[1] * f, c[2] * f, c[3] * f, 1 }
end

local function playerClass()
    local file
    if type(UnitClass) == "function" then
        local ok, _, f = pcall(UnitClass, "player")
        if ok then
            file = f
        end
    end
    return type(file) == "string" and file or "MAGE"
end

local function classColor(classFile)
    local r, g, b = D.classColor(classFile)
    return { r, g, b, 1 }
end

-- Look of a design ------------------------------------------------------------------------------------------------------

-- The colours of a design as the preview draws them: { body, edge, edgeWidth, header, native, shadow, segments, mark }.
-- The previous look (and any design without artwork) is drawn with the current surface and line colours. Reads only.
function Preview.Look(id)
    local VD = ns.VisualDesigns
    local view = VD and VD.ViewFor({ design = id })
    local look = { body = col("panel"), edge = col("line"), edgeWidth = 1, accent = col("accent") }
    if not view then
        return look
    end
    local p = view.params or {}
    local border = VD.Style(view, "border", "normal")
    if p.body and p.body.color then
        local c = p.body.color
        look.body = { c[1], c[2], c[3], 1 }
    end
    if border and border.edge then
        look.edge = border.edge
    end
    local width = border and border.edgeWidth
    look.edgeWidth = type(width) == "number" and max(1, min(3, floor(width + 0.5))) or 1
    local header = p.header and p.header.color
    look.header = header and { header[1], header[2], header[3], header[4] or 1 } or nil
    look.native = p.native == true
    look.segments = p.segments
    local shadow = p.shadow and VD.Style(view, "border", "normal")
    look.shadow = shadow and shadow.shadow and { shadow.shadow.color[1], shadow.shadow.color[2], shadow.shadow.color[3],
        shadow.shadow.color[4] } or nil
    local mark = (p.rivets and p.rivets.color) or (p.stars and p.stars.color) or (p.notch and p.notch.color)
    look.mark = mark and { mark[1], mark[2], mark[3], 1 } or nil
    return look
end

-- Drawing list of the arrangement ----------------------------------------------------------------------------------------

-- Each planner returns a flat list of { x, y, w, h, c } in the order they are drawn.
local function add(list, x, y, w, h, c)
    list[#list + 1] = { x, y, w, h, c }
end

local function atLeast(x, y, w, h)
    if w < MIN_SIDE then
        x, w = x - (MIN_SIDE - w) / 2, MIN_SIDE
    end
    if h < MIN_SIDE then
        y, h = y - (MIN_SIDE - h) / 2, MIN_SIDE
    end
    return x, y, w, h
end

-- Divisor of n whose grid (cols x n / cols) has the aspect ratio closest to w / h.
local function gridFor(n, w, h)
    local best, bestScore = 1, math.huge
    for cols = 1, n do
        if n % cols == 0 then
            local score = abs(log((cols / (n / cols)) / (w / h)))
            if score < bestScore then
                best, bestScore = cols, score
            end
        end
    end
    return best, n / best
end

-- Level of detail: parts (buttons, cells, pips) are drawn singly only when each pitch is at least DETAIL px (a part of
-- about 4 with a 1 px gap); below that an item is one calm block.
local DETAIL = 5

-- Two neutral steps for everything that does not orient the player; colour is for the own frame (accent), the target
-- (danger), the focus (warning) and the group (success).
local function stepLow()
    return col("lineStrong")
end

local function stepHigh()
    return col("muted", 0.6)
end

-- Squares in a grid with 1 unit gaps (action buttons, pips, aura icons) when the parts are big enough, else one block.
local function squares(list, x, y, w, h, n, c)
    local cols, rows = gridFor(n, w, h)
    local cw, ch = w / cols, h / rows
    if cw < DETAIL or ch < DETAIL then
        add(list, x, y, w, h, c)
        return
    end
    for i = 0, n - 1 do
        local cx, cy = x + (i % cols) * cw, y + floor(i / cols) * ch
        add(list, cx, cy, cw - 1, ch - 1, c)
    end
end

-- One health cell: dark body with a fill of `frac` of its width.
local function cell(list, x, y, w, h, c, frac, look)
    add(list, x, y, w, h, look and look.edge or col("line"))
    if look then
        add(list, x + 1, y + 1, max(w - 2, 1), max(h - 2, 1), look.body)
    end
    add(list, x + 1, y + 1, max((w - 2) * frac, 1), max(h - 2, 1), c)
end

local GROUP_FRAC = { 1, 0.8, 0.55, 0.9, 0.7 }

-- A group: cells with a health fill; when the cells are too small one block of the group colour (a raid: one per column).
local function groupCells(list, x, y, w, h, cols, rows, single, look)
    local cw, ch = w / cols, h / rows
    local c = col("success", 0.85)
    if cw < DETAIL or ch < DETAIL then
        if single then
            add(list, x, y, w, h, c)
            return
        end
        for cx = 0, cols - 1 do
            add(list, x + cx * cw, y, cw - (cols > 1 and 1 or 0), h, c)
        end
        return
    end
    local i = 0
    for cx = 0, cols - 1 do
        for cy = 0, rows - 1 do
            i = i + 1
            cell(list, x + cx * cw, y + cy * ch, cw - 1, ch - 1, c, GROUP_FRAC[(i - 1) % 5 + 1], look)
        end
    end
end

-- Unit frame: dark body, health fill, thin power strip (when it is tall enough).
local function unitFrame(list, x, y, w, h, c, frac, look)
    add(list, x, y, w, h, look and look.edge or col("line"))
    if look and w >= 6 and h >= 6 then
        add(list, x + 1, y + 1, w - 2, h - 2, look.body)
    end
    if w < 6 or h < 6 then
        add(list, x, y, w * frac, h, c)
        return
    end
    local power = h >= 10 and max(1, floor(h * 0.16 + 0.5)) or 0
    local hh = h - 2 - (power > 0 and power + 1 or 0)
    add(list, x + 1, y + 1, (w - 2) * frac, max(hh, 1), c)
    if power > 0 then
        add(list, x + 1, y + h - 1 - power, (w - 2) * 0.85, power, stepHigh())
    end
end

-- c: nil = neutral. Own frame, target and focus carry colour.
local UNIT = {
    player = { c = "accent", frac = 0.8, key = true }, target = { c = "danger", frac = 0.6, key = true },
    focus = { c = "warning", frac = 0.7 },
    pet = {}, targettarget = {}, focustarget = {}, boss = {},
}
local BAR_COUNT = { actionbar1 = 12, actionbar2 = 12, actionbar3 = 12, actionbar4 = 12, actionbar5 = 12,
    petbar = 10, stancebar = 5, micromenu = 12, bagbar = 6, totembar = 4 }
local BAR_HIGH = { actionbar1 = true }
local PIPS = { classbar = 5, procs = 4, cooldowns1 = 6, cooldowns2 = 6, buffs = 6, debuffs = 6 }
local CAST = { castbar_player = true, castbar_target = true, castbar_focus = true, castbar_pet = true }
local HAIRLINE = { xpbar = true, repbar = true, petxpbar = true }
local KEY_MIN_W, KEY_MIN_H = 12, 8 -- the own frame and the target are the most visible things: they get room first
local HAIRLINE_MIN = 2

local SMART_MEMBER = { minimap = "minimap", tracker = "tracker", damagemeter = "damagemeter" }
local QUIET = 0.6 -- the blocks beside the real frames of the setup stage (o.quiet): the real frames stay what the eye finds first

-- The minimap: its cluster, the zone line on top, the map itself round or square (the shape of the minimap setting) and the
-- arrow of the player in the middle.
local function mapItem(list, x, y, w, h, frame, round)
    add(list, x, y, w, h, frame)
    if w < 16 or h < 16 then
        return
    end
    local zone = max(2, floor(h * 0.06 + 0.5))
    add(list, x + 3, y + 2, w - 6, zone, stepHigh())
    local s = min(w - 6, h - zone - 8)
    local mx, my = x + (w - s) / 2, y + zone + 4 + (h - zone - 6 - s) / 2
    local ground = mix(col("success"), "panel", 0.8, 1) -- a hint of land, still within the grey palette of the blocks
    local shape = round and D.tex.Circle or nil
    list[#list + 1] = { mx, my, s, s, col("muted", 0.7), shape }
    list[#list + 1] = { mx + 1, my + 1, s - 2, s - 2, ground, shape }
    local d = max(2, floor(s * 0.07 + 0.5))
    add(list, mx + (s - d) / 2, my + (s - d) / 2, d, d, col("text", 0.8))
end

-- The quest tracker: a heading, then quests of a title line and two shorter objective lines below it, as many as fit.
local function trackerItem(list, x, y, w, h, frame)
    add(list, x, y, w, h, frame)
    if w < 24 or h < 20 then
        return
    end
    local pad = max(2, floor(w * 0.06 + 0.5))
    local pitch = max(4, min(9, floor(h / 14)))
    local line = max(1, floor(pitch * 0.3 + 0.5))
    add(list, x + pad, y + pad, (w - 2 * pad) * 0.45, line + 1, col("text", 0.55))
    local cy, n = y + pad + pitch * 1.6, 0
    while cy + line <= y + h - pad and n < 15 do
        local kind = n % 3
        if kind == 0 then
            add(list, x + pad, cy, (w - 2 * pad) * 0.7, line, stepHigh())
        else
            add(list, x + pad + 4, cy, (w - 2 * pad - 4) * (kind == 1 and 0.5 or 0.38), line, col("muted", 0.4))
        end
        n = n + 1
        cy = cy + pitch * (kind == 2 and 1.6 or 1)
    end
end

-- The damage meter: a title strip and bars that get shorter (grey like every block: colour is for the own frame, the target,
-- the focus and the group).
local METER = { 1, 0.8, 0.64, 0.5, 0.38 }
local function meterItem(list, x, y, w, h, frame)
    add(list, x, y, w, h, frame)
    if w < 24 or h < 16 then
        return
    end
    local pad = 2
    local head = max(2, floor(h * 0.1 + 0.5))
    add(list, x + pad, y + pad, w - 2 * pad, head, stepHigh())
    local top = y + pad + head + 2
    local pitch = max(3, min(10, floor((h - head - 2 * pad - 2) / #METER)))
    for i, share in ipairs(METER) do
        local by = top + (i - 1) * pitch
        if by + pitch - 1 > y + h - pad then
            break
        end
        add(list, x + pad, by, (w - 2 * pad) * share, pitch - 1, col("muted", 0.85 - i * 0.08))
    end
end
local DRAWN = { minimap = mapItem, tracker = trackerItem, damagemeter = meterItem }

-- ctx (optional): { look = Preview.Look(id), smart = { enabled, members } }
local function planItem(item, dw, dh, ctx)
    local list = {}
    local look = ctx and ctx.look
    local id = item.id
    local unit = UNIT[id]
    local x, y, w, h = item.x * dw, item.y * dh, item.w * dw, item.h * dh
    if unit and unit.key then
        if w < KEY_MIN_W then
            x, w = x - (KEY_MIN_W - w) / 2, KEY_MIN_W
        end
        if h < KEY_MIN_H then
            y, h = y - (KEY_MIN_H - h) / 2, KEY_MIN_H
        end
    elseif HAIRLINE[id] then
        if h < HAIRLINE_MIN then
            y, h = y - (HAIRLINE_MIN - h) / 2, HAIRLINE_MIN
        end
        x, y, w, h = atLeast(x, y, w, h)
    else
        x, y, w, h = atLeast(x, y, w, h)
    end
    if unit then
        local c = unit.c and col(unit.c) or stepHigh()
        if id == "boss" and h > w * 0.9 then
            local n = 4
            local gap = h / n >= 6 and 1 or 0
            for i = 0, n - 1 do
                unitFrame(list, x, y + i * h / n, w, h / n - gap, c, 0.65, look)
            end
        else
            unitFrame(list, x, y, w, h, c, unit.frac or 0.7, look)
        end
    elseif id == "party" then
        local cols, rows = gridFor(5, w, h)
        groupCells(list, x, y, w, h, cols, rows, true, look)
    elseif id == "raid" then
        local cols = max(1, min(5, floor(w / (2 * (h / 5)) + 0.5)))
        groupCells(list, x, y, w, h, cols, 5, nil, look)
    elseif BAR_COUNT[id] then
        squares(list, x, y, w, h, BAR_COUNT[id], BAR_HIGH[id] and stepHigh() or stepLow())
    elseif CAST[id] then
        if look then
            add(list, x, y, w, h, look.edge)
            add(list, x + 1, y + 1, max(w - 2, 1), max(h - 2, 1), look.body)
            add(list, x + 1, y + 1, max((w - 2) * 0.5, 1), max(h - 2, 1), stepHigh())
        else
            add(list, x, y, w, h, stepLow())
            add(list, x, y, w * 0.5, h, stepHigh())
        end
    elseif DRAWN[id] then
        -- minimap, quest tracker and damage meter are drawn so that they can be told apart; a member of the Smart Layout
        -- column gets an accent edge round it
        local member = SMART_MEMBER[id] and ctx and ctx.smart and ctx.smart.enabled ~= false
            and (ctx.smart.members or {})[SMART_MEMBER[id]] == true and w >= 4 and h >= 4
        if member then
            add(list, x, y, w, h, col("accent", 0.9))
            x, y, w, h = x + 1, y + 1, w - 2, h - 2
        end
        DRAWN[id](list, x, y, w, h, stepLow(), ctx and ctx.minimapRound)
        if member then
            x, y, w, h = x - 1, y - 1, w + 2, h + 2
        end
    elseif PIPS[id] then
        squares(list, x, y, w, h, PIPS[id], stepLow())
    elseif HAIRLINE[id] then
        add(list, x, y, w, h, stepLow())
    else
        add(list, x, y, w, h, stepLow())
    end
    return list, x, y, w, h
end

-- The drawing list of one schematic item: { { x, y, w, h, colour } } in screen units of a drawing dw x dh (for tests).
function Preview.Plan(item, dw, dh)
    return (planItem(item, dw, dh))
end

-- The names of the items as the layout editor shows them (the titles the modules register; this list holds the same words
-- for items whose module is not loaded). Preview.ItemName(id) prefers the registered title.
local ITEM_NAMES = {
    player = L("Spieler", "Player"), target = L("Ziel", "Target"), targettarget = L("Ziel des Ziels", "Target of target"),
    pet = L("Begleiter", "Pet"), focus = L("Fokus", "Focus"), focustarget = L("Fokusziel", "Focus target"),
    boss = L("Bosse", "Bosses"), party = L("Gruppe", "Party"), raid = L("Raid", "Raid"),
    castbar_player = L("Zauberleiste", "Cast bar"), castbar_target = L("Zauberleiste des Ziels", "Target cast bar"),
    castbar_focus = L("Zauberleiste des Fokus", "Focus cast bar"), castbar_pet = L("Zauberleiste des Begleiters", "Pet cast bar"),
    focus_auras = L("Auren des Fokus", "Focus auras"), target_auras = L("Auren des Ziels", "Target auras"),
    classbar = L("Klassenleiste", "Class bar"), minimap = L("Minimap", "Minimap"), tracker = L("Questtracker", "Quest tracker"),
    damagemeter = L("Schadensmesser", "Damage meter"), buffs = L("Buffs", "Buffs"), debuffs = L("Debuffs", "Debuffs"),
    micromenu = L("Mikromenü", "Micro menu"), bagbar = L("Taschenleiste", "Bag bar"), totembar = L("Totemleiste", "Totem bar"),
    petbar = L("Begleiterleiste", "Pet bar"), stancebar = L("Haltungsleiste", "Stance bar"),
    procs = L("Hinweisreihe", "Alert row"), xpbar = L("Erfahrungsleiste", "Experience bar"),
    repbar = L("Rufleiste", "Reputation bar"), petxpbar = L("Begleiter-Erfahrungsleiste", "Pet experience bar"),
    tooltip = L("Tooltip", "Tooltip"),
}
Preview.ITEM_NAMES = ITEM_NAMES

function Preview.ItemName(id)
    local item = ns.Layout and ns.Layout.Item and ns.Layout.Item(id)
    local title = item and item.spec and item.spec.title
    if type(title) == "string" and title ~= "" then
        return title
    end
    if ITEM_NAMES[id] then
        return ITEM_NAMES[id]
    end
    local bar = string.match(id, "^actionbar(%d+)$")
    if bar then
        return string.format(L("Aktionsleiste %d", "Action bar %d"), tonumber(bar))
    end
    local group = string.match(id, "^cooldowns(%d+)$")
    if group then
        return string.format(L("Cooldown-Gruppe %d", "Cooldown group %d"), tonumber(group))
    end
    return nil
end

local LABEL_MIN_H = 11 -- a block lower than this (screen units of the drawing) carries no text
local LABEL_PAD = 4

local function labelFont(fs)
    D.font(fs, "strong", "tiny", "thin")
    fs:SetTextColor(D.color("text"))
    fs:SetWordWrap(false)
end

local Object = {}
Object.__index = Object

-- parent: frame; w, h: the largest drawing size. With `fill` the drawing takes the whole w x h (a schematic: the
-- screen is stretched to the box, so a narrow card gets a tall drawing); without it the screen keeps its aspect
-- ratio inside the box. `limit` lowers the texture bound. Returns an object with .frame (the container) and :Set(key, o).
function Preview.New(parent, w, h, fill, limit)
    local self = setmetatable({ w = w, h = h, fill = fill == true, used = 0, labels = {} }, Object)
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(w, h)
    self.frame = box
    local screen = CreateFrame("Frame", nil, box)
    screen:SetPoint("CENTER", box, "CENTER", 0, 0)
    D.panel(screen, { surface = "bg", shadow = false })
    self.screen = screen
    self.canvasTex = screen:CreateTexture(nil, "BACKGROUND", nil, 1)
    self.canvas = newCanvas(screen, limit or MAX_ARRANGEMENT)
    self.rects = self.canvas.pool
    return self
end

-- key: preset key. o: { width, height, hudAspect, sizeStep, labels (bool) }: the physical screen and the settings; optional
-- design (a design id: unit frames, group cells and cast bars take its colours), modules ({ [module id] = boolean }: items
-- of a module that is off are left out), smart ({ enabled, members }: the members of the column get an accent edge).
function Object:Set(key, o)
    local rects, aspect, canvasL, canvasR = Presets.Schematic(key, o.width, o.height, o.hudAspect, o.sizeStep)
    self.key = key
    self:Draw(rects, aspect, canvasL, canvasR, o)
end

-- The arrangement of a plan (Presets.Geometry): the items that are shown in the situation of the view, at their planned
-- places (also the Smart Layout column). o: as Object:Set (labels, design, modules, smart) and `skip` = { [id] = true }:
-- items another drawing shows (the setup stage puts real frames there); they are left out here but still reported by
-- :Placed().
function Object:SetGeometry(geo, o)
    local rects = self.geoRects or {}
    self.geoRects = rects
    local n = 0
    local W, H = geo.screen.W, geo.screen.H
    for _, id in ipairs(geo.order or {}) do
        local it = geo.items[id]
        if it and it.state == "shown" and it.w and it.w > 0 and it.h and it.h > 0 then
            n = n + 1
            local r = rects[n]
            if not r then
                r = {}
                rects[n] = r
            end
            local ib, ih = it.b, it.h
            -- the tracker of the column is drawn at the example height the column was planned with: the damage meter
            -- follows the content of the tracker, not the room its frame keeps below it
            if id == "tracker" and it.source == "smart" then
                local sample = geo.smart and geo.smart.samples and geo.smart.samples.tracker
                if sample and type(sample.h) == "number" and sample.h > 0 and sample.h < ih then
                    ib, ih = ib + ih - sample.h, sample.h
                end
            end
            r.id, r.x, r.y, r.w, r.h = id, it.l / W, 1 - (ib + ih) / H, it.w / W, ih / H
        end
    end
    for i = n + 1, #rects do
        rects[i] = nil
    end
    self.key = geo.key
    self:Draw(rects, W / H, (W - geo.screen.CW) / 2 / W, (W + geo.screen.CW) / 2 / W, o)
end

-- Draws rectangles { { id, x, y, w, h } } (0..1 of a screen of `aspect`) with the HUD canvas between canvasL and canvasR.
function Object:Draw(rects, aspect, canvasL, canvasR, o)
    local dw, dh = self.w, self.w / aspect
    if self.fill then
        dh = self.h
    elseif dh > self.h then
        dw, dh = self.h * aspect, self.h
    end
    self.drawW, self.drawH = dw, dh
    self.screen:SetSize(dw, dh)
    local r, g, b = D.color("panel")
    self.canvasTex:ClearAllPoints()
    self.canvasTex:SetPoint("TOPLEFT", self.screen, "TOPLEFT", canvasL * dw, 0)
    self.canvasTex:SetPoint("BOTTOMRIGHT", self.screen, "BOTTOMLEFT", canvasR * dw, 0)
    self.canvasTex:SetColorTexture(r, g, b, 1)
    self.canvasTex:Show()
    self.items = rects

    local canvas = self.canvas
    canvas.n = 0
    local placed = {}
    local ctx = { look = o.design and Preview.Look(o.design) or nil, smart = o.smart,
        minimapRound = ns.DB and ns.DB.Get and ns.DB.Get("modules.minimap.shape") == "round" }
    local catalogue = Presets.ITEMS or {}
    -- the own frame and the target are drawn last, on top of everything
    for pass = 1, 2 do
        for i = 1, #rects do
            local id = rects[i].id
            local module = catalogue[id] and catalogue[id][1]
            local off = o.modules and module and o.modules[module] == false
            if not off and (UNIT[id] and UNIT[id].key and true or false) == (pass == 2) then
                local list, x, y, w, h = planItem(rects[i], dw, dh, ctx)
                if o.skip and o.skip[id] then
                    list = {}
                elseif canvas.n + #list > canvas.limit then
                    list = { { x, y, w, h, stepLow() } }
                end
                local quiet = o.quiet and not (UNIT[id] and UNIT[id].key)
                for j = 1, #list do
                    local p = list[j]
                    local c = p[5]
                    if quiet then
                        c = { c[1], c[2], c[3], (c[4] or 1) * QUIET }
                    end
                    if p[6] then
                        canvas:bar(p[1], p[2], p[3], p[4], p[6], c)
                    else
                        canvas:rect(p[1], p[2], p[3], p[4], c)
                    end
                end
                placed[id] = { x, y, w, h }
            end
        end
    end
    canvas:finish()
    self.used = canvas.used
    self.placed = placed

    -- names on every block that is large enough for its name, larger blocks first; a name that would run into another one
    -- is left out (the font strings are made once and reused)
    local shown = 0
    if o.labels then
        local order = self.labelOrder or {}
        self.labelOrder = order
        local n = 0
        for i = 1, #rects do
            local id = rects[i].id
            local p = placed[id]
            if p and not (o.skip and o.skip[id]) and p[4] >= LABEL_MIN_H then
                n = n + 1
                order[n] = id
            end
        end
        for i = n + 1, #order do
            order[i] = nil
        end
        table.sort(order, function(a, b)
            local pa, pb = placed[a], placed[b]
            local sa, sb = pa[3] * pa[4], pb[3] * pb[4]
            if sa ~= sb then
                return sa > sb
            end
            return a < b
        end)
        local boxes = self.labelBoxes or {}
        self.labelBoxes = boxes
        -- the real frames another drawing puts over the skipped items get no name over them either
        local real = 0
        for id in pairs(o.skip or {}) do
            local p = placed[id]
            if p then
                real = real + 1
                local q = boxes[real] or {}
                boxes[real] = q
                q[1], q[2], q[3], q[4] = p[1], p[2], p[1] + p[3], p[2] + p[4]
            end
        end
        for i = 1, n do
            local id = order[i]
            local p = placed[id]
            local name = Preview.ItemName(id)
            if name then
                local label = self.labels[shown + 1]
                if not label then
                    label = self.screen:CreateFontString(nil, "OVERLAY")
                    labelFont(label)
                    self.labels[shown + 1] = label
                end
                label:SetText(name)
                local tw = label:GetStringWidth()
                -- the minimap keeps its name below the map, the rest in the middle
                local cx, cy = p[1] + p[3] / 2, id == "minimap" and p[2] + p[4] - 7 or p[2] + p[4] / 2
                local l, t, r, btm = cx - tw / 2 - 2, cy - 6, cx + tw / 2 + 2, cy + 6
                local free = tw <= p[3] - LABEL_PAD
                for k = 1, real + shown do
                    local q = boxes[k]
                    if free and l < q[3] and q[1] < r and t < q[4] and q[2] < btm then
                        free = false
                    end
                end
                if free then
                    shown = shown + 1
                    local q = boxes[real + shown] or {}
                    boxes[real + shown] = q
                    q[1], q[2], q[3], q[4] = l, t, r, btm
                    label:ClearAllPoints()
                    label:SetPoint("CENTER", self.screen, "TOPLEFT", cx, -cy)
                    label:Show()
                end
            end
        end
    end
    for i = shown + 1, #self.labels do
        self.labels[i]:SetText("")
        self.labels[i]:Hide()
    end
    self.labelCount = shown
end

-- The names shown on the blocks: { [text] = true } (for tests).
function Object:LabelTexts()
    local out = {}
    for i = 1, self.labelCount or 0 do
        out[self.labels[i]:GetText()] = true
    end
    return out
end

-- The rectangles drawn: { { id, x, y, w, h } } in 0..1 of the screen (for tests).
function Object:Rects()
    return self.items or {}
end

-- The items that were drawn (not left out because their module is off): { [id] = { x, y, w, h } } (for tests).
function Object:Placed()
    return self.placed or {}
end

-- Style sample --------------------------------------------------------------------------------------------------------

-- Design size of the sample in screen units; it is centred in the box it is given.
local S_W, S_H = 124, 118
local S_H_COMPACT = 68 -- player frame and cast bar only
local PAD = 3
local BUTTONS = 5
local BUTTON = 20
local ICON_COLORS = { "info", "warning", "success", "Curse", "danger" }

local Sample = {}
Sample.__index = Sample

function Preview.NewSample(parent, w, h, compact)
    local self = setmetatable({ w = w, h = h, drawW = w, drawH = h, used = 0, compact = compact == true }, Sample)
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(w, h)
    self.frame = box
    self.canvas = newCanvas(box, MAX_SAMPLE)
    self.rects = self.canvas.pool
    self.name = box:CreateFontString(nil, "OVERLAY")
    self.name:SetJustifyH("LEFT")
    self.name:SetWordWrap(false)
    return self
end

-- A themed rectangle: fill with the theme's panel alpha, hairline border, corners notched in three steps when the theme rounds.
local function themedBox(cv, st, x, y, w, h, surface)
    local fr, fg, fb = D.color(surface)
    local fa, la = st.bgAlpha, st.borderAlpha
    local lr, lg, lb = D.color("line")
    if st.shadow then
        cv:rect(x + 1, y + 3, w, h, { 0, 0, 0, 0.45 })
    end
    if st.corner and st.corner > 0 then
        local border, fill = { lr, lg, lb, la }, { fr, fg, fb, fa }
        for i = 0, 2 do
            cv:rect(x + 2 - i, y + i, w - 4 + 2 * i, h - 2 * i, border)
        end
        for i = 0, 2 do
            cv:rect(x + 3 - i, y + 1 + i, w - 6 + 2 * i, h - 2 - 2 * i, fill)
        end
    else
        cv:rect(x, y, w, h, { fr, fg, fb, fa })
        local line = { lr, lg, lb, la }
        cv:rect(x, y, w, 1, line)
        cv:rect(x, y + h - 1, w, 1, line)
        cv:rect(x, y + 1, 1, h - 2, line)
        cv:rect(x + w - 1, y + 1, 1, h - 2, line)
    end
end

local function edgeWidth(st)
    return ns.Themes.EdgeWidth(st)
end

local function fontFor(fs, st)
    D.font(fs, "strong", "small", st.hudOutline == "thick" and "thick" or "thin")
    local theme = ns.Theme
    local current = theme and type(theme.fontScale) == "number" and theme.fontScale > 0 and theme.fontScale or 1
    local scale = type(st.fontScale) == "number" and st.fontScale or 1
    local path, size, flags = fs:GetFont()
    if path and type(size) == "number" then
        pcall(fs.SetFont, fs, path, floor(D.type.small * scale / current + 0.5), flags)
    end
    fs:SetTextColor(D.color("text"))
end

function Sample:Set(style)
    local preset = ns.Themes and ns.Themes.presets[style]
    self.key = style
    local cv = self.canvas
    cv.n = 0
    if not preset then
        cv:finish()
        self.used = 0
        self.name:Hide()
        return
    end
    local st = preset.style
    local ox, oy = floor((self.w - S_W) / 2), floor((self.h - (self.compact and S_H_COMPACT or S_H)) / 2)

    -- the world behind the frames: transparent surfaces show it
    cv:rect(0, 0, self.w, self.h, col("bg"))
    cv:rect(0, 0, self.w, floor(self.h * 0.42), col("lineStrong", 0.35))

    -- player frame: portrait (model styles), health bar partly filled, power bar, name
    local px, py, pw, ph = ox, oy, S_W, 46
    themedBox(cv, st, px, py, pw, ph, "panel")
    local edge = edgeWidth(st)
    local class = playerClass()
    local classC = classColor(class)
    if edge > 0 then
        local ec = st.classColorEdge and classC or col("accent")
        cv:rect(px, py, edge, ph, ec)
    end
    local lead = PAD + edge
    local barLeft = px + lead
    if st.portrait and st.portrait ~= "none" then
        local side = ph - 2 * PAD
        cv:rect(barLeft, py + PAD, side, side, col("lineStrong"))
        cv:rect(barLeft + side * 0.25, py + PAD + side * 0.18, side * 0.5, side * 0.5, col("muted", 0.7))
        barLeft = barLeft + side + PAD
    end
    local barW = px + pw - PAD - barLeft
    local powerH = 6
    local healthH = ph - 2 * PAD - powerH - 1
    local dim = type(st.barBgDim) == "number" and st.barBgDim or 0.75
    local keep = 1 - (dim < 0 and 0 or (dim > 1 and 1 or dim))
    local path = D.tex[st.barTexture]
    local hc = st.classColorBars and mix(classC, "panel", st.classTint or 0.3) or col("success")
    cv:rect(barLeft, py + PAD, barW, healthH, scaled(hc, keep))
    cv:bar(barLeft, py + PAD, barW * 0.7, healthH, path, hc)
    local mc = col("MANA")
    cv:rect(barLeft, py + ph - PAD - powerH, barW, powerH, scaled(mc, keep))
    cv:bar(barLeft, py + ph - PAD - powerH, barW * 0.85, powerH, path, mc)
    self.name:ClearAllPoints()
    self.name:SetPoint("TOPLEFT", self.frame, "TOPLEFT", barLeft + 4, -(py + PAD + 3))
    self.name:SetWidth(barW - 8)
    fontFor(self.name, st)
    self.name:SetText(L("Spieler", "Player"))
    self.name:Show()

    -- cast bar: icon, bar half filled, the accent edge of the theme
    local cy, ch = py + ph + 8, 14
    themedBox(cv, st, px, cy, pw, ch, "panel")
    if edge > 0 then
        cv:rect(px, cy, edge, ch, col("accent"))
    end
    local iconX = px + edge + 1
    cv:rect(iconX, cy + 1, ch - 2, ch - 2, col("lineStrong"))
    local fx = iconX + ch - 2 + 2
    local fw = px + pw - 2 - fx
    local wc = col("warning")
    cv:rect(fx, cy + 3, fw, ch - 6, scaled(wc, keep))
    cv:bar(fx, cy + 3, fw * 0.55, ch - 6, path, wc)

    if self.compact then
        cv:finish()
        self.used = cv.n
        return
    end

    -- action buttons: spacing, surface, border and corners of the theme
    local gap = type(st.gap) == "number" and st.gap or 4
    local by = cy + ch + 12
    local total = BUTTONS * BUTTON + (BUTTONS - 1) * gap
    local bx = px + floor((pw - total) / 2)
    for i = 1, BUTTONS do
        local x = bx + (i - 1) * (BUTTON + gap)
        themedBox(cv, { bgAlpha = st.bgAlpha, borderAlpha = st.borderAlpha, corner = st.corner }, x, by, BUTTON, BUTTON, "bg")
        local ic = col(ICON_COLORS[i], 0.85)
        cv:rect(x + 3, by + 3, BUTTON - 6, BUTTON - 6, ic)
    end
    cv:finish()
    self.used = cv.n
end

function Sample:Rects()
    return {}
end

-- Style card -------------------------------------------------------------------------------------------------------------

local Style = {}
Style.__index = Style

local STYLE_GAP = 3

-- w x h: the whole drawing; the sample takes its compact height at the bottom, the arrangement the rest.
function Preview.NewStyle(parent, w, h)
    local self = setmetatable({ w = w, h = h, drawW = w, drawH = h, used = 0 }, Style)
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(w, h)
    self.frame = box
    self.arrangement = Preview.New(box, w, h - S_H_COMPACT - STYLE_GAP, false, MAX_STYLE_ARRANGEMENT)
    self.arrangement.frame:SetPoint("TOP", box, "TOP", 0, 0)
    self.sample = Preview.NewSample(box, w, S_H_COMPACT, true)
    self.sample.frame:SetPoint("BOTTOM", box, "BOTTOM", 0, 0)
    return self
end

-- style: preset style id; key: the arrangement to show ("<style>:<situation>:<ROLE>"); o: options of Object:Set.
function Style:Set(style, key, o)
    self.key = style
    self.arrangement:Set(key, o)
    self.sample:Set(style)
    self.used = self.arrangement.used + self.sample.used
end

-- Design card ------------------------------------------------------------------------------------------------------------

local Design = {}
Design.__index = Design

function Preview.NewDesign(parent, w, h)
    local self = setmetatable({ w = w, h = h, drawW = w, drawH = h, used = 0 }, Design)
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(w, h)
    self.frame = box
    self.canvas = newCanvas(box, MAX_DESIGN)
    self.rects = self.canvas.pool
    return self
end

-- id: a design id. A frame, a cast bar and a row of buttons with the body, edge, header and marks of the design.
function Design:Set(id)
    self.key = id
    local look = Preview.Look(id)
    local cv, w, h = self.canvas, self.w, self.h
    cv.n = 0
    cv:rect(0, 0, w, h, col("bg"))
    cv:rect(0, 0, w, floor(h * 0.45), col("lineStrong", 0.35))
    local ew = look.edgeWidth
    local function box(x, y, bw, bh)
        if look.shadow then
            cv:rect(x + 2, y + 2, bw, bh, look.shadow)
        end
        cv:rect(x, y, bw, bh, look.edge)
        cv:rect(x + ew, y + ew, bw - 2 * ew, bh - 2 * ew, look.body)
        if look.native then
            cv:rect(x, y, 2, bh, look.accent)
        end
    end
    local fx, fy, fw, fh = 4, 5, w - 10, floor(h * 0.46)
    box(fx, fy, fw, fh)
    local inner = fx + ew + 3
    if look.header then
        cv:rect(fx + ew, fy + ew, fw - 2 * ew, 2, look.header)
    end
    local bw = fx + fw - ew - 3 - inner
    local by, bh = fy + ew + 5, max(fh - 2 * ew - 16, 4)
    local dim = scaled(col("success"), 0.3)
    cv:rect(inner, by, bw, bh, dim)
    cv:rect(inner, by, bw * 0.7, bh, col("success"))
    if look.segments then
        local mark = look.edge
        for _, f in ipairs(look.segments) do
            cv:rect(inner + floor(bw * f), by, 1, bh, { mark[1], mark[2], mark[3], 0.8 })
        end
    end
    cv:rect(inner, by + bh + 2, bw * 0.85, 3, col("MANA"))
    if look.mark then
        for _, cx in ipairs({ fx + 1, fx + fw - 3 }) do
            cv:rect(cx, fy + 1, 2, 2, look.mark)
            cv:rect(cx, fy + fh - 3, 2, 2, look.mark)
        end
    end
    local cy, ch = fy + fh + 5, 10
    box(fx, cy, fw, ch)
    cv:rect(fx + ew + 1, cy + ew + 1, (fw - 2 * ew - 2) * 0.55, max(ch - 2 * ew - 2, 2), col("warning"))
    local size = min(14, floor((fw - 8) / 4))
    local by2 = cy + ch + 6
    local x0 = fx + floor((fw - (3 * size + 2 * 3)) / 2)
    for i = 0, 2 do
        local x = x0 + i * (size + 3)
        cv:rect(x, by2, size, size, look.edge)
        cv:rect(x + 1, by2 + 1, size - 2, size - 2, look.body)
        cv:rect(x + 3, by2 + 3, size - 6, size - 6, col(ICON_COLORS[i + 1], 0.85))
    end
    cv:finish()
    self.used = cv.n
end

function Design:Rects()
    return {}
end

-- Swatch of a design: one short health bar in the frame of the design (edge, body, header, segments, marks, shadow, the
-- accent of a native frame), as the design tiles of the setup show it. Built once per tile, drawn again on :Set.
local Swatch = {}
Swatch.__index = Swatch
local MAX_SWATCH = 24

function Preview.NewSwatch(parent, w, h)
    local self = setmetatable({ w = w, h = h, used = 0 }, Swatch)
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(w, h)
    self.frame = box
    self.canvas = newCanvas(box, MAX_SWATCH)
    return self
end

function Swatch:Set(id)
    self.key = id
    local look = Preview.Look(id)
    local cv, w, h = self.canvas, self.w, self.h
    cv.n = 0
    local ew = look.edgeWidth
    local bw, bh = w - (look.shadow and 2 or 0), h - (look.shadow and 2 or 0)
    if look.shadow then
        cv:rect(2, 2, bw, bh, look.shadow)
    end
    cv:rect(0, 0, bw, bh, look.edge)
    cv:rect(ew, ew, bw - 2 * ew, bh - 2 * ew, look.body)
    local top = ew
    if look.header then
        cv:rect(ew, ew, bw - 2 * ew, 2, look.header)
        top = ew + 2
    end
    local inner, innerW = ew + 1, bw - 2 * ew - 2
    local mana = bh >= 10 and 2 or 0
    local fillH = max(bh - top - ew - 2 - (mana > 0 and mana + 1 or 0), 2)
    cv:rect(inner, top + 1, innerW, fillH, scaled(col("success"), 0.3))
    cv:rect(inner, top + 1, innerW * 0.68, fillH, col("success"))
    if look.segments then
        local mark = look.edge
        for _, f in ipairs(look.segments) do
            cv:rect(inner + floor(innerW * f), top + 1, 1, fillH, { mark[1], mark[2], mark[3], 0.8 })
        end
    end
    if mana > 0 then
        cv:rect(inner, top + 1 + fillH + 1, innerW * 0.85, mana, col("MANA"))
    end
    if look.native then
        cv:rect(0, 0, 2, bh, look.accent)
    end
    if look.mark then
        cv:rect(1, 1, 2, 2, look.mark)
        cv:rect(bw - 3, 1, 2, 2, look.mark)
    end
    cv:finish()
    self.used = cv.n
end
