local ADDON, ns = ...

local C, D, DB, L, Schema, Controls = ns.C, ns.D, ns.DB, ns.L, ns.Schema, ns.Controls
local Config = ns.Config

-- The content area of the settings window: scrolling page rows, the reset footer, module status,
-- custom pages and the live updates while the window is open.

local FOOTER_H = 40
Config.FOOTER_H = FOOTER_H
local RESET_W, RESET_LANE_W = 190, 250 -- the reset button is wider for its longer text while a lane is chosen
local CARD_INSET = Controls.CARD_INSET
local CONFIRM_SECONDS = 4

local function window()
    return Config.W
end

-- Footer ------------------------------------------------------------------------------------------------------------

local function paintReset(W)
    local confirming = W.resetConfirming
    local modified = W.resetEnabled
    local lane = Controls.lane ~= nil
    local width = lane and RESET_LANE_W or RESET_W
    if lane then
        W.resetText:SetText(confirming and L("Wirklich entfernen?", "Really remove?")
            or L("Anpassungen der Seite entfernen", "Remove adjustments of this page"))
    else
        local plain = L("Seite zurücksetzen", "Reset page")
        local entry = Config.EntryName()
        local text = plain
        if entry and entry ~= "" then
            text = string.format(L("„%s“ zurücksetzen", "Reset “%s”"), entry)
            W.resetText:SetText(text)
            local w = W.resetText:GetStringWidth()
            if type(w) == "number" and w > RESET_W - 16 then
                if w <= RESET_LANE_W - 16 then
                    width = w + 16 -- the button grows with its text, up to the lane width
                else
                    text = plain -- the long form does not fit even the widest button
                end
            end
        end
        W.resetText:SetText(confirming and L("Wirklich zurücksetzen?", "Really reset?") or text)
    end
    W.resetW = width
    W.resetButton:SetWidth(width)
    W.resetText.zuiColor = confirming and "danger" or "text"
    Controls.Paint(W.resetText)
    W.resetButton:SetAlpha(modified and 1 or 0.45)
    W.resetButton:SetEnabled(modified == true)
    Controls.StyleField(W.resetButton, nil)
    if confirming then
        W.resetButton.zuiPanel:SetBorderColor(D.color("danger"))
    end
end

function Config.UpdateFooter()
    local W = window()
    if not W or W.searching or W.active or W.offShown then
        return
    end
    if Controls.lane then
        W.resetEnabled = Config.LaneCount(Config.GetPage()) > 0
    else
        W.resetEnabled = Schema.PageModified(Config.GetPage())
    end
    if not W.resetEnabled then
        W.resetConfirming = false
    end
    paintReset(W)
end

-- The count stands left, the reset button right. The count is dropped when the footer is too narrow for both.
local function layoutFooter(W)
    if not W.footer or not W.countText then
        return
    end
    local count = W.countText
    local width = W.footer:GetWidth()
    local need = 24 + (count:GetStringWidth() or 0) + 24 + (W.resetW or (Controls.lane and RESET_LANE_W or RESET_W)) + 24
        + (W.tabs and W.tabs.copyInFooter and (W.tabs.copyInFooter + 16) or 0)
    count:SetShown(count:GetText() ~= "" and (type(width) ~= "number" or width <= 1 or width >= need))
end

function Config.LayoutFooter()
    layoutFooter(window())
end

-- "n Einstellungen": the setting rows of the page that are shown (not hidden by their own rule). Headers and texts are not settings.
local function updateCount(W)
    if Controls.lane then
        W.countText:SetText(Config.LaneCountText(Config.GetPage(), Config.EntryName()))
        layoutFooter(W)
        return
    end
    local total = 0
    for i = 1, #W.rows do
        local c = W.rows[i]
        if c.kind ~= "header" and c.kind ~= "text" and c.kind ~= "links" and not c.hiddenNow then
            total = total + 1
        end
    end
    W.countText:SetText(total > 0 and string.format(L("%d Einstellungen", "%d settings"), total) or "")
    layoutFooter(W)
end

function Config.UpdateCount()
    local W = window()
    if W and W.countText and not W.searching and not W.active then
        updateCount(W)
    end
end

