local ADDON, ns = ...

-- Probe group BG for the bags module (Modules/Bags), part of the static checks of /zui probe (ProbeChecks.lua). It tells
-- which container, item and bag-window functions the client has, the containers the module reads ("bag:slots:family"),
-- the field names of GetContainerItemInfo (BG.field.<name> = true, the names only, never a value), the methods of the item
-- button template, and whether the module runs with how many buttons. With the window made: its view, filter and the
-- sections on screen ("key:count", the count of slots, for "free" the free slots; keys only, never an item name). The bank:
-- its container ids (BG.bank), the bank functions (BG.api.*), which bank window the player sees (BG.bankWindow: none, closed,
-- zenial, blizzard), whether Blizzard's bank window sits in the holder (BG.bankHolder) and the bank pool. Privacy rule as in
-- ProbeChecks.lua.

local Checks = ns.ProbeChecks
local kit = Checks.kit
local resolve, pickVal, tableSecret, tryTemplate = kit.resolve, kit.pickVal, kit.tableSecret, kit.tryTemplate

local pcall, type, pairs, tostring = pcall, type, pairs, tostring
local concat = table.concat

local API = { "C_Container.GetContainerNumSlots", "C_Container.GetContainerItemInfo", "C_Container.GetContainerItemID",
    "C_Container.GetContainerNumFreeSlots", "C_Container.GetContainerItemQuestInfo", "C_Container.GetContainerItemCooldown",
    "C_Container.SortBags", "C_Container.SortBankBags", "C_Container.UseContainerItem", "C_Item.GetItemInfoInstant",
    "C_Item.GetItemNameByID", "C_Item.IsItemDataCachedByID", "C_Item.RequestLoadItemDataByID", "C_NewItems.IsNewItem",
    "C_ActionBar.ShouldShowKeyring", "ToggleAllBags", "ToggleBackpack", "ToggleBag", "OpenAllBags",
    "OpenAllBagsMatchingContext", "OpenBackpack", "OpenBag", "CloseAllBags", "ContainerFrame_AllowedToOpenBags",
    "ContainerFrame_SetFullScreenFrame", "ClearItemButtonOverlay", "SetItemButtonQuality", "SetItemButtonCount",
    "SetItemButtonDesaturated", "ContainerFrameCombinedBags", "UISpecialFrames", "C_Container.SortBank",
    "C_Bank.CloseBankFrame", "CloseBankFrame", "C_Bank.ShouldUsePlayerBagsInBank", "BankFrame", "BankFrame_Open" }
local METHODS = { "SetBagID", "GetBagID", "SetID", "Initialize", "SetHasItem", "HasItem", "SetItemButtonTexture",
    "UpdateCooldown", "UpdateQuestItem", "UpdateNewItem" }

-- The keys of the first item record found in the given containers, one result each; returns how many (0: no item found).
local function fieldNames(r, ids, numSlots, info)
    for i = 1, #ids do
        local n = pickVal(1, pcall(numSlots, ids[i]))
        for slot = 1, type(n) == "number" and n or 0 do
            local ok, t = pcall(info, ids[i], slot)
            if ok and type(t) == "table" and not tableSecret(t) then
                local count = 0
                for k in pairs(t) do
                    r:put("BG.field." .. tostring(k), true)
                    count = count + 1
                end
                return count
            end
        end
    end
    return 0
end

local function containers(r, data)
    local numSlots, info = resolve("C_Container.GetContainerNumSlots"), resolve("C_Container.GetContainerItemInfo")
    if type(numSlots) ~= "function" then
        return r:put("BG.bags", "missing")
    end
    local ids, list = data.BagIDs(), {}
    for i = 1, #ids do
        local n = pickVal(1, pcall(numSlots, ids[i]))
        list[#list + 1] = ids[i] .. ":" .. tostring(n) .. ":" .. tostring(data.Family(ids[i]))
    end
    r:put("BG.bags", concat(list, " "))
    r:put("BG.bank", concat(data.BankBags(), ","))
    r:put("BG.infoFields", type(info) == "function" and fieldNames(r, ids, numSlots, info) or "missing")
end

function Checks.Bags(r)
    for i = 1, #API do
        r:put("BG.api." .. API[i], resolve(API[i]) ~= nil)
    end
    local data = ns.Bags and ns.Bags.Data
    if type(data) == "table" then
        containers(r, data)
    end
    local known = tryTemplate(r, "BG.template", "ItemButton", "ContainerFrameItemButtonTemplate")
    for i = 1, #METHODS do
        local id = "BG.method." .. METHODS[i]
        if known == nil then
            r:put(id, "combat")
        else
            r:put(id, known.ok == true and type(known.frame[METHODS[i]]) == "function")
        end
    end
    local m = ns.Modules.Get("bags")
    r:put("BG.active", m ~= nil and m.active == true)
    local win = ns.Bags and ns.Bags.win
    r:put("BG.pool", win and #win.buttons or 0)
    if win then
        r:put("BG.view", tostring(win.shownView or win.view))
        r:put("BG.filter", tostring(win.shownFilter or "none"))
        local list, sections = {}, win.sections or {}
        for i = 1, #sections do
            local s = sections[i]
            list[#list + 1] = tostring(s.key) .. ":" .. tostring(s.key == "free" and s.free or #s.slots)
        end
        r:put("BG.sections", concat(list, " "))
    end
    local bank = ns.Bags and ns.Bags.Bank
    if bank then
        r:put("BG.bankWindow", bank.State())
        r:put("BG.bankHolder", bank.Adopted())
        r:put("BG.bankPool", ns.Bags.bank and #ns.Bags.bank.buttons or 0)
    end
end
