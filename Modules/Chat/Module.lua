local ADDON, ns = ...

local C, E, L, DB = ns.C, ns.E, ns.L, ns.DB
local Kit, CH = ns.Kit, ns.Chat

local type = type

-- The chat module: restyles Blizzard's chat windows (panel, font, tabs, edit box, button column). Everything is a
-- post-hook installed once at enable; no chat function is replaced, no message is read, no filter is added. This module
-- owns the look (panel, fonts, tab art and text, button column); ZenialChat owns which tabs exist, their message groups
-- and channels, and asks ZenialUI.ModuleEnabled("chat"): while it is true ZenialChat makes no look changes. The other chat
-- addons own the windows themselves: the registry keeps this module off while one of them is loaded. There is no
-- OnDisable: switching the module off takes a reload, because the client's windows were restyled. The one exception to
-- "no window is resized": the width and the height of the main window (Size.lua), only once the player sets a size.
local M = ns.Modules.New("chat", {
    title = L("Chat", "Chat"),
    desc = L("Hintergrund, Schrift, Reiter und Eingabefeld im ZENIAL-Stil.",
        "Background, font, tabs and edit box in the ZENIAL style."),
    group = "interface",
    default = true,
    conflicts = { "Prat-3.0", "Chattynator", "Chatter", "ElvUI" },
})
ns.ChatMod = M

local function hook(name, key, fn)
    C.guard("chat.hook." .. key, function()
        _G.hooksecurefunc(name, fn)
        return true
    end)
end

local function isTab(tab)
    local name = type(tab) == "table" and type(tab.GetName) == "function" and tab:GetName()
    return type(name) == "string" and name:find("^ChatFrame%d+Tab$") ~= nil
end

-- The client also calls FCF_SetChatWindowFontSize when it copies or resets a window: only with the menu of a chat tab open
-- it is the player's choice.
local function tabMenuOpen()
    local menu = _G.Menu
    if type(menu) ~= "table" or type(menu.GetOpenMenuTags) ~= "function" then
        return false
    end
    local ok, tags = pcall(menu.GetOpenMenuTags)
    for _, tag in ipairs(ok and type(tags) == "table" and tags or {}) do
        if tag == "MENU_FCF_TAB" then
            return true
        end
    end
    return false
end

-- Each hook asks first whether the module runs. FCFTab_UpdateColors runs on every tab change, FCF_SetWindowColor when a
-- window is set up or recoloured, FCF_SetChatWindowFontSize when the player picks a size, FCF_OpenTemporaryWindow when a
-- whisper window pops out (FloatingChatFrame.lua).
local function install()
    if CH.state.hooked or type(_G.hooksecurefunc) ~= "function" then
        return
    end
    CH.state.hooked = true
    if type(_G.FCFTab_UpdateColors) == "function" then
        hook("FCFTab_UpdateColors", "tab", function(tab, selected)
            if CH.Active() and isTab(tab) and not CH.TabState(tab, selected) then
                CH.Request()
            end
        end)
    end
    if type(_G.FCF_SetWindowColor) == "function" then
        hook("FCF_SetWindowColor", "color", function(frame)
            if CH.Active() and type(frame) == "table" then
                if CH.styled[frame] then
                    C.guard("chat.art", CH.HideWindowArt, frame)
                elseif CH.IsWindow(frame) then
                    CH.Request()
                end
            end
        end)
    end
    if type(_G.FCF_SetChatWindowFontSize) == "function" then
        hook("FCF_SetChatWindowFontSize", "font", function(_, _, size)
            if not CH.Active() then
                return
            end
            if type(size) == "number" and tabMenuOpen() then
                DB.Set("modules.chat.fontSize", size) -- for every window; OnSettings applies it
            else
                E.AfterCombat("zui_chat_font", CH.SetFonts)
            end
        end)
    end
    if type(_G.FCF_OpenTemporaryWindow) == "function" then
        hook("FCF_OpenTemporaryWindow", "temporary", function()
            if CH.Active() then
                CH.Request()
            end
        end)
    end
end

local function requireClient()
    if type(_G.ChatFrame1) ~= "table" or type(_G.hooksecurefunc) ~= "function" then
        error(L("Das Chatfenster fehlt.", "The chat window is missing."))
    end
end

function M:OnEnable()
    requireClient()
    install()
    CH.StyleAll(true)
    CH.SizeEnable(self)
    CH.ApplyQuiet(true)
    self:On("ZUI_SCALE_CHANGED", Kit.Rescale)
    self:On("UI_SCALE_CHANGED", Kit.Rescale)
    -- The client keeps a font size of its own for each window and sets it again whenever it loads the chat windows.
    self:On("UPDATE_CHAT_WINDOWS", function()
        E.NextFrame("zui_chat_font", function()
            if CH.Active() then
                E.AfterCombat("zui_chat_font", CH.SetFonts)
            end
        end)
    end)
end

-- What a setting changes: the opacity the panels, size and outline the fonts, the switch the button column.
function M:OnSettings(path)
    local key = path and string.match(path, "^modules%.chat%.(.+)$")
    local ok, err = pcall(function()
        if key == nil or key == "bgAlpha" then
            CH.SetBackground()
        end
        if key == nil or key == "bgAlpha" or key == "idleAlpha" then
            CH.ApplyQuiet()
        end
        if key == nil or key == "fontSize" or key == "fontOutline" then
            E.AfterCombat("zui_chat_font", CH.SetFonts)
        end
        if key == nil or key == "width" or key == "height" or key == "combatHeight" then
            CH.ApplySize(key ~= nil)
        end
        if key == nil or key == "hideButtons" then
            E.AfterCombat("zui_chat_buttons", CH.ApplyButtons)
        end
    end)
    if not ok then
        C.LogFailure("chat.apply", err)
    end
end

function M:OnTheme()
    CH.RefreshTabs()
end
M.OnPerf = M.OnTheme
