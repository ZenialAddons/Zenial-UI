local ADDON, ns = ...

local C, E, D, L, Schema, Controls = ns.C, ns.E, ns.D, ns.L, ns.Schema, ns.Controls
local Config = ns.Config

-- The preview strip of a settings page: a fixed band between the header (or the lane strip) and the scrolling content.
-- A module registers it with Schema.Preview(pageId, spec); this file builds the band, calls spec.build once (out of combat)
-- and spec.update whenever the page is shown, a setting changes or a chip is switched. Nothing runs while the window is
-- closed or the page is not shown. A failing call hides the strip and goes the way of every other page error.
-- The strip folds to a thin bar ("Preview" and a button): W.previewCollapsed is true or false once the player chose, else the
-- strip is folded while the window is low (AUTO_FOLD_H). Only UI state of the window, never stored with the profile or the settings.

local SIDE_W, HEADER_H = Config.SIDE_W, Config.HEADER_H
local PAD, GAP, CHIP_H, CHIP_GAP, CHIP_MIN, CHIP_MAX = 16, 16, 22, 4, 60, 150
local SHADE = 0.3
local FOLDED_H, GUTTER, AUTO_FOLD_H = 26, 26, 580 -- height of the folded bar, room of the fold button at the right, window height below which the strip starts folded

local max, min = math.max, math.min

local function window()
    return Config.W
end

-- Build ------------------------------------------------------------------------------------------------------------------------

-- A chip: a small switch button (the strip here and the canvas of the nameplate designer use it). frame.zuiGold says that it is on.
-- onClick(chip) runs on a click; the caller sets chip.key, the text and the width.
local function paintChip(chip)
    local on = chip.frame.zuiGold == true
    chip.text:SetTextColor(D.color(on and "accent" or "text"))
    Controls.StyleField(chip.frame, nil)
end
Config.PaintChip = paintChip

function Config.NewChip(parent, onClick, height)
    local frame = CreateFrame("Button", nil, parent)
    frame:SetHeight(height or CHIP_H)
    frame:RegisterForClicks("LeftButtonUp")
    Controls.Field(frame)
    local chip = { frame = frame, key = nil }
    chip.text = D.text(frame, "body", "tiny")
    chip.text:SetPoint("CENTER", frame, "CENTER", 0, 0)
    frame:SetScript("OnEnter", function()
        if frame.zuiGold ~= true then
            Controls.StyleField(frame, "hover")
        end
    end)
    frame:SetScript("OnLeave", function()
        Controls.StyleField(frame, nil)
    end)
    frame:SetScript("OnClick", function()
        onClick(chip)
    end)
    D.register(frame, Controls.Deferred(frame, function()
        paintChip(chip)
    end))
    return chip
end

local function newChip(p, i)
    local chip = Config.NewChip(p.frame, function(c)
        Config.PreviewChip(c.key)
    end)
    p.chips[i] = chip
    return chip
end

local function newHit(p, i)
    local frame = CreateFrame("Button", nil, p.frame)
    local hit = { frame = frame, edges = {} }
    for k = 1, 4 do
        local edge = frame:CreateTexture(nil, "OVERLAY")
        edge:Hide()
        hit.edges[k] = edge
    end
    local e = hit.edges
    e[1]:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    e[1]:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    e[1]:SetHeight(1)
    e[2]:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    e[2]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    e[2]:SetHeight(1)
    e[3]:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    e[3]:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    e[3]:SetWidth(1)
    e[4]:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    e[4]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    e[4]:SetWidth(1)
    local function mark(on)
        for k = 1, 4 do
            if on then
                e[k]:SetColorTexture(D.color("accent"))
            end
            e[k]:SetShown(on)
        end
    end
    frame:SetScript("OnEnter", function()
        mark(true)
    end)
    frame:SetScript("OnLeave", function()
        mark(false)
    end)
    frame:SetScript("OnClick", function()
        Config.PreviewJump(hit.path, hit.page)
    end)
    frame:SetScript("OnHide", function()
        mark(false)
    end)
    p.hits[i] = hit
    return hit
end

