local ADDON, ns = ...

local L, D, C = ns.L, ns.D, ns.C
local DM = ns.DM
local Data = DM.Data

-- One window of the damage meter: head (type, fight, timer, reset) and rows. It only paints what the module hands it; the
-- module owns the windows, the data and the callbacks (onType, onFight, onReset, onRowEnter, onRowLeave, onRowClick). In combat
-- the amounts, names and icons are secret: they only go to SetValue, SetText, SetFormattedText and SetTexture, never into a
-- comparison, a sum or a key.
local Window = {}
DM.Window = Window

Window.HEADER, Window.GAP, Window.PAD = 24, 1, 4
local CONFIRM_SECONDS = 4
local MAX_ROWS = 20

local HEADER, GAP, PAD = Window.HEADER, Window.GAP, Window.PAD
local Proto = {}
Proto.__index = Proto

function Window.Height(rows, rowHeight)
    return HEADER + rows * rowHeight + (rows - 1) * GAP + PAD
end

-- The row count a window shows (1 to 20); the module sizes the layout item with it as well.
function Window.Rows(rows)
    return math.min(math.max(rows or 8, 1), MAX_ROWS)
end

local function secret(v)
    return C.secret(v)
end

-- Rows ------------------------------------------------------------------------------------------------------------------

local function makeRow(win, i)
    local row = { index = i }
    local frame = CreateFrame("Button", nil, win.frame)
    frame:RegisterForClicks("LeftButtonUp")
    frame:EnableMouse(true)
    row.frame = frame
    row.bar = D.bar(frame, {})
    row.bar:SetAllPoints(frame)
    row.over = CreateFrame("Frame", nil, frame)
    row.over:EnableMouse(false)
    row.over:SetAllPoints(frame)
    row.over:SetFrameLevel(row.bar:GetFrameLevel() + 5)
    -- the compact plate of the visual design family is the frame of the bar, as in the threat list; its own fill stays clear
    D.panel(row.over, { surface = "bg", shadow = false, alpha = 0 })
    ns.Kit.FamilyTrack(row.over, { compact = true })
    row.icon = row.over:CreateTexture(nil, "OVERLAY")
    row.name = D.text(row.over, "body", 11, "theme")
    row.name:SetWordWrap(false)
    row.name:SetJustifyH("LEFT")
    row.value = D.text(row.over, "number", 11, "theme")
    row.value:SetWordWrap(false)
    row.value:SetJustifyH("RIGHT")
    frame:SetScript("OnEnter", function(self)
        if win.onRowEnter then
            win.onRowEnter(row, row.src)
        end
    end)
    frame:SetScript("OnLeave", function()
        if win.onRowLeave then
            win.onRowLeave()
        end
    end)
    frame:SetScript("OnClick", function()
        if win.onRowClick then
            win.onRowClick(row.src)
        end
    end)
    frame:Hide()
    return row
end

local function layoutRow(win, row, cfg, i)
    local h = cfg.rowHeight
    row.frame:SetSize(win.width - 2 * PAD, h)
    row.frame:ClearAllPoints()
    row.frame:SetPoint("TOPLEFT", win.frame, "TOPLEFT", PAD, -(HEADER + (i - 1) * (h + GAP)))
    row.icon:ClearAllPoints()
    row.icon:SetSize(h - 2, h - 2)
    row.icon:SetPoint("LEFT", row.frame, "LEFT", 2, 0)
    row.icon:SetShown(cfg.icons == true)
    row.name:ClearAllPoints()
    row.name:SetPoint("LEFT", row.frame, "LEFT", cfg.icons and (h + 3) or 6, 0)
    row.value:ClearAllPoints()
    row.value:SetPoint("RIGHT", row.frame, "RIGHT", -4, 0)
    row.name:SetPoint("RIGHT", row.value, "LEFT", -4, 0)
    D.font(row.name, "body", cfg.textSize, "theme")
    D.font(row.value, "number", cfg.textSize, "theme")
end

-- Head ------------------------------------------------------------------------------------------------------------------

local function headText(win, parent)
    local fs = D.text(parent, "strong", 11)
    fs:SetWordWrap(false)
    return fs
end

local function headButton(win, head, fs, call)
    local button = CreateFrame("Button", nil, head)
    button:SetHeight(HEADER - 4)
    button:RegisterForClicks("LeftButtonUp")
    button:SetScript("OnClick", function()
        local fn = win[call]
        if fn then
            fn()
        end
    end)
    fs:SetParent(button)
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", button, "LEFT", 2, 0)
    return button
