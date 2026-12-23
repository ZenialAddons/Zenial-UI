local ADDON, ns = ...

local C, E, D, DB, L, Anim = ns.C, ns.E, ns.D, ns.DB, ns.L, ns.Anim

-- Own-drawn settings controls (no Blizzard option templates). A control object wraps one pooled row frame:
--   c.frame, c.kind, c.def, c:Bind(def), c:Refresh(), c:Release(), c:Flash()
-- Kinds register their behaviour with Controls.Class; ControlsWidgets.lua adds toggle, select and action (and the
-- switch, select box and button the system pages share), ControlsInput.lua slider and input, ControlsPickers.lua
-- the list popup and colour.
-- The rows of a schema page stand in a grid of one or two columns (Config.Layout), inset by CARD_INSET; a section is a
-- heading of SECTION_H with a divider under it. Cards (CARD_X, CARD_TOP, CARD_BOTTOM; a header frame is HEADER_H high and
-- carries the gap above its card) are only drawn by the system pages (PageKit). Every setting row is ROW_H high; its
-- description is the tooltip of the row (Controls.RowTip).
local Controls = { classes = {}, free = {}, all = {}, serial = 0, restyleCount = 0, suspended = false, stale = false,
    ROW_H = 44, COMPACT_H = 44, HEADER_H = 52, SECTION_H = 32, TEXT_H = 52, PAD = 12, COL_GAP = 24, TWO_COLUMNS_MIN = 640,
    CARD_X = 16, CARD_INSET = 20, CARD_TOP = 18, CARD_BOTTOM = 6, CHECK = 18, CHECK_GAP = 10, LINK_GAP = 12 }
ns.Controls = Controls

local ROW_H, HEADER_H, TEXT_H, PAD = Controls.ROW_H, Controls.HEADER_H, Controls.TEXT_H, Controls.PAD
local COMPACT_H = Controls.COMPACT_H
local RESET_W = 18

local Control = {}
Control.__index = Control
Controls.Control = Control

local function px(n)
    return ns.Pixel.px(n)
end

-- Values --------------------------------------------------------------------------------------------------

local function resolve(value)
    if type(value) == "function" then
        local ok, result = pcall(value)
        return ok and result or ""
    end
    return value or ""
end
Controls.Resolve = resolve

-- Controls.lane (Config/WindowLane.lua) is nil or { kind, key }: the window edits the adjustments of one role or
-- situation. Then a row shows the adjustment, else the setting of the profile (DB.Base); without a lane the row shows
-- the setting of the profile too, which differs from DB.Get while an adjustment is in force.
function Controls.Read(def)
    if def.get then
        return def.get()
    end
    local lane = Controls.lane
    if lane then
        local value = DB.Adjust.Get(lane.kind, lane.key, def.path)
        if value ~= nil then
            return value
        end
        return DB.Base(def.path)
    end
    if DB.Adjust.HasActive() then
        return DB.Base(def.path)
    end
    return DB.Get(def.path)
end

-- The value a rule of a settings page (hidden, disabled, get) has to look at: what the rows show, so a dependent row
-- follows the row above it. In a lane the adjustment, else the setting of the profile. Rules that ask for the state
-- in force (module active, combat, client abilities) stay with DB.Get.
function Controls.Value(path)
    local lane = Controls.lane
    if lane then
        local value = DB.Adjust.Get(lane.kind, lane.key, path)
        if value ~= nil then
            return value
        end
    end
    return DB.Base(path)
end

-- A `set` function wins over the path (values that live elsewhere, or a path with side effects). With a lane the value
-- goes into the lane; the same value as the setting of the profile removes the adjustment.
function Controls.Write(def, value)
    if def.set then
        def.set(value)
        return
    end
    local lane = Controls.lane
    if lane then
        if Controls.CanAdjust(def) then
            if Controls.Same(value, DB.Base(def.path)) then
                value = nil
            end
            DB.Adjust.Set(lane.kind, lane.key, def.path, value)
        end
        return
    end
    DB.Set(def.path, value)
end

