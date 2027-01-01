local ADDON, ns = ...

local C, L = ns.C, ns.L

-- Modules/Bags: what a bag is for. A right click on the header of a bag (view "Taschen" of the bag window) opens the menu that the
-- client's own bag window has on its portrait: the categories of items the sort puts into this bag, and a bag the sort leaves
-- alone. The choice is the client's (C_Container.SetBagSlotFlag, for the backpack SetBackpackAutosortDisabled): it is saved by the
-- client, nothing of it in our profile, and the client's own sort behind "Sortieren" follows it. As in the client
-- (Blizzard_UIPanels_Game Mainline/ContainerFrame.lua) the backpack, profession bags and the reagent bag take no categories, the key
-- ring has no menu.
ns.Bags = ns.Bags or {}
local Bags = ns.Bags

local Assign = {}
Bags.Assign = Assign

-- The order of the client's menu: key in Enum.BagSlotFlags and the text for a client without a label of its own.
Assign.CATEGORIES = {
    { key = "ClassEquipment", label = L("Ausrüstung", "Equipment") },
    { key = "ClassConsumables", label = L("Verbrauchbares", "Consumables") },
    { key = "ClassProfessionGoods", label = L("Handwerkswaren", "Profession goods") },
    { key = "ClassJunk", label = L("Müll", "Junk") },
    { key = "ClassQuestItems", label = L("Questgegenstände", "Quest items") },
    { key = "ClassReagents", label = L("Reagenzien", "Reagents") },
}

local NO_SORT = L("Nicht sortieren", "Do not sort")

-- A plain answer of a client function, nil without the function, on an error or for a secret value.
local function ask(fn, ...)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, ...)
    if not ok then
        return nil
    end
    return C.plain(value)
end

local function api(name)
    local container = _G.C_Container
    return container and container[name]
end

local function flagOf(key)
    local flags = _G.Enum and _G.Enum.BagSlotFlags
    return flags and flags[key]
end

local function index(key)
    local ids = _G.Enum and _G.Enum.BagIndex
    return ids and ids[key]
end

local function isBackpack(bag)
    return bag == (index("Backpack") or 0)
end

local function labelOf(category, flag)
    local labels = _G.BAG_FILTER_LABELS
    return type(labels) == "table" and labels[flag] or category.label
end

-- The categories this bag can take: { { flag, label }, ... }, empty for a bag without the choice.
function Assign.Categories(bag)
    local out = {}
    if type(api("SetBagSlotFlag")) ~= "function" or not ask(_G.ContainerFrame_CanContainerUseFilterMenu, bag) then
        return out
    end
    for _, category in ipairs(Assign.CATEGORIES) do
        local flag = flagOf(category.key)
        if flag ~= nil then
            out[#out + 1] = { flag = flag, label = labelOf(category, flag) }
        end
    end
    return out
end

function Assign.IsSet(bag, flag)
    return ask(api("GetBagSlotFlag"), bag, flag) == true
end

function Assign.Toggle(bag, flag)
    C.guard("bags.assign", api("SetBagSlotFlag"), bag, flag, not Assign.IsSet(bag, flag))
end

-- Whether the sort can be told to leave this bag alone.
function Assign.CanSkip(bag)
    if isBackpack(bag) then
        return type(api("SetBackpackAutosortDisabled")) == "function"
    end
    return type(api("SetBagSlotFlag")) == "function" and flagOf("DisableAutoSort") ~= nil
end

function Assign.IsSkipped(bag)
    if isBackpack(bag) then
        return ask(api("GetBackpackAutosortDisabled")) == true
    end
    return Assign.IsSet(bag, flagOf("DisableAutoSort"))
end

function Assign.ToggleSkip(bag)
    if isBackpack(bag) then
        C.guard("bags.assign", api("SetBackpackAutosortDisabled"), not Assign.IsSkipped(bag))
    else
        Assign.Toggle(bag, flagOf("DisableAutoSort"))
    end
end

-- Whether a bag has a menu at all.
function Assign.Has(bag)
    if bag == nil or (index("Keyring") ~= nil and bag == index("Keyring")) then
        return false
    end
    local menu = _G.MenuUtil
    return type(menu) == "table" and type(menu.CreateContextMenu) == "function" and Assign.CanSkip(bag)
end

-- The menu of a bag: the client's context menu, closed by a choice as in the client's bag window.
function Assign.Open(owner, bag, title)
    if not Assign.Has(bag) then
        return
    end
    local close = _G.MenuResponse and _G.MenuResponse.Close
    local function add(root, label, isSet, toggle)
        local box = root:CreateCheckbox(label, isSet, toggle)
        if close ~= nil and box and box.SetResponse then
            box:SetResponse(close)
        end
    end
    C.guard("bags.assign.menu", _G.MenuUtil.CreateContextMenu, owner, function(_, root)
        root:CreateTitle(title)
        local categories = Assign.Categories(bag)
        for _, category in ipairs(categories) do
            local flag = category.flag
            add(root, category.label, function()
                return Assign.IsSet(bag, flag)
            end, function()
                Assign.Toggle(bag, flag)
            end)
        end
        if #categories > 0 then
            root:CreateDivider()
        end
        add(root, NO_SORT, function()
            return Assign.IsSkipped(bag)
        end, function()
            Assign.ToggleSkip(bag)
        end)
    end)
end

local function enter(frame)
    local section = frame.head.section
    local tip = _G.GameTooltip
    if not section or not Assign.Has(section.bag) or type(tip) ~= "table" or type(tip.SetOwner) ~= "function" then
        return
    end
    local names = {}
    for _, category in ipairs(Assign.Categories(section.bag)) do
        if Assign.IsSet(section.bag, category.flag) then
            names[#names + 1] = category.label
        end
    end
    tip:SetOwner(frame, "ANCHOR_TOPLEFT")
    tip:SetText(section.title)
    if #names > 0 then
        tip:AddLine(L("Zugewiesen: ", "Assigned: ") .. table.concat(names, ", "), 1, 1, 1, true)
    end
    if Assign.IsSkipped(section.bag) then
        tip:AddLine(L("Wird nicht sortiert", "Not sorted"), 1, 1, 1)
    end
    tip:AddLine(L("Rechtsklick: Tasche zuweisen", "Right click: assign bag"), 0.6, 0.6, 0.6)
    tip:Show()
end

local function leave()
    local tip = _G.GameTooltip
    if type(tip) == "table" and type(tip.Hide) == "function" then
        tip:Hide()
    end
end

-- The mouse on a section header of the bag window (Window.lua makes it as a button). The headers are used again for other
-- sections, so the section is read at the click.
function Assign.Attach(head)
    local frame = head.frame
    frame.head = head
    frame:RegisterForClicks("RightButtonUp")
    frame:SetScript("OnClick", function(self)
        local section = self.head.section
        if section and section.bag ~= nil then
            leave()
            Assign.Open(self, section.bag, section.title)
        end
    end)
    frame:SetScript("OnEnter", enter)
    frame:SetScript("OnLeave", leave)
end
