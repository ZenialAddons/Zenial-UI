local ADDON, ns = ...

local Schema, Controls = ns.Schema, ns.Controls
local Config = ns.Config

-- "Copy to others": the settings of the shown sub page go to the pages of alike elements (Schema.CopySiblings). The logic is
-- a plain function over the schema rows; the dialog and the link live further down.

local function copyValue(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = copyValue(v)
    end
    return out
end

-- The value for the row of the target: a number inside its range, a choice only when the target row knows it.
local function fit(to, value)
    if to.type == "slider" then
        if type(value) ~= "number" then
            return nil
        end
        return math.max(to.min, math.min(to.max, value))
    end
    if to.type == "select" then
        local values = Controls.Values(to)
        for i = 1, #values do
            local entry = values[i]
            if entry == value or (type(entry) == "table" and entry[1] == value) then
                return value
            end
        end
        return nil
    end
    return value
end

-- Writes the settings of `fromId` to every page of `toIds`. Returns written, skipped; false, "combat" in combat (nothing is
-- written). With a chosen role or situation the values become adjustments, else they go into the profile (Controls.Write).
function Config.CopyPage(fromId, toIds)
    if ns.C.inCombat() then
        return false, "combat"
    end
    local written, skipped = 0, 0
    for t = 1, #(toIds or {}) do
        local pairsList = Schema.CopyPairs(fromId, toIds[t])
        for i = 1, #pairsList do
            local from, to = pairsList[i].from, pairsList[i].to
            local value = fit(to, copyValue(Controls.Value(from.path)))
            if value == nil then
                skipped = skipped + 1
            elseif not Controls.Same(value, Controls.Value(to.path)) then
                if Controls.lane and not Controls.CanAdjust(to) then
                    skipped = skipped + 1
                else
                    Controls.Write(to, value)
                    written = written + 1
                end
            end
        end
    end
    return written, skipped
end

-- Dialog -------------------------------------------------------------------------------------------------------------------------
-- A panel over the content of the window, built once on first use: the title, one sentence, one switch row per page that takes
-- the settings, "Copy" and "Cancel". Nothing is chosen at first. It closes with the page, with combat, with Escape and with the
-- window.

local PANEL_W, PAD, ROW_H, GAP = 360, 16, 28, 8

local function window()
    return Config.W
end

-- The pages that take the settings of `pageId`: { { id, label, dim }, ... } (the label as in the pill row).
function Config.CopyTargets(pageId)
    local out = {}
    local ids = Schema.CopySiblings(pageId)
    for i = 1, #ids do
        local page = Schema.GetPage(ids[i])
        local label = page.pill
        if not label or label == "" then
            label = page.title or ids[i]
        end
        out[i] = { id = ids[i], label = label, dim = page.pillState ~= nil and ns.DB.Get(page.pillState) == false }
    end
    return out
end

function Config.CopyOpen()
    local W = window()
    return W ~= nil and W.copy ~= nil and W.copy.open == true
end

-- The page the open dialog copies from.
function Config.CopyFrom()
    local W = window()
    return W and W.copy and W.copy.open and W.copy.from or nil
end

function Config.CloseCopy()
    local W = window()
    local copy = W and W.copy
    if not copy or not copy.open then
        return
    end
    copy.open = false
    copy.from = nil
    copy.frame:Hide()
end

local function chosenIds(copy)
    local ids = {}
    for i = 1, copy.used do
        if copy.rows[i].on then
            ids[#ids + 1] = copy.rows[i].id
        end
    end
    return ids
end

local function paintButtons(copy)
    local L = ns.L
    copy.ok:Configure({ label = L("Übertragen", "Copy"), primary = true, enabled = #chosenIds(copy) > 0,
        run = function()
            local from, ids = copy.from, chosenIds(copy)
            if not from or #ids == 0 then
                return
            end
            local written, skipped = Config.CopyPage(from, ids)
            Config.CloseCopy()
            if written and written > 0 then
                local text = string.format(L("%d Einstellungen übertragen.", "%d settings copied."), written)
                if skipped and skipped > 0 then
                    text = text .. " " .. string.format(L("(%d übersprungen)", "(%d skipped)"), skipped)
                end
                ns.Print(text)
            end
        end })
    copy.cancel:Configure({ label = L("Abbrechen", "Cancel"), run = function()
        Config.CloseCopy()
    end })
    copy.ok.frame:ClearAllPoints()
    copy.ok.frame:SetPoint("BOTTOMRIGHT", copy.panel, "BOTTOMRIGHT", -PAD, PAD)
    copy.cancel.frame:ClearAllPoints()
    copy.cancel.frame:SetPoint("RIGHT", copy.ok.frame, "LEFT", -GAP, 0)
end

local function rowAt(copy, i)
    local row = copy.rows[i]
    if row then
        return row
    end
    local D, Controls = ns.D, ns.Controls
    local frame = CreateFrame("Button", nil, copy.panel)
    frame:SetHeight(ROW_H)
    frame:RegisterForClicks("LeftButtonUp")
    row = { frame = frame, on = false }
    local function set(value)
        row.on = value == true
        row.switch:Configure({ on = row.on, onChange = row.set })
        paintButtons(copy)
    end
    row.set = set
    row.switch = Config.Kit.Switch(frame)
    row.switch.frame:SetPoint("LEFT", frame, "LEFT", 0, 0)
    row.text = D.text(frame, "body", "body")
    row.text.zuiColor = "text"
    Controls.Paint(row.text)
    D.register(row.text, Controls.Paint)
    row.text:SetPoint("LEFT", row.switch.frame, "RIGHT", 10, 0)
    row.text:SetPoint("RIGHT", frame, "RIGHT", 0, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    frame:SetScript("OnClick", function()
        set(not row.on)
    end)
    copy.rows[i] = row
    return row
end

local function build()
    local W = window()
    if W.copy then
        return W.copy
    end
    local D, Controls, L = ns.D, ns.Controls, ns.L
    local copy = { rows = {}, used = 0, open = false }
    local frame = CreateFrame("Frame", nil, W.frame)
    frame:SetPoint("TOPLEFT", W.frame, "TOPLEFT", Config.SIDE_W + 1, -Config.HEADER_H - 1)
    frame:SetPoint("BOTTOMRIGHT", W.frame, "BOTTOMRIGHT", 0, 0)
    frame:SetFrameLevel(W.frame:GetFrameLevel() + 40)
    frame:EnableMouse(true)
    frame:Hide()
    local shade = frame:CreateTexture(nil, "BACKGROUND")
    shade:SetAllPoints(frame)
    local function paintShade()
        local r, g, b = D.color("bg")
        shade:SetColorTexture(r, g, b, 0.7)
    end
    paintShade()
    D.register(frame, Controls.Deferred(frame, paintShade))
    local panel = CreateFrame("Frame", nil, frame)
    panel:SetWidth(PANEL_W)
    panel:SetPoint("CENTER", frame, "CENTER", 0, 0)
    panel:EnableMouse(true)
    D.panel(panel, { surface = "panel", alpha = 1, shadow = false })
    copy.frame, copy.panel = frame, panel
    copy.title = D.text(panel, "strong", "label")
    copy.title.zuiColor = "text"
    Controls.Paint(copy.title)
    D.register(copy.title, Controls.Paint)
    copy.title:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -PAD)
    copy.title:SetText(L("Auf andere übertragen", "Copy to others"))
    copy.sentence = D.text(panel, "body", "body")
    copy.sentence.zuiColor = "muted"
    Controls.Paint(copy.sentence)
    D.register(copy.sentence, Controls.Paint)
    copy.sentence:SetWidth(PANEL_W - 2 * PAD)
    copy.sentence:SetJustifyH("LEFT")
    copy.sentence:SetWordWrap(true)
    copy.sentence:SetPoint("TOPLEFT", copy.title, "BOTTOMLEFT", 0, -8)
    copy.ok = Config.Kit.Button(panel)
    copy.cancel = Config.Kit.Button(panel)
    W.copy = copy
    return copy
end

-- Opens the dialog for the shown page. False in combat or without pages to copy to.
function Config.OpenCopy(pageId)
    local W = window()
    if not W or ns.C.inCombat() then
        return false
    end
    local targets = Config.CopyTargets(pageId)
    if #targets == 0 then
        return false
    end
    local copy = build()
    local page = Schema.GetPage(pageId)
    copy.from, copy.used = pageId, #targets
    copy.sentence:SetText(string.format(ns.L("Einstellungen von „%s“ übertragen auf:", "Copy the settings of \"%s\" to:"),
        page and page.title or pageId))
    local sentenceH = math.max(14, copy.sentence:GetStringHeight() or 14)
    local top = PAD + 16 + 8 + sentenceH + 12
    for i = 1, #targets do
        local row = rowAt(copy, i)
        row.id = targets[i].id
        row.dim = targets[i].dim
        row.text:SetText(targets[i].label)
        row.on = false
        row.switch:Configure({ on = false, onChange = row.set })
        row.frame:SetAlpha(row.dim and 0.5 or 1)
        row.frame:ClearAllPoints()
        row.frame:SetPoint("TOPLEFT", copy.panel, "TOPLEFT", PAD, -(top + (i - 1) * ROW_H))
        row.frame:SetPoint("TOPRIGHT", copy.panel, "TOPRIGHT", -PAD, -(top + (i - 1) * ROW_H))
        row.frame:Show()
    end
    for i = #targets + 1, #copy.rows do
        copy.rows[i].frame:Hide()
    end
    copy.panel:SetHeight(top + #targets * ROW_H + 12 + 26 + PAD)
    paintButtons(copy)
    copy.open = true
    copy.frame:Show()
    return true
end
