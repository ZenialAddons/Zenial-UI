local ADDON, ns = ...

local C, D, DB = ns.C, ns.D, ns.DB

-- Modules/Bags: the item buttons. Every button is Blizzard's ContainerFrameItemButtonTemplate and keeps one bag and one slot
-- for its whole life: SetBagID (Blizzard's own setter, which goes through the attribute "bagid" so the bag id does not taint
-- the use of an item) and SetID, both once, out of combat. Use, drag, split, tooltip and the "new" glow run through the
-- template's own scripts; this file sets no script, writes no field on a button and hooks exactly one thing: the OnEnter of
-- the template (a post-hook, made once per button out of combat, one shared function), which takes the "new" glow off the item
-- under the mouse. The "new" glow is the template's own (NewItemTexture with the quality atlas and its flash), as in the
-- client's bag window. Its own state (which button belongs to which slot) lives in the window's tables; the extras of a button
-- (item level text, "new" mark, the two dimmings) live in the side table `state`, keyed by the button, never on the button.
-- The extras are drawn on a plain child frame of the button (made out of combat with the button).
-- In combat a button only gets texture, count, quality border, the locked grey, its cooldown, an alpha and the text and alpha
-- of its extras; no button is created, moved, re-parented, shown or hidden then.
ns.Bags = ns.Bags or {}
local Bags = ns.Bags
local Buttons = {}
ns.Bags.Buttons = Buttons

local C_Container = _G.C_Container
local C_Item = _G.C_Item
local C_NewItems = _G.C_NewItems
local plain = C.plain
local find, lower = string.find, string.lower
local max, min, floor = math.max, math.min, math.floor

Buttons.SIZE = 37      -- the template's own size (the default of the slot size)
Buttons.DIM = 0.3      -- alpha of a button the search does not match
Buttons.JUNK = 0.6     -- alpha of an item of poor quality (the stronger dimming of search and junk wins)
Buttons.FLAG = 0.45    -- alpha of the mark other ZENIAL addons set on an item (ZenialUI.RegisterItemMark)
Buttons.TEMPLATE = "ContainerFrameItemButtonTemplate"
Buttons.PREFIX = "ZenialUIBagsItem"
Buttons.showLevel = true
Buttons.markNew = true

local made = 0
local state = {}       -- button -> { ilvl = text, flag = texture, glow = bool, dim, junk, isNew, flagged }
Buttons.state = state

-- Marks of other addons (ZENIAL Utility marks quest items no quest needs any more): id -> fn(bag, slot, itemID) -> true when
-- the item is marked. A failing function counts as "not marked".
local marks = {}
Buttons.marks = marks

local function flagged(bag, slot, itemID)
    if itemID == nil then
        return false
    end
    for _, fn in pairs(marks) do
        local ok, on = pcall(fn, bag, slot, itemID)
        if ok and on == true then
            return true
        end
    end
    return false
end

-- The size of an item button from the settings (out of combat only: Acquire and the layout).
function Buttons.Size()
    local limits = Bags.SLOT or { min = 30, max = 48 }
    local size = tonumber(DB.Get("modules.bags.slotSize")) or Buttons.SIZE
    return max(limits.min, min(limits.max, floor(size + 0.5)))
end

-- The two switches of the extras are read once per change, never in the update itself.
function Buttons.ReadSettings()
    Buttons.showLevel = DB.Get("modules.bags.showItemLevel") ~= false
    Buttons.markNew = DB.Get("modules.bags.markNew") ~= false
end

