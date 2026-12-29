local ADDON, ns = ...

local C, D, L = ns.C, ns.D, ns.L

-- Modules/Bags: the bag slots of the bank. On Forever every bank tab after the first is a socket for a bag: the tab has slots
-- once a bag sits in its socket. A row at the foot of the bank window (Window.lua asks win.Foot for its height): one button per
-- socket (the bag in it, an empty socket, or a lock for a socket not bought yet), then the price of the next socket and "Kaufen".
-- As the client's own bank does it (Blizzard_UIPanels_Game Camelot/BankFrame.lua):
-- - the sockets are the slots 2..max of the container Enum.BagIndex.Characterbanktab; a click or a drag takes the bag out, puts
--   the bag on the cursor in or swaps the two (C_Container.PickupContainerItem);
-- - buying stays the client's: the button is made from BankPanelPurchaseButtonScriptTemplate, whose own OnClick opens the
--   client's question (CONFIRM_BUY_BANK_TAB; its "Yes" calls C_Bank.PurchaseBankTab). No OnClick is set on it here.
-- Without the bank tab API there is no row, without the template no buying part ("Blizzard-Bank" stays the way to both).
ns.Bags = ns.Bags or {}
local Bags = ns.Bags
local Window = Bags.Window
local Controls = ns.Controls

local Sockets = {}
Bags.Sockets = Sockets

Sockets.SIZE = 26  -- a socket
Sockets.GAP = 4
Sockets.TOP = 8    -- between the slots of the bank and the row
Sockets.BUY_W = 80 -- "Kaufen"
Sockets.FIRST = 2  -- the first tab is the bank itself, it has no socket

local EMPTY = "Interface\\PaperDoll\\UI-PaperDoll-Slot-Bag"
local CROP = 0.08

local ceil = math.ceil

local function bankType()
    local e = _G.Enum
    return e and e.BankType and e.BankType.Character
end

local function socketBag()
    local e = _G.Enum
    return e and e.BagIndex and e.BagIndex.Characterbanktab
end

-- A plain answer of C_Bank, nil without the function, on an error or for a secret value.
local function ask(name, ...)
    local bank = _G.C_Bank
    local fn = bank and bank[name]
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, ...)
    if not ok then
        return nil
    end
    return C.plain(value)
end

-- The number of bank tabs there can be and the number bought; nil on a client without bag sockets in the bank.
function Sockets.Read()
    local kind = bankType()
    if kind == nil or socketBag() == nil then
        return nil
    end
    local top, bought = ask("FetchMaxNumBankTabs", kind), ask("FetchNumPurchasedBankTabs", kind)
    if type(top) ~= "number" or type(bought) ~= "number" or top < Sockets.FIRST then
        return nil
    end
    return top, bought
end

local function readIcon(bag, socket)
    local location = _G.ItemLocation:CreateFromBagAndSlot(bag, socket)
    if _G.C_Item.DoesItemExist(location) then
        return _G.C_Item.GetItemIcon(location)
    end
    return nil
end

-- The icon of the bag in a socket, nil for an empty socket.
local function bagIcon(bag, socket)
    local make, item = _G.ItemLocation, _G.C_Item
    if not (make and make.CreateFromBagAndSlot and item and item.DoesItemExist and item.GetItemIcon) then
        return nil
    end
    local ok, icon = pcall(readIcon, bag, socket)
    return ok and C.plain(icon) or nil
end

-- A click or a drag on a bought socket: the bag out, the bag of the cursor in, or both.
local function pickup(self)
    local bag = socketBag()
    local api = _G.C_Container
    if not self.bought or bag == nil or not (api and api.PickupContainerItem) then
        return
    end
    C.guard("bags.sockets.pickup", api.PickupContainerItem, bag, self.socket)
end

local function enter(self)
    Controls.StyleField(self, "hover")
    local tip = _G.GameTooltip
    if type(tip) ~= "table" or type(tip.SetOwner) ~= "function" then
        return
    end
    tip:SetOwner(self, "ANCHOR_RIGHT")
    local item = false
    if self.bought and self.filled and type(tip.SetBagItem) == "function" then
        local ok, has = pcall(tip.SetBagItem, tip, socketBag(), self.socket)
        item = ok and C.plain(has) and true or false
    end
    if not item then
        if self.bought then
            tip:SetText(_G.BANK_BAG or L("Taschenplatz", "Bag slot"))
        else
            tip:SetText(_G.BANK_BAG_PURCHASE or L("Taschenplatz kaufen", "Buy a bag slot"))
        end
    end
    tip:Show()
end

local function leave(self)
    Controls.StyleField(self, nil)
    local tip = _G.GameTooltip
    if type(tip) == "table" and type(tip.Hide) == "function" then
        tip:Hide()
    end
end

local function newSocket(s, i)
    local b = CreateFrame("Button", nil, s.foot)
    b:SetSize(Sockets.SIZE, Sockets.SIZE)
    Controls.Field(b)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", b, "TOPLEFT", 2, -2)
    b.icon:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -2, 2)
    b.lock = b:CreateTexture(nil, "OVERLAY")
    D.setIcon(b.lock, "lock")
    b.lock:SetSize(14, 14)
    b.lock:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.socket = i + Sockets.FIRST - 1
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnClick", pickup)
    b:SetScript("OnDragStart", pickup)
    b:SetScript("OnReceiveDrag", pickup)
    b:SetScript("OnEnter", enter)
    b:SetScript("OnLeave", leave)
    s.buttons[i] = b
    return b
