local ADDON, ns = ...

local L, DB, C = ns.L, ns.DB, ns.C
local Editor = ns.Editor
local Panel = Editor and Editor.Panel
if not Panel then
    return -- the panel file is not loaded (tests that leave out editor files)
end
local View = Editor.View

local floor, max, min = math.floor, math.max, math.min

-- The settings section of the side bar: a module registers a few of its own settings for a layout item
-- (Panel.RegisterSettings) and the bar shows them under the connection. The change goes the way of the settings
-- page (DB.Set, the module applies it itself). It is not an undo step of the editor: the layout history covers
-- position and size only. Built on first use, with the widgets of the settings pages (Config.Kit).
--
-- provider() returns the entries { key, label, kind = "number" | "toggle" | "select", min, max, step, values,
-- get(), set(value) }; an entry whose get() gives nil is left out. `values` of a select: { { value, label } }.
local Settings = {}
Panel.Settings = Settings

local providers = {} -- layout id -> { provider, page }
local pool = {} -- one row per shown entry: { label, number, toggle, select, entry }
local allLink
local shownCount = 0

-- Registers (or replaces) the settings of one layout item; `page` is the settings page that has all of them.
function Panel.RegisterSettings(id, provider, page)
    providers[id] = { provider = provider, page = page }
end

-- An entry for a number stored at a settings path; the module reacts to DB.Set like it does to the settings page.
function Panel.PathEntry(key, label, path, lo, hi, step)
    return { key = key, label = label, kind = "number", min = lo, max = hi, step = step or 1,
        get = function()
            return DB.Base(path) -- what DB.Set below writes, not the value of an adjustment in force
        end,
        set = function(value)
            DB.Set(path, value)
        end }
end

local function shared()
    return Panel.Shared
end

local function afterChange()
    -- the element may have a new size: the overlay and the handles follow
    View.Refresh()
    Panel.Refresh()
end

local function apply(r, value)
    local e = r.entry
    if not e or C.inCombat() then
        return
    end
    e.set(value)
    afterChange()
end

local function clampNumber(e, n)
    if e.step and e.step > 0 then
        n = floor(n / e.step + 0.5) * e.step
    end
    if e.min then
        n = max(n, e.min)
    end
    if e.max then
        n = min(n, e.max)
    end
    return n
end

local function newRow(index)
    local S = shared()
    local Kit = S.kit()
    local frame = S.frame()
    local r = { index = index }
    r.label = Kit.Text(frame, "body", "small", "muted", "LEFT")
    pool[index] = r
    return r
end

local function numberWidget(r)
    if r.number then
        return r.number
    end
    local S = shared()
    local e = S.kit().Edit(S.frame(), S.FIELD_W, "")
    r.number = e
    local function commit()
        if r.escaped then
            r.escaped = false
        elseif r.entry and e:GetText() ~= r.shown then
            local n = S.parse(e:GetText())
            if n then
                apply(r, clampNumber(r.entry, n))
                return
            end
        end
        Panel.Refresh()
    end
    e.onEnter = commit
    e.edit:HookScript("OnEditFocusLost", commit)
    e.edit:SetScript("OnEscapePressed", function(self)
        r.escaped = true
        self:ClearFocus()
        r.escaped = false
        Panel.Refresh()
    end)
    return e
end

local function toggleWidget(r)
    r.toggle = r.toggle or shared().kit().Switch(shared().frame())
    return r.toggle
end

local function selectWidget(r)
    if not r.select then
        local S = shared()
        r.select = S.kit().Select(S.frame(), 124)
        r.select.frame:HookScript("OnClick", S.raisePopup)
    end
    return r.select
end

local function widgetOf(r)
    local kind = r.entry.kind
    if kind == "number" then
        return numberWidget(r)
    elseif kind == "toggle" then
        return toggleWidget(r)
    end
    return selectWidget(r)
end

local function hideAll()
    for i = 1, #pool do
        local r = pool[i]
        r.entry = nil
        r.label:Hide()
        for _, w in ipairs({ "number", "toggle", "select" }) do
            if r[w] then
                r[w].frame:Hide()
            end
        end
    end
    if allLink then
        allLink.frame:Hide()
    end
end

