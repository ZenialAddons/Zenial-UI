local ADDON, ns = ...

local DB = ns.DB

-- Modules/Bags: the settings of the module "bags" (modules.bags.*), registered before the other files read them. The page is
-- Pages.lua. columns and slotSize are the size of both windows; the saved view is per window (Window.lua keeps it).
ns.Bags = ns.Bags or {}
local Bags = ns.Bags

Bags.defaults = {
    columns = 12,        -- slots per row
    slotSize = 37,       -- the template's own size of an item button
    showItemLevel = true,
    markNew = true,
}
Bags.COLUMNS = { min = 8, max = 16 }
Bags.SLOT = { min = 30, max = 48 }

DB.RegisterDefaults("modules.bags", Bags.defaults)
DB.RegisterDefaults("modules.bags.view", { bags = "groups", bank = "groups" })
