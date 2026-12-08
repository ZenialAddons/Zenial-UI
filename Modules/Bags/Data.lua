local ADDON, ns = ...

local L = ns.L

-- Modules/Bags: the data layer. It reads the containers (no frames here), decides the category of every slot from numbers
-- (item class, quality, quest information, the "new" flag of the game) and returns the ordered sections of a view.
-- Display names are own texts; nothing here depends on the language of the client.
ns.Bags = ns.Bags or {}
local Data = {}
ns.Bags.Data = Data

local C_Container = _G.C_Container
local C_Item = _G.C_Item
local C_NewItems = _G.C_NewItems
local C_ActionBar = _G.C_ActionBar
local Enum = _G.Enum

-- The order of the groups (spec 5.3).
Data.ORDER = { "new", "equipment", "consumable", "quest", "tradegoods", "recipe", "misc", "junk" }

local TITLES = {
    new = L("Neu", "New"),
    equipment = L("Ausrüstung", "Equipment"),
    consumable = L("Verbrauchbar", "Consumables"),
    quest = L("Questgegenstände", "Quest items"),
    tradegoods = L("Handwerk", "Trade goods"),
    recipe = L("Rezepte", "Recipes"),
    misc = L("Sonstiges", "Miscellaneous"),
    junk = L("Müll", "Junk"),
    free = L("Frei", "Free"),
    all = L("Alle", "All"),
}

-- Ids of the item classes: the client's enum, the known numbers only where the enum lacks the name.
local CLASS = Enum and Enum.ItemClass or {}
local WEAPON = CLASS.Weapon or 2
local ARMOR = CLASS.Armor or 4
local CONSUMABLE = CLASS.Consumable or 0
local QUESTITEM = CLASS.Questitem or 12
local TRADEGOODS = CLASS.Tradegoods or 7
local REAGENT = CLASS.Reagent or 5
local RECIPE = CLASS.Recipe or 9
local POOR = Enum and Enum.ItemQuality and Enum.ItemQuality.Poor or 0

local BAGINDEX = Enum and Enum.BagIndex or {}

local pending = {}
-- How often the data of an item was requested in this session: an item that never loads is asked for at most MAX_TRIES
-- times, so a load result without data cannot start an endless refresh.
local tries = {}
Data.MAX_TRIES = 3

local function plain(v)
    if ns.C and ns.C.plain then
        return ns.C.plain(v)
    end
    return v
end

-- The display name of a group or section key.
function Data.Title(key)
    return TITLES[key]
end

-- ids the data of which was requested and has not arrived; a copy, sorted.
function Data.Pending()
    local out = {}
    for id in pairs(pending) do
        out[#out + 1] = id
    end
    table.sort(out)
    return out
end

-- The data of an item arrived (ITEM_DATA_LOAD_RESULT): it is no longer pending. True when it was pending (only then is a
-- new sort worth it).
function Data.Loaded(itemID)
    if itemID == nil or not pending[itemID] then
        return false
    end
    pending[itemID] = nil
    return true
end

local function request(itemID)
    if pending[itemID] or (tries[itemID] or 0) >= Data.MAX_TRIES then
        return
    end
    tries[itemID] = (tries[itemID] or 0) + 1
    pending[itemID] = true
    if C_Item and C_Item.RequestLoadItemDataByID then
        C_Item.RequestLoadItemDataByID(itemID)
    end
end

local function nameOf(itemID, info, link)
    local name = info.itemName
    if type(name) ~= "string" or name == "" then
        name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID) or nil
    end
    if (type(name) ~= "string" or name == "") and type(link) == "string" then
        name = link:match("|h%[(.-)%]|h")
    end
    if type(name) ~= "string" or name == "" then
        return nil
    end
    return name
end

-- Items that were new when a window scanned them: slot key -> itemID. While the slot holds the same item the item stays in
-- "new" although the game's flag is gone (a mouse-over took it), so the groups stay put while the window is open. The window
-- clears it on closing (Data.ForgetNew).
local kept = {}
local function slotKey(bag, slot)
    return bag * 1000 + slot
end

