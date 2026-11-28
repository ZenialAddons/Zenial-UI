local ADDON, ns = ...

local DB, L = ns.DB, ns.L

-- Modules/LootRoll: the settings of the module "lootroll" (modules.lootroll.*), registered before the other files read them.
-- The window for group loot rolls instead of the game's roll frames; the position is a layout item (Cards.lua).
local LR = ns.LootRoll or {}
ns.LootRoll = LR

LR.defaults = {
    resultTime = 20, -- seconds a finished roll stays on screen
    scale = 1,
    grow = "down",
    compact = false, -- every card in the short form
    historySize = 50,
}
LR.SCALE = { min = 0.6, max = 1.6, step = 0.05 }
LR.RESULT_TIMES = { 0, 3, 5, 10, 20, 30, 45, 60 }
LR.HISTORY_SIZES = { 20, 50, 100 }

DB.RegisterDefaults("modules.lootroll", LR.defaults)

LR.RESULT_VALUES = {
    { 0, L("Sofort ausblenden", "Hide at once") },
    { 3, L("3 Sekunden", "3 seconds") },
    { 5, L("5 Sekunden", "5 seconds") },
    { 10, L("10 Sekunden", "10 seconds") },
    { 20, L("20 Sekunden", "20 seconds") },
    { 30, L("30 Sekunden", "30 seconds") },
    { 45, L("45 Sekunden", "45 seconds") },
    { 60, L("60 Sekunden", "60 seconds") },
}
LR.GROW_VALUES = {
    { "down", L("Darunter", "Below") },
    { "up", L("Darüber", "Above") },
}
LR.HISTORY_VALUES = {
    { 20, L("20 Einträge", "20 entries") },
    { 50, L("50 Einträge", "50 entries") },
    { 100, L("100 Einträge", "100 entries") },
}

local function member(list, value)
    for i = 1, #list do
        if list[i] == value then
            return true
        end
    end
    return false
end

-- The settings as the module uses them: every value is checked (a hand-edited or old save never breaks the window).
function LR.Settings()
    local raw = DB.profile and DB.profile.modules and DB.profile.modules.lootroll
    raw = type(raw) == "table" and raw or {}
    local d = LR.defaults
    local scale = type(raw.scale) == "number" and raw.scale == raw.scale and raw.scale or d.scale
    return {
        resultTime = member(LR.RESULT_TIMES, raw.resultTime) and raw.resultTime or d.resultTime,
        scale = math.max(LR.SCALE.min, math.min(LR.SCALE.max, scale)),
        grow = raw.grow == "up" and "up" or "down",
        compact = raw.compact == true,
        historySize = member(LR.HISTORY_SIZES, raw.historySize) and raw.historySize or d.historySize,
    }
end
