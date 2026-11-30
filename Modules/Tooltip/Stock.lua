local ADDON, ns = ...

local C, D, L = ns.C, ns.D, ns.L
local TT = ns.TT

local type, format = type, string.format

-- Item tooltips: how many of the item every own character holds (setting showStock). The counts of the other characters
-- are the bag and bank snapshots of ZENIAL Community (AccountOverview, only while its account overview and inventory are
-- on); the character in play is counted by the client itself. Without Community, without snapshots or with a secret
-- item id nothing is added. Tooltip text is never read.

local handled = setmetatable({}, { __mode = "k" })

local function readable(value)
    return value ~= nil and not C.secret(value)
end

local function overview()
    local community = _G.ZenialCommunity
    local O = type(community) == "table" and community.AccountOverview
    if type(O) ~= "table" or type(O.List) ~= "function" or type(O.Stock) ~= "function" then
        return nil
    end
    if type(O.Enabled) ~= "function" or type(O.InventoryEnabled) ~= "function" then
        return nil
    end
    if O.Enabled() ~= true or O.InventoryEnabled() ~= true then
        return nil
    end
    return O
end

-- Bags and bank count of the character in play, straight from the client (the bank part is what the bags do not hold).
local function ownCounts(id)
    local count = _G.C_Item and _G.C_Item.GetItemCount
    if type(count) ~= "function" then
        return nil
    end
    local bags = C.plain(C.guard("tooltip.stock.count", count, id, false))
    local all = C.plain(C.guard("tooltip.stock.count", count, id, true))
    if type(bags) ~= "number" or type(all) ~= "number" then
        return nil
    end
    return bags, math.max(all - bags, 0)
end

local function entry(row, stock, id)
    local bags, bank
    if row.current == true then
        bags, bank = ownCounts(id)
    else
        local per = stock and stock[row.key]
        bags, bank = per and per.bags, per and per.bank
    end
    bags, bank = type(bags) == "number" and bags or 0, type(bank) == "number" and bank or 0
    if bags + bank > 0 then
        return bags, bank
    end
end

local function lines(id)
    local O = overview()
    if not O then
        return nil
    end
    local rows, keys = O.List(), {}
    if type(rows) ~= "table" then
        return nil
    end
    for _, row in ipairs(rows) do
        if type(row) == "table" and type(row.key) == "string" and row.utilityOnly ~= true then
            keys[#keys + 1] = row.key
        end
    end
    local stock = O.Stock(keys)
    stock = type(stock) == "table" and stock[id] or nil
    local out, bagsSum, bankSum = {}, 0, 0
    for _, row in ipairs(rows) do
        if type(row) == "table" and type(row.key) == "string" and row.utilityOnly ~= true and type(row.name) == "string" then
            local bags, bank = entry(row, stock, id)
            if bags then
                out[#out + 1] = { name = row.name, class = row.classFile, bags = bags, bank = bank }
                bagsSum, bankSum = bagsSum + bags, bankSum + bank
            end
        end
    end
    if #out == 0 then
        return nil
    end
    return out, bagsSum, bankSum
end

local function amount(bags, bank)
    if bank > 0 then
        return format(L("%d (Bank %d)", "%d (bank %d)"), bags, bank)
    end
    return tostring(bags)
end

local function stock(tooltip, data)
    local cfg = TT.Active()
    if not cfg or cfg.showStock ~= true or type(tooltip) ~= "table" or type(tooltip.AddDoubleLine) ~= "function" then
        return
    end
    local id = data and data.id
    if type(id) ~= "number" or C.secret(id) or handled[tooltip] == data then
        return
    end
    local out, bagsSum, bankSum = lines(id)
    if not out then
        return
    end
    handled[tooltip] = data
    local tr, tg, tb = D.color("text")
    for _, e in ipairs(out) do
        local r, g, b = D.classColor(e.class)
        tooltip:AddDoubleLine(e.name, amount(e.bags, e.bank), r, g, b, tr, tg, tb)
    end
    if #out > 1 then
        local mr, mg, mb = D.color("muted")
        tooltip:AddDoubleLine(L("Gesamt", "Total"), amount(bagsSum, bankSum), mr, mg, mb, tr, tg, tb)
    end
end

function TT.OnStock(tooltip, data)
    C.guard("tooltip.stock", stock, tooltip, data)
end
