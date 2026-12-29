local ADDON, ns = ...

local C, E, D, L = ns.C, ns.E, ns.D, ns.L

-- Modules/Bags: the bank window. The same window as the bags (Window.lua, kind "bank": head, bar, views, search, sort) over the
-- bank tabs (Data.BankBags), made at the first bank visit out of combat and shown on BANKFRAME_OPENED, left of the bag window.
-- A visit in combat shows Blizzard's bank (nothing is built or changed then).
--
-- Blizzard's bank window stays Blizzard's. Its own OnShow and OnHide (Blizzard_UIPanels_Game Mainline/BankFrameTemplates.lua,
-- BankFrameBaseMixin) set the bank type that every right click on an item passes to UseContainerItem (ContainerFrame.lua,
-- ContainerFrameItemButton_OnClick reads BankFrame:GetActiveBankType()), open the bags with the bank and end the visit when the
-- window is hidden (ESC, its close button, walking away). Those scripts must run as Blizzard's code: run from addon code they
-- would write the bank type tainted, and every later use of a potion from any bag would be blocked (the trap BetterBags documents
-- in bags/bank.lua and core/init.lua). So nothing here touches its panel, calls Show or Hide on it or sets a script on it:
-- - ns.Blizz.Silence (a hidden parent) is not used: under a hidden parent its OnShow would never run, and showing it again
--   through the "Blizzard-Bank" button would run that OnShow from addon code.
-- - Instead the window is put once under a visible frame of ours (the holder, a child of UIParent with the same scale), out of
--   combat and only while it is hidden (when the module starts, else after a visit), so no script of Blizzard's runs on that
--   move. Uncovered, the holder is the whole screen at full alpha: Blizzard's bank looks and works as before (a visit in combat,
--   "Blizzard-Bank", between visits). While the ZENIAL window shows the bank the holder is transparent and clips its children to
--   a rect outside the screen. Only the holder changes, so this works in combat too.
-- The close X ends the visit with C_Bank.CloseBankFrame from the click itself (never from a hide); ESC reaches Blizzard's bank
-- through its own panel (CloseWindows), whose OnHide ends the visit; BANKFRAME_CLOSED closes the ZENIAL window.
-- While the bank is closed the bank events return at once.
ns.Bags = ns.Bags or {}
local Bags = ns.Bags
local Window = Bags.Window
local Controls = ns.Controls

local Bank = {}
Bags.Bank = Bank

Bank.GAP = Window.EDGE.gap -- between the bank window and the bag window (its default place)
Bank.BUTTON_W = 110  -- "Blizzard-Bank"

local win            -- the bank window (Bags.bank)
local holder         -- the visible frame Blizzard's bank window sits in
local adopted = false
local atBank = false
local blizzardShown = false -- Blizzard's bank window visible during this visit (button or combat)

-- The holder: transparent and clipped to a 1x1 rect beyond the bottom right corner (covered), or the whole screen.
local function cover(on)
    if not holder then
        return
    end
    if on then
        holder:SetAlpha(0)
        holder:ClearAllPoints()
        holder:SetPoint("TOPLEFT", UIParent, "BOTTOMRIGHT", 0, 0)
        holder:SetSize(1, 1)
        holder:SetClipsChildren(true)
    else
        holder:SetClipsChildren(false)
        holder:ClearAllPoints()
        holder:SetAllPoints(UIParent)
        holder:SetAlpha(1)
    end
end

-- Blizzard's bank window into the holder, once, out of combat and only while it is hidden (no OnShow or OnHide can follow).
local function adopt()
    if adopted then
        return true
    end
    local frame = _G.BankFrame
    if type(frame) ~= "table" or type(frame.SetParent) ~= "function" or C.inCombat() then
        return false
    end
    if type(frame.IsShown) == "function" and frame:IsShown() then
        return false
    end
    if not holder then
        holder = CreateFrame("Frame", "ZenialUIBankHolder", UIParent)
        cover(false)
    end
    C.guard("bags.bank.adopt", frame.SetParent, frame, holder)
    adopted = frame:GetParent() == holder
    return adopted
end

local function paint()
    local button = win and win.blizzard
    if not button then
        return
    end
    button.enabled = atBank and adopted
    Controls.Button.Paint(button)
end

-- "Blizzard-Bank": Blizzard's window as it is, pressed again the ZENIAL view. (The bag sockets and buying one are in the
-- ZENIAL window too: Sockets.lua.)
local function toggleBlizzard()
    if not (atBank and adopted) then
        return
    end
    blizzardShown = not blizzardShown
    cover(not blizzardShown)
    paint()
end

