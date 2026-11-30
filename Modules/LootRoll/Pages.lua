local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local LR = ns.LootRoll

-- Settings page of the loot roll module: the module switch is the card at the top of the page (Config). Every default under
-- modules.lootroll has exactly one control. The position is a layout item (/zui edit), so it has no setting here.
Schema.Page({ id = "lootroll", order = 360, icon = "bags", module = "lootroll",
    title = L("Loot-Würfe", "Loot rolls"),
    desc = L("Eigenes Fenster für Bedarf, Gier und Passen statt des Blizzard-Fensters.",
        "Own window for need, greed and pass instead of the Blizzard window.") })

Schema.Add("lootroll", {
    { type = "select", path = "modules.lootroll.resultTime", values = LR.RESULT_VALUES,
        label = L("Ergebnis anzeigen", "Show the result") },
    { type = "slider", path = "modules.lootroll.scale", min = LR.SCALE.min, max = LR.SCALE.max, step = LR.SCALE.step,
        format = "%.2f", label = L("Größe des Würfelfensters", "Roll window size") },
    { type = "select", path = "modules.lootroll.grow", values = LR.GROW_VALUES,
        label = L("Weitere Würfe erscheinen", "More rolls appear") },
    { type = "toggle", path = "modules.lootroll.compact",
        label = L("Alle Würfe kompakt anzeigen", "Show all rolls compact"),
        desc = L("Eine Zeile je Wurf statt der großen Karten.", "One line per roll instead of the large cards.") },
    { type = "select", path = "modules.lootroll.historySize", values = LR.HISTORY_VALUES,
        label = L("Verlauf: Anzahl Einträge", "History: number of entries") },
    { type = "header", label = L("Verlauf und Vorschau", "History and preview") },
    { type = "action", button = L("Vorschau", "Preview"), label = L("Vorschau", "Preview"),
        run = function()
            ns.LootRollDemo.Start()
        end },
    { type = "action", button = L("Verlauf öffnen", "Open history"), label = L("Verlauf öffnen", "Open history"),
        run = function()
            ns.LootRollHistory.Show()
        end },
    { type = "action", button = L("Verlauf löschen", "Clear history"), label = L("Verlauf löschen", "Clear history"),
        confirm = true, danger = true,
        run = function()
            LR.ClearHistory()
        end },
})
