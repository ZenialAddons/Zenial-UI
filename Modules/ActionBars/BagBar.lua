local ADDON, ns = ...

local C, E, D, AB = ns.C, ns.E, ns.D, ns.AB

local max = math.max
local floor = math.floor
local secret = C.secret

-- The bag bar: the buttons Blizzard puts into BagsBar (Blizzard_MainMenuBarBagButtons/Camelot/MainMenuBarBagButtons.xml:
-- the backpack, CharacterBag0Slot to CharacterBag3Slot, the reagent bag and the key ring) hang below an own holder, a
-- layout item, in a row or a column. BagsBarMixin:Layout anchors them again: on VARIABLES_LOADED and on Edit Mode
-- changes it runs as BagsBar.Layout (post-hook below), but whenever the cursor picks something up or drops it
-- (CURSOR_CHANGED -> MainMenuBarBagManager:SetExpandBarAuto -> OnExpandBarChanged) it runs through the original function
-- that BagsBarMixin:OnLoad stored in EventRegistry ("MainMenuBarManager.OnExpandChanged"), which no hook on
-- BagsBar.Layout sees. So MainMenuBarBagManager.OnExpandBarChanged is hooked as well; its post-hook runs after that
-- event. Both may run in combat, where only anchors are changed (the buttons are no secure frames) and a refused call is
-- repeated after combat. Parents change out of combat only. Drawn extras live on frames of ZenialUI: the free slots of
-- each bag on its button, and above the bags (beside them in a column) one line with the ammunition and the money. No
-- field is written on a Blizzard frame; the former parent of each button is kept here. BagsBar itself is hidden by
-- alpha while the own bar is on: the dividers it parents (UpdateDividers) are anchored to the buttons and would
-- otherwise follow them to the holder.
-- BagsBar:Layout is never called from here (the grid layouts of Blizzard write state from tainted code that a later
-- bar reads in combat). So switching the own bar off takes effect after /reload: until then the buttons stay on the
-- holder and everything keeps working (the setting carries the "needs a /reload" note). When the buttons have to go
-- back at once (the gamepad interface, a failed self-check, no BagsBar), only SetParent is used: they stay where the
-- holder had put them, anchored to it, until the next layout of BagsBar anchors them again (the next pick-up of an item).
-- The setting "buttons" = "compact" keeps only the backpack, the reagent bag and the key ring: the four bag slots are
-- hidden (Hide, out of combat only, and shown again by the way back or by release; the ones the client hides itself are
-- never shown from here) and left out of the arrangement, so the holder shrinks. A slot the client shows again in the
-- meantime is hidden again after combat. No field is written on a button: what was hidden from here is kept in a table.

local KEY = "actionbars.bagbar"
local el = AB.RegisterExtra("bagbar", { w = 315, h = 61 }) -- the largest size: six buttons and the key ring, the line above

-- Blizzard's order: the backpack first (at the trailing end of the bar), the key ring last.
local NAMES = { "MainMenuBarBackpackButton", "CharacterBag0Slot", "CharacterBag1Slot", "CharacterBag2Slot",
    "CharacterBag3Slot", "CharacterReagentBag0Slot", "KeyRingButton" }
-- The container ids of the bags that carry a free-slot number (the backpack shows its own total).
local BAG_ID = { CharacterBag0Slot = 1, CharacterBag1Slot = 2, CharacterBag2Slot = 3, CharacterBag3Slot = 4,
    CharacterReagentBag0Slot = 5 }
local BAGS = { "CharacterBag0Slot", "CharacterBag1Slot", "CharacterBag2Slot", "CharacterBag3Slot",
    "CharacterReagentBag0Slot" }
