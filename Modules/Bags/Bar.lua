local ADDON, ns = ...

local C, D, L = ns.C, ns.D, ns.L

-- Modules/Bags: the head of a bag window. Title row: title, the waiting note, free slots, "Sortieren" and the close X (made
-- by Window.lua). Second row: the search field and the money. Then the bar: the three views on the left, after a line the
-- filter chips of the groups that hold items (they wrap into more rows when the window is narrow). Exactly one view is on;
-- a filter chip switches its group on, a second click off. Every frame here is a plain frame without a secure template.
-- Chips are arranged out of combat only (Window:Layout); in combat a chip only changes its look: the view or filter pressed
-- in combat shows the waiting look and the note until the window lays out after the fight. The search dims, it never
-- arranges, so it works in combat.
ns.Bags = ns.Bags or {}
local Bags = ns.Bags
local Data, Window = Bags.Data, Bags.Window
local Config, Controls = ns.Config, ns.Controls

local Bar = {}
Bags.Bar = Bar

local C_Container = _G.C_Container
local plain = C.plain
local floor, format, pairs = math.floor, string.format, pairs

Bar.ROW = 22       -- title row and chips
Bar.SEARCH = 26
Bar.GAP = 6
Bar.CHIP_GAP = 4
Bar.SEP = 13       -- room for the line between the views and the filters
Bar.SORT_W = 84
Bar.VIEWS = { "all", "groups", "bags" }

-- The head above the bar: the head band of every window (Kit.HEAD: title row with title, free slots, "Sortieren" and the close
-- symbol), gap, search row, gap (Window.HEADER).
Bar.HEAD = ns.Kit and ns.Kit.HEAD and ns.Kit.HEAD.height or 28 -- the skin kit loads before the bags (TOC); 28 without it
Window.HEADER = Bar.HEAD + Bar.GAP + Bar.SEARCH + Bar.GAP

local function viewTitle(win, key)
    if key == "all" then
        return L("Alle", "All")
    elseif key == "groups" then
        return L("Gruppen", "Groups")
    end
    return win.kind == "bank" and L("Fächer", "Tabs") or L("Taschen", "Bags")
end

local function fit(chip, text)
    chip.text:SetText(text)
    local w = chip.text:GetStringWidth()
    if type(w) ~= "number" or w <= 0 then
        w = #text * 6
    end
    chip.frame:SetWidth(floor(w) + 20)
end

-- state "on" (accent border and text), "pending" (accent border, text in the warning colour: pressed in combat, applied
-- after the fight) or "off".
local function paintChip(chip, state)
    chip.state = state
    chip.frame.zuiGold = state ~= "off"
    if Config.PaintChip then
        Config.PaintChip(chip)
    end
    if state == "pending" then
        chip.text:SetTextColor(D.color("warning"))
    end
end

-- Search ---------------------------------------------------------------------------------------------------------------

local function buildSearch(win, frame, y)
    local box = CreateFrame("Frame", nil, frame)
    box:SetHeight(Bar.SEARCH)
    box:SetPoint("TOPLEFT", frame, "TOPLEFT", Window.PAD, -y)
    box:SetPoint("RIGHT", win.money, "LEFT", -12, 0)
    Controls.Field(box)
    local icon = box:CreateTexture(nil, "OVERLAY")
    D.setIcon(icon, "search")
    icon:SetSize(14, 14)
    icon:SetPoint("LEFT", box, "LEFT", 9, 0)
    icon:SetVertexColor(D.color("muted"))
    local edit = CreateFrame("EditBox", nil, box)
    edit:SetPoint("TOPLEFT", box, "TOPLEFT", 30, 0)
    edit:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -26, 0)
    edit:SetAutoFocus(false)
    D.font(edit, "body", "body")
    edit:SetTextColor(D.color("text"))
    local placeholder = D.text(box, "body", "body")
    placeholder:SetPoint("LEFT", box, "LEFT", 30, 0)
    placeholder:SetText(L("Suchen", "Search"))
    placeholder:SetTextColor(D.color("muted"))
    local clear = Config.IconButton(box, "close", 22)
    clear:SetPoint("RIGHT", box, "RIGHT", -3, 0)
    clear:Hide()
    local function changed()
        local text = edit:GetText() or ""
        placeholder:SetShown(text == "")
        clear:SetShown(text ~= "")
        win:SetSearch(text)
    end
    edit:SetScript("OnTextChanged", changed)
    edit:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
    end)
    -- ESC: a text is cleared first; the field lets go of the keyboard, the next ESC closes the window
    edit:SetScript("OnEscapePressed", function(self)
        if (self:GetText() or "") ~= "" then
            self:SetText("")
            changed()
        end
        self:ClearFocus()
    end)
    edit:SetScript("OnEditFocusGained", function()
        Controls.StyleField(box, "focus")
    end)
    edit:SetScript("OnEditFocusLost", function()
        Controls.StyleField(box, nil)
    end)
    clear:SetScript("OnClick", function()
        edit:SetText("")
        changed()
    end)
    D.register(box, function()
        if not edit:HasFocus() then
            Controls.StyleField(box, nil)
        end
        icon:SetVertexColor(D.color("muted"))
        edit:SetTextColor(D.color("text"))
        placeholder:SetTextColor(D.color("muted"))
    end)
    win.searchBox, win.searchEdit, win.searchClear = box, edit, clear
