local ADDON, ns = ...

local DB, L = ns.DB, ns.L

-- Shared base of the chat module (modules.chat): defaults and the lists of Blizzard frames it restyles. The module
-- restyles the client's own chat windows; it never moves, docks, hides or re-parents a window and resizes only the main
-- window (Size.lua, off until a size is set); it never reads a
-- message and never changes a chat setting, a channel or a filter.
local CH = {
    -- Blizzard_ChatFrameBase/Mainline/FloatingChatFrame.lua: CHAT_FRAME_TEXTURES, the parts of a window's own art, named
    -- <window><part>; used only when the client's global list is missing
    TEXTURES = { "Background", "TopLeftTexture", "BottomLeftTexture", "TopRightTexture", "BottomRightTexture",
        "LeftTexture", "RightTexture", "BottomTexture", "TopTexture", "ButtonFrameBackground", "ButtonFrameTopLeftTexture",
        "ButtonFrameBottomLeftTexture", "ButtonFrameTopRightTexture", "ButtonFrameBottomRightTexture",
        "ButtonFrameLeftTexture", "ButtonFrameRightTexture", "ButtonFrameBottomTexture", "ButtonFrameTopTexture" },
    -- ChatTabArtTemplate (FloatingChatFrame.xml): keys of a tab's art. The new-message glow is left alone: it is the alert.
    TAB_ART = { "Left", "Middle", "Right", "ActiveLeft", "ActiveMiddle", "ActiveRight", "HighlightLeft", "HighlightMiddle",
        "HighlightRight" },
    -- ChatFrameEditBoxTemplate (ChatFrameEditBox.xml): the named border parts and the keys of the focus parts
    EDIT_ART = { "Left", "Right", "Mid" },
    EDIT_FOCUS = { "focusLeft", "focusMid", "focusRight" },
    EDIT_TEXTS = { "header", "headerSuffix", "languageHeader", "NewcomerHint", "prompt" },
    -- the buttons of the column next to a window: ChatFrameMenuButton (FloatingChatFrame.xml), ChatFrameChannelButton
    -- (FloatingChatFrameVoiceChat.xml, missing when the client does not load voice chat), QuickJoinToastButton
    -- (Blizzard_QuickJoin/QuickJoinToast.xml); each window's own minimize button is buttonFrame.minimizeButton
    BUTTONS = { "ChatFrameMenuButton", "ChatFrameChannelButton", "QuickJoinToastButton" },
    DEFAULT_WINDOWS = 10, -- Constants.ChatFrameConstants.MaxChatWindows (ChatConstantsDocumentation.lua)
    state = { hooked = false },
    styled = setmetatable({}, { __mode = "k" }), -- window -> own record
}
ns.Chat = CH

CH.defaults = {
    bgAlpha = 0.6,
    idleAlpha = 1,    -- opacity of the background while nothing happens in a window; bgAlpha or more: no difference
    fontSize = 14,
    fontOutline = "none",
    hideButtons = false,
    width = 0,        -- 0 = unchanged: the window keeps the width the client and the player gave it
    height = 0,       -- 0 = unchanged
    combatHeight = 0, -- 0 = the same as outside combat
}

DB.RegisterDefaults("modules.chat", CH.defaults)

CH.OUTLINES = { { "none", L("Keine", "None") }, { "thin", L("Dünn", "Thin") }, { "thick", L("Dick", "Thick") } }

-- The settings of the module (nil while the profile is not loaded).
function CH.Cfg()
    local profile = DB.profile
    local modules = profile and profile.modules
    return modules and modules.chat
end

-- The settings while the module runs, nil otherwise: every hook starts with this.
function CH.Active()
    local M = ns.ChatMod
    if M and M.active == true then
        return CH.Cfg()
    end
end

-- How many windows the client builds in advance.
function CH.WindowCount()
    local constants = _G.Constants
    local n = type(constants) == "table" and type(constants.ChatFrameConstants) == "table"
        and constants.ChatFrameConstants.MaxChatWindows
    if type(n) ~= "number" or n < 1 then
        n = _G.NUM_CHAT_WINDOWS
    end
    if type(n) ~= "number" or n < 1 then
        n = CH.DEFAULT_WINDOWS
    end
    return n
end