local function isModified(def)
    local lane = Controls.lane
    if lane then
        return Controls.CanAdjust(def) and DB.Adjust.Get(lane.kind, lane.key, def.path) ~= nil
    end
    if def.isDefault then
        return not def.isDefault()
    end
    if def.path then
        return not DB.IsDefault(def.path)
    end
    return false
end
-- The test of the reset symbol: the setting differs from its default.
Controls.IsModified = isModified

function Controls.Values(def)
    local values = def.values
    if type(values) == "function" then
        values = values()
    end
    return values or {}
end

function Controls.Same(a, b)
    if type(a) == "table" and type(b) == "table" then
        for i = 1, math.max(#a, #b) do
            if a[i] ~= b[i] then
                return false
            end
        end
        return true
    end
    return a == b
end

-- Colours and text ------------------------------------------------------------------------------------------

function Controls.Paint(fs)
    fs:SetTextColor(D.color(fs.zuiColor or "text"))
end

-- A font string that follows the palette (colorKey) and the theme.
function Controls.Text(c, parent, role, size, colorKey)
    local fs = D.text(parent, role, size)
    fs:SetJustifyH("LEFT")
    fs.zuiColor = colorKey or "text"
    Controls.Paint(fs)
    c.texts[#c.texts + 1] = fs
    return fs
end

-- Border of a field box: normal, hover or focus.
function Controls.StyleField(frame, state)
    local panel = frame.zuiPanel
    if not panel then
        return
    end
    if state == "focus" or frame.zuiGold then -- zuiGold: a field that keeps the accent border (the lane select)
        panel:SetBorderColor(D.color("accent"))
    elseif state == "hover" then
        panel:SetBorderColor(D.color("lineStrong"))
    else
        panel:SetBorderColor(nil)
    end
end

function Controls.Field(frame)
    return D.panel(frame, { surface = "raised", shadow = false })
end

-- Upper case including the German umlauts and the sharp s. string.upper must not see the two-byte UTF-8 letters: with a
-- Windows locale it changes their second byte (the capital Ü turns into another letter), so only a-z is raised.
local UMLAUTS = { ["\195\164"] = "\195\132", ["\195\182"] = "\195\150", ["\195\188"] = "\195\156" }
function Controls.Upper(text)
    text = string.gsub(tostring(text or ""), "[a-z]", string.upper)
    text = string.gsub(text, "\195[\164\182\188]", UMLAUTS)
    return (string.gsub(text, "\195\159", "SS"))
end

-- Cards -----------------------------------------------------------------------------------------------------

local CardPool = {}
CardPool.__index = CardPool

-- A pool of card backdrops under `parent` (the scroll child of a page). Cards sit one level below the rows, which
-- are children of the same frame, so they never cover them and never take the mouse.
function Controls.CardPool(parent)
    return setmetatable({ parent = parent, items = {}, used = 0 }, CardPool)
end

function CardPool:Reset()
    for i = 1, #self.items do
        self.items[i].frame:Hide()
    end
    self.used = 0
end

-- Starts a card whose top edge is `top` below the top of the parent; Close sets its bottom edge.
function CardPool:Open(top)
    local n = self.used + 1
    self.used = n
    local card = self.items[n]
    if not card then
        local frame = CreateFrame("Frame", nil, self.parent)
        frame:SetFrameLevel(self.parent:GetFrameLevel())
        D.panel(frame, { surface = "panel", alpha = 1, shadow = false })
        card = { frame = frame }
        self.items[n] = card
    end
    card.top, card.bottom = top, top
    card.frame:ClearAllPoints()
    card.frame:SetPoint("TOPLEFT", self.parent, "TOPLEFT", Controls.CARD_X, -top)
    card.frame:SetPoint("TOPRIGHT", self.parent, "TOPRIGHT", -Controls.CARD_X, -top)
    card.frame:SetHeight(1)
    card.frame:Show()
    return card
end

function CardPool:Close(card, bottom)
    card.bottom = bottom
    card.frame:SetHeight(math.max(1, bottom - card.top))
end

function Controls.Icon(parent, name, size, colorKey)
    local t = parent:CreateTexture(nil, "OVERLAY")
    D.setIcon(t, name)
    t:SetSize(size, size)
    t.zuiColor = colorKey or "muted"
    t:SetVertexColor(D.color(t.zuiColor))
    return t
end

-- Classes ----------------------------------------------------------------------------------------------------

-- spec: frameType, height, inputWidth, bare (no label/description/reset), create(c), bind(c), refresh(c),
-- restyle(c), cancel(c)
function Controls.Class(kind, spec)
    Controls.classes[kind] = spec
end

local function hover(c, child)
    child:HookScript("OnEnter", function()
        c.hl:Show()
        Controls.RowTip(c)
    end)
    child:HookScript("OnLeave", function()
        c.hl:Hide()
        Controls.TipOff()
    end)
end
Controls.Hover = hover

local function restyle(c)
    Controls.restyleCount = Controls.restyleCount + 1
    c.stale = false
    local hl = c.hl
    if hl then
        local r, g, b = D.color("raised")
        hl:SetColorTexture(r, g, b, 0.55)
        local ar, ag, ab = D.color("accent")
        c.flash:SetColorTexture(ar, ag, ab, 0.22)
    end
    for i = 1, #c.texts do
        Controls.Paint(c.texts[i])
    end
    if c.resetIcon then
        c.resetIcon:SetVertexColor(D.color("muted"))
    end
    local cls = c.class
    if cls.restyle then
        cls.restyle(c)
    end
    if c.def then
        c:UpdateNote()
    end
    if c.laneMark then
        Controls.PaintLane(c)
    end
end

local function build(kind, parent)
    local cls = Controls.classes[kind]
    assert(cls, "unknown control kind " .. tostring(kind))
    Controls.serial = Controls.serial + 1
    local frame = CreateFrame(cls.frameType or "Frame", nil, parent)
    local c = setmetatable({ frame = frame, kind = kind, class = cls, id = Controls.serial, texts = {},
        key = "zuiCfg" .. Controls.serial }, Control)
    frame:SetHeight(cls.height or ROW_H)
    c.height = cls.height or ROW_H
    if not cls.bare then
        frame:EnableMouse(true)
        c.hl = frame:CreateTexture(nil, "BACKGROUND")
        c.hl:SetAllPoints(frame)
        c.hl:Hide()
        c.flash = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
        c.flash:SetAllPoints(frame)
        c.flash:SetAlpha(0)
        -- rows of one card are not separated by hairlines; the line stays for the code that anchors to it
        c.sep = D.line(frame)
        c.sep:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, 0)
        c.sep:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, 0)
        c.sep:Hide()
        frame:SetScript("OnEnter", function()
            c.hl:Show()
            Controls.RowTip(c)
        end)
        frame:SetScript("OnLeave", function()
            c.hl:Hide()
            Controls.TipOff()
        end)
        -- the room "Default: ..." has next to the link depends on the width of the row (ControlsLane.lua)
        frame:SetScript("OnSizeChanged", function(_, width)
            if c.linkOn and Controls.lane and type(width) == "number" and width > 100 then
                Controls.rowWidth = width
                c:UpdateLane()
            end
        end)
        c.zone = CreateFrame("Frame", nil, frame)
        c.zone:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
        c.zone:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
        c.zone:SetWidth((cls.inputWidth or 0) + RESET_W + 3 * PAD)
        c.note = Controls.Text(c, frame, "body", "small", "warning")
        c.note:SetJustifyH("RIGHT")
        c.note:SetPoint("TOPRIGHT", c.zone, "TOPLEFT", 0, -PAD)
        local left = PAD + (cls.inputLeft and Controls.CHECK + Controls.CHECK_GAP or 0)
        c.label = Controls.Text(c, frame, "strong", "label", "text")
        c.label:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -PAD + 1)
        c.label:SetPoint("TOPRIGHT", c.note, "TOPLEFT", -8, 0)
        c.label:SetWordWrap(false)
        if c.label.SetMaxLines then
            c.label:SetMaxLines(2) -- a long label of the page grid wraps to two lines at most (Config.Layout)
        end
        -- the text link "Settings" of a row with `link` (shown by Bind, placed by PlaceLabel)
        c.link = Controls.Link(frame, function()
            Controls.OpenLink(c)
        end)
        c.link.frame:Hide()
        c.desc = Controls.Text(c, frame, "body", "small", "muted")
        c.desc:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -PAD - 19)
        c.desc:SetPoint("TOPRIGHT", c.zone, "TOPLEFT", 0, -PAD - 19)
        c.desc:SetHeight(28)
        c.desc:SetJustifyV("TOP")
        if c.desc.SetMaxLines then
            c.desc:SetMaxLines(2)
        end
    end
    if cls.create then
        cls.create(c)
    end
    if not cls.bare then
        c.reset = CreateFrame("Button", nil, frame)
        c.reset:SetSize(RESET_W, RESET_W)
        -- a control at the left (the check mark) leaves the right edge to the reset symbol
        local beside = c.input and not cls.inputLeft
        c.reset:SetPoint("RIGHT", beside and c.input or frame, beside and "LEFT" or "RIGHT", beside and -8 or -PAD, 0)
        c.resetIcon = Controls.Icon(c.reset, "reset", 14, "muted")
        c.resetIcon:SetPoint("CENTER", c.reset, "CENTER", 0, 0)
        c.reset:SetScript("OnClick", function()
            c:DoReset()
        end)
        c.reset:SetScript("OnEnter", function()
            c.resetIcon:SetVertexColor(D.color("accent"))
            c.hl:Show()
        end)
        c.reset:SetScript("OnLeave", function()
            c.resetIcon:SetVertexColor(D.color("muted"))
            c.hl:Hide()
        end)
        c.reset:Hide()
        if c.input then
            hover(c, c.input)
        end
        Controls.BuildLane(c)
    end
    Controls.all[#Controls.all + 1] = c
    -- While the window is closed a theme change costs nothing; the controls catch up when it opens.
    D.register(c, function()
        if Controls.suspended then
            c.stale, Controls.stale = true, true
            return
        end
        restyle(c)
    end)
    -- a new control takes the current theme at once: the registry only calls on the next theme change, and the
    -- accent mark of a header and the hover highlight of a row have no colour before that
    restyle(c)
    return c
end

-- The restyle callback of a window part that is not a row (links, footer, strips, navigation): while the window is
-- closed it is only remembered, and Controls.Restyle (opening the window) runs it once.
local deferred = {}
function Controls.Deferred(object, fn)
    return function()
        if Controls.suspended then
            deferred[object], Controls.stale = fn, true
            return
        end
        deferred[object] = nil
        fn()
    end
end

function Controls.Restyle()
    Controls.stale = false
    for i = 1, #Controls.all do
        restyle(Controls.all[i])
    end
    local pending = deferred
    deferred = {}
    for _, fn in pairs(pending) do
        local ok, err = pcall(fn)
        if not ok then
            C.LogFailure("config.restyle", err)
        end
    end
end

-- Takes a control of this kind from the pool (or builds one) and puts it under `parent`. The caller binds
-- it, anchors it and shows it. `pool` (optional): a pool of its own for controls that always stay under `parent`
-- (the menu of a row, RowExtras.lua). In the client SetParent keeps the frame level a control had under its old
-- parent, and the levels of its parts: a control of the shared pool can land below or above a frame on another
-- strata or level. A control built under `parent` sits right above it and goes back to its own pool on Release.
function Controls.Acquire(kind, parent, pool)
    local list = (pool or Controls.free)[kind]
    local c = list and table.remove(list)
    if not c then
        c = build(kind, parent)
        c.pool = pool
    else
        c.frame:SetParent(parent)
    end
    return c
end

function Controls.Height(kind)
    local cls = Controls.classes[kind]
    return cls and cls.height or ROW_H
end

-- Methods -------------------------------------------------------------------------------------------------------

function Control:Cancel()
    local cls = self.class
    if cls.cancel then
        cls.cancel(self)
    end
end

function Control:Release()
    self:Cancel()
    self.def, self.pending = nil, nil
    self:SetHint(false)
    self:SetCell(false)
    self:SetSection(false)
    if self.labelWrap then
        -- a reused row starts with its label on one line; only the page grid lets it wrap (Controls.SetLabelWrap)
        self.labelWrap = false
        self.label:SetWordWrap(false)
    end
    self.frame:Hide()
    self.frame:ClearAllPoints()
    if self.hl then
        self.hl:Hide()
    end
    local free = self.pool or Controls.free
    local list = free[self.kind]
    if not list then
        list = {}
        free[self.kind] = list
    end
    list[#list + 1] = self
end

function Control:Bind(def)
    self:Cancel()
    self.def, self.pending, self.hiddenNow = def, nil, false
    self.adjustable = Controls.CanAdjust(def)
    self.layoutBound = def.path ~= nil and DB.Adjust.Denied(def.path)
    self:SetHint(false)
    if self.link then
        -- a reused row loses the link of its last setting
        self.linkOn = def.link ~= nil
        self.stdRoom = nil
        self.link.focused = false
        self.link.frame:SetShown(self.linkOn)
        if self.linkOn then
            self.link:Set(L("Einstellungen", "Settings"))
        end
        Controls.PlaceLabel(self)
    end
    if self.zone then
        self.zone:SetWidth((self.class.inputWidth or 0) + RESET_W + 3 * PAD)
    end
    if self.flash then
        self.flash:SetAlpha(0)
    end
    if self.class.bind then
        self.class.bind(self)
    end
    self:Refresh()
end

function Control:UpdateNote()
    local def = self.def
    if not self.note then
        return
    end
    local text, color
    if def.badge then
        local ok, t, key = pcall(def.badge)
        if ok then
            text, color = t, key
        end
    end
    -- a badge without text leaves the notes of the locks (protected, reload)
    if not (text and text ~= "") then
        if def.protected and C.inCombat() then
            text, color = L("Wird nach dem Kampf angewendet", "Applies after combat"), "warning"
        elseif def.reload then
            text, color = L("Benötigt /reload", "Needs a /reload"), "warning"
        end
    end
    self.note.zuiColor = color or "warning"
    Controls.Paint(self.note)
    self.note:SetText(text or "")
end

-- Label, note and link of a row. The note stands left of the control zone, the link left of the note (the gap is LINK_GAP,
-- ControlsLane.lua), and the label ends 8 before the link, or before the note in a row without a link, which looks as it
-- always did. The two lines of a full row put the link on the line of the label.
function Controls.PlaceLabel(c)
    local frame, label, note, link = c.frame, c.label, c.note, c.link
    local left = PAD + (c.class.inputLeft and Controls.CHECK + Controls.CHECK_GAP or 0)
    label:ClearAllPoints()
    note:ClearAllPoints()
    link.frame:ClearAllPoints()
    if c.cell and c.class.stack then
        -- a cell of a grid: the label stands over the control, the note at the right end of the label line
        note:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -7)
        label:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -7)
        label:SetPoint("TOPRIGHT", note, "TOPLEFT", -8, 0)
        return
    end
    -- a row with a link: the link stands at the right edge of the room of the control zone of the widest row of the page
    -- (Controls.linkZone, set by Config.Layout), plus the room of "Default: ..." while a lane is chosen, so the links of a page
    -- line up; the note stands left of it
    local reach = 0
    if c.linkOn then
        reach = (Controls.linkZone or Controls.RowZone(c)) + (Controls.lane and c.stdRoom ~= false and Controls.STD_W or 0)
    end
    local noteAt = c.linkOn and reach + link.frame:GetWidth() + Controls.LINK_GAP or nil
    if c.compact then
        if c.linkOn then
            link.frame:SetPoint("RIGHT", frame, "RIGHT", -reach, 0)
            note:SetPoint("RIGHT", frame, "RIGHT", -noteAt, 0)
        else
            note:SetPoint("RIGHT", c.zone, "LEFT", 0, 0)
        end
        label:SetPoint("LEFT", frame, "LEFT", left, 0)
        label:SetPoint("RIGHT", note, "LEFT", -8, 0)
        if c.hintOn then
            -- the hint of a row with `layoutItem` stands left of the note, the label ends before it
            c.hintLink.frame:ClearAllPoints()
            c.hintLink.frame:SetPoint("RIGHT", note, "LEFT", -8, 0)
            c.hintText:ClearAllPoints()
            c.hintText:SetPoint("RIGHT", c.hintLink.frame, "LEFT", -4, 0)
            label:SetPoint("RIGHT", c.hintText, "LEFT", -8, 0)
        end
    else
        if c.linkOn then
            link.frame:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -reach, -PAD + 4)
            note:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -noteAt, -PAD)
        else
            note:SetPoint("TOPRIGHT", c.zone, "TOPLEFT", 0, -PAD)
        end
        label:SetPoint("TOPLEFT", frame, "TOPLEFT", left, -PAD + 1)
        label:SetPoint("TOPRIGHT", note, "TOPLEFT", -8, 0)
        if c.hintOn then
            c.hintLink.frame:ClearAllPoints()
            c.hintLink.frame:SetPoint("TOPRIGHT", note, "TOPLEFT", -8, 4)
            c.hintText:ClearAllPoints()
            c.hintText:SetPoint("TOPRIGHT", c.hintLink.frame, "TOPLEFT", -4, -4)
            label:SetPoint("TOPRIGHT", c.hintText, "TOPLEFT", -8, 0)
        end
    end