end

-- Build ------------------------------------------------------------------------------------------------------------------

-- Makes the head and the bar of a window (out of combat, from Window.New). win.close exists.
function Bar.Build(win)
    local frame, PAD = win.frame, Window.PAD

    local note = D.text(win.head, "body", "small")
    note:SetPoint("LEFT", win.title, "RIGHT", 10, 0)
    note:SetText(L("Wechselt nach dem Kampf", "Changes after combat"))
    note:SetTextColor(D.color("warning"))
    note:Hide()
    win.note = note

    local sort = {}
    Controls.Button.Build(sort, frame, function()
        return { label = L("Sortieren", "Sort"), run = function()
            win:Sort()
        end }
    end)
    sort.enabled = true
    sort.input:SetSize(Bar.SORT_W, Bar.ROW)
    sort.input:SetPoint("RIGHT", win.close, "LEFT", -6, 0)
    sort.input:SetFrameLevel(win.head:GetFrameLevel() + 2) -- above the band of the head
    Controls.Button.Paint(sort)
    win.sort = sort

    local free = D.text(win.head, "body", "small")
    free:SetPoint("RIGHT", sort.input, "LEFT", -10, 0)
    free:SetTextColor(D.color("muted"))
    win.freeText = free

    local y = Bar.HEAD + Bar.GAP
    local money = D.text(frame, "body", "body")
    money:SetPoint("RIGHT", frame, "TOPRIGHT", -PAD, -(y + Bar.SEARCH / 2))
    win.money = money
    buildSearch(win, frame, y)

    local bar = CreateFrame("Frame", nil, frame)
    bar:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -Window.HEADER)
    bar:SetSize(1, Bar.ROW)
    win.bar = bar
    win.viewChips = {}
    for i = 1, #(Config.NewChip and Bar.VIEWS or {}) do -- without Config/Chips.lua (update not yet restarted) no chips
        local key = Bar.VIEWS[i]
        local chip = Config.NewChip(bar, function(c)
            win:SetView(c.key)
        end, Bar.ROW)
        chip.key = key
        fit(chip, viewTitle(win, key))
        win.viewChips[key] = chip
    end
    win.sep = D.line(bar, true)
    win.chips = {}     -- filter chips, made as needed (out of combat)
    win.chipKeys = {}  -- group key -> true for the chips arranged now
    D.register(bar, function()
        free:SetTextColor(D.color("muted"))
        note:SetTextColor(D.color("warning"))
        Bar.Paint(win)
    end)
end

-- Arrange (out of combat) ------------------------------------------------------------------------------------------------

-- A filter chip is there for every group that holds items, and for the filter that is on or still shown.
local function wanted(win, key)
    return (win.counts[key] or 0) > 0 or key == win.filter or key == win.shownFilter
end

-- Whether the chips arranged now differ from the groups that hold items (then the bar needs a new arrangement).
function Bar.Changed(win)
    local order = Data.ORDER
    for i = 1, #order do
        local key = order[i]
        if wanted(win, key) ~= (win.chipKeys[key] == true) then
            return true
        end
    end
    return false
end

local function newChip(win, i)
    local chip = Config.NewChip(win.bar, function(c)
        win:ToggleFilter(c.key)
    end, Bar.ROW)
    win.chips[i] = chip
    return chip
end

local function place(chip, x, y)
    chip.frame:ClearAllPoints()
    chip.frame:SetPoint("TOPLEFT", chip.frame:GetParent(), "TOPLEFT", x, y)
    chip.frame:Show()
end

