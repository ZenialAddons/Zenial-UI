local ADDON, ns = ...

local D, L, Schema, AB, Config = ns.D, ns.L, ns.Schema, ns.AB, ns.Config

-- The preview strip of the action bar pages: a drawn miniature, because the real buttons are protected. Squares in the number,
-- buttons per row, size and spacing of the settings, with the icons and keys the real buttons show (AB.Snapshot); a bar that is
-- hidden shows dimmed. A bar that fits the strip readably is drawn whole. One that does not (a bar of one or two buttons per
-- row is much higher than the strip) shows two pictures side by side, both in the arrangement of the settings: the whole bar,
-- smaller, with the cut-out marked in the accent colour, and that cut-out from button 1 on in full size with the real keys,
-- named under it ("Buttons 1–2 at full size").

local MARGIN = 6
local DIM_HIDDEN = 0.3
local MIN_ALPHA = 0.3
local READABLE = 0.8   -- the whole bar is drawn alone down to this scale; below it the cut-out joins it
local SPLIT_GAP = 14   -- between the whole bar and the cut-out
local CAPTION_GAP = 10 -- between the cut-out and its caption
local MARK = 2         -- the outline of the cut-out on the whole bar, in pixels of the strip

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local E = ns.E

-- The icons and keys of the real bar (AB.Snapshot) follow the slots and the bindings while the strip shows.
local EVENTS = { "ACTIONBAR_SLOT_CHANGED", "UPDATE_BINDINGS" }

local function changed()
    Config.PreviewSoon()
end

local function listen(on)
    for _, event in ipairs(EVENTS) do
        if on then
            E.On(event, changed, "config.abpreview")
        else
            E.Off(event, changed)
        end
    end
end

-- The place of button i in the grid of the settings (0-based column and row).
local function cell(i, cols, rows, rowsUp)
    local col, row = (i - 1) % cols, floor((i - 1) / cols)
    if rowsUp then
        row = rows - 1 - row
    end
    return col, row
end

-- The four strips of the outline around the cut-out on the whole bar (textures of the canvas, above the boxes).
local function newMark(canvas)
    local mark = {}
    for k = 1, 4 do
        mark[k] = canvas:CreateTexture(nil, "OVERLAY", nil, 5)
        mark[k]:Hide()
    end
    return mark
end

local function showMark(mark, x, y, w, h, t)
    local r, g, b = D.color("accent")
    local rects = { { x - t, y - t, w + 2 * t, t }, { x - t, y + h, w + 2 * t, t }, { x - t, y, t, h }, { x + w, y, t, h } }
    for k = 1, 4 do
        local q, tex = rects[k], mark[k]
        tex:ClearAllPoints()
        tex:SetPoint("TOPLEFT", tex:GetParent(), "TOPLEFT", q[1], -q[2])
        tex:SetSize(q[3], q[4])
        tex:SetColorTexture(r, g, b, 1)
        tex:Show()
    end
end

local function hideMark(mark)
    for k = 1, 4 do
        mark[k]:Hide()
    end
end

-- The caption of the cut-out: which buttons it holds and whether it is at full size.
local function caption(first, last, full)
    if first == last then
        return full and L("Taste " .. first .. " in Originalgröße", "Button " .. first .. " at full size")
            or L("Taste " .. first .. " vergrößert", "Button " .. first .. " enlarged")
    end
    local range = first .. "–" .. last
    return full and L("Tasten " .. range .. " in Originalgröße", "Buttons " .. range .. " at full size")
        or L("Tasten " .. range .. " vergrößert", "Buttons " .. range .. " enlarged")
end

local function content(item, keys)
    return item and { icon = item.icon, key = keys and item.key or nil } or nil
end

-- The whole bar alone, as large as the strip allows (at most the size of the settings).
local function drawWhole(stage, n, g, shot, keys)
    local canvas = stage:Fit(g.w + 2 * MARGIN, g.h + 2 * MARGIN)
    local boxes = stage.boxes
    boxes:Begin()
    for i = 1, n do
        local col, row = cell(i, g.cols, g.rows, g.rowsUp)
        boxes:Box(MARGIN + col * g.step, MARGIN + row * g.step, g.size, g.size, "lineStrong", "raised", keys and "muted" or nil,
            content(shot and shot[i], keys))
    end
    boxes:Finish()
    hideMark(stage.mark)
    stage.detail:Hide()
    stage.caption:Hide()
    stage.split = nil
    return canvas
end