end

-- The hint of a row with `layoutItem` ------------------------------------------------------------------------------------------

-- Shows or hides the hint "Hidden in the active layout. Show" on the label line of the row (built when first needed).
function Control:SetHint(on)
    on = on == true
    if on == (self.hintOn == true) then
        return
    end
    self.hintOn = on
    if on and not self.hintText then
        self.hintText = Controls.Text(self, self.frame, "body", "small", "muted")
        self.hintText:SetJustifyH("RIGHT")
        self.hintText:SetWordWrap(false)
        self.hintLink = Controls.Link(self.frame, function()
            local id = self.def and self.def.layoutItem
            if id and ns.Layout then
                ns.Layout.Show(id)
            end
            self:UpdateHint()
        end)
    end
    if on then
        self.hintText:SetText(L("Im aktiven Layout ausgeblendet.", "Hidden in the active layout."))
        self.hintLink:Set(L("Einblenden", "Show"))
    end
    if self.hintText then
        self.hintText:SetShown(on)
        self.hintLink.frame:SetShown(on)
        self.hintLink.focused = false
    end
    if self.link then
        Controls.PlaceLabel(self)
    end
end

-- On while the row is on and its layout item is hidden in the active layout. What the row shows counts (a lane, the profile).
function Control:UpdateHint()
    local def = self.def
    local id = def and def.layoutItem
    local Layout = ns.Layout
    self:SetHint(id ~= nil and Layout ~= nil and not self.hiddenNow and Controls.Read(def) == true and Layout.IsHidden(id))