-- The slots the compact build hides.
local COMPACT = { "CharacterBag0Slot", "CharacterBag1Slot", "CharacterBag2Slot", "CharacterBag3Slot" }
local COMPACT_SET = { CharacterBag0Slot = true, CharacterBag1Slot = true, CharacterBag2Slot = true, CharacterBag3Slot = true }
local DEFAULT_SIZE = 45
local LINE_H, LINE_GAP = 16, 4
local MONEY_W, AMMO_W, LINE_SPACE = 120, 44, 8
AB.BAG_LINE_TOP = LINE_H + LINE_GAP -- the room the line takes above a row (the menu block keeps it above the micro menu)
local ICON = "Interface\\MoneyFrame\\"
local GOLD, SILVER, COPPER = ICON .. "UI-GoldIcon", ICON .. "UI-SilverIcon", ICON .. "UI-CopperIcon"

local origin = {}         -- button -> the frame it hung below before
local hiddenByUs = {}    -- button -> true while the compact build hides it
local shownHooked = setmetatable({}, { __mode = "k" })
local layoutHooked, managerHooked = false, false
local noAmmoSlot = false  -- the client has no ammunition slot: asked once
local unitFrame

local function bagsBar()
    local frame = _G.BagsBar
    return type(frame) == "table" and frame or nil
end

local function setParent(button, parent)
    button:SetParent(parent)
    return true
end

local function plain(v)
    return type(v) == "number" and not secret(v)
end

-- Drawn parts ----------------------------------------------------------------------------------------------------------------

local placed -- (below, Arrangement)

local function paint(fs, text, danger)
    if fs.zuiText ~= text or fs.zuiDanger ~= danger or fs.zuiRev ~= el.colorRev then
        fs.zuiText, fs.zuiDanger, fs.zuiRev = text, danger, el.colorRev
        fs:SetTextColor(D.color(danger and "danger" or "text"))
        fs:SetText(text)
    end
end

-- Created once, out of combat: one frame above the buttons with the free-slot numbers and the line.
local function build()
    if el.ov then
        return
    end
    local holder = el.holder
    local ov = CreateFrame("Frame", nil, holder)
    ov:EnableMouse(false)
    ov:SetAllPoints(holder)
    ov:SetFrameLevel(holder:GetFrameLevel() + 10)
    el.ov, el.counts = ov, {}
    for i = 1, #BAGS do
        local button = _G[BAGS[i]]
        if type(button) == "table" then
            local fs = D.text(ov, "strong", "tiny")
            fs:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -4, 4)
            el.counts[BAGS[i]] = fs
        end
    end
    local line = CreateFrame("Frame", nil, ov)
    line:EnableMouse(false)
    line:SetHeight(LINE_H)
    el.line = line
    el.money = D.text(line, "strong", "small")
    el.money:SetPoint("RIGHT", line, "RIGHT", 0, 0)
    el.ammoIcon = line:CreateTexture(nil, "ARTWORK")
    el.ammoIcon:SetSize(14, 14)
    el.ammo = D.text(line, "strong", "small")
    el.ammoIcon:SetPoint("RIGHT", el.ammo, "LEFT", -2, 0)
end

-- Free slots per bag ---------------------------------------------------------------------------------------------------------

-- The number of free slots of a bag, and whether it is full. Nothing for a bag without a container, without the API
-- or for a button that is not shown.
local function freeSlots(name)
    local button = _G[name]
    local api = _G.C_Container
    if type(button) ~= "table" or not origin[button] or button:IsShown() ~= true or type(api) ~= "table" then
        return nil
    end
    local id = BAG_ID[name]
    local total = C.guard(KEY .. ".slots", api.GetContainerNumSlots, id)
    local free = C.guard(KEY .. ".free", api.GetContainerNumFreeSlots, id)
    if not plain(total) or not plain(free) or total <= 0 then
        return nil
    end
    return tostring(free), free <= 0
end

local function refreshCounts()
    if not el.active or not el.counts then
        return
    end
    local cfg = AB.Cfg("bagbar")
    for i = 1, #BAGS do
        local fs = el.counts[BAGS[i]]
        if fs then
            local text, full
            if cfg and cfg.freeSlots == true then
                text, full = freeSlots(BAGS[i])
            end
            paint(fs, text or "", full == true)
        end
    end
