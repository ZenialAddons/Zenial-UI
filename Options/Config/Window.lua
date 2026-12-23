local ADDON, ns = ...

local C, E, D, DB, L, Schema, Controls = ns.C, ns.E, ns.D, ns.DB, ns.L, ns.Schema, ns.Controls
local Config = ns.Config

-- The settings window: frame, chrome, geometry and the public API. Nothing is created before the first Open;
-- the navigation, search and page rendering live in WindowNav.lua and WindowPage.lua.

local DEFAULT_W, DEFAULT_H, MIN_W, MIN_H = 980, 640, 820, 520
local SIDE_W, HEADER_H = 220, 64
local EDITOR_W = 32 -- the layout button of the header is a symbol
Config.SIDE_W, Config.HEADER_H = SIDE_W, HEADER_H
Config.SIDE_SHADE = 0.22 -- black over "bg": the sidebar is the darkest surface (WindowNav.lua checks its contrast against it)
local SCALE_MIN, SCALE_MAX, SCALE_STEP = 0.80, 1.25, 0.05
local SCALE_TRACK, SCALE_BOX_W = 80, 126 -- window size slider in the header: track + percent text
Config.SCALE_ZONE = SCALE_BOX_W + 10 -- room the slider takes left of the layout button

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
-- r is in window units (unscaled); s is the window scale, the validity is measured on screen (units times s).
local function validRect(r, rw, rh, s)
    s = s or 1
    if type(r) ~= "table" or not (finite(r.x) and finite(r.y) and finite(r.w) and finite(r.h)) then
        return false
    end
    if r.w < MIN_W or r.h < MIN_H or r.w * s > rw + 1 or r.h * s > rh + 1 then
        return false
    end
    if (r.x + r.w) * s < 160 or r.x * s > rw - 160 then
        return false
    end
    return r.y <= 0 and -r.y * s <= rh - 80
end

local function clampScale(v)
    v = tonumber(v)
    if not v or v ~= v then
        return 1
    end
    v = math.max(SCALE_MIN, math.min(SCALE_MAX, v))
    return tonumber(string.format("%.2f", math.floor(v / SCALE_STEP + 0.5) * SCALE_STEP))
end

-- The window scale is account-wide (DB.global), not part of a profile.
function Config.GetWindowScale()
    local v = DB.global and DB.global.windowScale
    if type(v) ~= "number" then
        return 1
    end
    return clampScale(v)
end

local function applyGeometry()
    local frame = W.frame
    local rw, rh = rootSize()
    W.rootW, W.rootH = rw, rh
    local stored = DB.global and DB.global.window
    local s = Config.GetWindowScale()
    frame:SetScale(s)
    frame:ClearAllPoints()
    frame:SetResizeBounds(MIN_W, MIN_H, math.max(rw / s, MIN_W), math.max(rh / s, MIN_H))
    if validRect(stored, rw, rh, s) then
        frame:SetSize(stored.w, stored.h)
        frame:SetPoint("TOPLEFT", ns.Root, "TOPLEFT", stored.x, stored.y)
        W.centered = false
    else
        frame:SetSize(math.min(DEFAULT_W, math.max(MIN_W, rw / s - 40)), math.min(DEFAULT_H, math.max(MIN_H, rh / s - 40)))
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
    -- the frame's own coordinates are in window units, the root's in root units: root units / s = window units
    local s = Config.GetWindowScale()
    local rect = { x = left - rl / s, y = top - rt / s, w = frame:GetWidth(), h = frame:GetHeight() }
    local rw, rh = rootSize()
    if not validRect(rect, rw, rh, s) then
        return
    end
    DB.global.window = rect
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", root, "TOPLEFT", rect.x, rect.y)
end

