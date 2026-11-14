local ADDON, ns = ...

local C, D, UF, Perf = ns.C, ns.D, ns.UF, ns.Perf

local UnitHealthMax = UnitHealthMax

-- Incoming heals as a lighter extension of the health fill. Everything here is unverified in game (the client's
-- own frames in this build do not use the calculator): the calculator fills itself from the unit
-- (UnitGetDetailedHealPrediction), clamps natively, and hands secret numbers to a status bar that is anchored to
-- the end of the health fill. Any failure hides the element (guard "uf.healprediction").

local KEY = "uf.healprediction"

local function configure(calc)
    if Enum.UnitIncomingHealClampMode and calc.SetIncomingHealClampMode then
        calc:SetIncomingHealClampMode(Enum.UnitIncomingHealClampMode.MissingHealth)
    end
    if calc.SetIncomingHealOverflowPercent then
        calc:SetIncomingHealOverflowPercent(1)
    end
end

local function createBar(frame)
    local hb = frame.zuiHealth
    local bar = CreateFrame("StatusBar", nil, frame)
    bar:SetFrameLevel(hb:GetFrameLevel() + 1)
    bar:SetStatusBarTexture(D.tex[ns.Theme.barTexture] or D.tex.BarSoft)
    bar:SetStatusBarColor(1, 1, 1, 0.4)
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    bar:Hide()
    frame.zuiPred = bar
    -- starts where the fill ends; the width of the bar is the width of the health bar
    bar:SetPoint("TOPLEFT", hb:GetStatusBarTexture(), "TOPRIGHT", 0, 0)
    bar:SetPoint("BOTTOMLEFT", hb:GetStatusBarTexture(), "BOTTOMRIGHT", 0, 0)
    return bar
end

local function setup(frame)
    local calc = CreateUnitHealPredictionCalculator()
    configure(calc)
    frame.zuiCalc = calc
    createBar(frame)
    return true
end

local function fill(frame)
    local unit, calc, bar = frame.unit, frame.zuiCalc, frame.zuiPred
    UnitGetDetailedHealPrediction(unit, nil, calc)
    local incoming = calc:GetIncomingHeals()
    bar:SetMinMaxValues(0, UnitHealthMax(unit))
    bar:SetValue(incoming)
    bar:Show()
    return true
end

local function update(frame)
    if not frame.zuiCalc then
        if C.guard(KEY, setup, frame) ~= true then
            return
        end
        UF.LayoutBars(frame)
    end
    if C.guard(KEY, fill, frame) ~= true and frame.zuiPred then
        frame.zuiPred:Hide()
    end
end

local function wanted(cfg)
    return cfg.healPrediction == true and Perf.profile ~= "performance"
end

UF.Element("healprediction", {
    events = { "UNIT_HEAL_PREDICTION", "UNIT_MAXHEALTH", "UNIT_HEALTH" },
    Update = update,

    Enabled = function(_, cfg)
        return wanted(cfg)
    end,

    Style = function(frame, cfg)
        local bar = frame.zuiPred
        if bar then
            bar:SetStatusBarTexture(D.tex[ns.Theme.barTexture] or D.tex.BarSoft)
            if not wanted(cfg) then
                bar:Hide()
            end
        end
    end,

    Layout = function(frame)
        if frame.zuiPred then
            frame.zuiPred:SetWidth(frame.zuiGeo.barWidth)
        end
    end,

    Preview = function(frame, fake)
        local bar = frame.zuiPred
        if not bar then
            if C.guard(KEY, setup, frame) ~= true then
                return
            end
            UF.LayoutBars(frame)
            bar = frame.zuiPred
        end
        bar:SetMinMaxValues(0, 1)
        bar:SetValue(fake.incomingHeal or 0)
        bar:SetShown((fake.incomingHeal or 0) > 0)
    end,
})