end

-- Money ----------------------------------------------------------------------------------------------------------------------

local function number(n)
    if n >= 1000 and type(_G.BreakUpLargeNumbers) == "function" then
        local text = C.guard(KEY .. ".number", _G.BreakUpLargeNumbers, n)
        if type(text) == "string" and not secret(text) then
            return text
        end
    end
    return tostring(n)
end

local function part(n, icon)
    return number(n) .. "|T" .. icon .. ":14:14:2:0|t"
end

-- Gold, silver and copper with their coins; the parts that are zero on the left are left out.
function AB.MoneyText(money)
    local gold, silver, copper = floor(money / 10000), floor(money / 100) % 100, money % 100
    local text = part(copper, COPPER)
    if gold > 0 or silver > 0 then
        text = part(silver, SILVER) .. " " .. text
    end
    if gold > 0 then
        text = part(gold, GOLD) .. " " .. text
    end
    return text
end

local function refreshMoney()
    if not el.active or not el.money then
        return
    end
    local cfg = AB.Cfg("bagbar")
    local money = type(_G.GetMoney) == "function" and C.guard(KEY .. ".money", _G.GetMoney) or nil
    if cfg and cfg.money == true and plain(money) and money >= 0 then
        paint(el.money, AB.MoneyText(money), false)
        el.money:Show()
    else
        el.money:Hide()
    end
end

-- Ammunition ---------------------------------------------------------------------------------------------------------------------

-- A quiver or an ammo pouch (bag family 1 or 2) among the equipped bags.
local function quiver()
    local api = _G.C_Container
    if type(api) ~= "table" then
        return false
    end
    for id = 1, 4 do
        local total = C.guard(KEY .. ".slots", api.GetContainerNumSlots, id)
        local _, family = C.guard(KEY .. ".free", api.GetContainerNumFreeSlots, id)
        if plain(total) and total > 0 and plain(family) and family % 4 > 0 then
            return true
        end
    end
    return false
end

-- The icon and the count of the item in the ammunition slot; nothing without the API, the slot or an item, or for a
-- count of zero without a quiver.
local function ammoInfo()
    if noAmmoSlot or type(_G.GetInventorySlotInfo) ~= "function" or type(_G.GetInventoryItemCount) ~= "function"
        or type(_G.GetInventoryItemTexture) ~= "function" then
        return nil
    end
    local slot = C.guard(KEY .. ".ammo.slot", _G.GetInventorySlotInfo, "AmmoSlot")
    if not plain(slot) then
        noAmmoSlot = true
        return nil
    end
    local texture = C.guard(KEY .. ".ammo.texture", _G.GetInventoryItemTexture, "player", slot)
    local count = C.guard(KEY .. ".ammo.count", _G.GetInventoryItemCount, "player", slot)
    if texture == nil or secret(texture) or not plain(count) then
        return nil
    end
    if count < 1 and not quiver() then
        return nil
    end
    return texture, count
end

local function refreshAmmo()
    if not el.active or not el.ammo then
        return
    end
    local cfg = AB.Cfg("bagbar")
    local texture, count
    if cfg and cfg.ammo == true then
        texture, count = ammoInfo()
    end
    if texture then
        el.ammoIcon:SetTexture(texture)
        el.ammoIcon:Show()
        paint(el.ammo, tostring(count), false)
        el.ammo:Show()
    else
        el.ammoIcon:Hide()
        el.ammo:Hide()
    end
end

-- The form of the design family over every placed bag button (AB.ShapeOn: a texture on the own frame above the buttons, below the
-- free-slot numbers); none for a hidden button, the previous look or a family without a form.
local shapes = {} -- button -> texture
local function refreshShapes()
    local VD = ns.VisualDesigns
    local view = el.active and el.ov and VD and VD.ViewFor() or nil
    local cfg = AB.Cfg("bagbar")
    local compact = cfg ~= nil and cfg.buttons == "compact"
    for i = 1, #NAMES do
        local button = _G[NAMES[i]]
        if type(button) == "table" and (shapes[button] or view) then
            AB.ShapeOn(shapes, button, el.ov, placed(button, NAMES[i], compact) and view or nil)
        end
    end