local function buildFooter(W, frame)
    local footer = CreateFrame("Frame", nil, frame)
    footer:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", Config.SIDE_W, 0)
    footer:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    footer:SetHeight(FOOTER_H)
    local line = D.line(footer)
    line:SetPoint("TOPLEFT", footer, "TOPLEFT", 0, 0)
    line:SetPoint("TOPRIGHT", footer, "TOPRIGHT", 0, 0)
    local btn = CreateFrame("Button", nil, footer)
    btn:SetSize(RESET_W, Controls.Button.H)
    btn:SetPoint("RIGHT", footer, "RIGHT", -24, 0)
    Controls.Field(btn)
    local text = D.text(btn, "strong", "body")
    text:SetPoint("CENTER", btn, "CENTER", 0, 0)
    W.footer, W.resetButton, W.resetText = footer, btn, text
    local count = D.text(footer, "body", "small")
    count:SetPoint("LEFT", footer, "LEFT", 24, 0)
    count:SetJustifyH("LEFT")
    count.zuiColor = "muted"
    Controls.Paint(count)
    W.countText = count
    footer:SetScript("OnSizeChanged", function()
        layoutFooter(W)
    end)
    D.register(count, Controls.Deferred(count, function()
        Controls.Paint(count)
    end))
    layoutFooter(W)
    btn:SetScript("OnEnter", function()
        if W.resetEnabled and not W.resetConfirming then
            Controls.StyleField(btn, "hover")
        end
    end)
    btn:SetScript("OnLeave", function()
        paintReset(W)
    end)
    btn:SetScript("OnClick", function()
        if not W.resetEnabled then
            return
        end
        if not W.resetConfirming then
            W.resetConfirming = true
            W.resetToken = (W.resetToken or 0) + 1
            local token = W.resetToken
            paintReset(W)
            C_Timer.After(CONFIRM_SECONDS, function()
                if W.resetToken == token and W.resetConfirming then
                    W.resetConfirming = false
                    paintReset(W)
                end
            end)
            return
        end
        W.resetConfirming = false
        W.resetToken = (W.resetToken or 0) + 1
        if Controls.lane then
            Config.LaneResetPage(Config.GetPage())
        else
            Schema.ResetPage(Config.GetPage())
        end
        Config.UpdateFooter()
    end)
    D.register(W.footer, function()
        if Controls.suspended then
            return
        end
        paintReset(W)
    end)
end

function Config.BuildPage(W, frame)
    buildFooter(W, frame)
    local view = CreateFrame("Frame", nil, frame)
    view:SetPoint("TOPLEFT", frame, "TOPLEFT", Config.SIDE_W + 1, -Config.HEADER_H - 1)
    view:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, FOOTER_H)
    W.view = view
    W.scroll = Config.NewScroll(view)
    W.scroll.frame:SetAllPoints(view)
    -- a page of rows that comes into another width (window resized, scale changed) lays itself out again
    W.scroll.frame:HookScript("OnSizeChanged", function(frame, width)
        if #W.rows > 0 and not W.searching and not W.active and W.layoutWidth
            and math.abs((width or frame:GetWidth() or 0) - 2 * CARD_INSET - W.layoutWidth) >= 1 then
            Config.Layout()
        end
    end)
    W.host = CreateFrame("Frame", nil, frame)
    W.host:SetAllPoints(view)
    W.host:Hide()
    W.customPages = {}
    W.rowByDef = {}
end

-- Rows --------------------------------------------------------------------------------------------------------------

local function releaseRows(W)
    -- Releasing takes the focus from an edit box, which writes its text (DB.Set, ZUI_SETTING_CHANGED): the window must
    -- not lay out the rows that are being released then (Config.OnSetting).
    W.releasing = true
    local ok, err = pcall(function()
        for i = #W.rows, 1, -1 do
            Config.RowExtras.Detach(W.rows[i])
            W.rows[i]:Release()
        end
    end)
    W.releasing = false
    if not ok then
        error(err, 0)
    end
    for i = #W.rows, 1, -1 do
        W.rows[i] = nil
    end
    W.byPath, W.watchers, W.conditional, W.rowByDef, W.extraByPath = {}, {}, {}, {}, {}
end

local SECTION_TOP, SECTION_GAP, SECTION_AFTER = 12, 14, 8

-- True when the label of a row with colour fields or a menu button would keep less than MIN_LABEL in a cell: the row takes the
-- full width then (Config.Layout).
function Config.RowTooNarrow(c)
    local W = window()
    return c.extraW ~= nil and W ~= nil and type(W.cellW) == "number" and W.columns == 2
        and Controls.LabelRoom(c, W.cellW) < Controls.MIN_CELL_LABEL
end

