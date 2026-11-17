local ADDON, ns = ...

local C, D, DB, L, Schema, Controls = ns.C, ns.D, ns.DB, ns.L, ns.Schema, ns.Controls
local Config = ns.Config

-- The content area of the settings window: scrolling page rows, the reset footer, module status,
-- custom pages and the live updates while the window is open.

local FOOTER_H = 40
local CARD_INSET, CARD_TOP, CARD_BOTTOM = Controls.CARD_INSET, Controls.CARD_TOP, Controls.CARD_BOTTOM
local CONFIRM_SECONDS = 4

local function window()
    return Config.W
end

-- Footer ------------------------------------------------------------------------------------------------------------

local function paintReset(W)
    local confirming = W.resetConfirming
    local modified = W.resetEnabled
    W.resetText:SetText(confirming and L("Wirklich zurücksetzen?", "Really reset?") or L("Seite zurücksetzen", "Reset page"))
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
    if not W or W.searching or W.active then
        return
    end
    W.resetEnabled = Schema.PageModified(Config.GetPage())
    if not W.resetEnabled then
        W.resetConfirming = false
    end
    paintReset(W)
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
    btn:SetSize(190, Controls.Button.H)
    btn:SetPoint("RIGHT", footer, "RIGHT", -24, 0)
    Controls.Field(btn)
    local text = D.text(btn, "strong", "body")
    text:SetPoint("CENTER", btn, "CENTER", 0, 0)
    W.footer, W.resetButton, W.resetText = footer, btn, text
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
        Schema.ResetPage(Config.GetPage())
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
    W.cardPool = Controls.CardPool(W.scroll.child)
    W.host = CreateFrame("Frame", nil, frame)
    W.host:SetAllPoints(view)
    W.host:Hide()
    W.customPages = {}
    W.rowByDef = {}
end

-- Rows --------------------------------------------------------------------------------------------------------------

local function releaseRows(W)
    for i = #W.rows, 1, -1 do
        W.rows[i]:Release()
    end
    for i = #W.rows, 1, -1 do
        W.rows[i] = nil
    end
    W.byPath, W.watchers, W.conditional, W.rowByDef = {}, {}, {}, {}
end