end

local function refreshAll()
    refreshCounts()
    refreshMoney()
    refreshAmmo()
    refreshShapes()
end

-- Arrangement ---------------------------------------------------------------------------------------------------------------------

local function measure(button)
    local w, h = button:GetWidth(), button:GetHeight()
    if not plain(w) or w <= 0 then
        w = DEFAULT_SIZE
    end
    if not plain(h) or h <= 0 then
        h = DEFAULT_SIZE
    end
    return w, h
end

-- Buttons in a row (the backpack at the right end) or a column (the backpack at the bottom), the line above or beside
-- them. In the menu block (AB.MenuBlock) the line hangs above the micro menu and the row spreads its gaps to the width of
-- the block. Anchors only: also called from the post-hook of BagsBar:Layout, in combat. Returns the size they take.
function placed(button, name, compact)
    return type(button) == "table" and origin[button] and button:IsShown() and not (compact and COMPACT_SET[name])
end

local function place()
    local cfg = AB.Cfg("bagbar")
    local horizontal = cfg.orientation ~= "vertical"
    local gap = ns.Pixel.snap(cfg.spacing)
    local holder = el.holder
    local hasLine = cfg.ammo == true or cfg.money == true
    local compact = cfg.buttons == "compact"
    local lineW = (cfg.money and MONEY_W or 0) + (cfg.ammo and AMMO_W or 0)
        + (cfg.money and cfg.ammo and LINE_SPACE or 0)
    local block = AB.MenuBlock
    local count, natural, rowH = 0, 0, 0
    if horizontal then
        for i = 1, #NAMES do
            local button = _G[NAMES[i]]
            if placed(button, NAMES[i], compact) then
                count = count + 1
                local w, h = measure(button)
                natural = natural + w + (count > 1 and gap or 0)
                rowH = max(rowH, h)
            end
        end
        if block and count > 0 then
            natural = block.Report("bagbar", natural, rowH, hasLine and lineW or nil)
        end
    end
    local inBlock = horizontal and block ~= nil and block.Active()
    local menuHolder = inBlock and AB.MicroHolder() or nil
    if not menuHolder then
        inBlock = false
    end
    local extra = inBlock and block.Spread(count, natural) or 0
    local top = (horizontal and hasLine and not inBlock) and LINE_H + LINE_GAP or 0
    local prev, along, across, k = nil, 0, 0, 0
    for i = 1, #NAMES do
        local button = _G[NAMES[i]]
        if placed(button, NAMES[i], compact) then
            local w, h = measure(button)
            local step = prev and (inBlock and block.Gap(gap, extra, k) or gap) or 0
            button:ClearAllPoints()
            if not prev then
                if horizontal then
                    button:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, -top)
                else
                    button:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", 0, 0)
                end
            elseif horizontal then
                button:SetPoint("TOPRIGHT", prev, "TOPLEFT", -step, 0)
            else
                button:SetPoint("BOTTOMLEFT", prev, "TOPLEFT", 0, gap)
            end
            if horizontal then
                along, across = along + w + step, max(across, h)
            else
                along, across = along + h + (prev and gap or 0), max(across, w)
            end
            prev, k = button, k + 1
        end
    end
    if not prev then
        along, across = DEFAULT_SIZE, DEFAULT_SIZE
    end
    local line = el.line
    if line then
        line:ClearAllPoints()
        line:SetSize(max(lineW, 1), LINE_H)
        line:SetShown(hasLine)
        el.ammo:ClearAllPoints()
        if cfg.money then
            el.ammo:SetPoint("RIGHT", el.money, "LEFT", -LINE_SPACE, 0)
        else
            el.ammo:SetPoint("RIGHT", line, "RIGHT", 0, 0)
        end
    end
    if inBlock then
        if line then
            line:SetPoint("TOPRIGHT", menuHolder, "TOPRIGHT", 0, 0)
        end
        return along, across
    end
    if horizontal then
        if line then
            line:SetPoint("TOPRIGHT", holder, "TOPRIGHT", 0, 0)
        end
        return max(along, lineW), across + top
    end
    if line then
        line:SetPoint("TOPLEFT", holder, "TOPLEFT", across + LINE_GAP, 0)
    end
    return across + (hasLine and LINE_GAP + lineW or 0), max(along, hasLine and LINE_H or 0)