-- Lays the rows out in a grid. A section heading (SECTION_H high, a divider under it) starts a section; the rows of a section
-- stand in pairs, left cell then right cell, when the page is wide enough for two columns (Controls.TWO_COLUMNS_MIN), else one
-- below the other. A row with `wide`, a row of a wide kind (text, links, lines), a row whose label does not fit its cell in two
-- lines and every row of a one-column page ends an open pair and takes the full width. A hidden row is left out, the next row
-- takes its place. A row is as high as its class says, a pair as the higher cell. Every shown row gets col (1 or 2), x (from
-- the inset), y, width and height.
function Config.Layout()
    local W = window()
    local child, y = W.scroll.child, SECTION_TOP
    local rowW = math.max(0, (child:GetWidth() or 0) - 2 * CARD_INSET)
    local cols = rowW >= Controls.TWO_COLUMNS_MIN and 2 or 1
    local cellW = cols == 2 and math.floor((rowW - Controls.COL_GAP) / 2) or rowW
    W.columns, W.layoutWidth, W.cellW = cols, rowW, cellW
    -- the width of a row with a link (it is a wide row): "Default: ..." next to the link depends on it (Controls.StdFits)
    if rowW > 100 then
        Controls.rowWidth = rowW
    end
    -- the links of the page line up at the widest control of a row with a link (nil: no links, nothing changes)
    local zone
    for i = 1, #W.rows do
        local c = W.rows[i]
        if c.linkOn and not c.hiddenNow then
            zone = math.max(zone or 0, Controls.RowZone(c))
        end
    end
    Controls.linkZone = zone
    Controls.linkRoom = nil
    if zone then
        local room = true
        for i = 1, #W.rows do
            if W.rows[i].linkOn and not W.rows[i].hiddenNow and not Controls.RowFits(W.rows[i]) then
                room = false
            end
        end
        Controls.linkRoom = room
    end
    for i = 1, #W.rows do
        if W.rows[i].linkOn then
            Controls.PlaceLabel(W.rows[i])
        end
    end
    local function place(c, col, x, width)
        local f = c.frame
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", child, "TOPLEFT", CARD_INSET + x, -y)
        f:SetWidth(width)
        f:Show()
        c.col, c.x, c.y, c.width = col, x, y, width
    end
    local pair, first = nil, true -- pair: the height of the open pair (the left cell is placed), nil when there is none
    for i = 1, #W.rows do
        local c = W.rows[i]
        if c.hiddenNow then
            c.frame:Hide()
        else
            if c.kind == "header" then
                if pair then
                    y, pair = y + pair, nil
                end
                if not first then
                    y = y + SECTION_GAP
                end
                c:SetSection(true)
                place(c, 1, 0, rowW)
                y = y + c.height + SECTION_AFTER
            else
                local h = c.height or Controls.Height(c.kind)
                local wide = cols == 1 or Controls.IsWide(c) or Config.RowTooNarrow(c)
                -- a long label wraps to a second line in its cell (the row keeps its height and its place); a label that
                -- two lines do not hold (or one word alone) takes the full width, measured with the font of the row
                local lines
                if not wide then
                    lines = Controls.LabelLines(c, Controls.LabelSpace(c, cellW))
                    wide = lines == nil
                end
                if wide then
                    lines = Controls.LabelLines(c, Controls.LabelSpace(c, rowW))
                end
                Controls.SetLabelWrap(c, lines == 2)
                if wide then
                    if pair then
                        y, pair = y + pair, nil
                    end
                    place(c, 1, 0, rowW)
                    y = y + h
                elseif not pair then
                    place(c, 1, 0, cellW)
                    pair = h
                else
                    place(c, 2, cellW + Controls.COL_GAP, cellW)
                    y, pair = y + math.max(pair, h), nil
                end
            end
            first = false
        end
    end
    if pair then
        y = y + pair
    end
    if Controls.lane then
        -- the room of "Default: ..." depends on the width of the cell the row stands in
        for i = 1, #W.rows do
            if W.rows[i].laneMark and not W.rows[i].hiddenNow then
                W.rows[i]:UpdateLane()
            end
        end
    end
    W.scroll:SetContentHeight(y + 20)
    updateCount(W)
end

local function short(text)
    text = tostring(text or "")
    if #text > 48 then
        return string.sub(text, 1, 47) .. "…"
    end
    return text
end

local function moduleState(m)
    -- failed and skipped count only while the switch is on; a reload note stays (the module is not fully off before it)
    local on = DB.Get("modules." .. m.id .. ".enabled") == true
    if not on and not m.needsReload then
        return L("Aus", "Off"), "muted"
    end
    if m.failed and on then
        return string.format(L("Fehlgeschlagen: %s", "Failed: %s"), short(m.reason)), "danger"
    end
    if m.needsReload then
        return L("Neustart nötig", "Needs a reload"), "warning"
    end
    if m.active then
        return L("Aktiv", "Active"), "success"
    end
    if on and m.reason then
        return string.format(L("Übersprungen: %s", "Skipped: %s"), short(m.reason)), "warning"
    end
    if on then
        return L("Wartet auf Aktivierung", "Waiting to activate"), "muted"
    end
    return L("Aus", "Off"), "muted"
