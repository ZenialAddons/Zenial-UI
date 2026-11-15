local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local CH = ns.Chat

-- Settings page of the chat module. Every default under modules.chat has exactly one control.
Schema.Page({ id = "chat", order = 120, icon = "chat", module = "chat",
    title = L("Chat", "Chat"),
    desc = L("Gestaltet Blizzards Chatfenster im ZENIAL-Stil: Hintergrund, Schrift, Reiter und Eingabefeld.",
        "Restyles Blizzard's chat windows in the ZENIAL style: background, font, tabs and edit box.") })

local function chatAddonLoaded()
    local _, loaded = C_AddOns.IsAddOnLoaded("ZenialChat")
    return loaded == true
end

Schema.Add("chat", {
    { type = "text", hidden = function() return not chatAddonLoaded() end,
        text = function()
            return L("ZenialChat ist geladen und gestaltet die Chatfenster selbst; dieses Modul bleibt dann aus.",
                "ZenialChat is loaded and styles the chat windows itself; this module then stays off.")
        end },
    { type = "text",
        text = function()
            return L("Position, Größe und Reiter der Chatfenster stellst du wie gewohnt im Spiel ein; das Modul ändert nur das Aussehen.",
                "Set the position, size and tabs of the chat windows as usual in the game; the module only changes the look.")
        end },
    { type = "header", label = L("Fenster", "Window") },
    { type = "slider", path = "modules.chat.bgAlpha", min = 0, max = 1, step = 0.05, format = "%.2f",
        label = L("Deckkraft des Hintergrunds", "Background opacity"),
        desc = L("Legt fest, wie deckend der Hintergrund hinter den Chatfenstern und dem Eingabefeld ist.",
            "Sets how opaque the background behind the chat windows and the edit box is.") },
    { type = "header", label = L("Schrift", "Text") },
    { type = "slider", path = "modules.chat.fontSize", min = 8, max = 18, step = 1,
        label = L("Schriftgröße", "Font size"),
        desc = L("Legt die Größe der Nachrichten in allen Chatfenstern fest und ersetzt die Größe aus dem Fenstermenü.",
            "Sets the size of the messages in all chat windows and replaces the size from the window menu.") },
    { type = "select", path = "modules.chat.fontOutline", values = CH.OUTLINES,
        label = L("Schriftkontur", "Font outline"),
        desc = L("Legt fest, ob die Schrift eine dünne oder dicke Kontur bekommt.",
            "Sets whether the text gets a thin or a thick outline.") },
    { type = "header", label = L("Schaltflächen", "Buttons") },
    { type = "toggle", path = "modules.chat.hideButtons",
        label = L("Schaltflächen ausblenden", "Hide the buttons"),
        desc = L("Blendet die Schaltflächen neben dem Chatfenster aus; sie lassen sich wieder einblenden.",
            "Hides the buttons next to the chat window; they can be shown again.") },
})