function Config.BuildPreview(W, frame)
    local strip = CreateFrame("Frame", nil, frame)
    strip:SetPoint("TOPLEFT", frame, "TOPLEFT", SIDE_W + 1, -HEADER_H - 1)
    strip:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_H - 1)
    strip:SetHeight(1)
    strip:Hide()
    local p = { frame = strip, chips = {}, hits = {}, entries = {} }
    D.panel(strip, { surface = "bg", alpha = 1, border = false, shadow = false })
    -- darker than the content around it
    local shade = strip:CreateTexture(nil, "BACKGROUND", nil, -6)
    shade:SetAllPoints(strip)
    shade:SetColorTexture(D.color("black"))
    shade:SetAlpha(SHADE)
    local line = D.line(strip)
    line:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", 0, 0)
    line:SetPoint("BOTTOMRIGHT", strip, "BOTTOMRIGHT", 0, 0)
    p.notice = D.text(strip, "body", "small")
    p.notice:SetPoint("CENTER", strip, "CENTER", 0, 0)
    p.notice:SetText(L("Die Vorschau erscheint nach dem Kampf.", "The preview appears after combat."))
    p.notice:Hide()
    p.hint = D.text(strip, "body", "tiny")
    p.hint:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", PAD, 6)
    p.hint:SetText(L("Vorschau zeigt den aktuellen Stand.", "The preview shows the current state."))
    p.hint:Hide()
    p.caption = D.text(strip, "strong", "tiny")
    p.caption:SetPoint("LEFT", strip, "LEFT", PAD, 0)
    p.caption:SetText(Controls.Upper(L("Vorschau", "Preview")))
    p.caption:Hide()
    -- the whole folded bar opens the strip
    p.hit = CreateFrame("Button", nil, strip)
    p.hit:SetAllPoints(strip)
    p.hit:RegisterForClicks("LeftButtonUp")
    p.hit:SetScript("OnClick", function()
        Config.SetPreviewCollapsed(false)
    end)
    p.hit:Hide()
    p.toggle = Config.IconButton(strip, "up", 20)
    p.toggle:SetPoint("TOPRIGHT", strip, "TOPRIGHT", -3, -3)
    p.toggle:SetFrameLevel(p.hit:GetFrameLevel() + 2)
    p.toggle:SetScript("OnClick", function()
        Config.SetPreviewCollapsed(not p.collapsed)
    end)
    p.toggle:HookScript("OnEnter", function(self)
        Controls.TipOn(self, p.collapsed and L("Vorschau einblenden", "Show the preview") or L("Vorschau ausblenden", "Hide the preview"))
    end)
    p.toggle:HookScript("OnLeave", function()
        Controls.TipOff()
    end)
    local function paint()
        p.notice:SetTextColor(D.color("muted"))
        p.hint:SetTextColor(D.color("muted"))
        p.hint:SetAlpha(0.7)
        p.caption:SetTextColor(D.color("muted"))
    end
    paint()
    D.register(strip, paint)
    -- a new window width changes the room of the stage
    strip:SetScript("OnSizeChanged", function(_, width)
        if p.width ~= width then
            p.width = width
            Config.PreviewSoon()
        end
    end)
    W.preview = p
    -- a window that becomes low (or high) folds (opens) a strip the player has not decided about
    frame:HookScript("OnSizeChanged", function()
        Config.PreviewResize()
    end)
end

-- Placement ------------------------------------------------------------------------------------------------------------------------

-- Top to bottom: header, tab row, pill row, scope bar ("Edit for"), preview strip, content view.
function Config.PlaceView()
    local W = window()
    local p = W and W.preview
    if not p then
        return
    end
    local tabs = (W.tabsH or 0) + (W.pillsH or 0)
    local lane = W.scopeH or 0
    local height = W.previewH or 0
    local key = tabs * 1000000 + lane * 1000 + height
    if W.viewKey == key then
        return
    end
    W.viewKey = key
    Config.PlaceScope(tabs)
    lane = lane + tabs
    p.frame:ClearAllPoints()
    p.frame:SetPoint("TOPLEFT", W.frame, "TOPLEFT", SIDE_W + 1, -HEADER_H - 1 - lane)
    p.frame:SetPoint("TOPRIGHT", W.frame, "TOPRIGHT", 0, -HEADER_H - 1 - lane)
    if height > 0 then
        p.frame:SetHeight(height)
    end
    W.view:ClearAllPoints()
    W.view:SetPoint("TOPLEFT", W.frame, "TOPLEFT", SIDE_W + 1, -HEADER_H - 1 - lane - height)
    W.view:SetPoint("BOTTOMRIGHT", W.frame, "BOTTOMRIGHT", 0, Config.FOOTER_H)
