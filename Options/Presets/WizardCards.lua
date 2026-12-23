local ADDON, ns = ...

local D, Presets = ns.D, ns.Presets
local Kit = ns.Config.Kit

-- Building blocks of the setup wizard: the selectable card (optionally with a schematic preview or an icon) and the
-- heading of a step. Used by WizardSteps.lua.

local Cards = {}
ns.SetupCards = Cards

local Card = {}
Card.__index = Card

local function paint(card)
    local panel = card.frame.zuiPanel
    if card.selected then
        panel:SetBorderColor(D.color("accent"))
    elseif card.hot and card.enabled then
        panel:SetBorderColor(D.color("lineStrong"))
    else
        panel:SetBorderColor(nil)
    end
    -- the chosen card is marked without the colour as well: a check mark and a bar on the left edge
    if card.mark then
        card.mark:SetShown(card.selected)
        card.mark:SetVertexColor(D.color("accent"))
        card.edge:SetShown(card.selected)
        card.edge:SetColorTexture(D.color("accent"))
    end
    card.frame:SetAlpha(card.enabled and 1 or 0.45)
end

-- The check mark and the edge bar of a card that marks its choice (def.mark).
local function addMark(card, f, size)
    card.mark = f:CreateTexture(nil, "OVERLAY")
    D.setIcon(card.mark, "check")
    card.mark:SetSize(size, size)
    card.mark:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)
    card.edge = f:CreateTexture(nil, "OVERLAY")
    card.edge:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    card.edge:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    card.edge:SetWidth(3)
end