end

local function hide(button)
    button:Hide()
    return true
end

local function show(button)
    button:Show()
    return true
end

-- The four bag slots follow the setting: hidden in the compact build, shown again (only the ones hidden from here) in the
-- other. Out of combat only.
local function compactPass(compact)
    for i = 1, #COMPACT do
        local button = _G[COMPACT[i]]
        if type(button) == "table" then
            if compact then
                if button:IsShown() == true and C.guard(KEY .. ".compact", hide, button) == true then
                    hiddenByUs[button] = true
                end
            elseif hiddenByUs[button] then
                hiddenByUs[button] = nil
                C.guard(KEY .. ".compact", show, button)
            end
        end
    end
end

-- Out of combat only.
local function relayout()
    if not el.active then
        return
    end
    local cfg = AB.Cfg("bagbar")
    compactPass(cfg ~= nil and cfg.buttons == "compact")
    for i = 1, #NAMES do
        local button = _G[NAMES[i]]
        if type(button) == "table" and not origin[button] and button:IsShown() then
            local parent = button:GetParent()
            if C.guard(KEY .. ".parent", setParent, button, el.holder) == true then
                origin[button] = parent
                AB.ExtraHook(el, button)
            end
        end
    end
    local w, h = C.guard(KEY .. ".layout", place)
    if type(w) == "number" then
        w, h = max(ns.Pixel.snap(w), 1), max(ns.Pixel.snap(h), 1)
        if w ~= el.w or h ~= el.h then
            el.w, el.h = w, h
            ns.Layout.Register("bagbar", AB.ExtraSpec("bagbar", w, h))
        end
    end
    refreshAll()
end
el.relayout = relayout

-- Hooks --------------------------------------------------------------------------------------------------------------------------

local function flush()
    E.AfterCombat("zui_ab_bag_layout", relayout)
end

-- OnShow and OnHide of a button, a new world: one arrangement per frame, after combat. The forms follow the shown buttons at
-- once, also in combat (AB.ShapeOn only shows or hides an own texture there; a form that needs new anchors waits for the
-- arrangement).
local function changed()
    if el.active then
        refreshShapes()
        E.NextFrame("zui_ab_bag", flush)
    end
end

-- BagsBarMixin:Layout (as BagsBar.Layout or through the stored original, see the top) has just anchored the buttons
-- below BagsBar again. A refused or failed call is repeated after combat.
local function onBagsLayout()
    if el.active and C.guard(KEY .. ".anchor", place) == nil then
        E.AfterCombat("zui_ab_bag_layout", relayout)
    end
end

local function hookButtons()
    for i = 1, #NAMES do
        local button = _G[NAMES[i]]
        if type(button) == "table" and not shownHooked[button] and type(button.HookScript) == "function" then
            shownHooked[button] = true
            C.guard(KEY .. ".hook", function()
                button:HookScript("OnShow", changed)
                button:HookScript("OnHide", changed)
                return true
            end)
        end
    end
end

