local ADDON, ns = ...

local C, E, D, L, Controls, Config = ns.C, ns.E, ns.D, ns.L, ns.Controls, ns.Config

-- Building blocks of the dashboard and the system pages (profiles, layouts, performance, diagnostics): a
-- scrolling page with a simple vertical flow and its lifecycle, text helpers and the pool. The controls (a single
-- setting, header, button, select, switch, text field) are in PageKitInputs.lua and are the ones of the schema
-- pages (Controls); PageKitBlocks.lua holds what only system pages have: cards, list rows, tables, forms.
-- Nothing here creates a frame before a page is first shown.
local Kit = { PAD = Controls.PAD, ROW_H = Controls.ROW_H, HEADER_H = Controls.HEADER_H, TOP = 16,
    BUTTON_H = Controls.Button.H }
Config.Kit = Kit

local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil

local PAD = Kit.PAD
local CARD_X, CARD_INSET = Controls.CARD_X, Controls.CARD_INSET
local CARD_PAD = 16 -- space between the edge of a section card and what stands in it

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
    return setmetatable({ scroll = scroll, child = scroll.child, y = 0, gap = 0, width = 700, inner = 700 - 2 * CARD_X,
        edge = CARD_X, cards = Controls.CardPool(scroll.child), cardEnd = 0 }, Flow)
end

function Flow:Begin()
    self.y, self.gap, self.first = 0, 0, nil
    self.cards:Reset()
    self.card, self.cardEnd = nil, 0
    local w = self.scroll.frame:GetWidth()
    if type(w) ~= "number" or w < 200 then
        w = 700
    end
    self.width, self.edge, self.inner = w, CARD_X, w - 2 * CARD_X
end

-- A header starts a section card that holds everything up to the next header (or the end of the page). Inside it the
-- free items stand CARD_PAD from the card edge and `inner` is that much narrower; the pages read `inner` for the
-- width of what they put next.
function Flow:CloseCard()
    local card = self.card
    if card then
        self.cards:Close(card, self.cardEnd + Controls.CARD_BOTTOM)
        self.card = nil
    end
    self.edge, self.inner = CARD_X, self.width - 2 * CARD_X
end

function Flow:OpenCard(top)
    self.card = self.cards:Open(top)
    self.edge = CARD_X + CARD_PAD
    self.inner = self.width - 2 * self.edge
end

-- One item over the full width. Settings rows and headers (frame.zuiFlat = their natural height) are laid out
-- like on the schema pages: they stand CARD_INSET from the edge and inset their own content; a header carries the
-- gap above its card, so it takes back the gap that was added before it. Other items stand at the edge of the
-- section card they are in (or of the page).
function Flow:Row(frame, height, inset)
    local flat = frame.zuiFlat
    if not self.first and not frame.zuiHeader then
        self.y = self.y + Kit.TOP -- top margin of a page that does not start with a header (a header has its own)
    end
    self.first = self.first or frame
    frame:ClearAllPoints()
    if frame.zuiHeader then
        self:CloseCard()
        self.y = self.y - self.gap
    elseif flat and not self.card then
        self:OpenCard(self.y)
    end
    if flat then
        height = flat
        frame:SetPoint("TOPLEFT", self.child, "TOPLEFT", CARD_INSET, -self.y)
        frame:SetPoint("TOPRIGHT", self.child, "TOPRIGHT", -CARD_INSET, -self.y)
    else
        frame:SetPoint("TOPLEFT", self.child, "TOPLEFT", self.edge + (inset or 0), -self.y)
        frame:SetPoint("TOPRIGHT", self.child, "TOPRIGHT", -self.edge, -self.y)
        -- an item that measures itself (a list row) lays out at the width it gets here and may need more than asked for
        if frame.zuiFit then
            local need = frame.zuiFit(self.width - 2 * self.edge - (inset or 0))
            if type(need) == "number" and need > height then
                height = need
            end
        end
    end
    frame.zuiY = self.y -- where the row starts; a search result scrolls to it
    frame:SetHeight(height)
    if frame.zuiHeader then
        self:OpenCard(self.y + Controls.CARD_TOP)
    end
    self.y = self.y + height
    self.gap = 0
    if self.card then
        self.cardEnd = self.y
    end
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
        f:SetPoint("TOPLEFT", self.child, "TOPLEFT", self.edge + col * (cw + gap), -(self.y + row * (height + gap)))
        f:SetSize(cw, height)
    end
    local rows = ceil(n / cols)
    self.y = self.y + rows * height + (rows - 1) * gap
    self.gap = 0
    if self.card then
        self.cardEnd = self.y
    end
    return cw
end

