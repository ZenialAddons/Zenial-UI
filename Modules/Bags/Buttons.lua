local ADDON, ns = ...

local C = ns.C

-- Modules/Bags: the item buttons. Every button is Blizzard's ContainerFrameItemButtonTemplate and keeps one bag and one slot
-- for its whole life: SetBagID (Blizzard's own setter, which goes through the attribute "bagid" so the bag id does not taint
-- the use of an item) and SetID, both once, out of combat. Use, drag, split, tooltip and the "new" glow run through the
-- template's own scripts; this file sets no script, hooks none and writes no field on a button. Its own state (which button
-- belongs to which slot) lives in the window's tables.
-- In combat a button only gets texture, count, quality border, the locked grey, its cooldown and an alpha; no button is
-- created, moved, re-parented, shown or hidden then.
ns.Bags = ns.Bags or {}
local Buttons = {}
ns.Bags.Buttons = Buttons

local C_Container = _G.C_Container
local C_Item = _G.C_Item
local plain = C.plain
local find, lower = string.find, string.lower

Buttons.SIZE = 37      -- the template's own size
Buttons.DIM = 0.3      -- alpha of a button the search does not match
Buttons.TEMPLATE = "ContainerFrameItemButtonTemplate"
Buttons.PREFIX = "ZenialUIBagsItem"

local made = 0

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
    button:SetSize(Buttons.SIZE, Buttons.SIZE)
    button:Hide()
    byBag[slot] = button
    win.buttons[#win.buttons + 1] = button
    return button
end

-- What the client's own bag window does for one slot (ContainerFrameMixin:UpdateItems), limited to what the window shows:
-- texture, quality border, count, locked grey, cooldown. Combat-safe: visual calls only, no table of its own.
function Buttons.Update(button)
    local bag, slot = button:GetBagID(), button:GetID()
    local info = C_Container.GetContainerItemInfo(bag, slot)
    local texture, count, locked, quality, link, bound, readable
    if info then
        texture = plain(info.iconFileID)
        count = plain(info.stackCount)
        locked = plain(info.isLocked)
        quality = plain(info.quality)
        link = plain(info.hyperlink)
        bound = plain(info.isBound)
        readable = plain(info.isReadable)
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

-- Only the cooldown (BAG_UPDATE_COOLDOWN).
function Buttons.Cooldown(button)
    button:UpdateCooldown(button:HasItem())
end

-- Whether the item of the slot has a name that contains needle (lower case, not empty). Compares the client's item name
-- only; an empty slot or an item whose name is not known yet does not match.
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
    return find(lower(name), needle, 1, true) ~= nil
end

-- Dims a button the search does not match (alpha only, combat-safe).
function Buttons.Dim(button, dim)
    button:SetAlpha(dim and Buttons.DIM or 1)
end
