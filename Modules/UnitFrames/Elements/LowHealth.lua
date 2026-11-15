local ADDON, ns = ...

local C, D, UF, Perf, Anim = ns.C, ns.D, ns.UF, ns.Perf, ns.Anim

local UnitHealthPercent, UnitIsDeadOrGhost, UnitIsConnected = UnitHealthPercent, UnitIsDeadOrGhost, UnitIsConnected

-- Low-health warning: a red overlay on the health bar whose alpha the client computes from a step curve on the
-- health percentage (UnitHealthPercent with a curve, the result goes straight to SetAlpha). There is no Lua
-- comparison anywhere. Unverified in game; guard "uf.lowhealth" hides the overlay when it fails.

local KEY = "uf.lowhealth"

-- Alpha 1 below the threshold, 0 from it. Rebuilt when the threshold changes.
local function buildCurve(threshold)
    local curve = C_CurveUtil.CreateCurve()
    curve:SetType(Enum.LuaCurveType.Step)
    curve:AddPoint(0, 1)
    curve:AddPoint(threshold, 0)
    return curve
end

local function apply(frame)
    if not frame.zuiLowCurve then
        error("uf.lowhealth: the step curve could not be built")
    end
    local unit = frame.unit
    local tex = frame.zuiLowTex
    if UnitIsDeadOrGhost(unit) or not UnitIsConnected(unit) then
        tex:SetAlpha(0)
    else
        tex:SetAlpha(UnitHealthPercent(unit, true, frame.zuiLowCurve))
    end
    return true
end

local function update(frame)
    if C.guard(KEY, apply, frame) ~= true then
        frame.zuiLowTex:SetAlpha(0)
    end
end

-- The pulse: player frame only, in combat only, and only when the animation level allows it.
local function pulse(frame)
    local on = frame.zuiKey == "player" and frame.zuiCfg.lowHealth.enabled == true and C.fighting()
        and Perf.k.animLevel >= 2
    Anim.pulse(frame.zuiLow, on)
end

UF.Element("lowhealth", {
    events = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_CONNECTION" },
    globalEvents = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" },
    on = { PLAYER_REGEN_DISABLED = pulse, PLAYER_REGEN_ENABLED = pulse },
    Update = function(frame, event)
        update(frame)
        if event == nil then
            pulse(frame)
        end
    end,

    Enabled = function(_, cfg)
        return cfg.lowHealth.enabled == true
    end,

    Create = function(frame)
        local box = CreateFrame("Frame", nil, frame.zuiHealth)
        box:SetAllPoints(frame.zuiHealth)
        local tex = box:CreateTexture(nil, "OVERLAY")
        tex:SetAllPoints(box)
        tex:SetAlpha(0)
        frame.zuiLow, frame.zuiLowTex = box, tex
    end,

    Style = function(frame, cfg)
        local r, g, b = D.color("danger")
        frame.zuiLowTex:SetColorTexture(r, g, b, 0.45)
        local threshold = cfg.lowHealth.threshold
        if type(threshold) ~= "number" or threshold <= 0 or threshold >= 1 then
            threshold = 0.35
        end
        if threshold ~= frame.zuiLowThreshold then
            frame.zuiLowThreshold = threshold
            frame.zuiLowCurve = C.guard(KEY, buildCurve, threshold)
        end
        if cfg.lowHealth.enabled ~= true then
            frame.zuiLowTex:SetAlpha(0)
            Anim.pulse(frame.zuiLow, false)
        end
    end,

    Preview = function(frame, fake)
        local threshold = frame.zuiLowThreshold or 0.35
        frame.zuiLowTex:SetAlpha((fake.health < threshold and not fake.dead and not fake.offline) and 1 or 0)
    end,
})