end

-- The layout changed (edited, another layout, role or situation): the rows on show look again.
E.On("ZUI_LAYOUT_CHANGED", function()
    for i = 1, #Controls.all do
        local c = Controls.all[i]
        if c.def and c.def.layoutItem and c.frame:IsShown() then
            c:UpdateHint()
        end
    end
end, "config")

-- True for a row that takes the whole width of the page grid: `wide` in its definition, a kind that is always wide, or a row
-- with a link (its label, note and "Default: ..." need the room next to the link).
function Controls.IsWide(c)
    return c.class.wide == true or c.linkOn == true or (c.def ~= nil and c.def.wide == true)
end

-- The room a row keeps at its right edge for control, reset symbol, padding and the parts around it (extraW: colour fields and the
-- menu button of the settings window), the zone frame without "Default: ...".
function Controls.RowZone(c)
    return (c.class.inputWidth or 0) + RESET_W + 3 * PAD + (c.extraW or 0)
end

-- A setting row has its label on the centre line; the description is the tooltip. Classes with their own height keep the
-- description line.
function Control:SetCompact(compact)
    if (self.class.height or ROW_H) ~= ROW_H then
        compact = false
    end
    if compact == self.compact then
        return
    end
    self.compact = compact
    self.height = self.cell and self.class.cell or compact and COMPACT_H or self.class.height or ROW_H
    self.frame:SetHeight(self.height)
    self.desc:SetShown(not compact)
    Controls.PlaceLabel(self)
    if self.class.place then
        self.class.place(self, compact)
    end