-- Sets the window scale (0.80 to 1.25 in steps of 0.05), stores it account-wide and applies it. The top left corner stays
-- where it is on screen.
function Config.SetWindowScale(v)
    v = clampScale(v)
    local old = Config.GetWindowScale()
    if DB.global then
        DB.global.windowScale = v
    end
    local stored = DB.global and DB.global.window
    if W and old ~= v and not W.centered and type(stored) == "table" and finite(stored.x) and finite(stored.y) then
        stored.x, stored.y = stored.x * old / v, stored.y * old / v
    end
    if W then
        applyGeometry()
        Config.SyncScaleSlider()
        if Config.LayoutHeadModule then
            Config.LayoutHeadModule()
        end
        if W.subtitleFull then
            Config.SetSubtitle(W.subtitleFull)
        end
    end
    return v
end

-- Events while open -----------------------------------------------------------------------------------------------------

-- The sidebar follows the module state while the window is shown (otherwise it is built on the next show).
local function refreshNav()
    if W and W.frame and W.frame:IsShown() and W.nav and not W.releasing then
        Config.RefreshNav()
    end
end

local listeners = {
    ZUI_MODULE_STATE = function(event, id)
        Config.OnModuleState(id)
        refreshNav()
    end,
    ZUI_SETTING_CHANGED = function(event, path)
        if type(path) == "string" and string.match(path, "^modules%.[^%.]+%.enabled$") then
            Config.LayoutHeadModule()
            refreshNav()
        end
        Config.PreviewSoon()
        Config.TabsOnSetting(path)
        return Config.OnSetting(path)
    end,
    ZUI_PROFILE_CHANGED = function()
        local result = Config.OnProfile()
        refreshNav()
        return result
    end,
    ZUI_ADJUST_CHANGED = function(event, kind, key, path)
        Config.PreviewSoon()
        return Config.OnAdjust(kind, key, path)
    end,
    ZUI_ROLE_CHANGED = function()
        Config.PreviewSoon()
        return Config.OnLaneSwitch()
    end,
    ZUI_SITUATION_CHANGED = function()
        Config.PreviewSoon()
        return Config.OnLaneSwitch()
    end,
    ZUI_THEME_CHANGED = function()
        Config.PreviewSoon()
    end,
    ZUI_SCALE_CHANGED = function()
        applyGeometry()
    end,
    PLAYER_REGEN_DISABLED = function()
        return Config.OnCombat()
    end,
    PLAYER_REGEN_ENABLED = function()
        Config.PreviewCombat()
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
    W = { frame = frame, rows = {}, byPath = {}, watchers = {}, conditional = {}, lastTab = {}, lastPill = {} }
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
    D.panel(side, { surface = "bg", alpha = 1, border = false, shadow = false })
    -- the sidebar is the darkest surface of the window: the cards of the content are one step above the content
    local shade = side:CreateTexture(nil, "BACKGROUND", nil, -6)
    shade:SetAllPoints(side)
    shade:SetColorTexture(D.color("black"))
    shade:SetAlpha(Config.SIDE_SHADE)
    local divider = D.line(side, true)
    divider:SetPoint("TOPRIGHT", side, "TOPRIGHT", 0, 0)
    divider:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", 0, 0)
    W.side = side
    local mark = side:CreateTexture(nil, "OVERLAY")
    mark:SetTexture(D.tex.Brand)
    mark:SetSize(28, 28)
    mark:SetPoint("TOPLEFT", side, "TOPLEFT", 16, -16)
    -- brand: "ZENIAL" in gold, the name of the addon small and dimmed below it
    local brand = D.text(side, "strong", "title")
    brand:SetPoint("TOPLEFT", side, "TOPLEFT", 52, -15)
    brand:SetText("ZENIAL")
    local brandSub = D.text(side, "body", "tiny")
    brandSub:SetPoint("TOPLEFT", side, "TOPLEFT", 52, -34)
    brandSub:SetText("UI")
    local function paintBrand()
        brand:SetTextColor(D.color("accent"))
        brandSub:SetTextColor(D.color("muted"))
    end
    paintBrand()
    D.register(brand, paintBrand)
    W.brand, W.brandSub = brand, brandSub
    -- bottom left: the version under the active profile
    local profileLine = D.line(side)
    profileLine:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 12, 70)
    profileLine:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -12, 70)
    local profileTitle = D.text(side, "body", "tiny")
    profileTitle:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 16, 50)
    profileTitle:SetText(L("Aktives Profil", "Active profile"))
    local profileName = D.text(side, "strong", "body")
    profileName:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 16, 32)
    profileName:SetPoint("RIGHT", side, "RIGHT", -12, 0)
    profileName:SetJustifyH("LEFT")
    local version = D.text(side, "body", "tiny")
    version:SetPoint("BOTTOMLEFT", side, "BOTTOMLEFT", 16, 12)
    version:SetText("v" .. tostring(ns.version))
    local function paintVersion()
        version:SetTextColor(D.color("muted"))
        profileTitle:SetTextColor(D.color("muted"))
    end
    paintVersion()
    D.register(version, paintVersion)
    W.profileTitle, W.profileName, W.version = profileTitle, profileName, version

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
    header:SetScript("OnSizeChanged", function()
        if Config.LayoutHeadModule then
            Config.LayoutHeadModule()
        end
        if W.subtitleFull then
            Config.SetSubtitle(W.subtitleFull)
        end
        if W.offShown and Config.LayoutOff then
            Config.LayoutOff() -- the view of a module that is off follows the width
        end
    end)
    local headerLine = D.line(frame)
    headerLine:SetPoint("TOPLEFT", frame, "TOPLEFT", SIDE_W, -HEADER_H)
    headerLine:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_H)
    -- title left and large, the subtitle (description of the page, or the parent page) below it
    W.title = D.text(header, "strong", "display")
    W.title:SetPoint("TOPLEFT", header, "TOPLEFT", SIDE_W + 24, -10)
    W.title:SetWordWrap(false)
    W.title:SetJustifyH("LEFT")
    W.subtitle = D.text(header, "body", "small")
    W.subtitle:SetPoint("TOPLEFT", header, "TOPLEFT", SIDE_W + 24, -38)
    W.subtitle:SetWordWrap(false)
    W.subtitle:SetJustifyH("LEFT")
    local function paintSubtitle()
        W.subtitle:SetTextColor(D.color("muted"))
    end
    paintSubtitle()
    D.register(W.subtitle, paintSubtitle)
    -- over the subtitle, only while it is cut: the full text as a tooltip (the header stays the drag handle)
    local hit = CreateFrame("Frame", nil, header)
    hit:SetPoint("TOPLEFT", W.subtitle, "TOPLEFT", 0, 2)
    hit:SetPoint("BOTTOMRIGHT", W.subtitle, "BOTTOMRIGHT", 0, -2)
    hit:EnableMouse(true)
    hit:RegisterForDrag("LeftButton")
    hit:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    hit:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        saveGeometry()
    end)
    hit:SetScript("OnEnter", function(self)
        local tip = _G.GameTooltip
        if tip and W.subtitleFull and W.subtitleCut then
            tip:SetOwner(self, "ANCHOR_BOTTOM")
            tip:SetText(W.subtitleFull, 1, 1, 1, 1, true)
            tip:Show()
        end
    end)
    hit:SetScript("OnLeave", function()
        local tip = _G.GameTooltip
        if tip and tip.Hide then
            tip:Hide()
        end
    end)
    hit:Hide()
    W.subtitleHit = hit
    W.close = Config.IconButton(header, "close", 28)
    W.close:SetPoint("TOPRIGHT", header, "TOPRIGHT", -14, -22)
    W.close:SetScript("OnClick", function()
        Config.Close()
    end)

    Config.BuildNav(W, side)
    Config.BuildSearch(W, side)

    -- "Edit layout" left of the close button, on every page: a symbol button with a tooltip, so that the title keeps the room
    local editor = Config.Kit.Button(header)
    editor.frame:SetPoint("RIGHT", W.close, "LEFT", -10, 0)
    editor.icon = editor.frame:CreateTexture(nil, "OVERLAY")
    D.setIcon(editor.icon, "layout")
    editor.icon:SetSize(16, 16)
    editor.icon:SetPoint("CENTER", editor.frame, "CENTER", 0, 0)
    editor.frame:HookScript("OnEnter", function(self)
        local tip = _G.GameTooltip
        if tip then
            tip:SetOwner(self, "ANCHOR_BOTTOM")
            tip:SetText(L("Layout bearbeiten", "Edit layout"), 1, 1, 1, 1, true)
            tip:Show()
        end
    end)
    editor.frame:HookScript("OnLeave", function()
        local tip = _G.GameTooltip
        if tip and tip.Hide then
            tip:Hide()
        end
    end)
    W.editor = editor
    Config.BuildScaleSlider(header, editor.frame)
    -- title and subtitle stop before the button
    W.title:SetPoint("TOPRIGHT", W.scaleBox, "TOPLEFT", -12, 14)
    Config.UpdateEditorButton()
    Config.BuildHeadModule(W, header)
    Config.BuildPage(W, frame)
    Config.BuildTabs(W, frame)
    Config.BuildLane(W, frame, header)
    Config.BuildPreview(W, frame)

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
        elseif Config.OnKey(key) then
            handled = true
        end
        if self.SetPropagateKeyboardInput then
            C.call(self.SetPropagateKeyboardInput, self, not handled)
        end
    end)
    UISpecialFrames[#UISpecialFrames + 1] = "ZenialUIConfig"
    return W
end

-- The window size slider left of the layout button: a short track and the percentage. Dragging only moves the thumb and the
-- text; the window takes the size on release.
local function paintScaleSlider()
    local box = W and W.scaleBox
    if not box then
        return
    end
    box.rail:SetColorTexture(D.color("lineStrong"))
    box.fill:SetColorTexture(D.color("accent"))
    box.thumb:SetColorTexture(D.color(box.dragging and "accent" or "text"))
    box.pct:SetTextColor(D.color("muted"))
end

local function showScale(v)
    local box = W.scaleBox
    local frac = math.max(0, math.min(1, (v - SCALE_MIN) / (SCALE_MAX - SCALE_MIN)))
    box.fill:SetWidth(math.max(frac * SCALE_TRACK, 0.01))
    box.thumb:ClearAllPoints()
    box.thumb:SetPoint("CENTER", box.track, "LEFT", frac * SCALE_TRACK, 0)
    box.pct:SetText(string.format("%d %%", math.floor(v * 100 + 0.5)))
end

function Config.SyncScaleSlider()
    if W and W.scaleBox and not W.scaleBox.dragging then
        showScale(Config.GetWindowScale())
    end
end

local function scaleFromCursor(box)
    local x = GetCursorPosition()
    local track = box.track
    local left, width = track:GetLeft(), track:GetWidth()
    if type(x) ~= "number" or not left or not width or width <= 0 then
        return nil
    end
    local frac = math.max(0, math.min(1, (x / track:GetEffectiveScale() - left) / width))
    return clampScale(SCALE_MIN + frac * (SCALE_MAX - SCALE_MIN))
end

local function endScaleDrag(box, apply)
    if not box.dragging then
        return
    end
    box.dragging = false
    box.track:SetScript("OnUpdate", nil)
    local v = box.preview
    box.preview = nil
    paintScaleSlider()
    if apply and v then
        Config.SetWindowScale(v)
    else
        Config.SyncScaleSlider()
    end
end

function Config.BuildScaleSlider(header, editorFrame)
    local box = CreateFrame("Frame", nil, header)
    box:SetSize(SCALE_BOX_W, 26)
    box:SetPoint("RIGHT", editorFrame, "LEFT", -10, 0)
    local track = CreateFrame("Button", nil, box)
    track:SetSize(SCALE_TRACK, 26)
    track:SetPoint("LEFT", box, "LEFT", 0, 0)
    box.track = track
    box.rail = track:CreateTexture(nil, "ARTWORK")
    box.rail:SetPoint("LEFT", track, "LEFT", 0, 0)
    box.rail:SetPoint("RIGHT", track, "RIGHT", 0, 0)
    box.rail:SetHeight(4)
    box.fill = track:CreateTexture(nil, "ARTWORK", nil, 1)
    box.fill:SetPoint("LEFT", track, "LEFT", 0, 0)
    box.fill:SetHeight(4)
    box.thumb = track:CreateTexture(nil, "OVERLAY")
    box.thumb:SetSize(8, 18)
    box.pct = D.text(box, "body", "small")
    box.pct:SetPoint("LEFT", track, "RIGHT", 10, 0)
    box.pct:SetJustifyH("LEFT")
    W.scaleBox = box
    local function drag()
        if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
            endScaleDrag(box, true)
            return
        end
        local v = scaleFromCursor(box)
        if v then
            box.preview = v
            showScale(v)
        end
    end
    track:SetScript("OnMouseDown", function(_, button)
        if button and button ~= "LeftButton" then
            return
        end
        box.dragging = true
        paintScaleSlider()
        drag()
        if box.dragging then
            track:SetScript("OnUpdate", drag)
        end
    end)
    track:SetScript("OnMouseUp", function()
        endScaleDrag(box, true)
    end)
    track:HookScript("OnHide", function()
        endScaleDrag(box, false)
    end)
    track:SetScript("OnEnter", function(self)
        local tip = _G.GameTooltip
        if tip then
            tip:SetOwner(self, "ANCHOR_BOTTOM")
            tip:SetText(L("Fenstergröße", "Window size"), 1, 1, 1, 1, true)
            tip:Show()
        end
    end)
    track:SetScript("OnLeave", function()
        local tip = _G.GameTooltip
        if tip and tip.Hide then
            tip:Hide()
        end
    end)
    paintScaleSlider()
    D.register(box, paintScaleSlider)
    showScale(Config.GetWindowScale())
    W.scaleBox = box
end

-- Sets the subtitle where the header ends (the room before the layout button). It wraps to a second line when two lines fit
-- the header with the font in use, else it is cut with an ellipsis and its full text is the tooltip. While the state of a
-- module stands under the title (W.subtitleShift, Config.LayoutHeadModule) it starts after that, on one line.
local SUBTITLE_Y, SUBTITLE_WRAP_Y = 38, 37

local function stringWidth(fs)
    local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
    return type(w) == "number" and w or 0
end

function Config.SetSubtitle(text)
    if not W then
        return
    end
    text = tostring(text or "")
    W.subtitleFull, W.subtitleCut = text, false
    local fs, hit = W.subtitle, W.subtitleHit
    local shift = W.subtitleShift or 0
    local shown = shift > 0 and text ~= "" and ("· " .. text) or text
    fs:SetWordWrap(false)
    if fs.SetMaxLines then
        fs:SetMaxLines(1)
    end
    fs:SetText(shown)
    local editor = W.editor and W.editor.frame
    local room = (W.header:GetWidth() or 0) - (SIDE_W + 24) - (14 + 28 + 10 + ((editor and editor:GetWidth()) or 120) + Config.SCALE_ZONE + 14)
        - shift
    local y = SUBTITLE_Y
    W.subtitleLines = 1
    if room > 60 and stringWidth(fs) > room then
        local Kit = Config.Kit
        local lineH = fs:GetStringHeight()
        if shift == 0 and Kit and Kit.WrapLines and type(lineH) == "number" and lineH > 0
            and SUBTITLE_WRAP_Y + 2 * lineH <= HEADER_H - 1 and Kit.WrapLines(fs, shown, room) <= 2 then
            -- two lines fit: no ellipsis
            y = SUBTITLE_WRAP_Y
            W.subtitleLines = 2
            fs:SetWidth(room)
            fs:SetWordWrap(true)
            if fs.SetMaxLines then
                fs:SetMaxLines(2)
            end
        else
            local starts = {}
            for pos in string.gmatch(shown, "()[^\128-\191][\128-\191]*") do
                starts[#starts + 1] = pos
            end
            local function prefix(n)
                return string.sub(shown, 1, (starts[n + 1] or (#shown + 1)) - 1) .. "…"
            end
            local lo, hi = 0, #starts -- the most characters that fit before the ellipsis
            while lo < hi do
                local mid = math.ceil((lo + hi) / 2)
                fs:SetText(prefix(mid))
                if stringWidth(fs) <= room then
                    lo = mid
                else
                    hi = mid - 1
                end
            end
            fs:SetText(prefix(lo))
            W.subtitleCut = true
        end
    end
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", W.header, "TOPLEFT", SIDE_W + 24 + shift, -y)
    hit:SetShown(W.subtitleCut)
end

-- Enabled while the layout editor can be opened (not in combat, editor loaded).
function Config.UpdateEditorButton()
    local button = W and W.editor
    if not button then
        return
    end
    local ok = Config.Kit.EditorState()
    button:Configure({ label = L("Layout bearbeiten", "Edit layout"), enabled = ok, run = Config.Kit.OpenEditor })
    -- shown as the symbol only (the label stays as the name of the button and as its tooltip)
    button.text:Hide()
    button.frame:SetWidth(EDITOR_W)
    if button.icon then
        button.icon:SetAlpha(ok and 1 or 0.5)
    end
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
    Config.CloseCopy()
    Config.RowExtras.CloseMenu()
    Config.ResetLane() -- the next opening edits the default again
    listen(false)
    Controls.CloseAll()
    Controls.suspended = true
    Config.HideCustom()
    Config.PreviewHide()
    Config.ReleaseOffExample() -- the example of a module that is off lives only while it is shown
    -- an unapplied design choice ends with the window (nothing was written)
    if ns.VisualDesigns then
        ns.VisualDesigns.Cancel()
    end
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

-- Scroll offset of the shown page (0 while the window is not built); used to return to the same place.
function Config.GetScroll()
    return W and W.scroll and W.scroll:GetScroll() or 0
end

function Config.SetScroll(offset)
    if W and W.scroll then
        W.scroll:SetScroll(offset or 0)
    end
end

-- The page of a main page that was shown last (this session): a click on the main page in the sidebar returns to it.
local function remember(pageId)
    local root = W and pageId and Schema.Root(pageId)
    if root then
        W.lastTab[root] = pageId
        local ti = Schema.TabOf(pageId)
        local tab = ti and Schema.Tabs(root)[ti]
        if tab then
            W.lastPill[root .. "|" .. tab.key] = pageId -- a click on the tab returns to this pill
        end
    end
end

-- Remembers the page; the window shows it right away when it is open. A main page opens where Schema.Landing says (its first
-- element); `exact` shows the page itself (the chip "General", a return to the page that was shown).
function Config.Select(pageId, exact)
    pageId = pageId and Schema.Landing(pageId, exact)
    if not usable(pageId) then
        return false
    end
    selected = pageId
    remember(pageId)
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

function Config.Open(pageId, exact)
    if not Config.RowExtras then -- RowExtras.lua is new: an update that was only reloaded still has the old file list
        ns.Print(L("ZENIAL UI wurde aktualisiert. Bitte das Spiel komplett neu starten.",
            "ZENIAL UI was updated. Please restart the game."))
        return false
    end
    pageId = pageId and Schema.Landing(pageId, exact)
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
    remember(selected)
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
    if def and def.target and usable(def.target) then -- a link row (Schema.LinkRow): the result opens the page it points to
        selected = def.target
        Config.Open(def.target)
        return true
    end
    if not usable(pageId) then
        return false
    end
    selected = pageId
    Config.Open(pageId)
    if not (def and def.type == "page") then -- a page result opens the page, there is no row to scroll to
        Config.ScrollToControl(def)
    end
    return true
end

-- For pages that are not driven by the schema (dashboard, profiles, performance). The page itself must still
-- be registered with Schema.Page. buildFn(content) returns an object with Refresh() and optional
-- OnShow()/OnHide().
-- opts.static: the page has no settings the search could list, so it is not built for it (its title is still found).
function Config.RegisterCustomPage(pageId, buildFn, opts)
    Config.custom[pageId] = { build = buildFn, static = opts and opts.static == true }
    Schema.ResetTabs()
end
