local ADDON, ns = ...

local C, E, D, CBar = ns.C, ns.E, ns.D, ns.CBar

local guard = C.guard

-- Warlock soul shards: the shard icon and the number of shards in the bags (C_Item.GetItemCount). The count only
-- changes with the bags, so BAG_UPDATE_DELAYED is the only event and bursts are merged into one update per frame.
local comp = { id = "shards", order = 40, fixedWidth = true, globalEvents = { "BAG_UPDATE_DELAYED" }, bags = true }
CBar.Register(comp)

local ICON_SIZE = 20
local WIDTH = 52
local FALLBACK_ICON = "Interface\\Icons\\INV_Misc_Gem_Amethyst_02"

local function hasCount()
    local item = _G.C_Item
    return type(item) == "table" and type(item.GetItemCount) == "function"
end

function comp.applies(class)
    return class == "WARLOCK" and hasCount()
end

function comp.wanted()
    local cfg = CBar.Cfg("shards")
    return cfg ~= nil and cfg.enabled == true
end

function comp.size()
    return WIDTH, ICON_SIZE
end

function comp.create(parent)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(WIDTH, ICON_SIZE)
    comp.frame = frame
    comp.icon = D.icon(frame, ICON_SIZE)
    comp.icon:SetPoint("LEFT", frame, "LEFT", 0, 0)
    local item = _G.C_Item
    local tex = type(item.GetItemIconByID) == "function" and guard("classbar.shards.icon", item.GetItemIconByID,
        CBar.SHARD_ITEM_ID)
    comp.icon.tex:SetTexture(tex or FALLBACK_ICON)
    comp.text = D.text(frame, "number", "label", "theme")
    comp.text:SetPoint("LEFT", comp.icon, "RIGHT", D.space.xs, 0)
    comp.zero = false
end

function comp.style()
    comp.text:SetTextColor(D.color("text"))
end

-- Hot enough to stay allocation free: the count goes into SetFormattedText as it is.
function comp.update()
    if not comp.frame or comp.previewing then
        return
    end
    local count = guard("classbar.shards", _G.C_Item.GetItemCount, CBar.SHARD_ITEM_ID)
    if not count then
        count = 0
    end
    comp.text:SetFormattedText("%d", count)
    comp.zero = CBar.Number(count) and count == 0
    CBar.Fade()
end

-- One update per frame, however many bag events came in.
local function flush()
    comp.update()
end

function comp.onBags()
    E.NextFrame("zui_classbar_shards", flush)
end

function comp.idle()
    return comp.zero == true and not comp.previewing
end

function comp.preview(on)
    if not comp.frame then
        return
    end
    comp.previewing = on == true
    if on then
        comp.text:SetText("7")
    else
        comp.update()
    end
end