end

-- A cell of a grid (class.cell is its height): a lower row for the places where several settings stand side by side. A class
-- with `stack` puts the label over the control (label line, then the control at the right end of the cell) instead of beside it.
-- Off again, the row is what it was.
function Control:SetCell(on)
    local cls = self.class
    on = on == true and cls.cell ~= nil
    if on == (self.cell == true) then
        return
    end
    self.cell = on
    if cls.stack and self.input then
        self.input:ClearAllPoints()
        if on then
            self.input:SetPoint("BOTTOMRIGHT", self.frame, "BOTTOMRIGHT", -PAD, 7)
        else
            self.input:SetPoint("RIGHT", self.frame, "RIGHT", -PAD, 0)
        end
    end
    self.height = on and cls.cell or self.compact and COMPACT_H or cls.height or ROW_H
    self.frame:SetHeight(self.height)
    if self.label then
        if on then
            self.desc:Hide()
        else
            self.desc:SetShown(not self.compact)
        end
        Controls.PlaceLabel(self)
    end
end

-- A header of a schema page is a section heading: SECTION_H high with a divider under it. Off, it is the header of a
-- system page again (HEADER_H, no divider).
function Control:SetSection(on)
    if self.kind ~= "header" then
        return
    end
    on = on == true
    self.section = on
    self.height = on and Controls.SECTION_H or HEADER_H
    self.frame:SetHeight(self.height)
    self.rule:SetShown(on)