end

local function paintHead(win)
    local ink = win.ink
    local function tint(fs, key)
        if ink then
            fs:SetTextColor(ink[1], ink[2], ink[3])
        else
            fs:SetTextColor(D.color(key))
        end
    end
    tint(win.titleText, "text")
    tint(win.fightText, "muted")
    tint(win.timer, "muted")
    local reset = win.reset
    reset.ink = ink
    reset.paint(false)
    if win.confirming then
        reset.icon:SetVertexColor(D.color("danger"))
        win.titleText:SetTextColor(D.color("danger"))
    end
end

-- The title button is as wide as its text (at most 60% of the head); the fight button takes the rest.
local function sizeTitle(win)
    local wide = win.titleText:GetStringWidth()
    if type(wide) ~= "number" then
        wide = 90
    end
    win.titleButton:SetWidth(math.min(wide + 4, (win.width - 4) * 0.6))
end

local function endConfirm(win)
    win.confirming = false
    win.confirmToken = (win.confirmToken or 0) + 1
    win:PaintTitle()
    paintHead(win)
end

local function buildHead(win)
    local frame = win.frame
    local head = CreateFrame("Frame", nil, frame)
    head:EnableMouse(false)
    head:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, -2)
    head:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -2)
    head:SetHeight(HEADER - 2)
    win.head = head
    win.titleText = headText(win, head)
    win.fightText = headText(win, head)
    win.timer = headText(win, head)
    win.timer:SetJustifyH("RIGHT")
    win.reset = ns.Config.IconButton(head, "reset", 16)
    win.reset:SetPoint("RIGHT", head, "RIGHT", -2, 0)
    win.timer:SetPoint("RIGHT", win.reset, "LEFT", -4, 0)
    win.titleButton = headButton(win, head, win.titleText, "onType")
    win.titleButton:SetPoint("LEFT", head, "LEFT", 4, 0)
    win.fightButton = headButton(win, head, win.fightText, "onFight")
    win.fightButton:SetPoint("LEFT", win.titleButton, "RIGHT", 6, 0)
    win.fightButton:SetPoint("RIGHT", win.timer, "LEFT", -4, 0)
    win.titleButton:SetWidth(40)
    win.fightText:SetPoint("RIGHT", win.fightButton, "RIGHT", 0, 0)
    win.titleText:SetPoint("RIGHT", win.titleButton, "RIGHT", 0, 0)
    -- the button's own enter/leave repaint drops the red tint: put it back while the question is open
    local function keepDanger()
        if win.confirming then
            win.reset.icon:SetVertexColor(D.color("danger"))
        end
    end
    win.reset:HookScript("OnEnter", keepDanger)
    win.reset:HookScript("OnLeave", keepDanger)
    win.reset:SetScript("OnClick", function()
        if win.confirming then
            endConfirm(win)
            if win.onReset then
                win.onReset()
            end
            return
        end
        win.confirming = true
        win.confirmToken = (win.confirmToken or 0) + 1
        local token = win.confirmToken
        win.titleText:SetText(L("Nochmal klicken", "Click again"))
        sizeTitle(win)
        paintHead(win)
        C_Timer.After(CONFIRM_SECONDS, function()
            if win.confirmToken == token and win.confirming then
                endConfirm(win)
            end
        end)
    end)
    -- the head material of the family; the texts of the head take the dark ink of a light material as well
    ns.Kit.FamilyHeadTrack(head, { text = win.titleText, lift = 0, clearRight = 20,
        reset = function(text)
            text:SetTextColor(D.color("text"))
        end,
        after = function(_, ink)
            win.ink = ink
            paintHead(win)
        end })
end

-- Window ----------------------------------------------------------------------------------------------------------------

function Window.New(index, parent)
    local win = setmetatable({ index = index, rows = {}, cfg = nil, width = 240 }, Proto)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(win.width, Window.Height(8, 18))
    frame:EnableMouse(false)
    win.frame = frame
    -- the ground lies on a frame of its own below the head and the rows: it is only as high as the rows in use, while the window (and
    -- its layout item) keeps its place and size
    win.ground = CreateFrame("Frame", nil, frame)
    win.ground:EnableMouse(false)
    win.ground:SetFrameLevel(frame:GetFrameLevel())
    win.ground:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    win.ground:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    win.panel = D.panel(win.ground, { surface = "bg", shadow = false })
    ns.Kit.FamilyTrack(win.ground, {})
    buildHead(win)
    return win
