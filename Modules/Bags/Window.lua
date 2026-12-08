local ADDON, ns = ...

local C, E, D, L = ns.C, ns.E, ns.D, ns.L

-- Modules/Bags: a bag window ("bags") or bank window ("bank"). It owns a pool of item buttons (Buttons.lua), one per slot of
-- its containers, and lays them out from the sections of the data layer (Data.View). Out of combat a refresh scans, lays
-- out and fills; in combat it only fills the buttons where they stand (texture, count, border, cooldown, alpha) and queues
-- the layout for after the fight. Several requests in one frame cause one pass (ns.E.NextFrame). Where the arrangement
-- keeps every slot in place (views "all" and "bags" without a filter), a pass after BAG_UPDATE only fills the slots of the
-- bags that changed: no scan, no anchor; a slot whose item changed reads its record again, and only when that changes the
-- groups that hold items is the bar arranged anew (after the fight in combat). Views that sort ("groups", a filter) do the
-- same for counts, locks, cooldowns and removed items: the buttons are filled where they stand, a removed item leaves an empty
-- slot (a hole) and the window counts as untidy; a new item in a slot (or another group for an item), a new view or filter,
-- the sort, a new bag size and opening the window arrange it again (in combat after the fight). A button is only re-anchored
-- when its place changed. Views "groups" and "bags" and the section "free" get a header (title and count, plain frames). The buttons stand
-- in the child of a scroll area (design system); the window grows with its content up to MAX_HEIGHT of the screen and
-- scrolls beyond. The head and the bar are Bar.lua. The chosen view is saved per window (modules.bags.view.<kind>).
-- The window itself is a plain frame (no secure template), so opening and closing it works in combat. It stands in the strata
-- HIGH and comes to the front on a click (above the action bars and the damage meter). It hangs on the holder of
-- its layout item ("bags", "bank"; position per layout in the layout editor, size by the columns and the slot size of the
-- settings page; the holder takes the size of the window after every layout).
ns.Bags = ns.Bags or {}
local Bags = ns.Bags
local Data, Buttons = Bags.Data, Bags.Buttons
local DB, Config, Kit = ns.DB, ns.Config, ns.Kit

-- Like C.guard without the session breaker: one odd item or unit must not switch the function off for everybody. The first
-- failures per key are logged, the count stays for the diagnosis page.
local function soft(key, fn, ...)
    local ok, a, b = pcall(fn, ...)
    if ok then
        return a, b
    end
    local count = (C.counts[key] or 0) + 1
    C.counts[key] = count
    if count <= 3 then
        C.LogFailure(key, a)
    end
    return nil
end

local Window = {}
Bags.Window = Window

local Proto = {}
Proto.__index = Proto

local C_Container = _G.C_Container
local max, min, floor, pairs = math.max, math.min, math.floor, pairs

Window.GAP = 4
Window.PAD = 10
local HEAD_INSET, HEAD_TOP, HEAD_H = 4, 5, 30 -- the head band of the visual design family: frame of the title row
local HEAD_TITLE_LIFT = -1                    -- the title row is 22 high from PAD down: its centre is 1 below the centre of the band
Window.HEADER = 70    -- the head above the bar (Bar.lua sets it from its rows)
Window.BAR_GAP = 8    -- between the bar and the buttons
Window.HEAD = 20      -- a section header
Window.SECTION_GAP = 6
Window.MAX_HEIGHT = 0.7 -- of the screen; a higher window scrolls
Window.SCROLL_W = 10  -- room for the scroll bar
Window.VIEWS = { all = true, groups = true, bags = true }
Window.DEFAULT_VIEW = "groups"
-- default place of the bags (bottom right, clear of the right action bars 4 and 5) and the gap of the bank left of them
Window.EDGE = { x = 100, y = 110, gap = 10 }

-- The number of columns of the settings (rows of this many slots).
function Window.Columns()
    local n = tonumber(DB.Get("modules.bags.columns")) or Bags.defaults.columns
    return max(1, floor(n + 0.5))
end

local NAMES = { bags = "ZenialUIBags", bank = "ZenialUIBank" }
local TITLES = { bags = L("Taschen", "Bags"), bank = L("Bank", "Bank") }