end

-- Re-reads value, state and texts. Returns true when the control is hidden by its `hidden` function.
function Control:Refresh()
    local def = self.def
    if not def then
        return false
    end
    self.refreshCount = (self.refreshCount or 0) + 1
    local cls = self.class
    self.disabled = type(def.disabled) == "function" and def.disabled() == true or false
    -- a setting that cannot differ per role or situation is not editable while a lane is chosen
    self.laneLocked = Controls.lane ~= nil and not cls.bare and not self.adjustable
    if self.laneLocked then
        self.disabled = true
    end
    self.hiddenNow = type(def.hidden) == "function" and def.hidden() == true or false
    if self.label then
        self.label:SetText(resolve(def.label))
        -- the description is not drawn under the label: it is the tooltip of the row (Controls.RowTip); a class with a
        -- height of its own (lines) keeps its description line
        self.desc:SetText(resolve(def.desc) or "")
        self:SetCompact(true)
        self:UpdateNote()
        self:UpdateHint()
        self.frame:SetAlpha(self.disabled and 0.5 or 1)
    end
    if cls.refresh then
        cls.refresh(self)
    end
    if self.reset then
        local shown = not self.disabled and isModified(def)
        self.reset:SetShown(shown)
    end
    if self.laneMark then
        self:UpdateLane()
    end
    if Controls.OnRefreshed then
        Controls.OnRefreshed(self) -- the settings window draws the parts around a row (RowExtras.lua)
    end
    return self.hiddenNow