end

-- Stage ----------------------------------------------------------------------------------------------------------------------------

-- Puts the content of the stage in the middle of it, smaller when it is larger than the room, larger only on request. Returns the
-- frame to build in (scaled) and the scale. `maxScale` (optional) lets it grow up to that factor as far as the room allows.
local function fit(stage, w, h, maxScale)
    local scale = min(maxScale or 1, stage.width / max(1, w), stage.height / max(1, h))
    local canvas = stage.canvas
    canvas:SetSize(w, h)
    canvas:SetScale(scale)
    canvas:ClearAllPoints()
    canvas:SetPoint("CENTER", stage.frame, "CENTER", 0, 0)
    stage.scale = scale
    return canvas, scale
end

local function newStage(p, pageId)
    local frame = CreateFrame("Frame", nil, p.frame)
    frame:SetClipsChildren(true)
    local canvas = CreateFrame("Frame", nil, frame)
    canvas:SetPoint("CENTER", frame, "CENTER", 0, 0)
    canvas:SetSize(1, 1)
    return { frame = frame, canvas = canvas, width = 1, height = 1, pageId = pageId, scale = 1, Fit = fit }
end

-- Errors -----------------------------------------------------------------------------------------------------------------------

local function fail(entry, err)
    entry.failed = true
    C.LogFailure("config.preview:" .. entry.pageId, err)
    geterrorhandler()(err)
    local W = window()
    local p = W.preview
    if p.entry == entry then
        Config.PreviewDeactivate()
        p.frame:Hide()
        W.previewH = 0
        Config.PlaceView()
    end
end

local function run(entry, name, ...)
    local ok, err = pcall(entry.spec[name], ...)
    if not ok then
        fail(entry, err)
        return false
    end
    return true
end

-- Chips, parts, hint ---------------------------------------------------------------------------------------------------------

local function chipWidth(chip)
    local w = chip.text:GetStringWidth()
    if type(w) ~= "number" or w <= 0 then
        w = #chip.text:GetText() * 6
    end
    return max(CHIP_MIN, min(CHIP_MAX, w + 20))
end