-- The layout item of a window. The holder has the largest size of the window (see Layout); the bank's default place is left of
-- the bags' item.
local function holderSpec(kind, w, h)
    local x = -Window.EDGE.x
    if kind == "bank" then
        local bags = Bags.win
        local bw = bags and (bags.holdW or bags.frame:GetWidth())
        x = x - (type(bw) == "number" and bw or w) - Window.EDGE.gap
    end
    return { title = TITLES[kind], group = "interface", size = { w, h }, resizable = false, scalable = false,
        default = { point = "BOTTOMRIGHT", anchor = "screen", x = x, y = Window.EDGE.y } }
end

-- The bank's layout item (also before the first visit, so it can be placed in the layout editor); the size of a built bank
-- window, else a placeholder the window replaces when it is made.
function Window.RegisterBank()
    local bank = Bags.bank
    if bank and bank.holdW then
        ns.Layout.Register("bank", holderSpec("bank", bank.holdW, bank.holdH))
    else
        ns.Layout.Register("bank", holderSpec("bank", 400, 300))
    end
end

-- Tells the layout the size of the window (after a layout, out of combat); the bank's item follows the bags' width.
local function hold(self, w, h)
    if self.holdW ~= w or self.holdH ~= h then
        self.holdW, self.holdH = w, h
        ns.Layout.Register(self.kind, holderSpec(self.kind, w, h))
        if self.kind == "bags" then
            Window.RegisterBank()
        end
    end
end

-- The buttons are placed, shown and hidden in combat too (as Baganator and BetterBags do with the same template): only a button
-- that does not exist yet (a new bag) and the size of the layout item wait for the end of the fight. Should the game block a
-- layout in combat anyway (ADDON_ACTION_BLOCKED during Layout, Module.lua), this turns off for the session and the arrangement
-- waits for the end of the fight again.
Window.combatLayout = true
Window.inLayout = false

-- The view saved for a window (a profile holds one per window).
function Window.SavedView(kind)
    local saved = DB.Get("modules.bags.view." .. kind)
    return Window.VIEWS[saved] and saved or Window.DEFAULT_VIEW
end