-- The whole bar (smaller, without keys) and the cut-out from button 1 on in full size, side by side in the middle of the strip.
local function drawSplit(stage, n, g, shot, keys)
    local room = max(1, stage.height - 2 * MARGIN)
    -- the cut-out: as many rows and columns of the grid as fit the height and the width, at full size (smaller only when a
    -- single button is higher than the strip)
    local ds = min(1, room / g.size)
    local kr = max(1, min(g.rows, floor((room / ds + g.sp) / g.step)))
    local os = min(1, room / g.h)
    local ow = g.w * os
    local text = stage.caption
    text:SetText(caption(1, 1, ds >= 0.999)) -- measured with the longest form below
    local fixed = 2 * MARGIN + ow + SPLIT_GAP + CAPTION_GAP
    local kc = g.cols
    while kc > 1 and fixed + (kc * g.step - g.sp) * ds + 120 > stage.width do
        kc = kc - 1
    end
    -- the rows of the cut-out: those of button 1 (the top rows, or the bottom rows of a bar that fills upward)
    local r0 = g.rowsUp and (g.rows - kr) or 0
    local list, first, last = {}, nil, nil
    for i = 1, n do
        local col, row = cell(i, g.cols, g.rows, g.rowsUp)
        if col < kc and row >= r0 and row < r0 + kr then
            list[#list + 1] = i
            first = first and min(first, i) or i
            last = last and max(last, i) or i
        end
    end
    text:SetText(caption(first or 1, last or 1, ds >= 0.999))
    local capW = text:GetStringWidth()
    if type(capW) ~= "number" or capW <= 0 then
        capW = #text:GetText() * 6
    end
    local dw, dh = (kc * g.step - g.sp) * ds, (kr * g.step - g.sp) * ds
    local total = ow + SPLIT_GAP + dw + CAPTION_GAP + capW
    local x0 = max(MARGIN, (stage.width - total) / 2)

    -- the whole bar, scaled to the height, the cut-out outlined on it
    local canvas = stage.canvas
    canvas:SetSize(g.w, g.h)
    canvas:SetScale(os)
    canvas:ClearAllPoints()
    canvas:SetPoint("LEFT", stage.frame, "LEFT", x0 / os, 0)
    stage.scale = os
    local boxes = stage.boxes
    boxes:Begin()
    for i = 1, n do
        local col, row = cell(i, g.cols, g.rows, g.rowsUp)
        local item = shot and shot[i]
        boxes:Box(col * g.step, row * g.step, g.size, g.size, "lineStrong", "raised", nil, item and { icon = item.icon } or nil)
    end
    boxes:Finish()
    showMark(stage.mark, 0, r0 * g.step, kc * g.step - g.sp, kr * g.step - g.sp, MARK / os)

    -- the cut-out in full size, with the keys of the buttons
    local detail = stage.detail
    detail:SetSize(dw / ds, dh / ds)
    detail:SetScale(ds)
    detail:ClearAllPoints()
    detail:SetPoint("LEFT", stage.frame, "LEFT", (x0 + ow + SPLIT_GAP) / ds, 0)
    local dboxes = stage.detailBoxes
    dboxes:Begin()
    for k = 1, #list do
        local i = list[k]
        local col, row = cell(i, g.cols, g.rows, g.rowsUp)
        dboxes:Box(col * g.step, (row - r0) * g.step, g.size, g.size, "lineStrong", "raised", keys and "muted" or nil,
            content(shot and shot[i], keys))
    end
    dboxes:Finish()
    detail:Show()
    text:ClearAllPoints()
    text:SetPoint("LEFT", stage.frame, "LEFT", x0 + ow + SPLIT_GAP + dw + CAPTION_GAP, 0)
    text:SetTextColor(D.color("muted"))
    text:Show()
    stage.split = { first = first, last = last, count = #list, rows = kr, cols = kc, scale = ds }
    return canvas
end

-- key: a bar number or "petbar" / "stancebar"
local function spec(key)
    local count = type(key) == "string" and AB.SPECIAL[key].max or nil
    return {
        height = 96,
        build = function(stage)
            stage.boxes = Config.NewBoxes(stage.canvas)
            stage.mark = newMark(stage.canvas)
            stage.detail = CreateFrame("Frame", nil, stage.frame)
            stage.detail:SetSize(1, 1)
            stage.detail:Hide()
            stage.detailBoxes = Config.NewBoxes(stage.detail)
            stage.caption = D.text(stage.frame, "body", "small")
            stage.caption:Hide()
        end,
        update = function(stage)
            local cfg = AB.Cfg(key)
            if not cfg then
                stage.canvas:Hide()
                stage.detail:Hide()
                stage.caption:Hide()
                return
            end
            stage.canvas:Show()
            listen(true)
            local shot = AB.Snapshot(key)
            local n = max(1, min(count or cfg.buttons or 12, 12))
            local size, sp = cfg.buttonSize, max(0, cfg.spacing or 0)
            local cols = max(1, min(cfg.perRow or n, n))
            local rows = ceil(n / cols)
            local g = { size = size, sp = sp, step = size + sp, cols = cols, rows = rows, rowsUp = cfg.rowsUp == true,
                w = cols * size + (cols - 1) * sp, h = rows * size + (rows - 1) * sp }
            local keys = cfg.showHotkeys ~= false
            local whole = min(1, (stage.width - 2 * MARGIN) / max(1, g.w), (stage.height - 2 * MARGIN) / max(1, g.h))
            local canvas
            if whole >= READABLE then
                canvas = drawWhole(stage, n, g, shot, keys)
            else
                canvas = drawSplit(stage, n, g, shot, keys)
            end
            local alpha = max(MIN_ALPHA, type(cfg.alpha) == "number" and cfg.alpha or 1)
            if cfg.visibility == "hidden" then
                alpha = alpha * DIM_HIDDEN
            end
            canvas:SetAlpha(alpha)
            stage.detail:SetAlpha(alpha)
        end,
        release = function()
            listen(false)
        end,
    }
end

for n = 1, AB.NUM_BARS do
    if Schema.GetPage("actionbars.bar" .. n) then
        Schema.Preview("actionbars.bar" .. n, spec(n))
    end
end
for _, key in ipairs(AB.SPECIAL_KEYS) do
    if Schema.GetPage("actionbars." .. key) then
        Schema.Preview("actionbars." .. key, spec(key))
    end
end
