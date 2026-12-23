local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, CH = ns.Kit, ns.Chat

local type, ipairs, pairs = type, ipairs, pairs

-- The look of the chat windows: a ZenialUI panel behind each window with its own opacity, the message font, tabs in the
-- design font with an accent line under the selected one, and an edit box with a panel and a hairline. The client's art
-- is made transparent, never removed or hidden: the windows stay where Edit Mode and the player put them, keep their
-- docking, their size and their state. Nothing here reads a message.
--
-- Work that makes frames or changes a window itself (the panels, the message font, the mouse of the buttons) runs out of
-- combat; plain regions (art, tab text and colours) are changed at any time.
local tabs = setmetatable({}, { __mode = "k" })    -- tab -> own record, so the client's tab functions find their window
local mice = setmetatable({}, { __mode = "k" })    -- button -> its mouse state as found

-- The windows -------------------------------------------------------------------------------------------------------------

-- ChatFrame1..N are built by the client in advance; popped-out whisper windows are created later and listed in
-- CHAT_FRAMES (FloatingChatFrame.lua, FCF_OpenTemporaryWindow).
function CH.Windows()
    local list, seen = {}, {}
    for i = 1, CH.WindowCount() do
        local frame = _G["ChatFrame" .. i]
        if type(frame) == "table" and not seen[frame] then
            seen[frame] = true
            list[#list + 1] = frame
        end
    end
    local names = _G.CHAT_FRAMES
    if type(names) == "table" then
        for _, name in ipairs(names) do
            local frame = type(name) == "string" and _G[name]
            if type(frame) == "table" and not seen[frame] then
                seen[frame] = true
                list[#list + 1] = frame
            end
        end
    end
    return list
end

function CH.IsWindow(frame)
    for _, window in ipairs(CH.Windows()) do
        if window == frame then
            return true
        end
    end
    return false
end

local function nameOf(frame)
    local name = type(frame.GetName) == "function" and frame:GetName()
    return type(name) == "string" and name or nil
end

local function texturesOf(frame)
    local list, parts = {}, type(_G.CHAT_FRAME_TEXTURES) == "table" and _G.CHAT_FRAME_TEXTURES or CH.TEXTURES
    local name = nameOf(frame)
    if name then
        for _, part in ipairs(parts) do
            local region = _G[name .. part]
            if type(region) == "table" then
                list[#list + 1] = region
            end
        end
    end
    return list
end

-- Art ------------------------------------------------------------------------------------------------------------------

-- The client fades this art with SetAlpha and sets its colour again on colour changes, so it also loses its vertex alpha.
function CH.HideWindowArt(frame)
    local rec = CH.styled[frame]
    if not rec or not rec.panel then
        return
    end
    for _, region in ipairs(texturesOf(frame)) do
        Kit.HideArt(region, true)
    end
end

local function hideKeys(object, keys)
    for _, key in ipairs(keys) do
        Kit.HideArt(object[key])
    end
end

-- Own frames ----------------------------------------------------------------------------------------------------------------

local function makeWindow(frame, rec)
    if not rec.host then
        local relative = type(frame.Background) == "table" and frame.Background or frame
        -- the frame of the visual design family goes round the window only (not the edit box, the tabs or the buttons)
        -- the edge follows the transparency of the window: at 0 there is no surface and no edge. The window is a reading surface
        -- (Kit.ReadingSpec): the thin edge of the family and an almost neutral body, so the text and not the area catches the eye
        rec.host, rec.panel = Kit.Host(frame, { relative = relative, surface = "bg", family = "border", quiet = true,
            familyAlpha = CH.Cfg().bgAlpha })
    end
end

local function editBoxOf(frame)
    local box = frame.editBox
    if type(box) ~= "table" then
        local name = nameOf(frame)
        box = name and _G[name .. "EditBox"]
    end
    return type(box) == "table" and box or nil
end

-- The edit box in use (it has the keyboard focus) carries the accent line under it, as the selected tab does: the client's focus
-- art is transparent, so this line says where the typing goes. Shown and hidden through the focus scripts of the box (hooked once,
-- only own textures change in them) and on every restyle; nothing runs while the box is idle.
local function editFocus(rec)
    local box, mark = rec.box, rec.editMark
    if mark and box then
        mark:SetShown(type(box.HasFocus) == "function" and box:HasFocus() == true)
    end
end

local function makeEditBox(frame, rec)
    local box = editBoxOf(frame)
    if not box or rec.editHost then
        return
    end
    rec.box = box
    rec.editHost, rec.editPanel = Kit.Host(box, { surface = "panel" })
    hideKeys(box, CH.EDIT_FOCUS)
    local name = nameOf(box)
    if name then
        for _, part in ipairs(CH.EDIT_ART) do
            Kit.HideArt(_G[name .. part])
        end
    end
    local host = rec.editHost
    rec.editMark = Kit.Line(host, "OVERLAY", 2, function(texture, px)
        texture:ClearAllPoints()
        texture:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", 0, 0)
        texture:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
        texture:SetHeight(px)
    end, "accent")
    rec.editMark:Hide()
    if type(box.HookScript) == "function" then
        local function update()
            if CH.Active() then
                editFocus(rec)
            elseif rec.editMark then
                rec.editMark:Hide()
            end
        end
        box:HookScript("OnEditFocusGained", update)
        box:HookScript("OnEditFocusLost", update)
    end
end

-- The accent line under a tab; the tab's own art is transparent.
local function makeTab(frame, rec)
    local name = nameOf(frame)
    local tab = name and _G[name .. "Tab"]
    if type(tab) ~= "table" or rec.tab then
        return
    end
    rec.tab = tab
    tabs[tab] = rec
    hideKeys(tab, CH.TAB_ART)
    local text = tab.Text or (type(tab.GetFontString) == "function" and tab:GetFontString())
    if type(text) == "table" then
        D.font(text, "strong", "small")
        rec.text = text
    end
    rec.underline = Kit.Line(tab, "OVERLAY", 2, function(texture, px)
        texture:ClearAllPoints()
        texture:SetPoint("BOTTOMLEFT", tab, "BOTTOMLEFT", 4, 3)
        texture:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", -4, 3)
        texture:SetHeight(px)
    end, "accent")
    local active = tab.ActiveLeft
    rec.underline:SetShown(type(active) == "table" and type(active.IsShown) == "function" and active:IsShown() == true)
end

-- Fonts ---------------------------------------------------------------------------------------------------------------

-- The message font and the edit box with its header texts take size and outline from the settings.
function CH.ApplyFonts(frame, rec)
    local cfg = CH.Cfg()
    if not cfg then
        return
    end
    local flags = Kit.Flags(cfg.fontOutline)
    C.guard("chat.font", Kit.SetFont, frame, "body", cfg.fontSize, flags)
    local box = rec.box
    if box then
        C.guard("chat.font.edit", Kit.SetFont, box, "body", cfg.fontSize, flags)
        for _, key in ipairs(CH.EDIT_TEXTS) do
            if type(box[key]) == "table" then
                C.guard("chat.font.edit", Kit.SetFont, box[key], "body", cfg.fontSize, flags)
            end
        end
    end
end

-- Tabs ------------------------------------------------------------------------------------------------------------------

-- Post-hook of FCFTab_UpdateColors(tab, selected): the client shows or hides the selected art and colours the text.
function CH.TabState(tab, selected)
    local rec = tabs[tab]
    if not rec or not rec.underline then
        return false
    end
    if type(selected) ~= "boolean" then
        local active = tab.ActiveLeft
        selected = type(active) == "table" and type(active.IsShown) == "function" and active:IsShown() == true
    end
    rec.underline:SetShown(selected)
    if rec.text and tab.selectedColorTable == nil then
        rec.text:SetTextColor(D.color(selected and "text" or "muted"))
    end
    hideKeys(tab, CH.TAB_ART)
    return true
end

function CH.RefreshTabs()
    for tab in pairs(tabs) do
        CH.TabState(tab)
    end
end

-- Buttons ---------------------------------------------------------------------------------------------------------------

local function buttonList()
    local list = {}
    for _, name in ipairs(CH.BUTTONS) do
        if type(_G[name]) == "table" then
            list[#list + 1] = _G[name]
        end
    end
    for _, frame in ipairs(CH.Windows()) do
        local column = frame.buttonFrame
        if type(column) == "table" and type(column.minimizeButton) == "table" then
            list[#list + 1] = column.minimizeButton
        end
    end
    return list
end

local function setMouse(button, on)
    button:EnableMouse(on)
    return true
end

-- Alpha 0 and no mouse on the column's buttons, or the state they had. Out of combat: the mouse of these frames belongs to
-- the client's restricted environment.
function CH.ApplyButtons()
    local cfg = CH.Cfg()
    if not cfg then
        return
    end
    for _, button in ipairs(buttonList()) do
        if cfg.hideButtons == true then
            if type(button.IsMouseEnabled) == "function" and mice[button] == nil then
                mice[button] = button:IsMouseEnabled() == true
            end
            C.guard("chat.buttons", Kit.HideArt, button)
            if mice[button] ~= nil then
                C.guard("chat.buttons", setMouse, button, false)
            end
        elseif Kit.IsHidden(button) then
            C.guard("chat.buttons", Kit.RestoreArt, button)
            if mice[button] ~= nil then
                C.guard("chat.buttons", setMouse, button, mice[button])
                mice[button] = nil
            end
        end
    end
end

-- The whole window ---------------------------------------------------------------------------------------------------

function CH.Style(frame)
    local rec = CH.styled[frame]
    if not rec then
        rec = {}
        CH.styled[frame] = rec
    end
    C.guard("chat.window", makeWindow, frame, rec)
    C.guard("chat.edit", makeEditBox, frame, rec)
    C.guard("chat.tab", makeTab, frame, rec)
    if rec.panel then
        C.guard("chat.art", CH.HideWindowArt, frame) -- the client's background goes only when ours is there
    end
    CH.ApplyFonts(frame, rec)
    editFocus(rec)
    if rec.panel then
        rec.panel:SetBackgroundAlpha(CH.Cfg().bgAlpha)
        Kit.FamilyAlpha(rec.host, CH.Cfg().bgAlpha)
    end
    return rec
end

-- `entering`: the registry sets the module active only after OnEnable returned.
function CH.StyleAll(entering)
    if entering ~= true and not CH.Active() then
        return
    end
    for _, frame in ipairs(CH.Windows()) do
        CH.Style(frame)
    end
    CH.ApplyButtons()
    CH.RefreshTabs()
end

-- Out of combat at once, otherwise after it; several requests become one.
function CH.Request()
    E.AfterCombat("zui_chat_style", CH.StyleAll)
end

function CH.SetBackground()
    local cfg = CH.Cfg()
    for _, rec in pairs(CH.styled) do
        if rec.panel and cfg then
            rec.panel:SetBackgroundAlpha(cfg.bgAlpha)
            Kit.FamilyAlpha(rec.host, cfg.bgAlpha)
        end
    end
end

function CH.SetFonts()
    for frame, rec in pairs(CH.styled) do
        CH.ApplyFonts(frame, rec)
    end
end
