local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local CH = ns.Chat

-- Settings page of the chat module. Every default under modules.chat has exactly one control.
Schema.Page({ id = "chat", order = 120, icon = "chat", module = "chat",
    title = L("Chat", "Chat"),
    desc = L("Hintergrund, Schrift, Reiter und Eingabefeld im ZENIAL-Stil.",
        "Background, font, tabs and edit box in the ZENIAL style.") })

local function chatAddonLoaded()
    local _, loaded = C_AddOns.IsAddOnLoaded("ZenialChat")
    return loaded == true
end

Schema.Add("chat", {
    { type = "text", hidden = function() return not chatAddonLoaded() end,
        text = function()
            return L("ZenialChat gestaltet die Chatfenster selbst, dieses Modul bleibt aus.",
                "ZenialChat styles the chat windows itself, so this module stays off.")
        end },
    { type = "text",
        text = function()
            return L("Position, Größe und Reiter der Chatfenster stellst du im Spiel ein.",
                "Set the position, size and tabs of the chat windows in the game.")
        end },
    { type = "header", label = L("Fenster", "Window") },
    { type = "slider", path = "modules.chat.bgAlpha", min = 0, max = 1, step = 0.05, format = "%.2f",
        label = L("Deckkraft des Hintergrunds", "Background opacity") },
    { type = "header", label = L("Schrift", "Text") },
    { type = "slider", path = "modules.chat.fontSize", min = 8, max = 18, step = 1,
        label = L("Schriftgröße", "Font size"),
        desc = L("Ersetzt die Größe aus dem Fenstermenü.", "Replaces the size from the window menu.") },
    { type = "select", path = "modules.chat.fontOutline", values = CH.OUTLINES,
        label = L("Schriftkontur", "Font outline") },
    { type = "header", label = L("Schaltflächen", "Buttons") },
    { type = "toggle", path = "modules.chat.hideButtons",
        label = L("Schaltflächen ausblenden", "Hide the buttons") },
})