-- Whether the slot holds a new item: the game's flag, or the same item that was new when it was scanned. Reads no table.
local function newNow(bag, slot, itemID)
    if C_NewItems and C_NewItems.IsNewItem and C_NewItems.IsNewItem(bag, slot) == true then
        return true
    end
    return itemID ~= nil and kept[slotKey(bag, slot)] == itemID
end

-- Reads a slot into its record (bag, slot and family stay); an empty slot has no itemID.
local function fill(rec)
    rec.itemID, rec.link, rec.count, rec.quality, rec.icon, rec.locked = nil, nil, nil, nil, nil, nil
    rec.classID, rec.subClassID, rec.isQuest, rec.isNew, rec.name, rec.lname = nil, nil, nil, nil, nil, nil
    rec.loaded = true
    local bag, slot = rec.bag, rec.slot
    local info = C_Container.GetContainerItemInfo and C_Container.GetContainerItemInfo(bag, slot) or nil
    if type(info) ~= "table" then
        return rec
    end
    local itemID = plain(info.itemID)
    if itemID == nil then
        return rec
    end
    rec.itemID = itemID
    rec.link = plain(info.hyperlink)
    rec.count = plain(info.stackCount) or 1
    rec.quality = plain(info.quality)
    rec.icon = plain(info.iconFileID)
    rec.locked = plain(info.isLocked) == true
    if C_Item and C_Item.GetItemInfoInstant then
        local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
        rec.classID, rec.subClassID = classID, subClassID
    end
    if C_Container.GetContainerItemQuestInfo then
        local q = C_Container.GetContainerItemQuestInfo(bag, slot)
        if type(q) == "table" then
            local questID = plain(q.questID)
            rec.isQuest = plain(q.isQuestItem) == true or (type(questID) == "number" and questID ~= 0)
        end
    end
    rec.isQuest = rec.isQuest == true
    local key = slotKey(bag, slot)
    rec.isNew = (C_NewItems and C_NewItems.IsNewItem and C_NewItems.IsNewItem(bag, slot)) == true
    if rec.isNew then
        kept[key] = itemID
    elseif kept[key] == itemID then
        rec.isNew = true -- the flag is gone (seen), the item stays in "new" until the window closes
    else
        kept[key] = nil
    end
    rec.name = nameOf(itemID, info, rec.link)
    rec.lname = rec.name and rec.name:lower() or nil -- once here, not twice per comparison of the sort
    local cached = true
    if C_Item and C_Item.IsItemDataCachedByID then
        cached = C_Item.IsItemDataCachedByID(itemID) ~= false
    end
    rec.loaded = rec.name ~= nil and cached
    if not rec.loaded then
        request(itemID)
    end
    return rec
end

-- One record of a slot. family: the bag family of the container (0 = any item).
local function record(bag, slot, family)
    return fill({ bag = bag, slot = slot, family = family })
end

-- Reads the slot of a record again into the same table (nothing new is made): for a slot whose item changed.
function Data.Refill(rec)
    return fill(rec)
end