-- The template's own "new" glow: the glow of the item's quality and its flash, as the client's bag window shows it (on) or
-- hides it (off). Textures and animations only (combat-safe). The animation level "Aus" (ns.Perf.k.animLevel 0) keeps the glow
-- still: the glow shows the new item, the flash is motion only (issue #62, as #52 for the combat texts).
local function moving()
    local k = ns.Perf and ns.Perf.k
    return not k or k.animLevel == nil or k.animLevel > 0
end

local function newGlow(button, on, quality)
    local tex = button.NewItemTexture
    if not tex then
        return
    end
    local flash, glow = button.flashAnim, button.newitemglowAnim
    if on then
        local atlases = _G.NEW_ITEM_ATLAS_BY_QUALITY
        tex:SetAtlas(type(atlases) == "table" and quality ~= nil and atlases[quality] or "bags-glow-white")
        tex:Show()
        if flash and glow and not moving() then
            flash:Stop()
            glow:Stop()
        elseif flash and glow and not flash:IsPlaying() and not glow:IsPlaying() then
            flash:Play()
            glow:Play()
        end
    else
        tex:Hide()
        if flash then
            flash:Stop()
        end
        if glow then
            glow:Stop()
        end
    end
    if button.BattlepayItemTexture then
        button.BattlepayItemTexture:Hide()
    end
end

-- Where the mouse stood when the window last arranged its buttons: an OnEnter the client fires only because a button slid
-- under the resting mouse is no mouse-over (Buttons.Settled, called at the end of a layout).
local settledX, settledY

function Buttons.Settled()
    local get = _G.GetCursorPosition
    if type(get) == "function" then
        settledX, settledY = get()
    else
        settledX, settledY = nil, nil
    end
end

local function resting()
    local get = _G.GetCursorPosition
    if settledX == nil or type(get) ~= "function" then
        return false
    end
    local x, y = get()
    return x == settledX and y == settledY
end

-- Post-hook of the template's OnEnter: the item under the mouse is seen. It loses its glow at once; the window's "Neu" group
-- keeps it until the bags open the next time.
local function entered(self)
    local s = state[self]
    if s and s.isNew and not resting() then
        s.isNew, s.glow = false, false
        newGlow(self, false)
        if C_NewItems and C_NewItems.RemoveNewItem then
            C_NewItems.RemoveNewItem(self:GetBagID(), self:GetID())
        end
    end
end

-- The plain frame over a button with the item level text and the mark of other addons (out of combat, with the button).
local function extras(button)
    local overlay, ilvl = D.itemLevel(button)
    -- the mark of another addon: a red fill over the icon, under the item level and the "new" mark
    local flag = overlay:CreateTexture(nil, "ARTWORK")
    flag:SetAllPoints(overlay)
    flag:SetColorTexture(D.color("danger"))
    flag:SetAlpha(0)
    D.register(overlay, function()
        flag:SetColorTexture(D.color("danger"))
    end)
    state[button] = { ilvl = ilvl, flag = flag, glow = false, dim = false, junk = false, isNew = false, flagged = false }
    button:HookScript("OnEnter", entered)
end

-- The button of a slot in a window's pool; made out of combat when it is missing, nil in combat in that case (the pool grows
-- after the fight). A new button is hidden until the layout places it.
function Buttons.Acquire(win, bag, slot)
    local byBag = win.pool[bag]
    local button = byBag and byBag[slot]
    if button or C.inCombat() then
        return button
    end
    if not byBag then
        byBag = {}
        win.pool[bag] = byBag
    end
    made = made + 1
    -- a name: the template names some of its regions after the button ($parent...)
    button = CreateFrame("ItemButton", Buttons.PREFIX .. made, win.content, Buttons.TEMPLATE)
    button:SetBagID(bag)
    button:SetID(slot)
    local size = Buttons.Size()
    button:SetSize(size, size)
    button:Hide()
    extras(button)
    byBag[slot] = button
    win.buttons[#win.buttons + 1] = button
    return button
end

local function paintAlpha(button, s)
    local alpha = s.dim and Buttons.DIM or 1
    if s.junk and Buttons.JUNK < alpha then
        alpha = Buttons.JUNK
    end
    button:SetAlpha(alpha)
end

-- The extras of one slot: item level text, "new" mark, junk dimming. Text and alpha only (combat-safe).
function Buttons.Extras(button, bag, slot, itemID, link, quality)
    local s = state[button]
    if not s then
        return
    end
    local level = Buttons.showLevel and C.ItemLevelOf(itemID, link) or nil
    s.ilvl:SetText(level and tostring(level) or "")
    s.isNew = itemID ~= nil and C_NewItems ~= nil and C_NewItems.IsNewItem ~= nil and C_NewItems.IsNewItem(bag, slot) == true
    s.glow = s.isNew and Buttons.markNew
    newGlow(button, s.glow, quality)
    s.flagged = flagged(bag, slot, itemID)
    s.flag:SetAlpha(s.flagged and Buttons.FLAG or 0)
    local poor = _G.Enum and _G.Enum.ItemQuality and _G.Enum.ItemQuality.Poor
    s.junk = itemID ~= nil and poor ~= nil and quality == poor
    paintAlpha(button, s)
end

-- What the client's own bag window does for one slot (ContainerFrameMixin:UpdateItems), limited to what the window shows:
-- texture, quality border, count, locked grey, cooldown, plus the extras. Combat-safe: visual calls only, no table of its own.
function Buttons.Update(button)
    local bag, slot = button:GetBagID(), button:GetID()
    local info = C_Container.GetContainerItemInfo(bag, slot)
    local texture, count, locked, quality, link, bound, readable, itemID
    if info then
        texture = plain(info.iconFileID)
        count = plain(info.stackCount)
        locked = plain(info.isLocked)
        quality = plain(info.quality)
        link = plain(info.hyperlink)
        bound = plain(info.isBound)
        readable = plain(info.isReadable)
        itemID = plain(info.itemID)
    end
    local clear = _G.ClearItemButtonOverlay
    if clear then
        clear(button)
    end
    button:SetHasItem(texture)
    if button.SetItemButtonTexture then
        button:SetItemButtonTexture(texture)
    else
        _G.SetItemButtonTexture(button, texture)
    end
    _G.SetItemButtonQuality(button, quality, link, false, bound)
    _G.SetItemButtonCount(button, count)
    _G.SetItemButtonDesaturated(button, locked)
    Buttons.Extras(button, bag, slot, itemID, link, quality)
    -- the template's cheap updates, where this client has them: context match (grey-out for an open trade window and so
    -- on), readable (the cursor over a letter), the tooltip of the hovered slot follows its new contents
    if button.UpdateItemContextMatching then
        button:UpdateItemContextMatching()
    end
    button:UpdateCooldown(texture)
    if button.SetReadable then
        button:SetReadable(readable)
    end
    local tip = _G.GameTooltip
    if button.CheckUpdateTooltip and tip and tip.GetOwner then
        button:CheckUpdateTooltip(tip:GetOwner())
    end
