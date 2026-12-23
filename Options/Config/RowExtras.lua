local ADDON, ns = ...

local D, L, Controls = ns.D, ns.L, ns.Controls
local Config = ns.Config

-- What stands around a row of the page grid besides its own control (Task 4 of the two-column settings):
--   * colour fields (`swatch` rows of the main row): up to three 18x18 fields left of the control;
--   * the "⋮" button (the `menu` rows of the main row): opens a small menu with those rows as ordinary controls;
--   * the changed marker: a 3 px bar at the left edge of the cell while the row or one of its colour fields differs from the default.
-- The marker and the dot at "⋮" follow Controls.IsModified, so with a role or situation chosen they show the adjustments.
-- The fine settings and the colour fields are no rows of the page: the main row draws them (Attach, called by the window).

local RowExtras = {}
Config.RowExtras = RowExtras

local SWATCH, GAP = 18, 4
local BTN_W, BTN_H = 14, 20
local DOT, DOT_STEP = 3, 6
local MARK_W = 3
local MENU_W, MENU_PAD, MENU_MARGIN = 360, 4, 8
local serial = 0

local function window()
    return Config.W
end

local function ownDisabled(def)
    return type(def.disabled) == "function" and def.disabled() == true
end

local function ownHidden(def)
    return type(def.hidden) == "function" and def.hidden() == true
end

-- Parts of a row --------------------------------------------------------------------------------------------------------------------

local function paintParts(c)
    local mark = c.changedMark
    if mark then
        mark:SetColorTexture(D.color("accent"))
    end
    local btn = c.menuButton
    if btn then
        local key = btn.hot and "text" or "muted"
        for i = 1, #btn.dots do
            btn.dots[i]:SetColorTexture(D.color(key))
        end
        c.menuDot:SetColorTexture(D.color("accent"))
    end
end

local function ensureMark(c)
    if c.changedMark then
        return
    end
    local mark = c.frame:CreateTexture(nil, "ARTWORK")
    mark:SetWidth(MARK_W)
    mark:SetPoint("TOPLEFT", c.frame, "TOPLEFT", 0, 0)
    mark:SetPoint("BOTTOMLEFT", c.frame, "BOTTOMLEFT", 0, 0)
    mark:Hide()
    c.changedMark = mark
    D.register(mark, Controls.Deferred(mark, function()
        paintParts(c)
    end))
    paintParts(c)
end

local function paintSwatch(owner)
    local btn, def = owner.btn, owner.def
    if not def then
        return
    end
    local r, g, b, a = Controls.ColorOf(def)
    btn.color:SetColorTexture(r, g, b, def.alpha and a or 1)
    btn.base:SetShown(def.alpha == true)
end

local function tipOf(def)
    local label = Controls.Resolve(def.label)
    local desc = Controls.Resolve(def.desc)
    local text = desc ~= "" and (label .. "\n" .. desc) or label
    -- a setting that cannot differ per role or situation says so while a lane is chosen (as a row does)
    if Controls.lane ~= nil and not Controls.CanAdjust(def) then
        if def.path and ns.DB.Adjust.Denied(def.path) then
            text = text .. "\n" .. L("Die Größe gehört zum Layout. Jede Rolle und Situation hat ihr eigenes Layout.",
                "The size belongs to the layout. Every role and situation has its own layout.")
        else
            text = text .. "\n" .. L("Gilt für alle Rollen und Situationen.", "Applies to all roles and situations.")
        end
    end
    return text
end

