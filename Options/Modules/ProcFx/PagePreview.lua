local ADDON, ns = ...

local D, L, Schema = ns.D, ns.L, ns.Schema
local PF = ns.ProcFx
local Card = PF.Cards.Card
local Cards = PF.Cards.Manager

-- The examples on the settings page of the proc effects. Effects tab: a stage on top of the page with a plain figure and the
-- arcs as the settings draw them (the parts of Display.lua: size, distance, theme and place of the procs; a neutral pair while no
-- proc has a place). Cards tab: a preview band with three sample cards in the real card layout (plain figures, no combat log).

local max, min = math.max, math.min

-- Effects stage --------------------------------------------------------------------------------------------------------------

PF.STAGE_HEIGHT = 190
local MARGIN = 10
local FALLBACK_W = 400

function PF.NewStage(parent)
    local s = { arcs = {} }
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    f:SetClipsChildren(true)
    local canvas = CreateFrame("Frame", nil, f)
    canvas:SetSize(1, 1)
    canvas:SetPoint("CENTER", f, "CENTER", 0, 0)
    s.frame, s.canvas = f, canvas
    -- a plain figure in the middle: head and body
    s.body = canvas:CreateTexture(nil, "ARTWORK")
    s.body:SetSize(26, 56)
    s.body:SetPoint("CENTER", canvas, "CENTER", 0, -8)
    s.head = canvas:CreateTexture(nil, "ARTWORK")
    s.head:SetSize(16, 16)
    s.head:SetPoint("BOTTOM", s.body, "TOP", 0, 3)
    local function tint()
        local r, g, b = D.color("muted")
        s.body:SetColorTexture(r, g, b, 0.45)
        s.head:SetColorTexture(r, g, b, 0.45)
    end
    tint()
    D.register(f, tint)

    function s:Paint()
        local specs = PF.PreviewSpecs()
        local w, h = f:GetWidth(), f:GetHeight()
        if type(w) ~= "number" or w <= 1 then w = FALLBACK_W end
        if type(h) ~= "number" or h <= 1 then h = PF.STAGE_HEIGHT end
        local reachX, reachY = 30, 40
        for _, spec in ipairs(specs) do
            reachX = max(reachX, math.abs(spec.dx) + spec.w / 2)
            reachY = max(reachY, math.abs(spec.dy) + spec.h / 2)
        end
        local scale = min(1, (w / 2 - MARGIN) / reachX, (h / 2 - MARGIN) / reachY)
        canvas:SetScale(max(0.05, scale))
        self.scale = scale
        for i, spec in ipairs(specs) do
            local arc = self.arcs[i]
            if not arc then
                arc = { frame = CreateFrame("Frame", nil, canvas) }
                arc.tex = arc.frame:CreateTexture(nil, "ARTWORK")
                arc.tex:SetAllPoints(arc.frame)
                self.arcs[i] = arc
            end
            arc.frame:SetSize(spec.w, spec.h)
            arc.frame:ClearAllPoints()
            arc.frame:SetPoint("CENTER", canvas, "CENTER", spec.dx, spec.dy)
            PF.PaintArt(arc.tex, spec)
            arc.spec = spec
            arc.frame:Show()
            -- the pulse (when the effect is animated) runs only while the stage is on screen and the animation level allows it
            if not arc.pulse then
                arc.pulse = PF.Pulse(arc.frame)
            elseif not PF.Animated() then
                arc.pulse:Stop()
            elseif f:IsShown() and not arc.pulse:IsPlaying() then
                arc.pulse:Play()
            end
        end
        for i = #specs + 1, #self.arcs do
            local arc = self.arcs[i]
            arc.frame:Hide()
            arc.spec = nil
        end
        self.count = #specs
    end

    function s:Stop()
        for _, arc in ipairs(self.arcs) do
            if arc.pulse then
                arc.pulse:Stop()
            end
        end
    end

    function s:Play()
        if not PF.Animated() then
            return
        end
        for _, arc in ipairs(self.arcs) do
            if arc.pulse then
                arc.pulse:Play()
            end
        end
    end

    f:SetScript("OnHide", function() s:Stop() end)
    f:SetScript("OnShow", function() s:Play() end)
    f:SetScript("OnSizeChanged", function() s:Paint() end)
    return s
end

-- Cards band ------------------------------------------------------------------------------------------------------------------

local GAP, PAD, DIM_OFF = 14, 8, 0.35

local function samples()
    local base = { source = "cooldown", name = L("Beispiel", "Example"), icon = Card.NEUTRAL_ICON, complete = true }
    local function proc(lines)
        local p = {}
        for k, v in pairs(base) do p[k] = v end
        p.lines = lines
        return p
    end
    return {
        proc({ { text = "291" }, { text = "317" } }),
        proc({ { text = "412" } }),
        proc({ { text = "412" }, { miss = true } }),
    }
end

Schema.Preview("procfx.cards", {
    height = 130,
    build = function(stage)
        stage.env = Cards.PreviewEnv()
        stage.procs = samples()
        stage.cards = {}
        for i = 1, #stage.procs do
            stage.cards[i] = Card.Create(stage.env, stage.canvas)
        end
    end,
    update = function(stage)
        local cfg = Cards.Cfg()
        local scale = 1
        local amounts = cfg.amounts == true
        local shown, totalW, maxH = {}, 0, 0
        for i, card in ipairs(stage.cards) do
            card.frame:Hide()
            Card.Clear(card)
            local model = Card.Content(stage.env, stage.procs[i], cfg, amounts)
            if model then
                Card.Fill(card, model, cfg)
                card.frame:SetScale(scale)
                shown[#shown + 1] = card
                totalW = totalW + card.frame:GetWidth() * scale
                maxH = max(maxH, card.height * scale)
            end
        end
        if #shown == 0 then
            stage.canvas:Hide()
            return
        end
        totalW = totalW + (#shown - 1) * GAP
        local canvas = stage:Fit(totalW + 2 * PAD, maxH + 2 * PAD)
        canvas:Show()
        local x = PAD
        for _, card in ipairs(shown) do
            local w = card.frame:GetWidth() * scale
            card.frame:ClearAllPoints()
            card.frame:SetPoint("TOPLEFT", canvas, "TOPLEFT", x / scale, -(PAD + (maxH - card.height * scale) / 2) / scale)
            card.frame:Show()
            x = x + w + GAP
        end
        canvas:SetAlpha(cfg.enabled == true and 1 or DIM_OFF)
    end,
})