end
Config.ModuleState = moduleState

-- A toggle definition for a registered module (its entry in "My changes").
function Config.ModuleDef(m)
    local id = m.id
    return {
        type = "toggle", module = id, path = "modules." .. id .. ".enabled",
        label = m.title,
        desc = m.desc ~= "" and m.desc or nil,
        set = function(value)
            ns.Modules.SetEnabled(id, value)
        end,
        reset = function()
            ns.Modules.SetEnabled(id, m.default)
        end,
        badge = function()
            return moduleState(m)
        end,
    }
end

local function bindRow(W, def)
    local c = Controls.Acquire(def.type, W.scroll.child)
    c:Bind(def)
    W.rows[#W.rows + 1] = c
    W.rowByDef[def] = c
    if def.path then
        local list = W.byPath[def.path]
        if not list then
            list = {}
            W.byPath[def.path] = list
        end
        list[#list + 1] = c
    end
    if def.watch then
        W.watchers[#W.watchers + 1] = c
    end
    if def.disabled or def.hidden then
        W.conditional[#W.conditional + 1] = c
    end
    Config.RowExtras.Attach(c) -- colour fields, "⋮" button and changed marker of the row
    return c
end

-- Header ---------------------------------------------------------------------------------------------------------------

-- Title left; the subtitle is the description of the page, a page without one shows its parent page.
local function updateHeader(W, page)
    page = Schema.GetPage(Schema.Root(page.id)) or page -- a sub page shows its main page in the header
    local crumb = Schema.Crumb(page.id)
    local sub = page.desc
    if sub == nil or sub == "" then
        local parent = crumb[#crumb - 1]
        sub = parent and parent.title or ""
    end
    W.title:SetText(page.title or page.id)
    Config.SetSubtitle(sub)
    Config.LayoutHeadModule()
end

-- Module switch in the page header ---------------------------------------------------------------------------------------------

-- The module of the main page of the shown page (a sub page stands under its main page's module), or nil.
function Config.HeadModule()
    local W = window()
    local pageId = Config.GetPage()
    if not W or W.searching or not pageId then
        return nil
    end
    local page = Schema.GetPage(Schema.Root(pageId))
    local id = page and page.module
    if id and ns.Modules and ns.Modules.Get(id) then
        return id
    end
    return nil
end

-- True while the shown page belongs to a module that is switched off in the profile (the switch decides, not the activation).
function Config.HeadModuleOff()
    local id = Config.HeadModule()
    return id ~= nil and Schema.ModuleOff(Config.GetPage())
end

local HEAD_GAP, HEAD_MAX_TITLE, HEAD_MIN_TITLE, HEAD_SPACE, HEAD_MIN_STATE = 14, 360, 120, 12, 40

function Config.BuildHeadModule(W, header)
    local frame = CreateFrame("Frame", nil, header)
    frame:SetHeight(Controls.Switch.H)
    local box = {}
    local function toggle()
        local id = W.headModule
        if id then
            ns.Modules.SetEnabled(id, DB.Get("modules." .. id .. ".enabled") ~= true)
        end
    end
    local function showTip(owner)
        local tip = _G.GameTooltip
        if tip and (W.headStateCut or W.headStateHidden) then
            tip:SetOwner(owner, "ANCHOR_BOTTOM")
            tip:SetText(W.headStateFull, 1, 1, 1, 1, true)
            tip:Show()
        end
    end
    local function hideTip()
        local tip = _G.GameTooltip
        if tip and tip.Hide then
            tip:Hide()
        end
    end
    Controls.Switch.Build(box, frame, toggle)
    -- with the state text hidden (narrow header) the switch carries it as its tooltip
    box.input:HookScript("OnEnter", function(self)
        if W.headStateHidden then
            showTip(self)
        end
    end)
    box.input:HookScript("OnLeave", hideTip)
    box.input:SetPoint("LEFT", frame, "LEFT", 0, 0)
    local state = D.text(frame, "body", "small")
    state:SetPoint("LEFT", box.input, "RIGHT", 8, 0)
    state:SetJustifyH("LEFT")
    state.zuiColor = "muted"
    Controls.Paint(state)
    state:SetWordWrap(false)
    D.register(state, function()
        Controls.Paint(state)
    end)
    -- over the state text, only while it is cut: the full text as a tooltip
    local hit = CreateFrame("Frame", nil, frame)
    hit:SetPoint("TOPLEFT", state, "TOPLEFT", 0, 2)
    hit:SetPoint("BOTTOMRIGHT", state, "BOTTOMRIGHT", 0, -2)
    hit:EnableMouse(true)
    hit:SetScript("OnEnter", showTip)
    hit:SetScript("OnLeave", hideTip)
    -- a click on the state text works like a click on the box
    hit:SetScript("OnMouseUp", toggle)
    frame:Hide()
    W.headMod, W.headSwitch, W.headState, W.headStateHit = frame, box, state, hit
end

-- Shows or hides the switch, sets its state and text, and anchors title and switch: the switch stands right of the title,
-- the title stops before it (before the lane select or the layout button when there is no switch).
function Config.LayoutHeadModule()
    local W = window()
    if not W or not W.headMod then
        return
    end
    local id = Config.HeadModule()
    W.headModule = id
    W.headStateCut, W.headStateHidden = false, false
    local right = W.headRight or W.editor.frame
    W.title:ClearAllPoints()
    W.title:SetPoint("TOPLEFT", W.header, "TOPLEFT", Config.SIDE_W + 24, -10)
    if not id then
        W.headMod:Hide()
        W.title:SetPoint("TOPRIGHT", right, "TOPLEFT", -12, 14)
        return
    end
    local x0 = Config.SIDE_W + 24
    Config.RefreshHeadModule() -- the state text uncut
    local editor = W.editor and W.editor.frame
    local zone = 14 + 28 + 10 + ((editor and editor:GetWidth()) or 120) + Config.SCALE_ZONE
    local headW = W.header:GetWidth() or 0
    local avail = headW > 0 and math.max(0, headW - x0 - zone - HEAD_SPACE) or math.huge
    local fixed = Controls.Switch.W + 8
    local text = W.headStateFull or ""
    local full = W.headState:GetStringWidth() or 0
    -- the title has priority: it keeps its whole text (up to the maximum); only the state text gives way
    local titleMin = math.max(HEAD_MIN_TITLE, math.min(W.title:GetStringWidth() or 0, HEAD_MAX_TITLE))
    -- no room even for the title minimum and a small state text: the state text goes, the switch carries it as a tooltip
    if avail < titleMin + fixed + HEAD_MIN_STATE + HEAD_GAP then
        W.headStateHidden = true
        fixed = Controls.Switch.W
        full = 0
    end
    W.headState:SetShown(not W.headStateHidden)
    W.headStateHit:SetShown(not W.headStateHidden)
    -- the state text gives way first, down to a small room of its own; the title keeps its minimum while there is room
    local room = math.max(0, math.min(full, math.max(avail - titleMin - HEAD_GAP - fixed, HEAD_MIN_STATE)))
    W.headStateCut = room < full - 0.5
    if W.headStateCut then
        local starts = {}
        for pos in string.gmatch(text, "()[^\128-\191][\128-\191]*") do
            starts[#starts + 1] = pos
        end
        local function prefix(n)
            return string.sub(text, 1, (starts[n + 1] or (#text + 1)) - 1) .. "…"
        end
        local lo, hi = 0, #starts
        while lo < hi do
            local mid = math.ceil((lo + hi) / 2)
            W.headState:SetText(prefix(mid))
            if (W.headState:GetStringWidth() or 0) <= room then
                lo = mid
            else
                hi = mid - 1
            end
        end
        W.headState:SetText(prefix(lo))
    end
    local stateW = W.headStateHidden and 0 or math.max(1, math.min(W.headState:GetStringWidth() or 0, math.max(room, 1)))
    local titleW = math.max(0, math.min(W.title:GetStringWidth() or 0, HEAD_MAX_TITLE, avail - HEAD_GAP - fixed - stateW))
    W.headState:SetWidth(stateW + 2) -- a little slack, so the client does not cut the text it was measured for
    W.headMod:SetWidth(fixed + stateW)
    W.headMod:ClearAllPoints()
    W.headMod:SetPoint("TOPLEFT", W.header, "TOPLEFT", x0 + titleW + HEAD_GAP, -16)
    W.title:SetPoint("TOPRIGHT", W.headMod, "TOPLEFT", -HEAD_GAP + 2, 6)
    W.headMod:Show()
end

function Config.RefreshHeadModule()
    local W = window()
    local id = W and W.headModule
    if not id or not W.headMod then
        return
    end
    local m = ns.Modules.Get(id)
    Controls.Switch.Set(W.headSwitch, DB.Get("modules." .. id .. ".enabled") == true)
    local text, color = moduleState(m)
    W.headStateFull = text
    W.headState:SetWidth(4096) -- measure uncut
    W.headState:SetText(text)
    W.headState.zuiColor = color
    Controls.Paint(W.headState)
end

-- The module switch of the shown page went on or off: the page is built (or replaced by the hint) at once. True when it was.
function Config.CheckModuleOff()
    local W = window()
    if not W or not W.frame:IsShown() or W.releasing or W.searching then
        return false
    end
    if Config.HeadModuleOff() ~= (W.offShown == true) then
        Config.Render()
        return true
    end
    return false
end

-- The state of a module changed (activation after combat, failure, reload note), or its switch: the header follows.
function Config.OnModuleState(id)
    local W = window()
    if W and W.frame:IsShown() and W.headModule == id then
        Config.LayoutHeadModule()
        Config.CheckModuleOff()
    end
end

-- The hint of a page whose module is off: centred in the content area. The footer is hidden then, so the hint frame reaches
-- down to the window edge (the middle of the content area without the footer gap).
local function showOffHint(W, on)
    W.offShown = on
    if not W.offHint then
        local frame = CreateFrame("Frame", nil, W.frame)
        frame:SetPoint("TOPLEFT", W.view, "TOPLEFT", 0, 0)
        frame:SetPoint("BOTTOMRIGHT", W.frame, "BOTTOMRIGHT", 0, 0)
        local text = D.text(frame, "body", "small")
        text:SetPoint("LEFT", frame, "LEFT", 40, 0)
        text:SetPoint("RIGHT", frame, "RIGHT", -40, 0)
        text:SetJustifyH("CENTER")
        text:SetWordWrap(true)
        text.zuiColor = "muted"
        Controls.Paint(text)
        D.register(text, function()
            Controls.Paint(text)
        end)
        text:SetText(L("Modul deaktiviert. Oben neben dem Namen aktivieren.", "Module disabled. Switch it on next to the name above."))
        W.offHint = { frame = frame, text = text }
    end
    W.offHint.frame:SetShown(on)
end

-- Custom pages ------------------------------------------------------------------------------------------------------------------

function Config.HideCustom()
    local W = window()
    if not W or not W.active then
        return
    end
    local entry = W.active
    W.active = nil
    if entry.obj and entry.obj.OnHide then
        entry.obj:OnHide()
    end
    entry.frame:Hide()
    W.host:Hide()
end

local function showCustom(W, pageId, custom)
    local entry = W.customPages[pageId]
    if not entry then
        local frame = CreateFrame("Frame", nil, W.host)
        frame:SetAllPoints(W.host)
        entry = { frame = frame }
        local ok, obj = pcall(custom.build, frame)
        if not ok then
            C.LogFailure("config.custom:" .. pageId, obj)
            geterrorhandler()(obj)
            obj = {}
        end
        entry.obj = type(obj) == "table" and obj or {}
        W.customPages[pageId] = entry
    end
    W.scroll.frame:Hide()
    W.footer:Hide()
    W.host:Show()
    entry.frame:Show()
    W.active = entry
    if entry.obj.OnShow then
        entry.obj:OnShow()
    end
    if entry.obj.Refresh then
        entry.obj:Refresh()
    end
end

-- One more layout pass on the next frame for the page that was just shown (the client may not have sized the scroll
-- area yet). The token makes a pass of a page that was left in the meantime do nothing.
local function deferPass(W, pageId, run)
    W.passToken = (W.passToken or 0) + 1
    local token = W.passToken
    C_Timer.After(0, function()
        if W.passToken == token and W.frame:IsShown() and not W.searching and Config.GetPage() == pageId then
            run()
        end
    end)
end

-- Render ----------------------------------------------------------------------------------------------------------------------------

-- Shows the selected page (or the search results). keepScroll keeps the scroll position.
function Config.Render(keepScroll)
    local W = window()
    if not W then
        return
    end
    local offset = keepScroll and W.scroll:GetScroll() or 0
    W.passToken = (W.passToken or 0) + 1
    Config.RowExtras.CloseMenu()
    Config.HideCustom()
    releaseRows(W)
    Config.ReleaseResults()
    Controls.CloseAll()
    W.scroll.frame:Show()
    W.focusRow = nil
    local off = Config.HeadModuleOff()
    showOffHint(W, off)
    Config.ApplyTabs()
    Config.ApplyLane()
    if W.searching then
        W.footer:Hide()
        Config.RenderResults()
        W.scroll:SetScroll(0)
        return
    end
    local pageId = Config.GetPage()
    local page = Schema.GetPage(pageId)
    updateHeader(W, page)
    if off then
        -- module off: only the hint; no rows, no custom page built, no footer
        W.scroll.frame:Hide()
        W.host:Hide()
        W.footer:Hide()
        W.scroll:SetContentHeight(0)
        return
    end
    local custom = Config.custom[pageId]
    if custom then
        showCustom(W, pageId, custom)
        local entry = W.active
        local obj = entry and entry.obj
        deferPass(W, pageId, function()
            if W.active ~= entry or not obj.Refresh then
                return
            end
            obj:Refresh()
        end)
        return
    end
    W.host:Hide()
    W.footer:Show()
    local list = Schema.Controls(pageId)
    local sec = 0 -- the number of the header the row stands under; the rows before the first header are section 0
    if page.parent and page.desc and page.desc ~= "" then
        -- the description of a sub page is not in the header (that shows the main page): first line of the content
        bindRow(W, { type = "text", text = page.desc }).sec = 0
    end
    for i = 1, #list do
        local def = list[i]
        if def.type == "header" then
            sec = sec + 1
        end
        -- the fine settings (`menu`) and colour fields (`swatch`) of a main row are not rows of the page
        if not def.menu and not def.swatch then
            bindRow(W, def).sec = sec
        end
    end
    Config.Layout()
    W.scroll:SetScroll(offset)
    W.resetConfirming = false
    Config.UpdateFooter()
    deferPass(W, pageId, function()
        Config.Layout()
        W.scroll:SetScroll(W.scroll:GetScroll())
    end)
end

function Config.ScrollToControl(def)
    local W = window()
    -- a colour field or a fine setting belongs to its main row: that row blinks, a fine setting opens the menu of the row
    local main = Schema.MainOf(def)
    local c = W and W.rowByDef[main]
    if c and not c.hiddenNow and c.y then
        W.scroll:SetScroll(c.y - 56)
        c:Flash()
        if def and def.menu and main ~= def then
            Config.RowExtras.OpenMenu(c, def)
        end
    elseif W and W.active then
        Config.ScrollToKitControl(def)
    end
end

-- Live updates while the window is open ------------------------------------------------------------------------------------------

local function watched(c, path)
    local watch = c.def and c.def.watch
    if type(watch) == "string" then
        watch = { watch }
    end
    for i = 1, #(watch or {}) do
        if string.sub(path, 1, #watch[i]) == watch[i] then
            return true
        end
    end
    return false
end

-- Only the control of the changed setting, controls that watch it, and controls with a disabled or hidden
-- function are refreshed; the page is not rebuilt.
function Config.OnSetting(path)
    local W = window()
    if not W or not W.frame:IsShown() then
        return
    end
    Config.stats.setting = Config.stats.setting + 1
    if W.releasing then
        return
    end
    if type(path) == "string" and string.match(path, "^modules%.[^%.]+%.enabled$") and Config.CheckModuleOff() then
        return
    end
    if W.searching or W.active or W.offShown or type(path) ~= "string" then
        return
    end
    local seen, relayout = {}, false
    local function refresh(c)
        if not seen[c] then
            seen[c] = true
            local was = c.hiddenNow
            c:Refresh()
            if c.hiddenNow ~= was then
                relayout = true
            end
        end
    end
    local list = W.byPath[path]
    for i = 1, #(list or {}) do
        refresh(list[i])
    end
    -- the main row of a colour field or of a fine setting of this path
    list = W.extraByPath and W.extraByPath[path]
    for i = 1, #(list or {}) do
        Config.RowExtras.Refresh(list[i])
    end
    for i = 1, #W.watchers do
        if watched(W.watchers[i], path) then
            refresh(W.watchers[i])
        end
    end
    for i = 1, #W.conditional do
        refresh(W.conditional[i])
    end
    Config.RowExtras.RefreshMenu(path)
    if relayout then
        Config.Layout()
    end
    Config.UpdateFooter()
end

-- Another font size (theme, interface size) changes the room the labels need: an open page of rows lays itself out again.
-- The fonts take their new size first (Design/Fonts.lua listens since the core loaded).
local function relayoutFonts()
    local W = window()
    if W and W.frame:IsShown() and #W.rows > 0 and W.layoutWidth
        and not (W.searching or W.active or W.offShown or W.releasing) then
        Config.Layout()
    end
end
ns.E.On("ZUI_THEME_CHANGED", relayoutFonts, "config")
ns.E.On("ZUI_SCALE_CHANGED", relayoutFonts, "config")

function Config.OnProfile()
    local W = window()
    if not W or not W.frame:IsShown() then
        return
    end
    Config.stats.profile = Config.stats.profile + 1
    W.profileName:SetText(DB.profileName or "")
    Config.ResetSearchIndex()
    Config.Render(true)
end

function Config.OnCombat()
    Config.CloseCopy() -- nothing is copied in combat
    local W = window()
    if not W or not W.frame:IsShown() then
        return
    end
    Config.stats.combat = Config.stats.combat + 1
    Config.UpdateEditorButton()
    Config.RefreshCopyLink()
    local relayout = false
    -- as OnSetting: no refresh while the rows are not the page (search results, a custom page, the module-off page, a render)
    local idle = W.searching or W.active or W.offShown or W.releasing
    for i = 1, idle and 0 or #W.conditional do
        local c = W.conditional[i]
        if c.def and c.def.disabled then
            local was = c.hiddenNow
            c:Refresh()
            relayout = relayout or c.hiddenNow ~= was
        end
    end
    if relayout then
        Config.Layout()
    end
    for i = 1, #W.rows do
        local c = W.rows[i]
        if c.def and (c.def.protected or c.def.reload) then
            c:UpdateNote()
        end
    end
end

-- The places Tab visits, in reading order (left, right, next row): the edit fields of the shown rows and the link of a row that
-- has one ("Settings").
local function tabStops(W)
    local stops = {}
    for i = 1, #W.rows do
        local row = W.rows[i]
        if row.edit and not row.hiddenNow and not row.disabled then
            stops[#stops + 1] = { row = row }
        end
        if row.linkOn and not row.hiddenNow then
            stops[#stops + 1] = { rowLink = row }
        end
    end
    return stops
end

-- The row whose link has the focus (nil: none).
local function setRowFocus(W, row)
    if W.focusRow and W.focusRow.link then
        W.focusRow.link.focused = false
        W.focusRow.link:Paint()
    end
    W.focusRow = row
    if row then
        row.link.focused = true
        row.link:Paint()
    end
end

-- Moves to the next (or previous) stop after `at` (nil: before the first); true when there is one.
local function walkTo(W, at, backwards)
    local stops = tabStops(W)
    if #stops == 0 then
        return false
    end
    local nextIndex
    if not at then
        nextIndex = backwards and #stops or 1
    elseif backwards then
        nextIndex = at == 1 and #stops or at - 1
    else
        nextIndex = at == #stops and 1 or at + 1
    end
    local target = stops[nextIndex]
    local row = target.row or target.rowLink
    local top = row.y or 0
    local bottom = top + (row.height or Controls.Height(row.kind))
    local scroll = W.scroll
    if top < scroll:GetScroll() then
        scroll:SetScroll(top - 8)
    elseif bottom > scroll:GetScroll() + scroll.frame:GetHeight() then
        scroll:SetScroll(bottom - scroll.frame:GetHeight() + 8)
    end
    if target.row then
        setRowFocus(W, nil)
        target.row.edit:SetFocus()
    else
        setRowFocus(W, target.rowLink)
    end
    return true
end

-- Tab walks over the edit fields and the links of the page.
function Controls.OnTab(c, backwards)
    local W = window()
    if not W then
        return
    end
    local stops, at = tabStops(W), nil
    for i = 1, #stops do
        if stops[i].row == c then
            at = i
        end
    end
    walkTo(W, at, backwards)
end

-- Keys of the window itself (no edit field has the focus): Tab enters the stops, Enter and Space open the link that has the
-- focus. Returns true when the key was used.
function Config.OnKey(key)
    if key == "ESCAPE" and Config.CopyOpen() then
        Config.CloseCopy() -- the first Escape closes the dialog, not the window
        return true
    end
    if key == "ESCAPE" and Config.RowExtras.MenuOpen() then
        Config.RowExtras.CloseMenu() -- and then the menu of a row
        return true
    end
    local W = window()
    if not W or W.searching or W.active or not W.frame:IsShown() then
        return false
    end
    if key == "TAB" then
        local at
        local stops = tabStops(W)
        for i = 1, #stops do
            if stops[i].rowLink and stops[i].rowLink == W.focusRow then
                at = i
            end
        end
        return walkTo(W, at, IsShiftKeyDown and IsShiftKeyDown() or false)
    end
    if (key == "ENTER" or key == "SPACE") and W.focusRow ~= nil then
        Controls.OpenLink(W.focusRow)
        return true
    end
    return false
end