end

function Control:DoReset()
    local def = self.def
    if not def or self.disabled then
        return
    end
    local lane = Controls.lane
    if lane then
        if self.adjustable then
            DB.Adjust.Set(lane.kind, lane.key, def.path, nil)
        end
    elseif def.reset then
        def.reset()
    elseif def.path then
        DB.Reset(def.path)
    end
    self:Refresh()
end

-- Writes a value from user input and re-reads the control.
function Control:Commit(value)
    local def = self.def
    if not def or self.disabled then
        return
    end
    Controls.Write(def, value)
    self:Refresh()
end

function Control:Flash()
    self.flashCount = (self.flashCount or 0) + 1
    if Anim.level >= 2 then
        self.flash:SetAlpha(0)
        Anim.flash(self.flash, 1.1)
    else
        self.flash:SetAlpha(1)
        C_Timer.After(0.9, function()
            if self.flash then
                self.flash:SetAlpha(0)
            end
        end)
    end
end

-- Tab moves between edit fields; the window decides the order.
function Controls.Tab(c, backwards)
    if Controls.OnTab then
        Controls.OnTab(c, backwards)
    end
end

-- Header and text ---------------------------------------------------------------------------------------------------

-- The title of a section card: small capitals in dimmed gold, 16 below the card edge. The frame carries the gap above
-- the card (CARD_TOP), see Config.Layout and Flow:Row.
Controls.Class("header", {
    height = HEADER_H,
    cell = 28,
    bare = true,
    create = function(c)
        c.title = Controls.Text(c, c.frame, "strong", "tiny", "accent")
        c.title:SetPoint("BOTTOMLEFT", c.frame, "BOTTOMLEFT", PAD, 5)
        c.title:SetPoint("BOTTOMRIGHT", c.frame, "BOTTOMRIGHT", -PAD, 5)
        c.title:SetWordWrap(false)
        -- the divider of a section heading (SetSection); the header of a system page has none
        c.rule = D.line(c.frame)
        c.rule:SetPoint("BOTTOMLEFT", c.frame, "BOTTOMLEFT", 0, 0)
        c.rule:SetPoint("BOTTOMRIGHT", c.frame, "BOTTOMRIGHT", 0, 0)
        c.rule:Hide()
    end,
    refresh = function(c)
        c.title:SetText(Controls.Upper(resolve(c.def.label)))
    end,
    restyle = function(c)
        local r, g, b = D.color("accent")
        c.title:SetTextColor(r, g, b, 0.72)
    end,
})