end

-- The button that buys the next socket: the client's own click, our look. nil without the template.
local function buildBuy(s)
    local kind = bankType()
    if kind == nil then
        return nil
    end
    local ok, b = pcall(CreateFrame, "Button", nil, s.foot, "BankPanelPurchaseButtonScriptTemplate")
    if not ok or type(b) ~= "table" then
        return nil
    end
    if not b:GetScript("OnClick") then -- not the client's template: a button without its click buys nothing
        b:Hide()
        return nil
    end
    b:SetAttribute("overrideBankType", kind)
    b:SetSize(Sockets.BUY_W, Bags.Bar.ROW)
    Controls.Field(b)
    b.text = D.text(b, "strong", "body")
    b.text:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.text:SetText(L("Kaufen", "Buy"))
    b:SetScript("OnEnter", function(self)
        Controls.StyleField(self, "hover")
    end)
    b:SetScript("OnLeave", function(self)
        Controls.StyleField(self, nil)
    end)
    b:Hide()
    return b
end

local function paint(win)
    local s = win.sockets
    s.label:SetTextColor(D.color("muted"))
    if s.buy then
        s.buy.text:SetTextColor(D.color("text"))
    end
    for i = 1, #s.buttons do
        s.buttons[i].lock:SetVertexColor(D.color("muted"))
    end
    s.cost:SetTextColor(D.color(s.short and "danger" or "text"))
end

-- The row on the bank window (out of combat, with the window).
function Sockets.Build(win)
    local frame = win.frame
    local foot = CreateFrame("Frame", nil, frame)
    foot:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", Window.PAD, Window.PAD)
    foot:SetSize(1, Sockets.SIZE)
    foot:Hide()
    local s = { foot = foot, buttons = {}, count = 0, canBuy = false, short = false }
    s.label = D.text(foot, "body", "small")
    s.label:SetPoint("LEFT", foot, "TOPLEFT", 0, -Sockets.SIZE / 2)
    s.label:SetText(L("Taschenplätze", "Bag slots"))
    s.cost = D.text(foot, "body", "body")
    s.cost:Hide()
    s.buy = buildBuy(s)
    win.sockets = s
    win.Foot = function(self, width)
        Sockets.Update(self)
        return Sockets.Arrange(self, width)
    end
    D.register(foot, function()
        paint(win)
    end)
    paint(win)
end

-- Reads the sockets and the price of the next one.
function Sockets.Update(win)
    local s = win.sockets
    if not s then
        return
    end
    local top, bought = Sockets.Read()
    local count = top and top - Sockets.FIRST + 1 or 0
    local bag = socketBag()
    s.count = count
    for i = 1, count do
        local b = s.buttons[i] or newSocket(s, i)
        local own = b.socket <= bought
        local icon = own and bagIcon(bag, b.socket) or nil
        b.bought, b.filled = own, icon ~= nil
        b.icon:SetTexture(icon or EMPTY)
        if icon then
            b.icon:SetTexCoord(CROP, 1 - CROP, CROP, 1 - CROP)
        else
            b.icon:SetTexCoord(0, 1, 0, 1)
        end
        b.icon:SetDesaturated(not own)
        b.icon:SetAlpha(own and (icon and 1 or 0.6) or 0.25)
        b.lock:SetShown(not own)
        b.lock:SetVertexColor(D.color("muted"))
    end
    local kind = bankType()
    local nextTab = top and bought < top and s.buy and ask("FetchNextPurchasableBankTabData", kind) or nil
    local cost = type(nextTab) == "table" and C.plain(nextTab.tabCost) or nil
    s.canBuy = type(cost) == "number"
    s.short = s.canBuy and C.plain(nextTab.canAfford) == false
    if s.canBuy then
        s.cost:SetText(Bags.Bar.Coins(cost))
        s.cost:SetTextColor(D.color(s.short and "danger" or "text"))
    end
end

-- Places the row for a content width; returns the height it takes under the slots (0 without sockets).
function Sockets.Arrange(win, width)
    local s = win.sockets
    if not s then
        return 0
    end
    if s.count == 0 then
        s.foot:Hide()
        return 0
    end
    local size, step = Sockets.SIZE, Sockets.SIZE + Sockets.GAP
    local x, line = ceil(s.label:GetStringWidth() or 0) + 8, 0
    for i = 1, #s.buttons do
        local b = s.buttons[i]
        if i <= s.count then
            if x + size > width and x > 0 then
                x, line = 0, line + 1
            end
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", s.foot, "TOPLEFT", x, -line * step)
            b:Show()
            x = x + step
        else
            b:Hide()
        end
    end
    if s.canBuy then
        local need = Sockets.BUY_W + 8 + ceil(s.cost:GetStringWidth() or 0)
        if x + 8 + need > width then
            line = line + 1
        end
        s.buy:ClearAllPoints()
        s.buy:SetPoint("RIGHT", s.foot, "TOPRIGHT", 0, -(line * step + size / 2))
        s.cost:ClearAllPoints()
        s.cost:SetPoint("RIGHT", s.buy, "LEFT", -8, 0)
    end
    if s.buy then
        s.buy:SetShown(s.canBuy)
    end
    s.cost:SetShown(s.canBuy)
    local height = (line + 1) * size + line * Sockets.GAP
    s.foot:SetSize(width, height)
    s.foot:Show()
    return Sockets.TOP + height
end
