local ADDON, ns = ...

local C, E, D, L, Controls, Config = ns.C, ns.E, ns.D, ns.L, ns.Controls, ns.Config

-- Building blocks of the dashboard and the system pages (profiles, layouts, performance, diagnostics): a
-- scrolling page with a simple vertical flow and its lifecycle, text helpers and the pool. The controls (a single
-- setting, header, button, select, switch, text field) are in PageKitInputs.lua and are the ones of the schema
-- pages (Controls); PageKitBlocks.lua holds what only system pages have: cards, list rows, tables, forms.
-- Nothing here creates a frame before a page is first shown.
local Kit = { PAD = Controls.PAD, ROW_H = Controls.ROW_H, HEADER_H = Controls.HEADER_H, TOP = 6,
    BUTTON_H = Controls.Button.H }
Config.Kit = Kit

local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil

local PAD = Kit.PAD

-- Text -----------------------------------------------------------------------------------------------------------

local function paintText(fs)
    Controls.Paint(fs)
end

-- A font string that follows the palette (colorKey) and the theme.
function Kit.Text(parent, role, size, colorKey, justify)
    local fs = D.text(parent, role, size)
    fs:SetJustifyH(justify or "LEFT")
    fs.zuiColor = colorKey or "text"
    Controls.Paint(fs)
    D.register(fs, paintText)
    return fs
end

function Kit.SetColor(fs, key)
    fs.zuiColor = key
    Controls.Paint(fs)
end

-- Numbers with the decimal sign of the language; `signed` adds + for positive values.
function Kit.Num(value, decimals, signed)
    local text = string.format("%" .. (signed and "+" or "") .. "." .. (decimals or 0) .. "f", value)
    if L(",", ".") == "," then
        text = string.gsub(text, "%.", ",")
    end
    return text
end

-- First line of a message, cut to `limit` characters.
function Kit.Short(text, limit)
    text = tostring(text or "")
    text = string.match(text, "^[^\r\n]*") or ""
    limit = limit or 80
    if #text > limit then
        return string.sub(text, 1, limit - 1) .. "…"
    end
    return text
end

-- Rough height of wrapped text; the client wraps by itself, the estimate only sizes the slot.
function Kit.TextHeight(text, width, lineHeight, charWidth)
    local lines = 0
    for line in string.gmatch((text or "") .. "\n", "(.-)\n") do
        local length = #line
        lines = lines + max(1, ceil(length * (charWidth or 6.2) / max(80, width)))
    end
    return max(1, lines) * (lineHeight or 15)
end

-- Pool ---------------------------------------------------------------------------------------------------------------

local Pool = {}
Pool.__index = Pool

-- create(index) returns an object with a `frame`.
function Kit.Pool(create)
    return setmetatable({ items = {}, used = 0, create = create }, Pool)
end

function Pool:Reset()
    for i = 1, #self.items do
        self.items[i].frame:Hide()
    end
    self.used = 0
end

function Pool:Next()
    local n = self.used + 1
    self.used = n
    local item = self.items[n]
    if not item then
        item = self.create(n)
        self.items[n] = item
    end
    item.frame:Show()
    return item
end

-- Flow -----------------------------------------------------------------------------------------------------------------

local Flow = {}
Flow.__index = Flow

function Kit.Flow(scroll)
    return setmetatable({ scroll = scroll, child = scroll.child, y = 0, gap = 0, width = 700, inner = 700 - 2 * PAD }, Flow)
end

function Flow:Begin()
    self.y, self.gap, self.first = Kit.TOP, 0, nil
    local w = self.scroll.frame:GetWidth()
    if type(w) ~= "number" or w < 200 then
        w = 700
    end
    self.width, self.inner = w, w - 2 * PAD
end

-- One item over the full width. Settings rows and headers (frame.zuiFlat = their natural height) are laid out
-- like on the schema pages: edge to edge, they inset their own content; a header takes back the gap that was
-- added before it, because the headers of the schema pages carry their own space above.
function Flow:Row(frame, height, inset)
    self.first = self.first or frame
    frame:ClearAllPoints()
    local flat = frame.zuiFlat
    if flat then
        if frame.zuiHeader then
            self.y = self.y - self.gap
        end
        height = flat
        frame:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -self.y)
        frame:SetPoint("TOPRIGHT", self.child, "TOPRIGHT", 0, -self.y)
    else
        frame:SetPoint("TOPLEFT", self.child, "TOPLEFT", PAD + (inset or 0), -self.y)
        frame:SetPoint("TOPRIGHT", self.child, "TOPRIGHT", -PAD, -self.y)
    end
    frame.zuiY = self.y -- where the row starts; a search result scrolls to it
    frame:SetHeight(height)
    self.y = self.y + height
    self.gap = 0
end