-- An input field (Kit.Edit) at its own width, at the edge of the section card like every other item. `bar` (optional): a button bar
-- (Kit.Bar) in the same line, right of the field.
function Flow:Field(field, bar)
    local frame = field.frame
    local height = frame:GetHeight()
    self.first = self.first or frame
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", self.child, "TOPLEFT", self.edge, -self.y)
    if bar then
        bar.frame:ClearAllPoints()
        bar.frame:SetPoint("LEFT", frame, "RIGHT", 8, 0)
        bar.frame:SetSize(max(1, self.inner - frame:GetWidth() - 8), Kit.BUTTON_H)
        height = max(height, Kit.BUTTON_H)
    end
    self.y = self.y + height
    self.gap = 0
    if self.card then
        self.cardEnd = self.y
    end
    self:Gap(8)
end

function Flow:Gap(n)
    self.y = self.y + n
    self.gap = self.gap + n
end

function Flow:End()
    self:CloseCard()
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

-- Set while the editor was opened from the open settings window: the page and the scroll offset to return to.
local editorReturn

function Kit.ClearEditorReturn()
    editorReturn = nil
end

function Kit.OpenEditor()
    if not Kit.EditorState() then
        return false
    end
    local back
    if Config.IsOpen() then
        back = { page = Config.GetPage(), scroll = Config.GetScroll() }
    end
    Config.Close()
    if ns.Editor.Open() then
        editorReturn = back
    end
    return true
end

-- Leaving the editor returns to the settings page that was open before; not in combat. Opening the editor any other
-- way drops a leftover marker, so it never reaches a later session.
E.On("ZUI_EDITOR", function(_, open)
    local back = editorReturn
    editorReturn = nil
    if open or not back or C.inCombat() then
        return
    end
    if Config.Open(back.page, true) and back.scroll and back.scroll > 0 then
        E.NextFrame("config.editorReturn", function()
            Config.SetScroll(back.scroll)
        end)
    end
end, "config.editorReturn")

-- Key binding mode of the action bars (Modules/ActionBars/Keybind.lua): the same way as the editor. The settings close, the
-- mode runs, and leaving it returns to the page that was open.

function Kit.KeybindState()
    local mode = ns.AB and ns.AB.Keybind
    if not (mode and type(mode.Start) == "function") then
        return false, L("Die Tastenbelegung ist nicht verfügbar.", "Key binding mode is not available.")
    end
    return mode.State()
end

local keybindReturn

function Kit.OpenKeybindMode()
    if not Kit.KeybindState() then
        return false
    end
    local back
    if Config.IsOpen() then
        back = { page = Config.GetPage(), scroll = Config.GetScroll() }
    end
    Config.Close()
    if ns.AB.Keybind.Start() then
        keybindReturn = back
    elseif back then
        Config.Open(back.page, true)
    end
    return true
end

E.On("ZUI_KEYBIND_MODE", function(_, open)
    local back = keybindReturn
    keybindReturn = nil
    if open or not back or C.inCombat() then
        return
    end
    if Config.Open(back.page, true) and back.scroll and back.scroll > 0 then
        E.NextFrame("config.keybindReturn", function()
            Config.SetScroll(back.scroll)
        end)
    end
end, "config.keybindReturn")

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

-- The fonts of the page (theme, interface size) give the texts another size: a page whose list rows measured their texts lays
-- itself out again, once per real font change (ZUI_THEME_CHANGED also comes for colours only).
local function fontSignature(page)
    local probe = page.fontProbe
    if not probe then
        probe = Kit.Text(page.scroll.child, "body", "small", "muted")
        probe:Hide()
        page.fontProbe = probe
    end
    local file, size = probe:GetFont()
    return tostring(file) .. "|" .. tostring(size)
end

function Page:OnShow()
    self.shown = true
    self.fontSig = fontSignature(self)
    if not self.onFont then
        self.onFont = function()
            if not self.shown then
                return
            end
            local sig = fontSignature(self)
            if sig ~= self.fontSig then
                self.fontSig = sig
                self:Refresh()
            end
        end
    end
    E.On("ZUI_THEME_CHANGED", self.onFont, self.owner)
    E.On("ZUI_SCALE_CHANGED", self.onFont, self.owner)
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

-- The description of a sub page is the first text line of its content (the header shows the main page).
function Page:DescNote()
    local schemaPage = ns.Schema and ns.Schema.GetPage(self.id)
    local desc = schemaPage and schemaPage.parent and schemaPage.desc
    if not desc or desc == "" then
        if self.descNote then
            self.descNote.frame:Hide()
        end
        return
    end
    if not self.descNote then
        self.descNote = Kit.Note(self.scroll.child)
    end
    local h = self.descNote:Set(desc, "muted", self.flow.inner)
    self.descNote.frame:Show()
    self.flow:Row(self.descNote.frame, h + 4)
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
            self:DescNote()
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

-- The names live in the core (Core/Names.lua); the pages keep these references.
Kit.SituationName = ns.Names and ns.Names.Situation
Kit.RoleName = ns.Names and ns.Names.Role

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
