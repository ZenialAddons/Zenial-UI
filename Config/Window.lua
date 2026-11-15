local ADDON, ns = ...

local C, E, D, DB, L, Schema, Controls = ns.C, ns.E, ns.D, ns.DB, ns.L, ns.Schema, ns.Controls
local Config = ns.Config

-- The settings window: frame, chrome, geometry and the public API. Nothing is created before the first Open;
-- the navigation, search and page rendering live in WindowNav.lua and WindowPage.lua.

local DEFAULT_W, DEFAULT_H, MIN_W, MIN_H = 980, 640, 820, 520
local SIDE_W, HEADER_H = 220, 72
Config.SIDE_W, Config.HEADER_H = SIDE_W, HEADER_H

local W -- window state, nil until the first Open
local selected -- page id; remembered across opens

-- Geometry ---------------------------------------------------------------------------------------------------------

local function rootSize()
    local w, h = ns.Root:GetWidth(), ns.Root:GetHeight()
    if type(w) ~= "number" or type(h) ~= "number" or w <= 0 or h <= 0 then
        w, h = ns.Pixel.Size()
    end
    return w, h
end

local function finite(v)
    return type(v) == "number" and v == v and v > -1e6 and v < 1e6
end

-- A stored rectangle is used only when the window would still be reachable on the current screen.
local function validRect(r, rw, rh)
    if type(r) ~= "table" or not (finite(r.x) and finite(r.y) and finite(r.w) and finite(r.h)) then
        return false
    end
    if r.w < MIN_W or r.h < MIN_H or r.w > rw + 1 or r.h > rh + 1 then
        return false
    end
    if r.x + r.w < 160 or r.x > rw - 160 then
        return false
    end
    return r.y <= 0 and -r.y <= rh - 80
end
Config.ValidRect = validRect

local function applyGeometry()
    local frame = W.frame
    local rw, rh = rootSize()
    W.rootW, W.rootH = rw, rh
    local stored = DB.global and DB.global.window
    frame:ClearAllPoints()
    frame:SetResizeBounds(MIN_W, MIN_H, math.max(rw, MIN_W), math.max(rh, MIN_H))
    if validRect(stored, rw, rh) then
        frame:SetSize(stored.w, stored.h)
        frame:SetPoint("TOPLEFT", ns.Root, "TOPLEFT", stored.x, stored.y)
        W.centered = false
    else
        frame:SetSize(math.min(DEFAULT_W, math.max(MIN_W, rw - 40)), math.min(DEFAULT_H, math.max(MIN_H, rh - 40)))
        frame:SetPoint("CENTER", ns.Root, "CENTER", 0, 0)
        W.centered = true
    end
end

local function saveGeometry()
    local frame, root = W.frame, ns.Root
    local left, top, rl, rt = frame:GetLeft(), frame:GetTop(), root:GetLeft(), root:GetTop()
    if not (left and top and rl and rt) or not DB.global then
        return
    end
    local rect = { x = left - rl, y = top - rt, w = frame:GetWidth(), h = frame:GetHeight() }
    local rw, rh = rootSize()
    if not validRect(rect, rw, rh) then
        return
    end
    DB.global.window = rect
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", root, "TOPLEFT", rect.x, rect.y)
end

-- Events while open -----------------------------------------------------------------------------------------------------

local listeners = {
    ZUI_SETTING_CHANGED = function(event, path)
        return Config.OnSetting(path)
    end,
    ZUI_PROFILE_CHANGED = function()
        return Config.OnProfile()
    end,
    ZUI_SCALE_CHANGED = function()
        applyGeometry()
    end,
    PLAYER_REGEN_DISABLED = function()
        return Config.OnCombat()
    end,
    PLAYER_REGEN_ENABLED = function()
        return Config.OnCombat()
    end,
}

local function listen(on)
    for event, fn in pairs(listeners) do
        if on then
            E.On(event, fn, "config")
        else
            E.Off(event, fn)
        end
    end
end

-- Construction -------------------------------------------------------------------------------------------------------------