-- Lays the rows out in section cards: a header and the rows up to the next header share one card, rows before the
-- first header and the rows after the module head form cards without a title. A card stands CARD_TOP below the end of
-- the card before it, which is CARD_BOTTOM deeper than its last row; rows and headers are inset by CARD_INSET.
function Config.Layout()
    local W = window()
    local child, y = W.scroll.child, 0
    local pool, card = W.cardPool, nil
    pool:Reset()
    W.cards = {}
    local function open(top)
        card = pool:Open(top)
        card.rows = {}
        W.cards[#W.cards + 1] = card
    end
    local function close()
        if card then
            pool:Close(card, y + CARD_BOTTOM)
            card = nil
        end
    end
    for i = 1, #W.rows do
        local c = W.rows[i]
        local f = c.frame
        c.card = nil
        if c.hiddenNow then
            f:Hide()
        else
            if c.kind == "header" then
                close()
                open(y + CARD_TOP)
            elseif not card then
                y = y + CARD_TOP
                open(y)
                y = y + CARD_BOTTOM
            end
            card.rows[#card.rows + 1] = c
            c.card = card
            f:ClearAllPoints()
            f:SetPoint("TOPLEFT", child, "TOPLEFT", CARD_INSET, -y)
            f:SetPoint("TOPRIGHT", child, "TOPRIGHT", -CARD_INSET, -y)
            f:Show()
            c.y = y
            y = y + (c.height or Controls.Height(c.kind))
            if c.cardLast then
                close()
            end
        end
    end
    close()
    W.scroll:SetContentHeight(y + CARD_BOTTOM + 20)
end

local function short(text)
    text = tostring(text or "")
    if #text > 48 then
        return string.sub(text, 1, 47) .. "…"
    end
    return text
end

local function moduleState(m)
    if m.failed then
        return string.format(L("Fehlgeschlagen: %s", "Failed: %s"), short(m.reason)), "danger"
    end
    if m.needsReload then
        return L("Neustart nötig", "Needs a reload"), "warning"
    end
    if m.active then
        return L("Aktiv", "Active"), "success"
    end
    if m.enabled and m.reason then
        return string.format(L("Übersprungen: %s", "Skipped: %s"), short(m.reason)), "warning"
    end
    if m.enabled then
        return L("Wartet auf Aktivierung", "Waiting to activate"), "muted"
    end
    return L("Aus", "Off"), "muted"
end
Config.ModuleState = moduleState

-- A toggle definition for a registered module (status strip of module pages and the Modules page).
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

local function bindRow(W, def, cardLast)
    local c = Controls.Acquire(def.type, W.scroll.child)
    c.cardLast = cardLast == true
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
    return c
end

-- Header ---------------------------------------------------------------------------------------------------------------

-- Title left; the subtitle is the description of the page, a page without one shows its parent page.
local function updateHeader(W, page)
    local crumb = Schema.Crumb(page.id)
    local sub = page.desc
    if sub == nil or sub == "" then
        local parent = crumb[#crumb - 1]
        sub = parent and parent.title or ""
    end
    W.title:SetText(page.title or page.id)
    Config.SetSubtitle(sub)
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

local function firstShownRow(W)
    for i = 1, #W.rows do
        if not W.rows[i].hiddenNow then
            return W.rows[i].frame
        end
    end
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
    Config.HideCustom()
    releaseRows(W)
    Config.ReleaseResults()
    Controls.CloseAll()
    W.scroll.frame:Show()
    if W.searching then
        W.footer:Hide()
        Config.RenderResults()
        W.scroll:SetScroll(0)
        return
    end
    local pageId = Config.GetPage()
    local page = Schema.GetPage(pageId)
    updateHeader(W, page)
    local custom = Config.custom[pageId]
    if custom then
        showCustom(W, pageId, custom)
        local entry = W.active
        local obj = entry and entry.obj
        local first = obj and obj.scroll and Config.MeasureScroll(obj.scroll, pageId, obj.flow and obj.flow.first)
        deferPass(W, pageId, function()
            if W.active ~= entry or not obj.Refresh then
                return
            end
            obj:Refresh()
            if first then
                Config.RecordScrollPasses(first, Config.MeasureScroll(obj.scroll, pageId, obj.flow and obj.flow.first))
            end
        end)
        return
    end
    W.host:Hide()
    W.footer:Show()
    if page.module and ns.Modules and ns.Modules.Get(page.module) then
        bindRow(W, Config.ModuleDef(ns.Modules.Get(page.module)), true) -- the module head is a card of its own
    end
    local list = Schema.Controls(pageId)
    for i = 1, #list do
        bindRow(W, list[i])
    end
    Config.Layout()
    W.scroll:SetScroll(offset)
    W.resetConfirming = false
    Config.UpdateFooter()
    local first = Config.MeasureScroll(W.scroll, pageId, firstShownRow(W))
    deferPass(W, pageId, function()
        Config.Layout()
        W.scroll:SetScroll(W.scroll:GetScroll())
        Config.RecordScrollPasses(first, Config.MeasureScroll(W.scroll, pageId, firstShownRow(W)))
    end)
end

function Config.ScrollToControl(def)
    local W = window()
    local c = W and W.rowByDef[def]
    if c and not c.hiddenNow and c.y then
        W.scroll:SetScroll(c.y - 56)
        c:Flash()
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
    if W.searching or W.active or type(path) ~= "string" then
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
    for i = 1, #W.watchers do
        if watched(W.watchers[i], path) then
            refresh(W.watchers[i])
        end
    end
    for i = 1, #W.conditional do
        refresh(W.conditional[i])
    end
    if relayout then
        Config.Layout()
    end
    Config.UpdateFooter()
end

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
    local W = window()
    if not W or not W.frame:IsShown() then
        return
    end
    Config.stats.combat = Config.stats.combat + 1
    Config.UpdateEditorButton()
    for i = 1, #W.rows do
        local c = W.rows[i]
        if c.def and (c.def.protected or c.def.reload) then
            c:UpdateNote()
        end
    end
end

-- Tab walks over the edit fields of the page.
function Controls.OnTab(c, backwards)
    local W = window()
    if not W then
        return
    end
    local fields, at = {}, nil
    for i = 1, #W.rows do
        local row = W.rows[i]
        if row.edit and not row.hiddenNow and not row.disabled then
            fields[#fields + 1] = row
            if row == c then
                at = #fields
            end
        end
    end
    if #fields == 0 then
        return
    end
    local nextIndex
    if not at then
        nextIndex = backwards and #fields or 1
    elseif backwards then
        nextIndex = at == 1 and #fields or at - 1
    else
        nextIndex = at == #fields and 1 or at + 1
    end
    local target = fields[nextIndex]
    local top, bottom = target.y or 0, (target.y or 0) + (target.height or Controls.Height(target.kind))
    local scroll = W.scroll
    if top < scroll:GetScroll() then
        scroll:SetScroll(top - 8)
    elseif bottom > scroll:GetScroll() + scroll.frame:GetHeight() then
        scroll:SetScroll(bottom - scroll.frame:GetHeight() + 8)
    end
    target.edit:SetFocus()
end