-- The close X: the window closes and the visit ends, from the click (as Blizzard's own close button ends it).
local function closeClicked()
    win:Close()
    if not atBank then
        return
    end
    local api = _G.C_Bank
    local close = api and api.CloseBankFrame or _G.CloseBankFrame
    local ok, err = false, "no close function"
    if type(close) == "function" then
        ok, err = pcall(close)
    end
    if not ok then
        -- the visit goes on: Blizzard's bank must not stay invisible behind a closed ZENIAL window
        C.LogFailure("bags.bank.close", err)
        blizzardShown = true
        cover(false)
        paint()
    end
end

local function blizzardButton(w)
    local host = {}
    Controls.Button.Build(host, w.frame, function()
        return { label = L("Blizzard-Bank", "Blizzard bank"), primary = blizzardShown, run = toggleBlizzard }
    end)
    host.input:SetSize(Bank.BUTTON_W, Bags.Bar.ROW)
    host.input:SetPoint("RIGHT", w.sort.input, "LEFT", -6, 0)
    w.freeText:ClearAllPoints()
    w.freeText:SetPoint("RIGHT", host.input, "LEFT", -10, 0)
    D.register(host.input, function()
        Controls.Button.Paint(host)
    end)
    w.blizzard = host
end

-- The window (out of combat; its place is the layout item "bank", by default left of the bag window), its own close and the "Blizzard-Bank" button.
local function build()
    win = Window.New("bank")
    Bags.bank = win
    win.close:SetScript("OnClick", closeClicked)
    blizzardButton(win)
    Bags.Sockets.Build(win)
end

-- Events ------------------------------------------------------------------------------------------------------------------

local function opened()
    atBank = true
    blizzardShown = false
    if C.inCombat() then
        -- Blizzard's bank as it is; the ZENIAL window is made and shown out of combat only
        blizzardShown = true
        cover(false)
        paint()
        return
    end
    if not adopt() then
        -- Blizzard's window was shown before it could be taken (the module started during a visit, its addon loaded late, a visit
        -- ended in combat): this visit is Blizzard's, the window is taken after it
        blizzardShown = true
        cover(false)
        paint()
        return
    end
    if not win then
        build()
    end
    win.dirty = true -- the bank is read again at every visit
    win:Open()
    if win:IsShown() then
        cover(true)
    end
    paint()
end

-- The module started during a visit: Blizzard's window is taken once it is hidden.
local function adoptLater()
    if not atBank then
        adopt()
    end
end

local function closed()
    atBank = false
    blizzardShown = false
    if win then
        win:Close()
    end
    -- between visits Blizzard's window is not covered: if the next visit fails on our side, Blizzard's bank still shows
    cover(false)
    paint()
    if not adopted then
        E.NextFrame("zui_bags_bank_adopt", adoptLater)
    end
end

local function shown()
    return win ~= nil and atBank and win:IsShown()
end

local function bagChanged(_, bag)
    if shown() then
        win:MarkBag(C.plain(bag))
    end
end

-- A bag put into or taken out of a bank tab, a tab bought: a full refresh (the pool grows after the fight in combat).
local function containersChanged()
    if shown() then
        win:MarkDirty(true)
    end
end

local function lockChanged(_, bag, slot)
    if shown() then
        win:UpdateSlot(C.plain(bag), C.plain(slot))
    end
end

local function cooldowns()
    if shown() then
        E.NextFrame("zui_bags_cooldowns_bank", win.updateCooldowns)
    end
end

local function money()
    if shown() then
        Bags.Bar.Money(win)
        Bags.Sockets.Update(win) -- the price turns red without the money for it
    end
end

local function combat()
    if shown() then
        Bags.Bar.Paint(win)
    end
end

-- Item data that arrived for a slot of the bank (Module.lua asks Data whether it was waited for).
function Bank.ItemLoaded()
    if shown() then
        win:MarkDirty(true)
    end
end

-- "none" (not made yet), "closed", "zenial" or "blizzard": which bank window the player sees (probe).
function Bank.State()
    if atBank and blizzardShown and not win then
        return "blizzard"
    end
    if not win then
        return "none"
    end
    if not atBank then
        return "closed"
    end
    if blizzardShown or not win:IsShown() then
        return "blizzard"
    end
    return "zenial"
end

-- Whether Blizzard's bank window sits in the holder.
function Bank.Adopted()
    return adopted
end

-- Called from the module's OnEnable (out of combat): Blizzard's bank window into the (uncovered) holder; the bank window itself
-- is made at the first visit.
function Bank.Enable(m)
    adopt()
    Window.RegisterBank()
    m:On("BANKFRAME_OPENED", opened)
    m:On("BANKFRAME_CLOSED", closed)
    m:On("BAG_UPDATE", bagChanged)
    m:On("BAG_CONTAINER_UPDATE", containersChanged)
    m:On("PLAYERBANKSLOTS_CHANGED", containersChanged)
    m:On("BANK_TABS_CHANGED", containersChanged)
    m:On("ITEM_LOCK_CHANGED", lockChanged)
    m:On("BAG_UPDATE_COOLDOWN", cooldowns)
    m:On("PLAYER_MONEY", money)
    m:On("PLAYER_REGEN_DISABLED", combat)
    m:On("PLAYER_REGEN_ENABLED", combat)
end