local function makeSwatch(c)
    serial = serial + 1
    local btn = CreateFrame("Button", nil, c.frame)
    btn:SetSize(SWATCH, SWATCH)
    Controls.Field(btn)
    btn.base = btn:CreateTexture(nil, "ARTWORK", nil, -1)
    btn.base:SetPoint("TOPLEFT", btn, "TOPLEFT", 2, -2)
    btn.base:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
    btn.base:SetColorTexture(0.3, 0.3, 0.32, 1)
    btn.color = btn:CreateTexture(nil, "ARTWORK", nil, 2)
    btn.color:SetPoint("TOPLEFT", btn, "TOPLEFT", 2, -2)
    btn.color:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", -2, 2)
    -- what the colour picker needs of a control (Controls.OpenPicker)
    local owner = { key = "zuiSwatch" .. serial, btn = btn, row = c, disabled = false }
    owner.Commit = function(self, value)
        Controls.Write(self.def, value)
        self:Refresh()
    end
    owner.Refresh = function(self)
        paintSwatch(self)
        RowExtras.Refresh(self.row)
    end
    btn.owner = owner
    btn:SetScript("OnEnter", function()
        Controls.StyleField(btn, "hover")
        c.hl:Show()
        if owner.def then
            Controls.TipOn(btn, tipOf(owner.def))
        end
    end)
    btn:SetScript("OnLeave", function()
        Controls.StyleField(btn, nil)
        c.hl:Hide()
        Controls.TipOff()
    end)
    btn:SetScript("OnClick", function()
        if owner.def and not owner.disabled then
            Controls.OpenPicker(owner)
        end
    end)
    return btn
end

local function makeMenuButton(c)
    local btn = CreateFrame("Button", nil, c.frame)
    btn:SetSize(BTN_W, BTN_H)
    btn.dots = {}
    for i = 1, 3 do
        local dot = btn:CreateTexture(nil, "ARTWORK")
        dot:SetSize(DOT, DOT)
        dot:SetPoint("CENTER", btn, "CENTER", 0, (2 - i) * DOT_STEP)
        btn.dots[i] = dot
    end
    c.menuDot = btn:CreateTexture(nil, "OVERLAY")
    c.menuDot:SetSize(5, 5)
    c.menuDot:SetPoint("TOPRIGHT", btn, "TOPRIGHT", 0, 0)
    c.menuDot:Hide()
    c.menuButton = btn
    btn:SetScript("OnEnter", function()
        btn.hot = true
        paintParts(c)
        c.hl:Show()
        Controls.TipOn(btn, L("Weitere Einstellungen", "More settings"))
    end)
    btn:SetScript("OnLeave", function()
        btn.hot = false
        paintParts(c)
        c.hl:Hide()
        Controls.TipOff()
    end)
    btn:SetScript("OnClick", function()
        if not c.extraOff then
            RowExtras.OpenMenu(c)
        end
    end)
    D.register(btn, Controls.Deferred(btn, function()
        paintParts(c)
    end))
    paintParts(c)
end