-- Forgets which items were new (the window closed, or the game's flags were taken on purpose): with bag ids, only those
-- bags; without, all.
function Data.ForgetNew(bagIDs)
    if bagIDs == nil then
        for key in pairs(kept) do
            kept[key] = nil
        end
        return
    end
    for key in pairs(kept) do
        for i = 1, #bagIDs do
            local bag = bagIDs[i]
            if key > bag * 1000 and key < bag * 1000 + 1000 then
                kept[key] = nil
                break
            end
        end
    end
end

-- Whether a record no longer fits its slot: another item (or none) is there, or its "new" state changed (the game's flag, or
-- the kept state of an item seen while the window is open). Reads no table from the client.
function Data.Stale(rec)
    local getID = C_Container and C_Container.GetContainerItemID
    if not getID then
        return false
    end
    local id = plain(getID(rec.bag, rec.slot))
    if id ~= rec.itemID then
        return true
    end
    if id == nil or not (C_NewItems and C_NewItems.IsNewItem) then
        return false
    end
    return newNow(rec.bag, rec.slot, id) ~= (rec.isNew == true)
end

-- The bag family of a container: the second return of GetContainerNumFreeSlots (0 = a bag for any item; a reagent bag
-- or a special bag has its own bits). 0 when the client does not say.
function Data.Family(bag)
    if not (C_Container and C_Container.GetContainerNumFreeSlots) then
        return 0
    end
    local _, family = C_Container.GetContainerNumFreeSlots(bag)
    family = plain(family)
    return type(family) == "number" and family or 0
end

-- The slots of the given containers as a list, bag by bag and slot by slot; empty slots have no itemID. Every record carries
-- the family of its container (later tasks route a dropped item by it).
-- previous: the list of the last scan; its records are read again in place when they belong to the same slot (no new tables).
function Data.Scan(bagIDs, previous)
    local out = {}
    if not (C_Container and C_Container.GetContainerNumSlots) then
        return out
    end
    for i = 1, #bagIDs do
        local bag = bagIDs[i]
        local n = C_Container.GetContainerNumSlots(bag) or 0
        local family = n > 0 and Data.Family(bag) or 0
        for slot = 1, n do
            local old = previous and previous[#out + 1]
            if old and old.bag == bag and old.slot == slot then
                old.family = family
                out[#out + 1] = fill(old)
            else
                out[#out + 1] = record(bag, slot, family)
            end
        end
    end
    return out
end

-- The key of the group a slot belongs to; nil for an empty slot. Not loaded -> "misc".
-- Order of the rules: new, not loaded, quest, junk, class.
function Data.Category(slot)
    if slot == nil or slot.itemID == nil then
        return nil
    end
    if slot.isNew then
        return "new"
    end
    if not slot.loaded then
        return "misc"
    end
    local class = slot.classID
    if slot.isQuest or class == QUESTITEM then
        return "quest"
    end
    if slot.quality == POOR then
        return "junk"
    end
    if class == WEAPON or class == ARMOR then
        return "equipment"
    end
    if class == CONSUMABLE then
        return "consumable"
    end
    if class == TRADEGOODS or class == REAGENT then
        return "tradegoods"
    end
    if class == RECIPE then
        return "recipe"
    end
    return "misc"
end

-- The containers of the bags window: backpack, bags, reagent bag; the base list without the key ring.
local base = { BAGINDEX.Backpack or 0 }
for i = 1, 4 do
    base[#base + 1] = BAGINDEX["Bag_" .. i] or i
end
if BAGINDEX.ReagentBag ~= nil then
    base[#base + 1] = BAGINDEX.ReagentBag
end
Data.BAGS = base

-- BAGS plus the key ring when the client shows one.
function Data.BagIDs()
    local out = {}
    for i = 1, #base do
        out[i] = base[i]
    end
    local keyring = BAGINDEX.Keyring
    if keyring ~= nil and C_ActionBar and C_ActionBar.ShouldShowKeyring and C_ActionBar.ShouldShowKeyring() then
        out[#out + 1] = keyring
    end
    return out
end

-- The containers of the bank, as far as the client has them: Forever's bank tabs (the first one without a bag) that have
-- slots, otherwise the classic bank and its bags. Sorted by id.
function Data.BankBags()
    local out = {}
    local function add(id)
        if id ~= nil and C_Container and C_Container.GetContainerNumSlots and (C_Container.GetContainerNumSlots(id) or 0) > 0 then
            out[#out + 1] = id
        end
    end
    if BAGINDEX.CharacterBankTab_1 ~= nil then
        local n = 1
        while BAGINDEX["CharacterBankTab_" .. n] ~= nil do
            add(BAGINDEX["CharacterBankTab_" .. n])
            n = n + 1
        end
    else
        add(BAGINDEX.Bank) -- not Characterbanktab: that is the container of the tab bag sockets on clients with bank tabs
        local n = 1
        while BAGINDEX["BankBag_" .. n] ~= nil do
            add(BAGINDEX["BankBag_" .. n])
            n = n + 1
        end
    end
    table.sort(out)
    return out
end

-- The title of a container section.
function Data.BagTitle(bag)
    if bag == (BAGINDEX.Backpack or 0) then
        return L("Rucksack", "Backpack")
    end
    if BAGINDEX.ReagentBag ~= nil and bag == BAGINDEX.ReagentBag then
        return L("Reagenzientasche", "Reagent bag")
    end
    if BAGINDEX.Keyring ~= nil and bag == BAGINDEX.Keyring then
        return L("Schlüsselring", "Key ring")
    end
    local tab = BAGINDEX.CharacterBankTab_1
    if tab ~= nil and bag >= tab and BAGINDEX["CharacterBankTab_" .. (bag - tab + 1)] == bag then
        return L("Bankfach ", "Bank tab ") .. (bag - tab + 1)
    end
    return L("Tasche ", "Bag ") .. tostring(bag)
end

local function lowerName(slot)
    return slot.lname or (slot.name or ""):lower()
end

-- Quality descending, then name, then position.
local function byQuality(a, b)
    local qa, qb = a.quality or 0, b.quality or 0
    if qa ~= qb then
        return qa > qb
    end
    local na, nb = lowerName(a), lowerName(b)
    if na ~= nb then
        return na < nb
    end
    if a.bag ~= b.bag then
        return a.bag < b.bag
    end
    return a.slot < b.slot
end

-- The ordered sections of a view.
--   view     "all" (one section, positions as they are, empty slots included but those of the key ring), "groups" (one section per group, empty groups
--            left out, sorted), "bags" (one section per container, positions as they are; the key ring only with its keys)
--   filter   a group key: only slots of this group remain (empty slots go; in "bags" a container without a match is left out)
--   sortKey  nil/"quality": groups sorted by quality descending, then name; "slot": scan order
-- A section is { key, title, slots }; "bags" sections also carry bag. With "groups" or a filter a section "free" follows:
-- slots holds the first free slot of a bag for any item (family 0) or nothing, free the number of free slots in such bags,
-- special the free slots of special bags (reagent bag and the like). An item dropped on that slot goes where the client
-- puts an item dropped on that very slot.
function Data.View(slots, view, filter, sortKey)
    local sections = {}
    local firstFree, freeCount, special = nil, 0, 0
    for i = 1, #slots do
        local s = slots[i]
        if s.itemID == nil and (BAGINDEX.Keyring == nil or s.bag ~= BAGINDEX.Keyring) then -- the key ring is no bag space
            if (s.family or 0) == 0 then
                freeCount = freeCount + 1
                firstFree = firstFree or s
            else
                special = special + 1
            end
        end
    end
    local function wanted(s)
        if filter == nil then
            -- an empty slot of the key ring is no bag space: not shown
            return s.itemID ~= nil or BAGINDEX.Keyring == nil or s.bag ~= BAGINDEX.Keyring
        end
        return Data.Category(s) == filter
    end
    if view == "groups" then
        local byKey = {}
        for i = 1, #slots do
            local s = slots[i]
            local key = Data.Category(s)
            if key ~= nil and (filter == nil or key == filter) then
                local list = byKey[key]
                if list == nil then
                    list = {}
                    byKey[key] = list
                end
                list[#list + 1] = s
            end
        end
        for _, key in ipairs(Data.ORDER) do
            local list = byKey[key]
            if list ~= nil then
                if sortKey ~= "slot" then
                    table.sort(list, byQuality)
                end
                sections[#sections + 1] = { key = key, title = TITLES[key], slots = list }
            end
        end
    elseif view == "bags" then
        local bySection = {}
        for i = 1, #slots do
            local s = slots[i]
            if wanted(s) then
                local section = bySection[s.bag]
                if section == nil then
                    section = { key = "bag" .. tostring(s.bag), bag = s.bag, title = Data.BagTitle(s.bag), slots = {} }
                    bySection[s.bag] = section
                    sections[#sections + 1] = section
                end
                section.slots[#section.slots + 1] = s
            end
        end
    else
        local list = {}
        for i = 1, #slots do
            if wanted(slots[i]) then
                list[#list + 1] = slots[i]
            end
        end
        sections[1] = { key = "all", title = TITLES.all, slots = list }
    end
    if view == "groups" or filter ~= nil then
        sections[#sections + 1] = { key = "free", title = TITLES.free, slots = firstFree and { firstFree } or {}, free = freeCount,
            special = special }
    end
    return sections
end