Controls.Class("text", {
    height = TEXT_H,
    wide = true,
    bare = true,
    create = function(c)
        c.body = Controls.Text(c, c.frame, "body", "small", "muted")
        c.body:SetPoint("TOPLEFT", c.frame, "TOPLEFT", PAD, -8)
        c.body:SetPoint("TOPRIGHT", c.frame, "TOPRIGHT", -PAD, -8)
        c.body:SetJustifyV("TOP")
        c.body:SetHeight(TEXT_H - 12)
    end,
    refresh = function(c)
        c.body:SetText(resolve(c.def.text))
    end,
})

-- A row of link chips (`type = "links"`): the optional text at the left, the chips behind it, each opens the page it names
-- (Controls.OpenTarget). No setting, no reset, no search entry. The chips share the room when they do not fit.
local LINKS_H, CHIP_H, CHIP_GAP, CHIP_PAD, CHIP_MIN = 46, 26, 6, 12, 64

local function placeChips(c)
    local def = c.def
    local items = def and def.items
    if not items then
        return
    end
    local text = def.label and resolve(def.label) or ""
    c.title:SetText(text)
    c.title:SetShown(text ~= "")
    local x = PAD + (text ~= "" and ((c.title:GetStringWidth() or 0) + 14) or 0)
    local widths, total = {}, 0
    for i = 1, #items do
        local chip = c.chips[i]
        if not chip then
            chip = ns.Config.NewChip(c.frame, function(self)
                Controls.OpenTarget(self.item)
            end, CHIP_H)
            c.chips[i] = chip
        end
        chip.item = items[i]
        chip.text:SetText(resolve(items[i].label))
        widths[i] = math.max(CHIP_MIN, (chip.text:GetStringWidth() or 0) + 2 * CHIP_PAD)
        total = total + widths[i] + (i > 1 and CHIP_GAP or 0)
    end
    local room = (c.frame:GetWidth() or 0) - x - PAD
    if room > 0 and total > room and #items > 0 then
        local cut = (total - room) / #items
        for i = 1, #items do
            widths[i] = math.max(CHIP_MIN, widths[i] - cut)
        end
    end
    for i = 1, #items do
        local chip = c.chips[i]
        chip.frame:SetWidth(widths[i])
        chip.frame:ClearAllPoints()
        chip.frame:SetPoint("LEFT", c.frame, "LEFT", x, 0)
        chip.frame:Show()
        x = x + widths[i] + CHIP_GAP
    end
    for i = #items + 1, #c.chips do
        c.chips[i].frame:Hide()
    end
end

Controls.Class("links", {
    height = LINKS_H,
    wide = true,
    bare = true,
    create = function(c)
        c.chips = {}
        c.title = Controls.Text(c, c.frame, "body", "small", "muted")
        c.title:SetPoint("LEFT", c.frame, "LEFT", PAD, 0)
        c.title:SetJustifyH("LEFT")
        c.title:SetWordWrap(false)
        c.frame:SetScript("OnSizeChanged", function()
            placeChips(c)
        end)
    end,
    refresh = placeChips,
})
