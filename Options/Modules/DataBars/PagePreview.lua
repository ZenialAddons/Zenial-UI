local ADDON, ns = ...

local D, Schema, Pixel = ns.D, ns.Schema, ns.Pixel
local Kit = ns.Config.Kit
local DBars = ns.DBars
local Bars, Src = DBars.Bars, DBars.Sources

-- The preview strip of the data bars page: the bars drawn from the settings, because the real bars sit in layout holders of
-- their own. One bar per section of the page, stacked as on the screen (experience at the bottom, reputation above it, the
-- pet bar on top), partly filled with the sample values of the editor, in the colours and with the text mode of the
-- settings. The widths shrink together to the room of the strip (their proportions stay), the heights are those of the
-- settings. A bar that is switched off is dimmed. The parts are plain frames of the design system.
-- A bar lower than its text gets a row of the height of one text line (the bar in its middle), so the texts of flat bars stand
-- apart and never on top of each other; the bars keep the heights of the settings.

local MARGIN = 8
local GAP = 2
local TEXT_GAP = 3 -- between the rows of two texts
local DIM = 0.35
local ORDER = { "pet", "rep", "xp" }   -- from the top

local min, max = math.min, math.max
local px = Pixel.px

local function newBar(stage, key)
    local f = CreateFrame("Frame", nil, stage.canvas)
    D.panel(f, { surface = "bg", shadow = false })
    local bar = D.bar(f)
    local inset = px(1)
    bar:SetPoint("TOPLEFT", f, "TOPLEFT", inset, -inset)
    bar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -inset, inset)
    local rest = bar:CreateTexture(nil, "ARTWORK", nil, -1)
    local fillTexture = bar:GetStatusBarTexture()
    if fillTexture then
        rest:SetPoint("TOPLEFT", fillTexture, "TOPRIGHT", 0, 0)
        rest:SetPoint("BOTTOMLEFT", fillTexture, "BOTTOMRIGHT", 0, 0)
    end
    rest:Hide()
    local overlay = CreateFrame("Frame", nil, f)
    overlay:SetAllPoints(f)
    overlay:SetFrameLevel(f:GetFrameLevel() + 5)
    local text = D.text(overlay, "strong", "tiny", "theme")
    text:SetPoint("CENTER", f, "CENTER", 0, 0)
    local part = { key = key, f = f, bar = bar, rest = rest, text = text, data = {} }
    stage.bars[key] = part
    return part
end

local function paint(part, cfg, w, h)
    local key, d = part.key, part.data
    part.f:SetSize(w, h)
    Src.sample(key, d)
    D.setBar(part.bar, d.value, d.max)
    D.barColor(part.bar, Bars.FillColor({ key = key, data = d }, cfg))
    local rest = part.rest
    if d.rested and d.max > 0 then
        local width = (w - 2 * px(1)) * (min(d.rested, max(d.max - d.value, 0)) / d.max)
        if width > 0 then
            local r1, g1, b1 = D.color("info")
            local r2, g2, b2 = D.color("white")
            rest:SetColorTexture(r1 + (r2 - r1) * 0.3, g1 + (g2 - g1) * 0.3, b1 + (b2 - b1) * 0.3, 0.55)
            rest:SetWidth(width)
            rest:Show()
        else
            rest:Hide()
        end
    else
        rest:Hide()
    end
    part.text:SetTextColor(D.color("text"))
    if ns.Kit then
        ns.Kit.Family(part.f, { compact = true, preview = true }) -- the chosen design, also before it is applied
    end
    local mode = cfg.text or "none"
    if mode == "none" then
        part.text:SetText("")
    else
        part.text:SetText(Src.Text(d, mode))
    end
end

local spec = {
    height = 96,
    build = function(stage)
        stage.bars = {}
    end,
    update = function(stage)
        local list, widest = {}, 1
        for i = 1, #ORDER do
            local key = ORDER[i]
            local cfg = DBars.Cfg(key)
            if cfg and (key ~= "pet" or Src.petAvailable()) then
                list[#list + 1] = { key = key, cfg = cfg }
                widest = max(widest, cfg.width)
            end
            if stage.bars[key] then
                stage.bars[key].f:Hide()
            end
        end
        local scale = min(1, max(1, stage.width - 2 * MARGIN) / widest)
        local y, total, gap = MARGIN, 0, 0
        for i = 1, #list do
            local key, cfg = list[i].key, list[i].cfg
            local part = stage.bars[key] or newBar(stage, key)
            local w, h = max(1, cfg.width * scale), max(3, cfg.height)
            paint(part, cfg, w, h)
            -- the row of the bar: at least one line of its text, the bar in its middle
            local text = part.text:GetText()
            local row, sep = h, GAP
            if text and text ~= "" then
                row, sep = max(h, Kit.LineHeight(part.text)), max(GAP, TEXT_GAP)
            end
            if i > 1 then
                y = y + max(gap, sep)
            end
            part.f:ClearAllPoints()
            part.f:SetPoint("TOP", stage.canvas, "TOP", 0, -(y + (row - h) / 2))
            part.f:SetAlpha(cfg.enabled == true and 1 or DIM)
            part.f:Show()
            y, gap = y + row, sep
            total = max(total, w)
        end
        stage:Fit(total + 2 * MARGIN, y + MARGIN)
    end,
}

Schema.Preview("databars", spec)
