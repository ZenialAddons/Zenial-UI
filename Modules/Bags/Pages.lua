local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local Bags = ns.Bags

-- Settings page of the bags module: the module switch is the card at the top of the page (Config), then the size of both
-- windows and what the slots show. The module carries the addition "Beta" until the game test of the take-over of the bags
-- has passed (BAGS-DESIGN.md 10.1). Every default under modules.bags (but the saved views) has exactly one control.
Schema.Page({ id = "bags", order = 160, icon = "dashboard", module = "bags",
    title = L("Taschen (Beta)", "Bags (Beta)"),
    desc = L("Beta: Noch nicht im Spiel erprobt. Alle Taschen und die Bank in je einem Fenster im ZENIAL-Stil.",
        "Beta: Not tested in the game yet. All bags and the bank in one window each, in the ZENIAL style.") })

Schema.Add("bags", {
    { type = "text",
        text = function()
            return L("Die Position von Taschen und Bank stellst du im Layout-Editor von ZENIAL UI ein.",
                "Set the position of the bags and the bank in ZENIAL UI's layout editor.")
        end },
    { type = "header", label = L("Fenster", "Windows") },
    { type = "slider", path = "modules.bags.columns", min = Bags.COLUMNS.min, max = Bags.COLUMNS.max, step = 1,
        label = L("Spalten", "Columns") },
    { type = "slider", path = "modules.bags.slotSize", min = Bags.SLOT.min, max = Bags.SLOT.max, step = 1, unit = "px",
        label = L("Feldgröße", "Slot size") },
    { type = "header", label = L("Felder", "Slots") },
    { type = "toggle", path = "modules.bags.showItemLevel",
        label = L("Itemlevel anzeigen", "Show item level"),
        desc = L("Auf Waffen und Rüstung.", "On weapons and armor.") },
    { type = "toggle", path = "modules.bags.markNew",
        label = L("Neue Gegenstände markieren", "Mark new items"),
        desc = L("Mit der Maus darüber verschwindet die Markierung.", "The mark goes away when you hover the item.") },
})
