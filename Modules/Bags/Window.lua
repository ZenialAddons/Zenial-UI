local ADDON, ns = ...

local C, E, D, L = ns.C, ns.E, ns.D, ns.L

-- Modules/Bags: a bag window ("bags") or bank window ("bank"). It owns a pool of item buttons (Buttons.lua), one per slot of
-- its containers, and lays them out from the sections of the data layer (Data.View). Out of combat a refresh scans, lays
-- out and fills; in combat it only fills the buttons where they stand (texture, count, border, cooldown, alpha) and queues
-- the layout for after the fight. Several requests in one frame cause one pass (ns.E.NextFrame). Where the arrangement
-- keeps every slot in place (views "all" and "bags" without a filter), a pass after BAG_UPDATE only fills the slots of the
-- bags that changed: no scan, no anchor. A button is only re-anchored when its place changed.
-- The window itself is a plain frame (no secure template), so opening and closing it works in combat.
ns.Bags = ns.Bags or {}
local Bags = ns.Bags
local Data, Buttons = Bags.Data, Bags.Buttons

local Window = {}
Bags.Window = Window

local Proto = {}
Proto.__index = Proto

local C_Container = _G.C_Container
local lower, max, pairs = string.lower, math.max, pairs

Window.COLUMNS = 12   -- until the settings page gives the number of columns
Window.GAP = 4
Window.PAD = 10
Window.HEADER = 36
Window.VIEWS = { all = true, groups = true, bags = true }

local NAMES = { bags = "ZenialUIBags", bank = "ZenialUIBank" }
local TITLES = { bags = L("Taschen", "Bags"), bank = L("Bank", "Bank") }

-- Builds the window (out of combat). The buttons follow with the first Refresh.
function Window.New(kind)
    assert(NAMES[kind], "unknown bag window: " .. tostring(kind))
    assert(not C.inCombat(), "bag window built in combat")
    local win = setmetatable({
        kind = kind,
        view = "all",
        filter = nil,
        search = "",
        pool = {},        -- [bag][slot] -> button
        buttons = {},     -- every button of the pool, in the order made
        placed = {},      -- button -> layout generation that placed it
        atX = {},         -- button -> x of its anchor (unchanged place: no new anchor)
        atY = {},
        gen = 0,
        sizes = {},       -- bag -> number of slots at the last full refresh
        dirtyBags = {},   -- bag -> true when a BAG_UPDATE came for it (reset to false, the key stays)
        anyBag = false,
        needFull = false, -- the next pass is a full refresh
        dirty = true,     -- contents changed while the window was hidden
        waiting = false,  -- a layout waits for the end of the fight
    }, Proto)
    win.refresh = function()
        win:Refresh()
    end
    win.pass = function()
        win:Pass()
    end
    win.updateItems = function()
        win:UpdateItems()
    end
    win.updateCooldowns = function()
        win:UpdateCooldowns()
    end
    win.keyRefresh = "zui_bags_refresh_" .. kind
    win.keyLayout = "zui_bags_layout_" .. kind

    local frame = CreateFrame("Frame", NAMES[kind], ns.Root)
    frame:SetFrameStrata("MEDIUM")
    frame:EnableMouse(true)
    frame:SetPoint("BOTTOMRIGHT", ns.Root, "BOTTOMRIGHT", -40, 110)
    frame:Hide()
    D.panel(frame)
    local title = D.text(frame, "strong")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", Window.PAD, -Window.PAD)
    title:SetText(TITLES[kind])
    local close = ns.Config.IconButton(frame, "close", 22)
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -6)
    close:SetScript("OnClick", function()
        win:Close()
    end)
    local content = CreateFrame("Frame", nil, frame)
    content:SetPoint("TOPLEFT", frame, "TOPLEFT", Window.PAD, -Window.HEADER)
    content:SetSize(1, 1)
    win.frame, win.title, win.close, win.content = frame, title, close, content
    return win
end

-- The containers of the window: the bags (with the key ring when the client shows one) or the bank.
function Proto:BagIDs()
    if self.kind == "bank" then
        return Data.BankBags()
    end
    return Data.BagIDs()
end

function Proto:IsShown()
    return self.frame:IsShown() == true
end

-- Places the buttons of the current sections in rows of Window.COLUMNS; every section starts a new row. Buttons that are
-- not placed are hidden. Out of combat only.
function Proto:Layout()
    local gen = self.gen + 1
    self.gen = gen
    local step = Buttons.SIZE + Window.GAP
    local columns = Window.COLUMNS
    local content, placed = self.content, self.placed
    local col, row = 0, 0
    local sections = self.sections or {}
    for i = 1, #sections do
        local slots = sections[i].slots
        if #slots > 0 and col > 0 then
            col, row = 0, row + 1
        end
        for j = 1, #slots do
            local s = slots[j]
            local button = Buttons.Acquire(self, s.bag, s.slot)
            if button and placed[button] ~= gen then
                placed[button] = gen
                local x, y = col * step, -row * step
                if self.atX[button] ~= x or self.atY[button] ~= y then
                    self.atX[button], self.atY[button] = x, y
                    button:ClearAllPoints()
                    button:SetPoint("TOPLEFT", content, "TOPLEFT", x, y)
                end
                if not button:IsShown() then
                    button:Show()
                end
                col = col + 1
                if col >= columns then
                    col, row = 0, row + 1
                end
            end
        end
    end
    local buttons = self.buttons
    for i = 1, #buttons do
        local button = buttons[i]
        if placed[button] ~= gen and button:IsShown() then
            button:Hide()
        end
    end
    local rows = max(row + (col > 0 and 1 or 0), 1)
    local width, height = columns * step - Window.GAP, rows * step - Window.GAP
    content:SetSize(width, height)
    self.frame:SetSize(width + 2 * Window.PAD, height + Window.HEADER + Window.PAD)