-- Builds the window (out of combat). The buttons follow with the first Refresh.
function Window.New(kind)
    assert(NAMES[kind], "unknown bag window: " .. tostring(kind))
    assert(not C.inCombat(), "bag window built in combat")
    local win = setmetatable({
        kind = kind,
        view = Window.SavedView(kind),
        filter = nil,
        shownView = nil,  -- view and filter of the arrangement on screen (they differ from view/filter while one waits)
        shownFilter = nil,
        search = "",
        pool = {},        -- [bag][slot] -> button
        buttons = {},     -- every button of the pool, in the order made
        placed = {},      -- button -> layout generation that placed it
        atX = {},         -- button -> x of its anchor (unchanged place: no new anchor)
        atY = {},
        gen = 0,
        sized = {},       -- button -> size it was given (a new slot size is applied when the layout places it)
        sizes = {},       -- bag -> number of slots at the last full refresh
        dirtyBags = {},   -- bag -> true when a BAG_UPDATE came for it (reset to false, the key stays)
        anyBag = false,
        needFull = false, -- the next pass is a full refresh
        dirty = true,     -- contents changed while the window was hidden
        untidy = false,   -- holes of removed items stand in a view that sorts (arranged at the next opening)
        waiting = false,  -- a layout waits for the end of the fight
        offsets = {},     -- bag -> index in slots before its first slot (records of the last full refresh)
        counts = {},      -- group key -> slots holding an item of that group
        heads = {},       -- section headers { frame, title, count, extra, section, y }
        headCount = 0,
        top = 0,          -- y of the scroll area (head and bar)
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
    win.keyPrepare = "zui_bags_prepare_" .. kind
    win.prepare = function()
        win.prepareQueued = false
        win:Prepare()
    end

    win.holdW, win.holdH = 400, 300
    local holder = ns.Layout.Register(kind, holderSpec(kind, win.holdW, win.holdH))
    local frame = CreateFrame("Frame", NAMES[kind], holder)
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:EnableMouse(true)
    frame:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    frame:Hide()
    D.panel(frame)
    -- visual design family: plate, inner line and body of the family on the window, the head material of the family behind the
    -- title (the title is a child of the head frame: a frame draws above the regions of its parent). Drawn here and on a design change.
    Kit.FamilyTrack(frame, {})
    local head = CreateFrame("Frame", nil, frame)
    head:EnableMouse(false)
    head:SetPoint("TOPLEFT", frame, "TOPLEFT", HEAD_INSET, -HEAD_TOP)
    head:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -HEAD_INSET, -HEAD_TOP)
    head:SetHeight(HEAD_H)
    local title = D.text(head, "strong")
    title:SetPoint("LEFT", head, "LEFT", Window.PAD - HEAD_INSET, HEAD_TITLE_LIFT)
    title:SetText(TITLES[kind])
    head.Text = title
    local close = ns.Config.IconButton(frame, "close", 22)
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -6)
    close:SetScript("OnClick", function()
        win:Close()
    end)
    local scroll = Config.NewScroll(frame)
    win.frame, win.title, win.close, win.scroll, win.content = frame, title, close, scroll, scroll.child
    win.head = head -- the texts of the title row hang on it (a head material of the family would cover those of the window frame)
    -- closing: everything counts as seen (as Blizzard's bag window); the next opening reads the slots again. Hidden with its
    -- holder (the layout) the window itself stays shown: no closing sound then.
    frame:SetScript("OnHide", function()
        win:Seen()
        if not frame:IsShown() then
            win:Announce(false)
        end
    end)
    Bags.Bar.Build(win)
    -- the head material of the family; the other texts of the title row take the dark ink of a light material as well
    Kit.FamilyHeadTrack(head, { text = title, lift = HEAD_TITLE_LIFT, clearRight = 28,
        reset = function(text)
            text:SetTextColor(D.color("text"))
        end,
        after = function(_, ink)
            close.ink = ink
            close.paint(false)
            if ink then
                win.freeText:SetTextColor(ink[1], ink[2], ink[3])
                win.note:SetTextColor(ink[1], ink[2], ink[3])
            else
                win.freeText:SetTextColor(D.color("muted"))
                win.note:SetTextColor(D.color("warning"))
            end
        end })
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

-- A section header: a plain frame with the title, the count and a muted extra (out of combat, from Layout).
local function header(self, i)
    local head = self.heads[i]
    if head then
        return head
    end
    local frame = CreateFrame("Frame", nil, self.content)
    frame:SetHeight(Window.HEAD - 4)
    local title = D.text(frame, "strong", "small")
    title:SetPoint("LEFT", frame, "LEFT", 0, 0)
    local count = D.text(frame, "body", "small")
    count:SetPoint("LEFT", title, "RIGHT", 6, 0)
    count:SetTextColor(D.color("muted"))
    local extra = D.text(frame, "body", "small")
    extra:SetPoint("LEFT", count, "RIGHT", 6, 0)
    extra:SetTextColor(D.color("muted"))
    D.register(frame, function()
        title:SetTextColor(D.color("text"))
        count:SetTextColor(D.color("muted"))
        extra:SetTextColor(D.color("muted"))
    end)
    head = { frame = frame, title = title, count = count, extra = extra }
    self.heads[i] = head
    return head
end

local function items(slots)
    local n = 0
    for i = 1, #slots do
        if slots[i].itemID ~= nil then
            n = n + 1
        end
    end
    return n
end

-- The texts of a header: "free" shows the free slots of bags for any item and those of special bags as extra; a container
-- without a filter shows items/slots; every other section the number of its items (a hole does not count). Combat-safe.
local function writeHead(self, head)
    local section = head.section
    head.title:SetText(section.title or "")
    local extra = ""
    if section.key == "free" then
        -- the same numbers as the head of the window (Bar.Free): general bags, special bags apart
        local general, special = Bags.Bar.FreeCounts(self)
        if general == 0 then
            head.count:SetText(L("Voll", "Full"))
        else
            head.count:SetText(tostring(general))
        end
        if special > 0 then
            extra = Bags.Bar.SpecialText(special)
        end
    elseif section.bag ~= nil and self.shownFilter == nil then
        head.count:SetText(items(section.slots) .. "/" .. #section.slots)
    else
        head.count:SetText(tostring(items(section.slots)))
    end
    head.extra:SetText(extra)
end

-- The counts of the headers again (after a pass that read changed records).
function Proto:UpdateHeads()
    for i = 1, self.headCount do
        writeHead(self, self.heads[i])
    end
end

-- How many slots of each group hold an item (the filter chips follow from it).
function Proto:Recount()
    local counts = self.counts
    for key in pairs(counts) do
        counts[key] = 0
    end
    local slots = self.slots or {}
    for i = 1, #slots do
        local key = Data.Category(slots[i])
        if key ~= nil then
            counts[key] = (counts[key] or 0) + 1
        end
    end
end

-- Arranges the bar, then the buttons of the current sections in rows of Window.Columns(): every section starts a new row,
-- every section but "all" under its header. Buttons that are not placed are hidden. The window takes the height of its
-- content up to MAX_HEIGHT of the screen; the scroll area shows the rest. Out of combat only.
function Proto:Layout()
    Window.inLayout = true
    local gen = self.gen + 1
    self.gen = gen
    self.shownView, self.shownFilter = self.view, self.filter
    local size = Buttons.Size()
    local step = size + Window.GAP
    local columns = Window.Columns()
    local width = columns * step - Window.GAP
    local content, placed = self.content, self.placed
    local barHeight = Bags.Bar.Arrange(self, width)
    local y, used = 0, 0
    local sections = self.sections or {}
    for i = 1, #sections do
        local section = sections[i]
        if i > 1 then
            y = y + Window.SECTION_GAP
        end
        if section.key ~= "all" then
            used = used + 1
            local head = header(self, used)
            head.section = section
            writeHead(self, head)
            if head.y ~= y then
                head.y = y
                head.frame:ClearAllPoints()
                head.frame:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
            end
            head.frame:SetWidth(width)
            head.frame:Show()
            y = y + Window.HEAD
        end
        local slots = section.slots
        local col, row = 0, 0
        for j = 1, #slots do
            local s = slots[j]
            local button = Buttons.Acquire(self, s.bag, s.slot)
            if button and placed[button] ~= gen then
                placed[button] = gen
                if self.sized[button] ~= size then
                    self.sized[button] = size
                    button:SetSize(size, size)
                end
                local x, by = col * step, -(y + row * step)
                if self.atX[button] ~= x or self.atY[button] ~= by then
                    self.atX[button], self.atY[button] = x, by
                    button:ClearAllPoints()
                    button:SetPoint("TOPLEFT", content, "TOPLEFT", x, by)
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
        local rows = row + (col > 0 and 1 or 0)
        if rows > 0 then
            y = y + rows * step - Window.GAP
        end
    end
    for i = used + 1, self.headCount do
        self.heads[i].frame:Hide()
        self.heads[i].section = nil
    end
    self.headCount = used
    local buttons = self.buttons
    for i = 1, #buttons do
        local button = buttons[i]
        if placed[button] ~= gen and button:IsShown() then
            button:Hide()
        end
    end
    local height = max(y, size)
    local top = Window.HEADER + barHeight + Window.BAR_GAP
    local screen = ns.Root:GetHeight()
    if type(screen) ~= "number" or screen <= 0 then
        screen = 768
    end
    local view = min(height, max(3 * step, floor(screen * Window.MAX_HEIGHT) - top - Window.PAD))
    local scrollWidth = width + (height > view and Window.SCROLL_W or 0)
    local scroll = self.scroll
    if self.top ~= top then
        self.top = top
        scroll.frame:ClearAllPoints()
        scroll.frame:SetPoint("TOPLEFT", self.frame, "TOPLEFT", Window.PAD, -top)
    end
    scroll.frame:SetSize(scrollWidth, view)
    content:SetWidth(scrollWidth)
    scroll:SetContentHeight(height)
    local fw, fh = scrollWidth + 2 * Window.PAD, top + view + Window.PAD
    self.frame:SetSize(fw, fh)
    -- The layout item keeps the largest size of the window and the window hangs from its top: the head stays where it is when
    -- the content gets shorter (a filter, a view, an emptier bag); only the bottom edge follows the content.
    if not C.inCombat() then
        hold(self, width + Window.SCROLL_W + 2 * Window.PAD, max(floor(screen * Window.MAX_HEIGHT), top + 3 * step + Window.PAD))
    end
    Window.inLayout = false
    Buttons.Settled()
end

-- Fills every shown button from the client (combat-safe), then the search dimming.
function Proto:UpdateItems()
    local buttons = self.buttons
    for i = 1, #buttons do
        local button = buttons[i]
        if button:IsShown() then
            soft("bags.button", Buttons.Update, button)
        end
    end
    self:ApplySearch()
    Bags.Bar.Free(self)
end

function Proto:UpdateCooldowns()
    local buttons = self.buttons
    for i = 1, #buttons do
        local button = buttons[i]
        if button:IsShown() then
            soft("bags.cooldown", Buttons.Cooldown, button)
        end
    end
end

local function clearBags(self)
    for bag in pairs(self.dirtyBags) do
        self.dirtyBags[bag] = false
    end
    self.anyBag, self.needFull = false, false
end

-- Scan, sections of the view, layout (the pool grows for new slots out of combat), fill. In combat the same with the buttons
-- that exist, and once more after the fight for new slots and the size of the layout item. With the combat layout turned off
-- (a blocked action): fill in place and lay out after the fight.
function Proto:Refresh()
    clearBags(self)
    local combat = C.inCombat()
    if combat and not Window.combatLayout then
        self:UpdateItems()
        self.waiting = true
        E.AfterCombat(self.keyLayout, self.refresh)
        Bags.Bar.Paint(self)
        return
    end
    if combat then
        E.AfterCombat(self.keyLayout, self.refresh)
    end
    self.dirty, self.waiting, self.untidy = false, false, false
    local ids = self:BagIDs()
    local sizes = self.sizes
    for bag in pairs(sizes) do
        sizes[bag] = nil
    end
    local offsets = self.offsets
    for bag in pairs(offsets) do
        offsets[bag] = nil
    end
    local total = 0
    for i = 1, #ids do
        local n = C_Container.GetContainerNumSlots(ids[i]) or 0
        sizes[ids[i]] = n
        offsets[ids[i]] = total
        total = total + n
    end
    local slots = Data.Scan(ids, self.slots)
    -- the pool holds a button for every slot, also for those the view does not show now
    for i = 1, #slots do
        Buttons.Acquire(self, slots[i].bag, slots[i].slot)
    end
    self.slots = slots
    self:Recount()
    self.sections = Data.View(slots, self.view, self.filter)
    self:Layout()
    self:UpdateItems()
end

-- A closed bag window arranges itself while it may (out of combat), so an opening in combat shows what came in before the
-- fight: in combat no button may be placed or shown, and in "groups" or with a filter the free slots have no shown button.
-- Not for the bank: its contents cannot be read while it is closed.
function Proto:Prepare()
    if self.kind ~= "bags" or self:IsShown() or not (self.dirty or self.untidy) or C.inCombat() then
        return
    end
    self:Refresh()
end

-- A closed window arranges itself once per burst of changes (0.25 s after the first), not once per change.
local PREPARE_DELAY = 0.25

function Proto:QueuePrepare()
    if self.prepareQueued then
        return
    end
    if C_Timer and C_Timer.After then
        self.prepareQueued = true
        C_Timer.After(PREPARE_DELAY, self.prepare)
    else
        E.NextFrame(self.keyPrepare, self.prepare)
    end
end

-- The contents changed: one pass in the next frame while the window is shown, otherwise the closed window is arranged in the
-- next frame (out of combat) or when it opens. full: the next pass is a full refresh (containers changed, item data arrived).
function Proto:MarkDirty(full)
    if self:IsShown() then
        if full then
            self.needFull = true
        end
        E.NextFrame(self.keyRefresh, self.pass)
    else
        self.dirty = true
        self:QueuePrepare()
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
        self:QueuePrepare()
    end
end

-- Every slot keeps its place: "all" and "bags" without a filter.
function Proto:Arranged()
    return self.filter == nil and (self.view == "all" or self.view == "bags")
end

-- Whether a slot of the changed bags holds an item its record does not know (a new item, another item, the "new" flag of the
-- game changed): a view that sorts must be arranged for it. A slot that became empty is no such change. No table.
local function arrives(self)
    local getID = C_Container.GetContainerItemID
    local slots, offsets, sizes = self.slots, self.offsets, self.sizes
    if not (getID and slots) then
        return false
    end
    for bag, on in pairs(self.dirtyBags) do
        local base = offsets[bag]
        if on and base then
            for slot = 1, sizes[bag] or 0 do
                local rec = slots[base + slot]
                if rec and Data.Stale(rec) and C.plain(getID(bag, slot)) ~= nil then
                    return true
                end
            end
        end
    end
    return false
end

-- The coalesced pass: only the changed bags' slots when nothing new has to be placed (same container sizes; in a view that
-- sorts no new item either, a removed item leaves a hole), a full refresh otherwise. Combat-safe either way.
function Proto:Pass()
    if self.needFull then
        return self:Refresh()
    end
    if not self.anyBag then
        return -- nothing of this window's bags changed (a bank-only change, a sort of the other window)
    end
    local dirtyBags, sizes = self.dirtyBags, self.sizes
    for bag, on in pairs(dirtyBags) do
        if on and (C_Container.GetContainerNumSlots(bag) or 0) ~= sizes[bag] then
            return self:Refresh()
        end
    end
    local arranged = self:Arranged()
    if not arranged and arrives(self) then
        return self:Refresh()
    end
    -- the key ring shows only its keys: a key in or out changes which of its slots are shown
    local keyring = Enum and Enum.BagIndex and Enum.BagIndex.Keyring
    if keyring ~= nil and arranged and dirtyBags[keyring] then
        return self:Refresh()
    end
    local needle = self.needle
    local slots, offsets = self.slots, self.offsets
    local regroup, refilled = false, false
    for bag, on in pairs(dirtyBags) do
        if on then
            dirtyBags[bag] = false
            local byBag = self.pool[bag]
            local base = offsets[bag]
            for slot = 1, byBag and sizes[bag] or 0 do
                local button = byBag[slot]
                if button and button:IsShown() then
                    soft("bags.button", Buttons.Update, button)
                    Buttons.Dim(button, needle ~= nil and not Buttons.Matches(button, needle))
                end
                -- a slot whose item changed: its record again (same table), and whether its group changed
                local rec = base and slots and slots[base + slot]
                if rec and Data.Stale(rec) then
                    local before = Data.Category(rec)
                    Data.Refill(rec)
                    refilled = true
                    if Data.Category(rec) ~= before then
                        regroup = true
                    end
                end
            end
        end
    end
    self.anyBag = false
    if refilled and not arranged then
        -- only removed items come here: their holes stay until the window is arranged again
        self.untidy = true
    end
    if regroup then
        self:Recount()
        if Bags.Bar.Changed(self) then
            -- other groups hold items now: the bar needs other chips (out of combat; nothing else moves)
            if C.inCombat() and not Window.combatLayout then
                self.waiting = true
                E.AfterCombat(self.keyLayout, self.refresh)
            else
                self:Layout()
            end
        end
    end
    Bags.Bar.Free(self)
end

-- ITEM_LOCK_CHANGED for one slot: that button only.
function Proto:UpdateSlot(bag, slot)
    if slot == nil or not self:IsShown() then
        return
    end
    local byBag = self.pool[bag]
    local button = byBag and byBag[slot]
    if button and button:IsShown() then
        soft("bags.button", Buttons.Update, button)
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
-- The view is saved for this window.
function Proto:SetView(view)
    if not Window.VIEWS[view] then
        return false
    end
    if view ~= self.view then
        self.view = view
        DB.Set("modules.bags.view." .. self.kind, view)
        self:Refresh()
    end
    return true
end

-- key: a group key of Data.ORDER or nil (no filter). In combat the new order follows after the fight. Not saved.
function Proto:SetFilter(key)
    if key ~= self.filter then
        self.filter = key
        self:Refresh()
    end
end

-- A filter chip: its group on, or off when it is on already.
function Proto:ToggleFilter(key)
    self:SetFilter(self.filter ~= key and key or nil)
end

-- The client's own sorting of the bags (or the bank); out of combat only. Returns whether it was asked for. The bank: the
-- sort of Blizzard's bank button (C_Container.SortBank with the character bank, Forever's BankAutoSortButtonMixin), else the
-- older SortBankBags.
function Proto:Sort()
    if C.inCombat() then
        return false
    end
    if self.kind == "bank" then
        local character = _G.Enum and _G.Enum.BankType and _G.Enum.BankType.Character
        if type(C_Container.SortBank) == "function" and character ~= nil then
            C_Container.SortBank(character)
            return true
        end
    end
    local fn = C_Container[self.kind == "bank" and "SortBankBags" or "SortBags"]
    if type(fn) ~= "function" then
        return false
    end
    fn()
    return true