end

-- The marks of other addons changed: the shown windows draw their buttons again (a hidden window does it when it opens).
function Buttons.RefreshMarks()
    local wins = { Bags.win, Bags.bank }
    for i = 1, 2 do
        local win = wins[i]
        if win and win:IsShown() then
            win:UpdateItems()
        end
    end
end

-- Public: other ZENIAL addons mark items in the bag and bank windows. fn(bag, slot, itemID) returns true for a marked item; nil
-- removes the mark of that id.
local api = _G.ZenialUI
if type(api) == "table" then
    function api.RegisterItemMark(id, fn)
        if type(id) ~= "string" or (fn ~= nil and type(fn) ~= "function") then
            return false
        end
        marks[id] = fn
        Buttons.RefreshMarks()
        return true
    end

    function api.RefreshItemMarks()
        Buttons.RefreshMarks()
    end
end

-- Only the cooldown (BAG_UPDATE_COOLDOWN).
function Buttons.Cooldown(button)
    button:UpdateCooldown(button:HasItem())
end

-- Lower case without umlauts (ns.Names.Fold, also used by the settings search), so "öl" finds "Ölfläschchen".
function Buttons.Fold(text)
    if ns.Names and ns.Names.Fold then
        return ns.Names.Fold(text)
    end
    return string.lower(text)
end

-- Whether the item of the slot has a name that contains needle (folded by Buttons.Fold, not empty). Compares the client's
-- item name only; an empty slot or an item whose name is not known yet does not match.
function Buttons.Matches(button, needle)
    local getID = C_Container.GetContainerItemID
    local id = getID and plain(getID(button:GetBagID(), button:GetID()))
    if id == nil or not (C_Item and C_Item.GetItemNameByID) then
        return false
    end
    local name = plain(C_Item.GetItemNameByID(id))
    if type(name) ~= "string" then
        return false
    end
    return find(Buttons.Fold(name), needle, 1, true) ~= nil
end

-- Dims a button the search does not match (alpha only, combat-safe); an item of poor quality stays a little dimmed, the
-- stronger of the two wins.
function Buttons.Dim(button, dim)
    local s = state[button]
    if not s then
        button:SetAlpha(dim and Buttons.DIM or 1)
        return
    end
    s.dim = dim == true
    paintAlpha(button, s)
end

