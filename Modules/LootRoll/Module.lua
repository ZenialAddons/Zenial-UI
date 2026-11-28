local ADDON, ns = ...

local L = ns.L
local LR = ns.LootRoll

-- Modules/LootRoll: the module "lootroll", the window for group loot rolls instead of the game's own roll frames. The
-- behaviour is that of the loot roll window of ZENIAL Utility (events, state and the loot history are LootRoll.lua; the
-- client calls are Native.lua; the pure logic is Model.lua; the cards are Cards.lua; the history window is History.lua).
-- OnEnable switches the game's own roll handler off (once per session, Native.lua) and registers the events. There is no
-- OnDisable: the game's roll window cannot come back inside a session, so switching the module off takes a reload.
-- The position is the layout item "lootroll" (Cards.lua).
local M = ns.Modules.New("lootroll", {
    title = L("Loot-Würfe", "Loot rolls"),
    desc = L("Eigenes Fenster für Bedarf, Gier und Passen statt des Blizzard-Fensters.",
        "Own window for need, greed and pass instead of the Blizzard window."),
    group = "interface",
    default = false,
    conflicts = { "AuxyLoot", "ForeverLootRoll", "ForeverLootRolls" },
})
LR.Module = M

function M:OnEnable()
    LR.Enable(self)
    if LR.active then
        ns.LootRollCards.Ensure()
    end
end

-- A setting or another profile: scale, direction and the compact form apply at once.
function M:OnSettings()
    LR.SettingsChanged()
end

-- ZENIAL Utility's "greed on green" reports its choice here (the two START_LOOT_ROLL handlers run in either order). Only
-- while this module runs.
local api = ZenialUI
if type(api) == "table" then
    function api.LootRollAutoChoice(rollID, action)
        if M.active then
            LR.AutoChoice(rollID, action)
        end
    end
end

-- /zui loot test | history | debug
ns.Slash.Register("loot", function(rest)
    local word = string.lower(string.match(rest or "", "^%s*(%S*)") or "")
    if word == "history" then
        ns.LootRollHistory.Toggle()
    elseif word == "test" then
        local demo = ns.LootRollDemo
        if demo.Running() then demo.Stop() else demo.Start() end
    elseif word == "debug" then
        ns.Print("loot roll: " .. LR.Status())
        for _, line in ipairs(LR.Dump()) do
            ns.Print(line)
        end
    else
        ns.Print(L("Loot-Würfe: /zui loot test, history oder debug", "Loot rolls: /zui loot test, history or debug"))
    end
end, "Loot-Würfe: test, history oder debug", "Loot rolls: test, history or debug")