local function hookLayout(frame)
    if type(_G.hooksecurefunc) ~= "function" then
        return
    end
    if not layoutHooked and type(frame.Layout) == "function" then
        layoutHooked = C.guard(KEY .. ".hook.layout", function()
            _G.hooksecurefunc(frame, "Layout", onBagsLayout)
            return true
        end) == true
    end
    local manager = _G.MainMenuBarBagManager
    if not managerHooked and type(manager) == "table" and type(manager.OnExpandBarChanged) == "function" then
        managerHooked = C.guard(KEY .. ".hook.manager", function()
            _G.hooksecurefunc(manager, "OnExpandBarChanged", onBagsLayout)
            return true
        end) == true
    end
end

-- BagsBar is empty now: its art and the dividers it parents are hidden by alpha (the skins kit remembers the alpha).
local function art(frame, hide)
    local kit = ns.Kit
    if type(kit) == "table" then
        if hide then
            C.guard(KEY .. ".art", kit.HideArt, frame)
        else
            C.guard(KEY .. ".art", kit.RestoreArt, frame)
        end
    end
end

-- Off ----------------------------------------------------------------------------------------------------------------------------

-- The buttons back below their former parents (SetParent only; see the top). Out of combat only.
function el.release()
    if not el.active then
        return
    end
    el.active, el.hovered = false, false
    compactPass(false)
    for i = 1, #NAMES do
        local button = _G[NAMES[i]]
        if type(button) == "table" and origin[button] then
            C.guard(KEY .. ".parent", setParent, button, origin[button])
            origin[button] = nil
        end
    end
    if el.ov then
        el.ov:Hide()
    end
    local frame = bagsBar()
    if frame then
        art(frame, false)
    end
    AB.ExtraAlpha(el)
end

-- Applies the settings. Out of combat only (callers go through AB.Defer or E.AfterCombat).
function el.apply()
    local cfg = AB.Cfg("bagbar")
    local frame = bagsBar()
    if not (cfg and not AB.passive and frame and type(_G.MainMenuBarBackpackButton) == "table") then
        el.release()
        return
    end
    if cfg.enabled ~= true and not el.active then
        return -- off: nothing was taken; switched off while on, it stays as it is until the next /reload
    end
    if not el.holder then
        el.holder = ns.Layout.Register("bagbar", AB.ExtraSpec("bagbar", el.w, el.h))
    end
    build()
    el.active = true
    el.ov:Show()
    hookButtons()
    hookLayout(frame)
    art(frame, true)
    relayout()
    AB.ExtraAlpha(el)
end

-- Events -----------------------------------------------------------------------------------------------------------------------

local function flushCounts()
    refreshCounts()
    refreshAmmo()
end

-- Bags, equipment and the character's inventory change a lot: the work is queued and runs once per frame.
local function onBags()
    if el.active then
        E.NextFrame("zui_ab_bag_counts", flushCounts)
    end
end

local function onMoney()
    if el.active then
        E.NextFrame("zui_ab_bag_money", refreshMoney)
    end
end

local function onAmmo()
    if el.active then
        E.NextFrame("zui_ab_bag_ammo", refreshAmmo)
    end
end

local function onEquipment()
    onBags()
end

local function onWorld()
    changed()
    if el.active then
        E.NextFrame("zui_ab_bag_all", refreshAll)
    end
end

function el.events(module)
    -- BAG_UPDATE_DELAYED comes once after a burst of bag changes; an older client only has BAG_UPDATE
    if not module:On("BAG_UPDATE_DELAYED", onBags) then
        module:On("BAG_UPDATE", onBags)
    end
    module:On("PLAYER_MONEY", onMoney)
    module:On("PLAYER_EQUIPMENT_CHANGED", onEquipment)
    module:On("PLAYER_ENTERING_WORLD", onWorld)
    if not unitFrame then
        unitFrame = CreateFrame("Frame")
        E.UnitEvents(unitFrame, "actionbars", "player", { "UNIT_INVENTORY_CHANGED" }, onAmmo)
    end
end

-- The colours follow the theme.
function el.theme()
    el.colorRev = (el.colorRev or 0) + 1
    if el.active then
        refreshAll()
    end
end