-- def: w, h, preview = { w, h, fill, sample } (a schematic; `fill`: it takes the whole w x h; `sample`: the look of a style; `style`: arrangement and look of a style; `design`: the look of a visual design), icon (a design icon name), onClick(card), id,
-- compact (narrow card: small side margin, a small title that may wrap to two lines, no description), mark (the chosen card
-- shows a check mark and an edge bar), tile (one line: the title only, centred in the height, room for the mark on the right;
-- with `swatch` = a height the title moves to the top and a swatch of the design of `id` fills the foot).
function Cards.New(parent, def)
    local card = setmetatable({ id = def.id, enabled = true, selected = false, onClick = def.onClick }, Card)
    local f = CreateFrame("Button", nil, parent)
    f:SetSize(def.w, def.h)
    D.panel(f, { surface = "raised", shadow = false })
    card.frame = f
    local y = -12
    if def.preview then
        if def.preview.design then
            card.preview = ns.SetupPreview.NewDesign(f, def.preview.w, def.preview.h)
        elseif def.preview.style then
            card.preview = ns.SetupPreview.NewStyle(f, def.preview.w, def.preview.h)
        elseif def.preview.sample then
            card.preview = ns.SetupPreview.NewSample(f, def.preview.w, def.preview.h)
        else
            card.preview = ns.SetupPreview.New(f, def.preview.w, def.preview.h, def.preview.fill)
        end
        card.preview.frame:SetPoint("TOP", f, "TOP", 0, y)
        y = y - def.preview.h - 10
    elseif def.icon then
        card.icon = f:CreateTexture(nil, "OVERLAY")
        D.setIcon(card.icon, def.icon)
        card.icon:SetSize(32, 32)
        card.icon:SetPoint("TOPLEFT", f, "TOPLEFT", 14, y)
        card.icon:SetVertexColor(D.color(def.iconColor or "accent"))
        y = y - 40
    end
    local pad = def.compact and 6 or 12
    if def.tile then
        card.title = Kit.Text(f, "strong", "small", "text")
        card.title:SetWordWrap(false)
        if def.swatch then
            -- the title on top, a swatch of the design below it (SetupPreview.NewSwatch; the step draws it)
            card.title:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -7)
            card.title:SetPoint("TOPRIGHT", f, "TOPRIGHT", -24, -7)
            card.swatch = ns.SetupPreview.NewSwatch(f, def.w - 20, def.swatch)
            card.swatch.frame:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 7)
        else
            card.title:SetPoint("LEFT", f, "LEFT", 10, 0)
            card.title:SetPoint("RIGHT", f, "RIGHT", -24, 0)
        end
        card.desc = Kit.Text(f, "body", "small", "muted")
        card.desc:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
        card.desc:SetSize(1, 1)
        card.desc:Hide()
        card.tag = Kit.Text(f, "strong", "tiny", "accent", "RIGHT")
        card.tag:SetPoint("RIGHT", f, "RIGHT", -24, 0)
        card.tag:SetText("")
        addMark(card, f, 12)
        card.mark:ClearAllPoints()
        if def.swatch then
            card.mark:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -7)
        else
            card.mark:SetPoint("RIGHT", f, "RIGHT", -8, 0)
        end
        f:SetScript("OnEnter", function()
            card.hot = true
            paint(card)
        end)
        f:SetScript("OnLeave", function()
            card.hot = false
            paint(card)
        end)
        f:SetScript("OnClick", function()
            if card.enabled and card.onClick then
                card.onClick(card)
            end
        end)
        paint(card)
        return card
    end
    if def.mark then
        addMark(card, f, 14)
    end
    if def.compact then
        card.title = Kit.Text(f, "strong", "tiny", "text", "CENTER")
        card.title:SetPoint("TOPLEFT", f, "TOPLEFT", pad, y)
        card.title:SetPoint("TOPRIGHT", f, "TOPRIGHT", -pad, y)
        card.title:SetHeight(24)
        card.title:SetJustifyV("TOP")
        card.title:SetWordWrap(true)
    else
        card.title = Kit.Text(f, "strong", "label", "text")
        card.title:SetPoint("TOPLEFT", f, "TOPLEFT", pad, y)
        card.title:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(def.mark and 26 or pad), y)
        card.title:SetWordWrap(false)
    end
    card.desc = Kit.Text(f, "body", "small", "muted")
    card.desc:SetPoint("TOPLEFT", f, "TOPLEFT", pad, y - (def.compact and 26 or 20))
    card.desc:SetPoint("TOPRIGHT", f, "TOPRIGHT", -pad, y - (def.compact and 26 or 20))
    card.desc:SetJustifyV("TOP")
    if def.compact then
        card.desc:SetHeight(1) -- no description on a narrow card
    end
    card.tag = Kit.Text(f, "strong", "tiny", "accent", "RIGHT")
    card.tag:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(def.compact and 4 or (def.mark and 30 or 10)), -(def.compact and 4 or 10)) -- left of the mark
    card.tag:SetText("")
    f:SetScript("OnEnter", function()
        card.hot = true
        paint(card)
    end)
    f:SetScript("OnLeave", function()
        card.hot = false
        paint(card)
    end)
    f:SetScript("OnClick", function()
        if card.enabled and card.onClick then
            card.onClick(card)
        end
    end)
    paint(card)
    return card
end

function Card:SetText(title, desc, tag)
    self.title:SetText(title or "")
    self.desc:SetText(desc or "")
    self.tag:SetText(tag or "")
end

function Card:SetSelected(selected)
    self.selected = selected == true
    paint(self)
end

function Card:SetEnabled(enabled)
    self.enabled = enabled ~= false
    self.frame:SetEnabled(self.enabled)
    paint(self)
end

-- The heading of a step: a title and one muted sentence below.
function Cards.Heading(parent, title, sub)
    local t = Kit.Text(parent, "strong", "title", "text")
    t:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -4)
    t:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -4)
    t:SetText(title)
    local s = Kit.Text(parent, "body", "body", "muted")
    s:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -28)
    s:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -28)
    s:SetText(sub)
    return t, s
end

-- A line of text at a fixed place.
function Cards.Line(parent, x, y, width, role, size, colorKey)
    local fs = Kit.Text(parent, role or "body", size or "body", colorKey or "text")
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
    if width then
        fs:SetWidth(width)
    end
    fs:SetJustifyV("TOP")
    return fs
end