-- The chips in columns from the right edge; as many per column as the strip is high.
local function layoutChips(entry)
    local p = window().preview
    local states = entry.spec.states or {}
    local perColumn = max(1, math.floor((entry.spec.height - 12 + CHIP_GAP) / (CHIP_H + CHIP_GAP)))
    local columns, widths = math.ceil(#states / perColumn), {}
    for i = 1, #states do
        local chip = p.chips[i] or newChip(p, i)
        chip.key = states[i][1]
        chip.text:SetText(states[i][2])
        local col = math.floor((i - 1) / perColumn) + 1
        widths[col] = max(widths[col] or 0, chipWidth(chip))
    end
    local x = PAD + GUTTER
    local starts = {}
    for col = 1, columns do
        starts[col] = x
        x = x + widths[col] + CHIP_GAP
    end
    local used = columns > 0 and (x - CHIP_GAP - PAD - GUTTER) or 0
    for i = 1, #states do
        local chip = p.chips[i]
        local col = math.floor((i - 1) / perColumn) + 1
        local row = (i - 1) % perColumn
        local count = min(perColumn, #states - (col - 1) * perColumn)
        local top = (entry.spec.height - (count * CHIP_H + (count - 1) * CHIP_GAP)) / 2
        chip.frame:ClearAllPoints()
        chip.frame:SetPoint("TOPRIGHT", p.frame, "TOPRIGHT", -starts[col], -(top + row * (CHIP_H + CHIP_GAP)))
        chip.frame:SetWidth(widths[col])
        local on = entry.state
        if on == nil and entry.spec.firstState then
            on = states[1][1] -- a preview whose first state is its normal look shows it as chosen
        end
        chip.frame.zuiGold = on == chip.key
        paintChip(chip)
        chip.frame:Show()
    end
    for i = #states + 1, #p.chips do
        p.chips[i].frame:Hide()
    end
    return used
end

local function hideHits(p, from)
    for i = from, #p.hits do
        p.hits[i].frame:Hide()
        p.hits[i].path, p.hits[i].page = nil, nil
    end
end

local function placeParts(entry)
    local p = window().preview
    local n = 0
    if entry.spec.parts then
        local ok, list = pcall(entry.spec.parts, entry.stage)
        if not ok then
            fail(entry, list)
            return
        end
        for i = 1, #(list or {}) do
            local part = list[i]
            if part.frame and (part.path or part.page) and part.frame:IsShown() then
                n = n + 1
                local hit = p.hits[n] or newHit(p, n)
                hit.path, hit.page = part.path, part.page
                hit.frame:SetParent(entry.stage.frame)
                hit.frame:SetFrameLevel(entry.stage.frame:GetFrameLevel() + 50)
                hit.frame:ClearAllPoints()
                hit.frame:SetPoint("TOPLEFT", part.frame, "TOPLEFT", 0, 0)
                hit.frame:SetPoint("BOTTOMRIGHT", part.frame, "BOTTOMRIGHT", 0, 0)
                hit.frame:Show()
            end
        end
    end
    hideHits(p, n + 1)
end

-- True while the strip is folded: the choice of the player, else by the height of the window.
local function folded(W)
    if W.previewCollapsed ~= nil then
        return W.previewCollapsed == true
    end
    local h = W.frame:GetHeight()
    return type(h) == "number" and h > 0 and h < AUTO_FOLD_H
end

-- Hides what the strip shows besides the bar (stage, chips, parts, hints).
local function hideBody(entry)
    local p = window().preview
    if entry and entry.stage then
        entry.stage.frame:Hide()
    end
    for i = 1, #p.chips do
        p.chips[i].frame:Hide()
    end
    hideHits(p, 1)
    p.hint:Hide()
    p.notice:Hide()
end

local function laneHint()
    local lane = Config.lane
    if not lane then
        return false
    end
    -- in a dungeon the lane of the party is in force as well (the dungeon builds on it)
    return not ns.DB.Adjust.InForce(lane.kind, lane.key)
end

-- Update --------------------------------------------------------------------------------------------------------------------------

local function refresh(entry)
    local W = window()
    local p = W.preview
    local stage = entry.stage
    local used = layoutChips(entry)
    local total = max(1, W.frame:GetWidth() - SIDE_W - 1)
    stage.width = max(80, total - 2 * PAD - GUTTER - used - (used > 0 and GAP or 0))
    stage.height = max(1, entry.spec.height - 8)
    stage.frame:ClearAllPoints()
    stage.frame:SetPoint("TOPLEFT", p.frame, "TOPLEFT", PAD, -4)
    stage.frame:SetSize(stage.width, stage.height)
    stage.frame:Show()
    p.hint:SetShown(laneHint())
    if run(entry, "update", stage, entry.state) then
        placeParts(entry)
    end
end

local function activate(entry)
    local W = window()
    local p = W.preview
    p.entry = entry
    p.collapsed = folded(W)
    D.setIcon(p.toggle.icon, p.collapsed and "down" or "up")
    p.caption:SetShown(p.collapsed)
    p.hit:SetShown(p.collapsed)
    p.frame:Show()
    if p.collapsed then
        W.previewH = FOLDED_H
        hideBody(entry)
        Config.PlaceView()
        return
    end
    W.previewH = entry.spec.height
    if not entry.built then
        if C.inCombat() then
            p.notice:Show()
            p.hint:Hide()
            for i = 1, #p.chips do
                p.chips[i].frame:Hide()
            end
            hideHits(p, 1)
            Config.PlaceView()
            return
        end
        entry.stage = newStage(p, entry.pageId)
        entry.built = true
        if not run(entry, "build", entry.stage) then
            return
        end
    end
    p.notice:Hide()
    Config.PlaceView()
    refresh(entry)
end

-- The window got another size: a strip without the player's choice follows the height.
function Config.PreviewResize()
    local W = window()
    local p = W and W.preview
    if p and p.entry and W.previewCollapsed == nil and folded(W) ~= p.collapsed and W.frame:IsShown() then
        activate(p.entry)
    end
end

-- The player folds the strip or opens it again (this session of the window only).
function Config.SetPreviewCollapsed(on)
    local W = window()
    if not (W and W.preview) then
        return
    end
    W.previewCollapsed = on == true
    local entry = W.preview.entry
    if entry then
        activate(entry)
    end
end

-- The page left, the window closed or the preview failed: the module lets go of what it holds.
function Config.PreviewDeactivate()
    local W = window()
    local p = W and W.preview
    local entry = p and p.entry
    if not entry then
        return
    end
    p.entry = nil
    if entry.stage then
        entry.stage.frame:Hide()
        for i = 1, #p.hits do
            p.hits[i].frame:Hide()
        end
        if entry.spec.release then
            local ok, err = pcall(entry.spec.release, entry.stage)
            if not ok then
                C.LogFailure("config.preview:" .. entry.pageId, err)
                geterrorhandler()(err)
            end
        end
    end
end

-- Called by ApplyLane on every render, after the lane strip is decided.
function Config.ApplyPreview()
    local W = window()
    local p = W and W.preview
    if not p then
        return
    end
    local pageId = Config.GetPage()
    local spec = not W.searching and not Config.custom[pageId] and not Config.HeadModuleOff() and Schema.GetPreview(pageId) or nil
    local entry
    if spec then
        entry = p.entries[pageId]
        if not entry then
            entry = { pageId = pageId, spec = spec }
            p.entries[pageId] = entry
        end
        entry.spec = spec
    end
    if p.entry ~= entry then
        Config.PreviewDeactivate()
    end
    if not entry or entry.failed then
        p.frame:Hide()
        W.previewH = 0
        Config.PlaceView()
        return
    end
    activate(entry)
end

function Config.PreviewHide()
    Config.PreviewDeactivate()
    local W = window()
    if W and W.preview then
        W.preview.frame:Hide()
    end
end

-- A chip was clicked: at most one state is on, a second click switches it off. A preview with `firstState` always has one on:
-- its first state is the one without a choice (state nil), and a click on the chosen chip changes nothing.
function Config.PreviewChip(key)
    local W = window()
    local entry = W and W.preview.entry
    if not entry or not entry.built or W.preview.collapsed then
        return
    end
    local states = entry.spec.states
    if entry.spec.firstState and states and states[1] then
        local current = entry.state == nil and states[1][1] or entry.state
        if current == key then
            return
        end
        entry.state = key ~= states[1][1] and key or nil
    else
        entry.state = entry.state ~= key and key or nil
    end
    refresh(entry)
end

-- One update in the next frame, however many settings changed.
function Config.PreviewSoon()
    local W = window()
    if not (W and W.preview and W.preview.entry and W.frame:IsShown()) then
        return
    end
    E.NextFrame("config.preview", function()
        local W2 = window()
        local entry = W2 and W2.frame:IsShown() and W2.preview.entry
        if entry and entry.built and not entry.failed and not W2.preview.collapsed then
            refresh(entry)
        end
    end)
end

-- Combat ended: a preview that waited is built now.
function Config.PreviewCombat()
    local W = window()
    local entry = W and W.frame:IsShown() and W.preview.entry
    if entry and not entry.built and not C.inCombat() then
        activate(entry)
    end
end

-- A click on a part of the preview: to the setting of this page, its card opens. A part can name a page instead (part.page).
function Config.PreviewJump(path, page)
    local W = window()
    if W and page and not path then
        Config.Select(page)
        return
    end
    if not (W and path) then
        return
    end
    local pageId = Config.GetPage()
    local list = Schema.Controls(pageId)
    for i = 1, #list do
        if list[i].path == path then
            Config.ScrollToControl(list[i])
            return
        end
    end
    local other, def = Schema.Find(path)
    if other then
        Config.HighlightControl(other, def)
    end
end

-- The chooser of the visual design only previews (it writes nothing and announces no setting): the strip follows the
-- pending choice through its own event.
E.On("ZUI_DESIGN_PREVIEW", function()
    Config.PreviewSoon()
end, "config.preview")