end

-- Fills every shown button from the client (combat-safe), then the search dimming.
function Proto:UpdateItems()
    local buttons = self.buttons
    for i = 1, #buttons do
        local button = buttons[i]
        if button:IsShown() then
            C.guard("bags.button", Buttons.Update, button)
        end
    end
    self:ApplySearch()
end

function Proto:UpdateCooldowns()
    local buttons = self.buttons
    for i = 1, #buttons do
        local button = buttons[i]
        if button:IsShown() then
            C.guard("bags.cooldown", Buttons.Cooldown, button)
        end
    end
end

local function clearBags(self)
    for bag in pairs(self.dirtyBags) do
        self.dirtyBags[bag] = false
    end
    self.anyBag, self.needFull = false, false
end

-- Out of combat: scan, sections of the view, layout (the pool grows for new slots), fill. In combat: fill in place and
-- lay out after the fight.
function Proto:Refresh()
    clearBags(self)
    if C.inCombat() then
        self:UpdateItems()
        self.waiting = true
        E.AfterCombat(self.keyLayout, self.refresh)
        return
    end
    self.dirty, self.waiting = false, false
    local ids = self:BagIDs()
    local sizes = self.sizes
    for bag in pairs(sizes) do
        sizes[bag] = nil
    end
    for i = 1, #ids do
        sizes[ids[i]] = C_Container.GetContainerNumSlots(ids[i]) or 0
    end
    local slots = Data.Scan(ids)
    -- the pool holds a button for every slot, also for those the view does not show now
    for i = 1, #slots do
        Buttons.Acquire(self, slots[i].bag, slots[i].slot)
    end
    self.slots = slots
    self.sections = Data.View(slots, self.view, self.filter)
    self:Layout()
    self:UpdateItems()
end

-- The contents changed: one pass in the next frame while the window is shown, otherwise a refresh when it opens. full: the
-- next pass is a full refresh (containers changed, item data arrived).
function Proto:MarkDirty(full)
    if self:IsShown() then
        if full then
            self.needFull = true
        end
        E.NextFrame(self.keyRefresh, self.pass)
    else
        self.dirty = true
    end
end

-- BAG_UPDATE for one container of this window: only its slots are filled again in the next pass (when the arrangement
-- allows). Containers of other windows are ignored.
function Proto:MarkBag(bag)
    if bag == nil or self.sizes[bag] == nil then
        return
    end
    if self:IsShown() then
        self.dirtyBags[bag] = true
        self.anyBag = true
        E.NextFrame(self.keyRefresh, self.pass)
    else
        self.dirty = true
    end
end

-- Every slot keeps its place: "all" and "bags" without a filter.
function Proto:Arranged()
    return self.filter == nil and (self.view == "all" or self.view == "bags")
end

-- The coalesced pass: only the changed bags' slots when nothing can move (same container sizes, an arranged view), a full
-- refresh otherwise. Combat-safe either way.
function Proto:Pass()
    if self.needFull or not self.anyBag or not self:Arranged() then
        return self:Refresh()
    end
    local dirtyBags, sizes = self.dirtyBags, self.sizes
    for bag, on in pairs(dirtyBags) do
        if on and (C_Container.GetContainerNumSlots(bag) or 0) ~= sizes[bag] then
            return self:Refresh()
        end
    end
    local needle = self.needle
    for bag, on in pairs(dirtyBags) do
        if on then
            dirtyBags[bag] = false
            local byBag = self.pool[bag]
            for slot = 1, byBag and sizes[bag] or 0 do
                local button = byBag[slot]
                if button and button:IsShown() then
                    C.guard("bags.button", Buttons.Update, button)
                    Buttons.Dim(button, needle ~= nil and not Buttons.Matches(button, needle))
                end
            end
        end
    end
    self.anyBag = false
end

-- ITEM_LOCK_CHANGED for one slot: that button only.
function Proto:UpdateSlot(bag, slot)
    if slot == nil or not self:IsShown() then
        return
    end
    local byBag = self.pool[bag]
    local button = byBag and byBag[slot]
    if button and button:IsShown() then
        C.guard("bags.button", Buttons.Update, button)
    end
end

-- Dims every button the search does not match; no search: every button at full alpha.
function Proto:ApplySearch()
    local needle = self.needle
    local buttons = self.buttons
    for i = 1, #buttons do
        local button = buttons[i]
        Buttons.Dim(button, needle ~= nil and not Buttons.Matches(button, needle))
    end
end

-- view: "all" | "groups" | "bags". Returns false for an unknown view. In combat the new order follows after the fight.
function Proto:SetView(view)
    if not Window.VIEWS[view] then
        return false
    end
    if view ~= self.view then
        self.view = view
        self:Refresh()
    end
    return true
end

-- key: a group key of Data.ORDER or nil (no filter). In combat the new order follows after the fight.
function Proto:SetFilter(key)
    if key ~= self.filter then
        self.filter = key
        self:Refresh()
    end
end

-- Dims the items whose name does not contain text (case-insensitive); also in combat, nothing moves.
function Proto:SetSearch(text)
    text = type(text) == "string" and text or ""
    self.search = text
    self.needle = text ~= "" and lower(text) or nil
    self:ApplySearch()
end

function Proto:Open()
    if self:IsShown() then
        return
    end
    self.frame:Show()
    if self.dirty then
        self:Refresh()
    else
        self:UpdateItems()
    end
end

function Proto:Close()
    self.frame:Hide()
end
