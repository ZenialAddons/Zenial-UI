local ADDON, ns = ...

local D, L, Presets = ns.D, ns.L, ns.Presets

-- The schematic preview of the setup wizard: a small drawing of the screen with the item rectangles of a real
-- preset (Presets.Schematic), flat and in theme colours. Frames and textures are created when a preview is built.

local Preview = {}
ns.SetupPreview = Preview

local MAX_RECTS = 32
local LABELED = 5

-- Colour key of the palette per item group.
local COLOR = {
    player = "accent", pet = "accent",
    target = "danger", targettarget = "danger", focus = "warning", focustarget = "warning", boss = "danger",
    party = "success", raid = "success",
    actionbar1 = "lineStrong", actionbar2 = "lineStrong", actionbar3 = "lineStrong", actionbar4 = "lineStrong",
    actionbar5 = "lineStrong", petbar = "lineStrong", stancebar = "lineStrong",
    castbar_player = "warning", castbar_target = "warning", castbar_focus = "warning", castbar_pet = "warning",
    classbar = "info", procs = "info", cooldowns1 = "info", cooldowns2 = "info",
    buffs = "muted", debuffs = "muted", xpbar = "line", repbar = "line", petxpbar = "line",
}

-- Items that carry a text label in the drawing.
local LABEL = {
    player = L("Spieler", "Player"), target = L("Ziel", "Target"), party = L("Gruppe", "Party"),
    raid = L("Raid", "Raid"), actionbar1 = L("Leisten", "Bars"),
}
local LABEL_ORDER = { "player", "target", "party", "raid", "actionbar1" }

local Object = {}
Object.__index = Object

-- parent: frame; w, h: the largest drawing size. With `fill` the drawing takes the whole w x h (a schematic: the
-- screen is stretched to the box, so a narrow card gets a tall drawing); without it the screen keeps its aspect
-- ratio inside the box. Returns an object with .frame (the container) and :Set(key, o).
function Preview.New(parent, w, h, fill)
    local self = setmetatable({ w = w, h = h, fill = fill == true, used = 0, rects = {}, labels = {} }, Object)
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(w, h)
    self.frame = box
    local screen = CreateFrame("Frame", nil, box)
    screen:SetPoint("CENTER", box, "CENTER", 0, 0)
    D.panel(screen, { surface = "bg", shadow = false })
    self.screen = screen
    self.canvas = screen:CreateTexture(nil, "BACKGROUND", nil, 1)
    for i = 1, MAX_RECTS do
        local t = screen:CreateTexture(nil, "ARTWORK", nil, 1)
        t:Hide()
        self.rects[i] = t
    end
    for i = 1, LABELED do
        local fs = D.text(screen, "strong", "tiny")
        fs:SetTextColor(D.color("bg"))
        fs:SetWordWrap(false)
        fs:Hide()
        self.labels[i] = fs
    end
    return self
end

-- key: preset key. o: { width, height, hudAspect, sizeStep, labels (bool) }: the physical screen and the settings.
function Object:Set(key, o)
    local rects, aspect, canvasL, canvasR = Presets.Schematic(key, o.width, o.height, o.hudAspect, o.sizeStep)
    local dw, dh = self.w, self.w / aspect
    if self.fill then
        dh = self.h
    elseif dh > self.h then
        dw, dh = self.h * aspect, self.h
    end
    self.drawW, self.drawH = dw, dh
    self.screen:SetSize(dw, dh)
    self.key = key
    local r, g, b = D.color("panel")
    self.canvas:ClearAllPoints()
    self.canvas:SetPoint("TOPLEFT", self.screen, "TOPLEFT", canvasL * dw, 0)
    self.canvas:SetPoint("BOTTOMRIGHT", self.screen, "BOTTOMLEFT", canvasR * dw, 0)
    self.canvas:SetColorTexture(r, g, b, 1)
    self.canvas:Show()
    self.items = rects
    local count = math.min(#rects, MAX_RECTS)
    for i = 1, MAX_RECTS do
        local t = self.rects[i]
        local item = rects[i]
        if i <= count then
            local cr, cg, cb = D.color(COLOR[item.id] or "muted")
            t:SetColorTexture(cr, cg, cb, 0.9)
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", self.screen, "TOPLEFT", item.x * dw, -item.y * dh)
            t:SetSize(math.max(1, item.w * dw), math.max(1, item.h * dh))
            t:Show()
        else
            t:Hide()
        end
    end
    self.used = count
    -- labels on the main items
    local shown = 0
    for _, id in ipairs(LABEL_ORDER) do
        local fs
        for i = 1, count do
            if rects[i].id == id then
                fs = self.rects[i]
                local item = rects[i]
                shown = shown + 1
                local label = self.labels[shown]
                if o.labels and item.w * dw >= 34 and item.h * dh >= 6 then
                    label:ClearAllPoints()
                    label:SetPoint("CENTER", fs, "CENTER", 0, 0)
                    label:SetText(LABEL[id])
                    label:Show()
                else
                    label:SetText("")
                    label:Hide()
                end
            end
        end
    end
    for i = shown + 1, LABELED do
        self.labels[i]:SetText("")
        self.labels[i]:Hide()
    end
end

-- The rectangles drawn: { { id, x, y, w, h } } in 0..1 of the screen (for tests).
function Object:Rects()
    return self.items or {}
end