local function addOnce(list, c)
    for i = 1, #list do
        if list[i] == c then
            return
        end
    end
    list[#list + 1] = c
end

-- Draws the colour fields, the "⋮" button and the marker on the row `c` (just bound to its definition).
function RowExtras.Attach(c)
    local def = c.def
    local W = window()
    if not def or not W or c.class.bare then
        return
    end
    c.extrasOn = true
    ensureMark(c)
    c.swatchDefs, c.menuDefs = def.swatchRows or {}, def.menuRows or {}
    c.swatches = c.swatches or {}
    W.extraByPath = W.extraByPath or {}
    local function watch(d)
        if d.path then
            local list = W.extraByPath[d.path]
            if not list then
                list = {}
                W.extraByPath[d.path] = list
            end
            addOnce(list, c)
        end
        if d.disabled or d.hidden then
            addOnce(W.conditional, c)
        end
    end
    for i = 1, #c.swatchDefs do
        local btn = c.swatches[i] or makeSwatch(c)
        c.swatches[i] = btn
        btn.owner.def = c.swatchDefs[i]
        watch(c.swatchDefs[i])
    end
    for i = #c.swatchDefs + 1, #c.swatches do
        c.swatches[i].owner.def = nil
        c.swatches[i]:Hide()
    end
    if #c.menuDefs > 0 then
        if not c.menuButton then
            makeMenuButton(c)
        end
        for i = 1, #c.menuDefs do
            watch(c.menuDefs[i])
        end
    elseif c.menuButton then
        c.menuButton:Hide()
        c.menuDot:Hide()
    end
    RowExtras.Refresh(c)
end

-- The reset symbol stands left of the control, or, with colour fields, left of the leftmost field (`left`); the menu button stands
-- left of the reset symbol. Without `left` the anchor is the one Controls.build gives it.
local function placeReset(c, left)
    if not c.reset then
        return
    end
    c.reset:ClearAllPoints()
    if left then
        c.reset:SetPoint("RIGHT", left, "LEFT", -GAP, 0)
        return
    end
    local beside = c.input and not c.class.inputLeft
    c.reset:SetPoint("RIGHT", beside and c.input or c.frame, beside and "LEFT" or "RIGHT", beside and -8 or -Controls.PAD, 0)
end

-- Takes everything off the row again (before it goes back to the pool).
function RowExtras.Detach(c)
    if not c.extrasOn then
        return
    end
    c.extrasOn = false
    local W = window()
    if W and W.rowMenu and W.rowMenu.owner == c then
        RowExtras.CloseMenu()
    end
    for i = 1, #(c.swatches or {}) do
        local btn = c.swatches[i]
        Controls.CancelPicker(btn.owner)
        btn.owner.def = nil
        btn:Hide()
    end
    if c.menuButton then
        c.menuButton:Hide()
        c.menuDot:Hide()
    end
    if c.changedMark then
        c.changedMark:Hide()
    end
    c.swatchDefs, c.menuDefs, c.extraW, c.extraOff, c.extraWide = nil, nil, nil, nil, nil
    placeReset(c, nil)
    if c.zone then
        c.zone:SetWidth(Controls.RowZone(c))
    end
end

-- Colour, state, position and marker of the parts of the row: follows value, disabled and hidden of the main row and of its parts.
function RowExtras.Refresh(c)
    local def = c.def
    if not def or not c.extrasOn then
        return
    end
    local off = ownDisabled(def)
    c.extraOff = off
    local modified = Controls.IsModified(def)
    -- [menu button][reset][colour fields][control]: the fields stand directly left of the control, the last one next to it
    local beside = c.input and not c.class.inputLeft
    local anchor, anchorPoint, gap = c.frame, "RIGHT", -Controls.PAD
    if beside then
        anchor, anchorPoint, gap = c.input, "LEFT", -8
    end
    local width, leftmost = 0, nil
    for i = #c.swatchDefs, 1, -1 do
        local btn = c.swatches[i]
        local sdef = c.swatchDefs[i]
        local owner = btn.owner
        if ownHidden(sdef) then
            btn:Hide()
        else
            owner.disabled = off or ownDisabled(sdef) or (Controls.lane ~= nil and not Controls.CanAdjust(sdef))
            btn:SetEnabled(not owner.disabled)
            btn:SetAlpha(owner.disabled and 0.5 or 1)
            btn:ClearAllPoints()
            btn:SetPoint("RIGHT", anchor, anchorPoint, gap, 0)
            btn:Show()
            paintSwatch(owner)
            anchor, anchorPoint, gap = btn, "LEFT", -GAP
            leftmost = btn
            width = width + SWATCH + GAP
        end
        if Controls.IsModified(sdef) then
            modified = true
        end
    end
    placeReset(c, leftmost)
    local menuModified, menuShown = false, false
    if #c.menuDefs > 0 then
        for i = 1, #c.menuDefs do
            if not ownHidden(c.menuDefs[i]) then
                menuShown = true
            end
            if Controls.IsModified(c.menuDefs[i]) then
                menuModified = true
            end
        end
        c.menuButton:ClearAllPoints()
        c.menuButton:SetPoint("RIGHT", c.reset, "LEFT", -GAP, 0)
        c.menuButton:SetEnabled(not off)
        c.menuButton:SetAlpha(off and 0.5 or 1)
        c.menuButton:SetShown(menuShown)
        c.menuDot:SetShown(menuShown and menuModified)
        if menuShown then
            width = width + BTN_W + GAP
        end
    end
    c.extraW = width > 0 and width or nil
    if c.laneMark then
        c:UpdateLane() -- sets the width of the zone with the room of "Default: ..."
    elseif c.zone then
        c.zone:SetWidth(Controls.RowZone(c))
    end
    -- a row whose label would be squeezed in a cell takes the whole width (Config.Layout)
    local wide = Config.RowTooNarrow(c)
    if wide ~= (c.extraWide == true) then
        c.extraWide = wide
        if window() and window().columns then
            Config.Layout()
        end
    end
    c.changedMark:SetShown(modified == true)
    local W = window()
    local menu = W and W.rowMenu
    if menu and menu.owner == c and (c.hiddenNow or off) then
        RowExtras.CloseMenu()
    end
end

-- Refreshes the parts of every row of the page (a role or situation was chosen, the profile changed).
function RowExtras.RefreshAll()
    local W = window()
    if not W then
        return
    end
    for i = 1, #W.rows do
        RowExtras.Refresh(W.rows[i])
    end
    RowExtras.RefreshMenu()
end

-- The menu --------------------------------------------------------------------------------------------------------------------------

local function ensureMenu(W)
    if W.rowMenu then
        return W.rowMenu
    end
    -- The menu hangs under the root, as the list of a select does, not under the window: the window is a toplevel frame that
    -- the client raises on a click into it, and that raise would lift the menu over the list (level 20). It takes the scale of
    -- the window (placeMenu). Its rows come from a pool of its own and were built under it: a row of the shared pool keeps the
    -- level it had on the page (Controls.Acquire) and could lie below the menu or above the list.
    local frame = CreateFrame("Frame", nil, ns.Root)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(10)
    frame:EnableMouse(true)
    frame:SetWidth(MENU_W)
    frame:Hide()
    D.panel(frame, { surface = "raised" })
    -- below the list popup of a select inside the menu (its catcher has level 1), above the window
    local catcher = CreateFrame("Button", nil, ns.Root)
    catcher:SetAllPoints(ns.Root)
    catcher:SetFrameStrata("FULLSCREEN_DIALOG")
    catcher:SetFrameLevel(0)
    catcher:EnableMouse(true)
    catcher:Hide()
    catcher:SetScript("OnMouseDown", function()
        RowExtras.CloseMenu()
    end)
    W.rowMenu = { frame = frame, catcher = catcher, rows = {}, byDef = {}, owner = nil, pool = {} }
    return W.rowMenu
end

function RowExtras.MenuOpen()
    local W = window()
    return W ~= nil and W.rowMenu ~= nil and W.rowMenu.owner ~= nil
end

function RowExtras.CloseMenu()
    local W = window()
    local menu = W and W.rowMenu
    if not menu or not menu.owner then
        return
    end
    local owner = menu.owner
    menu.owner = nil
    menu.frame:Hide()
    menu.catcher:Hide()
    -- releasing takes the focus from an edit box, which writes its text: the page follows (Config.OnSetting) as for any change
    local ok, err = pcall(function()
        for i = #menu.rows, 1, -1 do
            menu.rows[i]:Release()
        end
    end)
    menu.rows, menu.byDef = {}, {}
    if not ok then
        error(err, 0)
    end
    if owner.extrasOn then
        RowExtras.Refresh(owner)
    end
    Config.UpdateFooter()
end

-- Stacks the rows (a hidden row leaves no gap), sizes the menu and holds it inside the window below the button.
local function layoutMenu(menu)
    local y = MENU_PAD
    for i = 1, #menu.rows do
        local r = menu.rows[i]
        if r.hiddenNow then
            r.frame:Hide()
        else
            r.frame:ClearAllPoints()
            r.frame:SetPoint("TOPLEFT", menu.frame, "TOPLEFT", MENU_PAD, -y)
            r.frame:SetWidth(MENU_W - 2 * MENU_PAD)
            r.width = MENU_W - 2 * MENU_PAD -- the room of "Default: ..." depends on it
            r.frame:Show()
            if r.laneMark then
                r:UpdateLane()
            end
            y = y + (r.height or Controls.ROW_H)
        end
    end
    local height = y + MENU_PAD
    menu.frame:SetHeight(height)
    menu.height = height
end

local function placeMenu(W, menu, btn)
    local frame = menu.frame
    frame:SetScale(W.frame:GetScale()) -- both hang under the root: the menu is as large as the window
    frame:ClearAllPoints()
    local wl, wr, wt, wb = W.frame:GetLeft(), W.frame:GetRight(), W.frame:GetTop(), W.frame:GetBottom()
    local br, bb = btn:GetRight(), btn:GetBottom()
    if type(wl) == "number" and type(wr) == "number" and type(wt) == "number" and type(wb) == "number"
        and type(br) == "number" and type(bb) == "number" then
        local left = math.max(wl + MENU_MARGIN, math.min(br - MENU_W, wr - MENU_W - MENU_MARGIN))
        local top = math.min(bb - 2, wt - Config.HEADER_H - 4)
        top = math.max(top, wb + menu.height + MENU_MARGIN)
        top = math.min(top, wt - MENU_MARGIN)
        frame:SetPoint("TOPLEFT", W.frame, "TOPLEFT", left - wl, top - wt)
    else
        frame:SetPoint("TOPRIGHT", btn, "BOTTOMRIGHT", 0, -2)
    end
end

-- Opens the menu of the row (a click on the open menu's button closes it). `focusDef`: a row of the menu that blinks.
function RowExtras.OpenMenu(c, focusDef)
    local W = window()
    if not W or not c or not c.extrasOn or #c.menuDefs == 0 or c.hiddenNow or c.extraOff then
        return false
    end
    local menu = ensureMenu(W)
    if menu.owner == c then
        if not focusDef then
            RowExtras.CloseMenu()
            return false
        end
    else
        RowExtras.CloseMenu()
        Controls.CloseAll()
        menu.owner = c
        for i = 1, #c.menuDefs do
            local def = c.menuDefs[i]
            local r = Controls.Acquire(def.type, menu.frame, menu.pool)
            r.extraW = nil
            r.width = MENU_W - 2 * MENU_PAD
            r:Bind(def)
            menu.rows[i] = r
            menu.byDef[def] = r
        end
        layoutMenu(menu)
        placeMenu(W, menu, c.menuButton)
        menu.catcher:Show()
        menu.frame:Show()
    end
    local r = focusDef and menu.byDef[focusDef]
    if r then
        r:Flash()
    end
    return true
end

-- The rows of the open menu follow the change of `path` (nil: all with a rule), and the menu stacks them again.
function RowExtras.RefreshMenu(path)
    local menu = window() and window().rowMenu
    if not menu or not menu.owner then
        return
    end
    for i = 1, #menu.rows do
        local r = menu.rows[i]
        local def = r.def
        if def and (path == nil or def.path == path or def.disabled or def.hidden) then
            r:Refresh()
        end
    end
    layoutMenu(menu)
    local W = window()
    if menu.owner.menuButton and menu.owner.menuButton:IsShown() then
        placeMenu(W, menu, menu.owner.menuButton) -- the height may have changed
    end
end

-- The rows refresh themselves through Controls.Refresh: the parts of a row follow every refresh of it.
Controls.OnRefreshed = function(c)
    if c.extrasOn then
        RowExtras.Refresh(c)
    end
end
