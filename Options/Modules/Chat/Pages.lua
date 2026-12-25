local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local CH = ns.Chat

local function sizeText(zero)
    return function(v)
        if v == 0 then
            return zero()
        end
        return string.format("%d px", v)
    end
end

-- Settings page of the chat module. Every default under modules.chat has exactly one control.
Schema.Page({ id = "chat", order = 310, icon = "chat", module = "chat",
    title = L("Chat", "Chat"),
    desc = L("Hintergrund, Schrift, Reiter und Eingabefeld im gewählten Design.",
        "Background, font, tabs and edit box in the chosen design.") })

local function chatAddonLoaded()
    local _, loaded = C_AddOns.IsAddOnLoaded("ZenialChat")
    return loaded == true
end

Schema.Add("chat", {
    { type = "text", hidden = function() return not chatAddonLoaded() end,
        text = function()
            return L("ZenialChat bestimmt Reiter und Nachrichtengruppen, ZENIAL UI ihr Aussehen.",
                "ZenialChat sets tabs and message groups, ZENIAL UI their look.")
        end },
    { type = "text",
        text = function()
            return L("Position und Reiter der Chatfenster stellst du im Spiel ein.",
                "Set the position and tabs of the chat windows in the game.")
        end },
    { type = "header", label = L("Fenster", "Window") },
    { type = "slider", path = "modules.chat.bgAlpha", min = 0, max = 1, step = 0.05, percent = true,
        label = L("Deckkraft des Hintergrunds", "Background opacity") },
    { type = "slider", path = "modules.chat.idleAlpha", min = 0, max = 1, step = 0.05,
        format = function(v)
            if v >= ns.DB.Get("modules.chat.bgAlpha") then
                return L("Unverändert", "Unchanged")
            end
            return string.format("%d %%", math.floor(v * 100 + 0.5))
        end,
        label = L("Deckkraft bei ruhigem Chat", "Opacity while the chat is quiet"),
        desc = L("Bei neuer Nachricht, Eingabe oder Maus über dem Fenster gilt wieder die normale Deckkraft.",
            "A new message, typing or the mouse over the window brings the normal opacity back.") },
    { type = "slider", path = "modules.chat.width", min = 0, max = 1200, step = 10,
        format = sizeText(function() return L("Unverändert", "Unchanged") end),
        label = L("Breite", "Width"),
        desc = L("Auch breiter als im Spiel möglich.", "Also wider than the game allows.") },
    { type = "slider", path = "modules.chat.height", min = 0, max = 600, step = 10,
        format = sizeText(function() return L("Unverändert", "Unchanged") end),
        label = L("Höhe", "Height"),
        desc = L("Auch höher als im Spiel möglich.", "Also taller than the game allows.") },
    { type = "slider", menu = true, path = "modules.chat.combatHeight", min = 0, max = 600, step = 10,
        format = sizeText(function() return L("Wie außerhalb des Kampfes", "Same as out of combat") end),
        label = L("Höhe im Kampf", "Height in combat") },
    { type = "header", label = L("Schrift", "Text") },
    { type = "slider", path = "modules.chat.fontSize", min = 8, max = 18, step = 1,
        label = L("Schriftgröße", "Font size"),
        desc = L("Gilt für alle Chatfenster.", "Applies to all chat windows.") },
    { type = "select", path = "modules.chat.fontOutline", values = CH.OUTLINES,
        label = L("Schriftkontur", "Font outline") },
    { type = "header", label = L("Schaltflächen", "Buttons") },
    { type = "toggle", path = "modules.chat.hideButtons",
        label = L("Schaltflächen ausblenden", "Hide the buttons") },
})
