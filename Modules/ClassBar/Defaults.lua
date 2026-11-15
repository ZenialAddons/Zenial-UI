local ADDON, ns = ...

local C, DB, D, L = ns.C, ns.DB, ns.D, ns.L

-- Shared base of the class bar module: defaults (modules.classbar), power type constants, the component registry
-- and the helpers the components have in common. A component is a table registered with CBar.Register:
--   id, order, applies(class) -> bool, create(parent), style(), update(), wanted() -> bool, size() -> w, h,
--   preview(on), idle() -> bool; flags: secure (has protected children, changes only out of combat), static
--   (keeps its position), fill (width follows the holder), free (may sit outside the stack), and the events it
--   needs: unitEvents (player), petEvents (pet unit), globalEvents.
local CBar = { comps = {}, byId = {}, WIDTH = 180 }
ns.CBar = CBar

local type = type

-- Enum.PowerType values (PowerTypeConstantsDocumentation): Mana 0, Energy 3, ComboPoints 4. The numbers are only
-- the fallback for a client without the enum table; such a client has no generic combo point capability.
local PT = type(Enum) == "table" and type(Enum.PowerType) == "table" and Enum.PowerType or {}
CBar.hasPowerEnum = type(PT.ComboPoints) == "number"
CBar.PT = { Mana = PT.Mana or 0, Energy = PT.Energy or 3, ComboPoints = PT.ComboPoints or 4 }

local function color(key)
    local r, g, b = D.color(key)
    return { r, g, b }
end

-- Soul shards are counted by the bag count of the Classic soul shard item. The id is the Classic one and has not
-- been verified for this game.
CBar.SHARD_ITEM_ID = 6265

local hasItemCount = type(C_Item) == "table" and type(C_Item.GetItemCount) == "function"

CBar.defaults = {
    hideOutOfCombat = false,
    background = false,
    combo = { enabled = true, height = 14, width = CBar.WIDTH, colorFull = color("accent") },
    totems = { enabled = true, size = 28, spacing = 4, showTimer = true, destroyOnRightClick = true,
        markRange = true, range = 20 },
    mana = { enabled = true, height = 8, text = true },
    happiness = { enabled = true },
    shards = { enabled = hasItemCount },
}

DB.RegisterDefaults("modules.classbar", CBar.defaults)

function CBar.Register(comp)
    CBar.comps[#CBar.comps + 1] = comp
    CBar.byId[comp.id] = comp
    table.sort(CBar.comps, function(a, b)
        return a.order < b.order
    end)
end

-- The settings of one component (nil while the profile is not loaded).
function CBar.Cfg(id)
    local profile = DB.profile
    local modules = profile and profile.modules
    local cfg = modules and modules.classbar
    return cfg and cfg[id]
end

function CBar.Gap()
    local g = ns.Theme and ns.Theme.gap
    return type(g) == "number" and g or 4
end

-- The class file name of the player; nil while it is unknown.
function CBar.Class()
    local class = ns.Situation and ns.Situation.class
    if type(class) == "string" and not C.secret(class) then
        return class
    end
    local _, token = C.guard("classbar.class", UnitClass, "player")
    token = C.plain(token)
    return type(token) == "string" and token or nil
end

-- Which components exist for the player's class (capability tests, never version numbers).
function CBar.Applies(id)
    local comp = CBar.byId[id]
    local class = CBar.Class()
    if not comp or not class then
        return false
    end
    return comp.applies(class) == true
end

function CBar.AnyApplies()
    for i = 1, #CBar.comps do
        if CBar.Applies(CBar.comps[i].id) then
            return true
        end
    end
    return false
end

-- True for a plain (readable) number.
function CBar.Number(v)
    if C.secret(v) then
        return false
    end
    return type(v) == "number"
end

function CBar.Title(id)
    if id == "combo" then
        return L("Combopunkte", "Combo points")
    elseif id == "totems" then
        return L("Totems", "Totems")
    elseif id == "mana" then
        return L("Zusatz-Mana", "Extra mana")
    elseif id == "happiness" then
        return L("Begleiter-Zufriedenheit", "Pet happiness")
    end
    return L("Seelensplitter", "Soul shards")
end