local function build()
    if W then
        return W
    end
    local frame = CreateFrame("Frame", "ZenialUIConfig", ns.Root)
    W = { frame = frame, rows = {}, byPath = {}, watchers = {}, conditional = {}, expanded = {} }
    Config.W = W
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetMovable(true)
    frame:SetResizable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:EnableKeyboard(true)
    frame:Hide()
    D.panel(frame, { surface = "bg", alpha = 1 })
    applyGeometry()

    -- sidebar
    local side = CreateFrame("Frame", nil, frame)
    side:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    side:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    side:SetWidth(SIDE_W)
    D.panel(side, { surface = "panel", alpha = 1, border = false, shadow = false })
    local divider = D.line(side, true)
    divider:SetPoint("TOPRIGHT", side, "TOPRIGHT", 0, 0)
    divider:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", 0, 0)
    W.side = side
    local mark = side:CreateTexture(nil, "OVERLAY")
    mark:SetTexture(D.tex.Brand)
    mark:SetSize(28, 28)
    mark:SetPoint("TOPLEFT", side, "TOPLEFT", 16, -16)
    local brand = D.text(side, "strong", "title")
    brand:SetPoint("TOPLEFT", side, "TOPLEFT", 52, -16)
    brand:SetText("ZENIAL UI")
    local version = D.text(side, "body", "small")
    version:SetPoint("TOPLEFT", side, "TOPLEFT", 52, -37)
    version:SetText(ns.version)
    W.brand, W.version = brand, version
    local profileLine = D.line(side)
    profileLine:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 12, 52)
    profileLine:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -12, 52)
    local profileTitle = D.text(side, "body", "tiny")
    profileTitle:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 16, 32)
    profileTitle:SetText(L("Aktives Profil", "Active profile"))
    local profileName = D.text(side, "strong", "body")
    profileName:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 16, 14)
    profileName:SetPoint("RIGHT", side, "RIGHT", -12, 0)
    profileName:SetJustifyH("LEFT")
    W.profileTitle, W.profileName = profileTitle, profileName

    -- header (drag handle for the whole top edge)
    local header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    header:SetHeight(HEADER_H)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    header:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        saveGeometry()
    end)
    W.header = header
    local headerLine = D.line(frame)
    headerLine:SetPoint("TOPLEFT", frame, "TOPLEFT", SIDE_W, -HEADER_H)
    headerLine:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_H)
    W.crumb = D.text(header, "body", "small")
    W.crumb:SetPoint("TOPLEFT", header, "TOPLEFT", SIDE_W + 24, -14)
    W.title = D.text(header, "strong", "title")
    W.title:SetPoint("TOPLEFT", header, "TOPLEFT", SIDE_W + 24, -30)
    W.subtitle = D.text(header, "body", "small")
    W.subtitle:SetPoint("TOPLEFT", header, "TOPLEFT", SIDE_W + 24, -52)
    W.close = Config.IconButton(header, "close", 28)
    W.close:SetPoint("TOPRIGHT", header, "TOPRIGHT", -14, -22)
    W.close:SetScript("OnClick", function()
        Config.Close()
    end)

    Config.BuildNav(W, side)
    Config.BuildSearch(W, side)

    -- "Edit layout" left of the close button, on every page
    local editor = Config.Kit.Button(header)
    editor.frame:SetPoint("RIGHT", W.close, "LEFT", -10, 0)
    W.editor = editor
    -- crumb and title stop before the button; the subtitle sits below it
    W.crumb:SetPoint("TOPRIGHT", editor.frame, "TOPLEFT", -12, 8)
    W.title:SetPoint("TOPRIGHT", editor.frame, "TOPLEFT", -12, -8)
    W.crumb:SetWordWrap(false)
    W.title:SetWordWrap(false)
    Config.UpdateEditorButton()
    Config.BuildPage(W, frame)

    -- resize grip
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    grip:SetFrameLevel(frame:GetFrameLevel() + 30)
    grip.tex = grip:CreateTexture(nil, "OVERLAY")
    D.setIcon(grip.tex, "grid")
    grip.tex:SetSize(10, 10)
    grip.tex:SetPoint("BOTTOMRIGHT", grip, "BOTTOMRIGHT", -3, 3)
    grip:SetScript("OnMouseDown", function()
        frame:StartSizing("BOTTOMRIGHT")
    end)
    grip:SetScript("OnMouseUp", function()
        frame:StopMovingOrSizing()
        saveGeometry()
    end)
    grip:SetScript("OnEnter", function()
        grip.tex:SetVertexColor(D.color("accent"))
    end)
    grip:SetScript("OnLeave", function()
        grip.tex:SetVertexColor(D.color("muted"))
    end)
    grip.tex:SetVertexColor(D.color("muted"))
    W.grip = grip

    frame:SetScript("OnShow", function()
        Config.OnShow()
    end)
    frame:SetScript("OnHide", function()
        Config.OnHide()
    end)
    frame:SetScript("OnKeyDown", function(self, key)
        local handled = false
        if key == "F" and IsControlKeyDown and IsControlKeyDown() then
            handled = true
            W.search:SetFocus()
        end
        if self.SetPropagateKeyboardInput then
            C.call(self.SetPropagateKeyboardInput, self, not handled)
        end
    end)
    UISpecialFrames[#UISpecialFrames + 1] = "ZenialUIConfig"
    return W
end

-- Enabled while the layout editor can be opened (not in combat, editor loaded).
function Config.UpdateEditorButton()
    local button = W and W.editor
    if not button then
        return
    end
    local ok = Config.Kit.EditorState()
    button:Configure({ label = L("Layout bearbeiten", "Edit layout"), enabled = ok, run = Config.Kit.OpenEditor })
end

function Config.OnShow()
    listen(true)
    Config.UpdateEditorButton()
    -- ZUI_SCALE_CHANGED is only heard while open; a resolution change while closed is caught here.
    local rw, rh = rootSize()
    if rw ~= W.rootW or rh ~= W.rootH then
        applyGeometry()
    end
    Controls.suspended = false
    if Controls.stale then
        Controls.Restyle()
    end
    W.profileName:SetText(DB.profileName or "")
    Config.RefreshNav()
end

function Config.OnHide()
    listen(false)
    Controls.CloseAll()
    Controls.suspended = true
    Config.HideCustom()
end

-- Public API ----------------------------------------------------------------------------------------------------------------

local function firstPage()
    local roots = Schema.Pages()
    for i = 1, #roots do
        if Schema.IsVisible(roots[i].id) then
            return roots[i].id
        end
    end
end

local function usable(pageId)
    return pageId ~= nil and Schema.GetPage(pageId) ~= nil and Schema.IsVisible(pageId)
end

function Config.IsOpen()
    return W ~= nil and W.frame:IsShown() == true
end

function Config.GetPage()
    return selected
end

-- Remembers the page; the window shows it right away when it is open.
function Config.Select(pageId)
    if not usable(pageId) then
        return false
    end
    selected = pageId
    if Config.IsOpen() then
        if W.search:GetText() ~= "" then
            W.search:SetText("")
            Config.SetSearch("")
        else
            Config.Render()
            Config.RefreshNav()
        end
    end
    return true
end

function Config.Open(pageId)
    if usable(pageId) then
        selected = pageId
    elseif not usable(selected) then
        selected = firstPage()
    end
    if not selected then
        ns.Print(L("Es gibt keine Einstellungsseiten.", "There are no settings pages."))
        return false
    end
    build()
    if W.search:GetText() ~= "" then
        W.search:SetText("")
        W.searching = false
        W.search:ClearFocus()
    end
    W.frame:Show()
    Config.Render()
    Config.RefreshNav()
    return true
end

function Config.Close()
    if W and W.frame:IsShown() then
        W.frame:Hide()
    end
end

function Config.Toggle()
    if Config.IsOpen() then
        Config.Close()
        return false
    end
    return Config.Open()
end

-- Opens the page that holds the setting, scrolls to it and flashes it.
function Config.Highlight(path)
    local pageId, def = Schema.Find(path)
    if not pageId then
        return false
    end
    return Config.HighlightControl(pageId, def)
end

function Config.HighlightControl(pageId, def)
    if not usable(pageId) then
        return false
    end
    selected = pageId
    Config.Open(pageId)
    Config.ScrollToControl(def)
    return true
end

-- For pages that are not driven by the schema (dashboard, profiles, performance). The page itself must still
-- be registered with Schema.Page. buildFn(content) returns an object with Refresh() and optional
-- OnShow()/OnHide().
-- opts.static: the page has no settings the search could list, so it is not built for it (its title is still found).
function Config.RegisterCustomPage(pageId, buildFn, opts)
    Config.custom[pageId] = { build = buildFn, static = opts and opts.static == true }
end