end

-- The ground ends under the last row in use; without a row it holds the head alone.
function Proto:FitGround(rows)
    local h = self.cfg.rowHeight
    self.ground:SetHeight(rows > 0 and Window.Height(rows, h) or HEADER + PAD)
end

function Proto:Apply(cfg, width)
    self.cfg = cfg
    self.width = width or self.width
    local rows = Window.Rows(cfg.rows)
    self.rowCount = rows
    self.frame:SetSize(self.width, Window.Height(rows, cfg.rowHeight))
    self.panel:SetBackgroundAlpha((cfg.background or 60) / 100)
    for i = 1, MAX_ROWS do
        local row = self.rows[i]
        if i <= rows then
            row = row or makeRow(self, i)
            self.rows[i] = row
            layoutRow(self, row, cfg, i)
        elseif row then
            row.frame:Hide()
            row.src = nil
        end
    end
    self:FitGround(math.min(self.used or 0, rows))
end

function Proto:PaintTitle()
    if self.confirming then
        return
    end
    self.titleText:SetText(self.typeKey and Data.Label(self.typeKey) or "")
    sizeTitle(self)
end

local function fightLabel(view)
    if view and view.kind == "overall" then
        return L("Gesamt", "Overall")
    end
    if view and view.kind == "id" then
        for _, fight in ipairs(Data.Fights()) do
            if fight.id == view.id then
                return fight.name
            end
        end
        return L("Kampf", "Fight")
    end
    return L("Aktueller Kampf", "Current fight")
end

local function paintTimer(self, view, duration)
    local cfg = self.cfg
    local shown = cfg and cfg.timer == true and type(duration) == "number" and not secret(duration)
        and not (view and view.kind == "overall")
    if not shown then
        self.timer:Hide()
        return
    end
    local total = math.floor(duration)
    self.timer:SetText(string.format("%d:%02d", math.floor(total / 60), total % 60))
    self.timer:Show()
end

-- Counts (interrupts, dispels, deaths) show only their total. A missing value (type nil, safe for secrets) is never abbreviated.
local COUNTS = { Interrupts = true, Dispels = true, Deaths = true }

local function present(v)
    return type(v) ~= "nil"
end

local function paintValue(row, src, mode, typeKey)
    local total, per = src.totalAmount, src.amountPerSecond
    if COUNTS[typeKey] then
        mode = "total"
    end
    if mode == "persecond" and present(per) then
        row.value:SetText(Data.Abbr(per))
    elseif mode == "both" and present(total) and present(per) then
        row.value:SetFormattedText("%s (%s)", Data.Abbr(total), Data.Abbr(per))
    elseif present(total) then
        row.value:SetText(Data.Abbr(total))
    else
        row.value:SetText("")
    end
end

local function paintRow(self, row, src, top)
    local cfg = self.cfg
    row.src = src
    D.setBar(row.bar, src.totalAmount, top.totalAmount)
    if cfg.classColors then
        D.barColor(row.bar, D.classColor(src.classFilename))
    else
        local c = cfg.barColor or {}
        D.barColor(row.bar, c[1] or 0.6, c[2] or 0.63, c[3] or 0.7)
    end
    if cfg.icons then
        row.icon:SetTexture(src.specIconID)
    end
    row.name:SetText(src.name)
    paintValue(row, src, cfg.numbers, self.typeKey)
    row.frame:Show()
end

-- view: { kind = "current"|"overall"|"id", id }; list: the sources in API order; localIndex: place of the own source (0: none)
function Proto:Show(view, typeKey, list, sorted, localIndex, duration)
    self.typeKey = typeKey
    self.view = view
    self:PaintTitle()
    self.fightText:SetText(fightLabel(view))
    paintTimer(self, view, duration)
    local rows = self.rowCount or 0
    local top = list and list[1]
    local used = 0
    for i = 1, MAX_ROWS do
        local row = self.rows[i]
        if row then
            local src
            if i <= rows and top then
                src = list[i]
                if i == rows and type(localIndex) == "number" and localIndex > rows then
                    src = list[localIndex]
                end
            end
            if src then
                paintRow(self, row, src, top)
                used = i
            else
                row.src = nil
                row.frame:Hide()
            end
        end
    end
    self.used = used
    self:FitGround(used)
end