-- Items of equal width in as many columns as fit; returns the column width.
function Flow:Cols(items, height, minWidth, gap)
    gap = gap or 12
    local n = #items
    if n == 0 then
        return self.inner
    end
    self.first = self.first or items[1]
    local cols = max(1, min(n, floor((self.inner + gap) / (minWidth + gap))))
    local cw = floor((self.inner - (cols - 1) * gap) / cols)
    for i = 1, n do
        local col, row = (i - 1) % cols, floor((i - 1) / cols)
        local f = items[i]
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", self.child, "TOPLEFT", PAD + col * (cw + gap), -(self.y + row * (height + gap)))
        f:SetSize(cw, height)
    end
    local rows = ceil(n / cols)
    self.y = self.y + rows * height + (rows - 1) * gap
    self.gap = 0
    return cw
end

function Flow:Gap(n)
    self.y = self.y + n
    self.gap = self.gap + n
end

function Flow:End()
    self.scroll:SetContentHeight(self.y + PAD)
end

-- Editor ---------------------------------------------------------------------------------------------------------------------

-- Whether the layout editor can be opened now, and a plain sentence when it cannot.
function Kit.EditorState()
    local editor = ns.Editor
    if not (editor and type(editor.Open) == "function") then
        return false, L("Der Layout-Editor ist nicht verfügbar.", "The layout editor is not available.")
    end
    if C.inCombat() then
        return false, L("Im Kampf lässt sich der Layout-Editor nicht öffnen.",
            "The layout editor cannot be opened in combat.")
    end
    return true
end

function Kit.OpenEditor()
    if not Kit.EditorState() then
        return false
    end
    Config.Close()
    ns.Editor.Open()
    return true
end

-- Page ---------------------------------------------------------------------------------------------------------------------------

local Page = {}
Page.__index = Page

-- Subscribes while the page is visible; Page:OnHide removes everything again.
function Page:Listen(events, fn)
    local handler = function(_, ...)
        if self.shown then
            fn(...)
        end
    end
    for i = 1, #events do
        E.On(events[i], handler, self.owner)
    end
end

function Page:OnShow()
    self.shown = true
    if self.onShow then
        self.onShow(self)
    end
end

function Page:OnHide()
    self.shown = false
    E.OffAll(self.owner)
    if self.tickerKey then
        E.Cancel(self.tickerKey)
    end
    Controls.CloseAll()
    if self.onHide then
        self.onHide(self)
    end
end

-- One layout pass at a time. Measured in the game: reading the scroll area's size inside a pass makes the client
-- resolve the size of a page that is shown for the first time, OnSizeChanged fires and asks for a refresh while the
-- pass is still running. The nested pass reset the flow and the pools, and the outer one went on below it, so the
-- page opened with its first row far down. A request during a pass now runs after it.
function Page:Refresh()
    if self.refreshing then
        self.refreshAgain = true
        return
    end
    self.refreshing = true
    local ok, err
    repeat
        self.refreshAgain = false
        self.refreshCount = self.refreshCount + 1
        ok, err = pcall(function()
            self.flow:Begin()
            self.build(self)
            self.flow:End()
        end)
    until not ok or not self.refreshAgain
    self.refreshing = false
    self.refreshAgain = false
    if not ok then
        error(err, 0)
    end
end

-- A scrolling page below `content`. build(page) lays the page out (called by Refresh); every ticker key is
-- stored in page.tickerKey and the subscriptions made with page:Listen are removed in OnHide.
function Kit.Page(id, content, build)
    local p = setmetatable({ id = id, owner = "config.page." .. id, refreshCount = 0, build = build, shown = false },
        Page)
    p.content = content
    p.scroll = Config.NewScroll(content)
    p.scroll.frame:SetAllPoints(content)
    p.flow = Kit.Flow(p.scroll)
    content:SetScript("OnSizeChanged", function()
        if p.shown and content:IsVisible() then
            p:Refresh()
        end
    end)
    return p
end

-- Plain sentences the pages share ---------------------------------------------------------------------------------------

function Kit.SituationName(situation)
    if situation == "raid" then
        return L("Raid", "Raid")
    elseif situation == "party" then
        return L("Gruppe", "Group")
    elseif situation == "pvp" then
        return "PvP"
    end
    return L("Solo", "Solo")
end

function Kit.RoleName(role)
    if role == "TANK" then
        return L("Tank", "Tank")
    elseif role == "HEALER" then
        return L("Heiler", "Healer")
    end
    return L("Schaden", "Damage")
end

-- Page id of the settings page that belongs to a module, or nil.
function Kit.ModulePage(moduleId)
    local roots = ns.Schema.Pages()
    local function walk(page)
        if page.module == moduleId and ns.Schema.IsVisible(page.id) then
            return page.id
        end
        for i = 1, #page.children do
            local found = walk(page.children[i])
            if found then
                return found
            end
        end
    end
    for i = 1, #roots do
        local found = walk(roots[i])
        if found then
            return found
        end
    end
end