-- The text link at the bottom of the bar that opens the page with all settings of the element.
local function link(page)
    local S = shared()
    if not allLink then
        local Kit = S.kit()
        local b = CreateFrame("Button", nil, S.frame())
        local text = Kit.Text(b, "body", "small", "accent", "LEFT")
        text:SetPoint("LEFT", b, "LEFT", 0, 0)
        text:SetText(L("Alle Einstellungen öffnen", "Open all settings"))
        b:SetSize(text:GetStringWidth() + 2, 18)
        b:SetScript("OnEnter", function()
            Kit.SetColor(text, "text")
        end)
        b:SetScript("OnLeave", function()
            Kit.SetColor(text, "accent")
        end)
        allLink = { frame = b, text = text }
    end
    allLink.frame:ClearAllPoints()
    allLink.frame:SetPoint("BOTTOMLEFT", S.frame(), "BOTTOMLEFT", S.PAD, S.PAD)
    allLink.frame:SetScript("OnClick", function()
        -- the settings window lies below the editor's stage: the editor closes first
        if ns.Editor and ns.Editor.Close then
            ns.Editor.Close()
        end
        ns.Config.Open(page)
    end)
    allLink.frame:Show()
end

local function validKind(kind)
    return kind == "number" or kind == "toggle" or kind == "select"
end

-- Entries of the shown element that can be shown now.
local function collect(id)
    local reg = providers[id]
    local list = {}
    if not reg then
        return list
    end
    local ok, entries = pcall(reg.provider)
    if not ok or type(entries) ~= "table" then
        return list
    end
    for _, e in ipairs(entries) do
        if type(e) == "table" and validKind(e.kind) and type(e.get) == "function" and type(e.set) == "function"
            and e.get() ~= nil then
            list[#list + 1] = e
        end
    end
    return list
end

-- Lays the section out from `y` (top offset in the bar) and returns the offset below it. Nothing registered, or
-- nothing to show: no section and `y` comes back unchanged.
function Settings.Arrange(id, y)
    local S = shared()
    local frame = S.frame()
    hideAll()
    shownCount = 0
    local list = collect(id)
    if #list == 0 then
        return y
    end
    y = S.heading("settings", L("Einstellungen", "Settings"), y)
    for i, e in ipairs(list) do
        local r = pool[i] or newRow(i)
        r.entry = e
        r.label:SetText(e.label or e.key or "")
        r.label:Show()
        r.label:ClearAllPoints()
        r.label:SetPoint("TOPLEFT", frame, "TOPLEFT", S.PAD, -(y + 6))
        local w = widgetOf(r)
        w.frame:Show()
        w.frame:ClearAllPoints()
        w.frame:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -S.PAD, -y)
        y = y + S.ROW_H + S.GAP
    end
    shownCount = #list
    local reg = providers[id]
    local Config = ns.Config
    if reg.page and Config and Config.Open then
        link(reg.page)
    end
    return y
end

-- Shows the current values.
function Settings.Refresh()
    for i = 1, shownCount do
        local r = pool[i]
        local e = r.entry
        local value = e and e.get()
        if value ~= nil then
            if e.kind == "number" then
                r.shown = tostring(shared().round(value))
                r.number:SetText(r.shown)
            elseif e.kind == "toggle" then
                r.toggle:Configure({ on = value == true, onChange = function(on)
                    apply(r, on)
                end })
            else
                r.select:Configure({ values = e.values or {}, current = value, onPick = function(v)
                    if v ~= value then
                        apply(r, v)
                    end
                end })
            end
        end
    end
end

-- A value that is still being typed is applied, an open list is closed (the panel goes away).
function Settings.Blur()
    local Select = ns.Controls and ns.Controls.Select
    for i = 1, shownCount do
        local r = pool[i]
        if r.number and r.number.frame:IsShown() and r.number.edit.HasFocus and r.number.edit:HasFocus() then
            r.number.edit:ClearFocus()
        end
        if r.select and Select then
            Select.Cancel(r.select)
        end
    end
end

-- For the tests: the rows that are shown, the section title and the link to the settings page.
function Settings.Parts()
    local rows = {}
    for i = 1, shownCount do
        rows[i] = pool[i]
    end
    return { rows = rows, header = shared().headings.settings, all = allLink, shown = shownCount }
end