end

-- Dims the items whose name does not contain text (case-insensitive, umlauts included); also in combat, nothing moves.
function Proto:SetSearch(text)
    text = type(text) == "string" and text or ""
    self.search = text
    self.needle = text ~= "" and Buttons.Fold(text) or nil
    self:ApplySearch()
end

-- A setting of the page changed (columns, slot size, item level, "new" mark): the extras at once, in combat as well; the
-- arrangement now or after the fight. A hidden window lays out when it opens.
function Proto:ApplySettings()
    Buttons.ReadSettings()
    if self:IsShown() then
        self:Refresh()
    else
        self.dirty = true
    end
end

-- The profile changed: the saved view of this window.
function Proto:LoadView()
    local view = Window.SavedView(self.kind)
    if view ~= self.view then
        self.view = view
        if self:IsShown() then
            self:Refresh()
        else
            self.dirty = true
        end
    end
end

-- The window closed: with newClear "close" every item counts as seen (as Blizzard's bag window does); the next opening reads the slots again.
function Proto:Seen()
    -- the items that stayed in "new" while the window was open go to their groups at the next opening
    local slots = self.slots
    if slots and #slots > 0 then
        local ids = {}
        for i = 1, #slots do
            ids[slots[i].bag] = true
            if slots[i].isNew then
                self.dirty = true
            end
        end
        local list = {}
        for bag in pairs(ids) do
            list[#list + 1] = bag
        end
        Data.ForgetNew(list)
    end
    -- "hover": the mark stays in the game's flags until the mouse-over takes it (Blizzard's own windows are silenced)
    if DB.Get("modules.bags.newClear") ~= "close" then
        return
    end
    local slots = self.slots
    local new = _G.C_NewItems
    if not (slots and new and new.RemoveNewItem and new.IsNewItem) then
        return
    end
    for i = 1, #slots do
        local rec = slots[i]
        if rec.isNew then
            -- the record may be older than the mouse-over that took the flag
            if new.IsNewItem(rec.bag, rec.slot) == true then
                new.RemoveNewItem(rec.bag, rec.slot)
            end
            self.dirty = true
        end
    end
end

-- The bags window opened or closed (by the player or Blizzard's flow, never with the layout): the client's bag sound and the
-- open look of the bag bar (Skins/BagBar.lua), which Blizzard's silenced windows no longer give. The bank is Blizzard's flow.
function Proto:Announce(open)
    if self.kind ~= "bags" then
        return
    end
    local kits, play = _G.SOUNDKIT, _G.PlaySound
    local kit = type(kits) == "table" and kits[open and "IG_BACKPACK_OPEN" or "IG_BACKPACK_CLOSE"] or nil
    if kit ~= nil and type(play) == "function" then
        C.guard("bags.sound", play, kit)
    end
    local skins = ns.Skins
    if skins and skins.BagsWindowShown then
        C.guard("bags.bagbar", skins.BagsWindowShown, open)
    end
end

-- Opening arranges a window that changed while hidden or still shows holes (untidy).
function Proto:Open()
    if self:IsShown() then
        return
    end
    self.frame:Show()
    if self.dirty or self.untidy then
        self:Refresh()
    else
        self:UpdateItems()
    end
    Bags.Bar.Money(self)
    Bags.Bar.Paint(self)
    self:Announce(true)
end

function Proto:Close()
    self.frame:Hide()
end