-- Places the view buttons and the filter chips in rows of the given width; returns the height of the bar. Out of combat.
function Bar.Arrange(win, width)
    local step = Bar.ROW + Bar.CHIP_GAP
    local x = 0
    for i = 1, #Bar.VIEWS do
        local chip = win.viewChips[Bar.VIEWS[i]]
        if chip then
            place(chip, x, 0)
            x = x + chip.frame:GetWidth() + Bar.CHIP_GAP
        end
    end
    local lineX = x - Bar.CHIP_GAP + floor(Bar.SEP / 2)
    x = x - Bar.CHIP_GAP + Bar.SEP
    local row, n = 0, 0
    local order, keys = Data.ORDER, win.chipKeys
    for i = 1, #order do
        local key = order[i]
        keys[key] = nil
        if Config.NewChip and wanted(win, key) then
            keys[key] = true
            n = n + 1
            local chip = win.chips[n] or newChip(win, n)
            chip.key = key
            fit(chip, Data.Title(key))
            local w = chip.frame:GetWidth()
            if x > 0 and x + w > width then
                x, row = 0, row + 1
            end
            place(chip, x, -row * step)
            x = x + w + Bar.CHIP_GAP
        end
    end
    for i = n + 1, #win.chips do
        win.chips[i].frame:Hide()
    end
    win.chipCount = n
    local sep = win.sep
    sep:ClearAllPoints()
    sep:SetPoint("TOPLEFT", win.bar, "TOPLEFT", lineX, -3)
    sep:SetHeight(Bar.ROW - 6)
    sep:SetShown(n > 0)
    local height = (row + 1) * Bar.ROW + row * Bar.CHIP_GAP
    win.bar:SetSize(width, height)
    Bar.Paint(win)
    return height
end

-- Look ---------------------------------------------------------------------------------------------------------------------

-- The look of every chip, the note and the sort button (combat-safe: colours and shown state of plain frames only).
function Bar.Paint(win)
    local views = win.viewChips
    if not views then
        return
    end
    local viewPending = win.view ~= win.shownView
    for i = 1, #Bar.VIEWS do
        local key = Bar.VIEWS[i]
        local state = "off"
        if key == win.view then
            state = viewPending and "pending" or "on"
        end
        if views[key] then
            paintChip(views[key], state)
        end
    end
    local filterPending = win.filter ~= win.shownFilter
    local pressed = filterPending and (win.filter or win.shownFilter) or nil
    for i = 1, win.chipCount or 0 do
        local chip = win.chips[i]
        local state = "off"
        if chip.key == pressed then
            state = "pending"
        elseif chip.key == win.filter then
            state = "on"
        end
        paintChip(chip, state)
    end
    win.note:SetShown(viewPending or filterPending)
    local sort = win.sort
    sort.enabled = not C.inCombat()
    Controls.Button.Paint(sort)
end

-- Header values ------------------------------------------------------------------------------------------------------------

-- Free slots of the containers of the window, read from the client (combat-safe, no table): general bags (any item) and
-- special bags (reagent bag and the like) apart. The head and the section "Frei" both show these numbers.
function Bar.FreeCounts(win)
    local general, special = 0, 0
    local getFree = C_Container and C_Container.GetContainerNumFreeSlots
    if getFree then
        local keyring = Enum and Enum.BagIndex and Enum.BagIndex.Keyring
        for bag in pairs(win.sizes) do
            if bag ~= keyring then -- the key ring is no bag space, whatever family the client reports
                local n, family = getFree(bag)
                n, family = plain(n), plain(family)
                if type(n) == "number" then
                    if type(family) == "number" and family ~= 0 then
                        special = special + n
                    else
                        general = general + n
                    end
                end
            end
        end
    end
    return general, special
end

-- The free slots of special bags, shown next to the number of the general ones (head and section "Frei").
function Bar.SpecialText(n)
    return format(L("+%d Spezial", "+%d special"), n)
end

-- The head: free slots (and the section "Frei" with the same numbers).
function Bar.Free(win)
    local general, special = Bar.FreeCounts(win)
    local text = format(L("%d frei", "%d free"), general)
    if special > 0 then
        text = text .. " " .. Bar.SpecialText(special)
    end
    win.freeText:SetText(text)
    win:UpdateHeads()
end

local function coins(money)
    local fn = _G.GetMoneyString
    if type(fn) == "function" then
        return fn(money, true)
    end
    local info = _G.C_CurrencyInfo
    fn = info and info.GetCoinTextureString or _G.GetCoinTextureString
    if type(fn) == "function" then
        return fn(money)
    end
    return format("%dg %ds %dc", floor(money / 10000), floor(money / 100) % 100, money % 100)
end

Bar.Coins = coins

-- The money of the character, with the client's own coin text.
function Bar.Money(win)
    local getMoney = _G.GetMoney
    local money = getMoney and plain(getMoney())
    if type(money) ~= "number" then
        win.money:SetText("")
        return
    end
    win.money:SetText(coins(money))
end
