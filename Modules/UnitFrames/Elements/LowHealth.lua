local ADDON, ns = ...

local C, D, UF, Perf, Anim, Pixel = ns.C, ns.D, ns.UF, ns.Perf, ns.Anim, ns.Pixel

local UnitHealthPercent, UnitIsDeadOrGhost, UnitIsConnected = UnitHealthPercent, UnitIsDeadOrGhost, UnitIsConnected

-- Low-health warning: a red overlay on the health bar whose alpha the client computes from a step curve on the
-- health percentage (UnitHealthPercent with a curve, the result goes straight to SetAlpha). There is no Lua
-- comparison anywhere. Unverified in game; guard "uf.lowhealth" hides the overlay when it fails.

local KEY = "uf.lowhealth"

-- The player frame says it by form as well (design review 2, finding 7: at 22 % the own frame was not what caught the eye):
--   * corner brackets in the danger colour just outside the four corners of the frame, each on a dark backing so it reads on
--     any background and without colour;
--   * a dark chip with a red edge under the health text: the number stands out of the red bar (not under the large readout
--     box of a family that has one: that box is its own weight).
-- Both lie on frames whose alpha is the same client-computed value as the overlay (one curve read per update, no comparison).
-- Static: only the overlay pulses, as before (in combat, animation level "Standard" and up); at level 0 everything stands.
local BRACKET_ARM, BRACKET_OUT, BRACKET_LINE = 16, 3, 3
local CHIP_PAD_X, CHIP_PAD_Y = 3, 1

-- Alpha 1 below the threshold, 0 from it. Rebuilt when the threshold changes.
local function buildCurve(threshold)
    local curve = C_CurveUtil.CreateCurve()
    curve:SetType(Enum.LuaCurveType.Step)
    curve:AddPoint(0, 1)
    curve:AddPoint(threshold, 0)
    return curve
end

-- The alpha of the overlay and of the player's brackets and chip (a secret number is fine for SetAlpha).
local function setAlpha(frame, alpha)
    frame.zuiLowTex:SetAlpha(alpha)
    local mark = frame.zuiLowMark
    if mark then
        mark:SetAlpha(alpha)
        frame.zuiLowChipBox:SetAlpha(alpha)
    end
end

local function apply(frame)
    if not frame.zuiLowCurve then
        error("uf.lowhealth: the step curve could not be built")
    end
    local unit = frame.unit
    if UnitIsDeadOrGhost(unit) or not UnitIsConnected(unit) then
        setAlpha(frame, 0)
    else
        setAlpha(frame, UnitHealthPercent(unit, true, frame.zuiLowCurve))
    end
    return true
end

local function update(frame)
    if C.guard(KEY, apply, frame) ~= true then
        setAlpha(frame, 0)
    end
end

-- The brackets and the chip of the player frame: made once, on the first style of the player frame.
local CORNERS = { { "TOPLEFT", -1, 1 }, { "TOPRIGHT", 1, 1 }, { "BOTTOMLEFT", -1, -1 }, { "BOTTOMRIGHT", 1, -1 } }

local function makeMark(frame)
    local mark = CreateFrame("Frame", nil, frame)
    mark:SetAllPoints(frame)
    mark:SetFrameLevel(frame:GetFrameLevel() + 31) -- above the threat outline (+30)
    mark:SetAlpha(0)
    local parts = {}
    for i = 1, #CORNERS do
        -- per corner: backing and line of the arm along the edge (h) and of the arm up or down (v)
        local corner = {}
        for _, key in ipairs({ "hBack", "vBack", "h", "v" }) do
            local tex = mark:CreateTexture(nil, "OVERLAY", nil, (key == "h" or key == "v") and 2 or 1)
            tex:SetTexture(D.tex.white)
            corner[key] = tex
        end
        parts[i] = corner
    end
    mark.corners = parts
    -- the chip: under the text layer (+20), over the health bar and its overlay
    local box = CreateFrame("Frame", nil, frame)
    box:SetAllPoints(frame)
    box:SetFrameLevel(frame:GetFrameLevel() + 19)
    box:SetAlpha(0)
    local chip = box:CreateTexture(nil, "ARTWORK")
    chip:SetTexture(D.tex.white)
    local edges = {}
    for i = 1, 4 do
        edges[i] = box:CreateTexture(nil, "ARTWORK", nil, 1)
        edges[i]:SetTexture(D.tex.white)
    end
    chip.edges = edges
    frame.zuiLowMark, frame.zuiLowChipBox, frame.zuiLowChip = mark, box, chip
end

local function styleMark(frame)
    local mark = frame.zuiLowMark
    local px = Pixel.px
    local t, b = px(BRACKET_LINE), px(1) -- line, and the backing around it
    local arm, out = BRACKET_ARM, BRACKET_OUT
    local r, g, bl = D.color("danger")
    for i = 1, #CORNERS do
        local point, sx, sy = CORNERS[i][1], CORNERS[i][2], CORNERS[i][3]
        local c = mark.corners[i]
        local x, y = sx * out, sy * out
        -- the horizontal arm runs inwards from the corner, the vertical one towards the middle
        c.h:ClearAllPoints()
        c.h:SetPoint(point, mark, point, x, y)
        c.h:SetSize(arm, t)
        c.v:ClearAllPoints()
        c.v:SetPoint(point, mark, point, x, y)
        c.v:SetSize(t, arm)
        c.hBack:ClearAllPoints()
        c.hBack:SetPoint(point, mark, point, x + sx * b, y + sy * b)
        c.hBack:SetSize(arm + 2 * b, t + 2 * b)
        c.vBack:ClearAllPoints()
        c.vBack:SetPoint(point, mark, point, x + sx * b, y + sy * b)
        c.vBack:SetSize(t + 2 * b, arm + 2 * b)
        c.h:SetVertexColor(r, g, bl, 1)
        c.v:SetVertexColor(r, g, bl, 1)
        c.hBack:SetVertexColor(0, 0, 0, 0.85)
        c.vBack:SetVertexColor(0, 0, 0, 0.85)
    end
    -- the chip follows the health text (its drawn extent, or its box); none under a readout box or without the text (also when
    -- the health element hides it because it does not fit, zuiHealthTextFits)
    local chip, fs = frame.zuiLowChip, frame.zuiHealthText
    chip:ClearAllPoints()
    local edges = chip.edges
    local on = fs ~= nil and frame.zuiHealthShowText == true and frame.zuiHealthTextFits ~= false and not frame.zuiHealthReadout
    if on then
        local w = frame.zuiHealthSized and UF.HealthTextWidth and UF.HealthTextWidth(frame) or 0
        if frame.zuiHealthSized and w > 0 then
            -- the text has a box of a family (wider than the text): the chip hugs the widest text of the format at the side the
            -- text is justified to, as tall as the font (the value itself may be secret: nothing is measured from it)
            local justify = fs.GetJustifyH and fs:GetJustifyH() or "RIGHT"
            local _, size = fs:GetFont()
            chip:SetPoint(justify, fs, justify, justify == "LEFT" and -CHIP_PAD_X or (justify == "RIGHT" and CHIP_PAD_X or 0), 0)
            chip:SetSize(w + 2 * CHIP_PAD_X, (tonumber(size) or 11) + 2 * CHIP_PAD_Y)
        else
            -- the text sizes itself: the chip follows its drawn extent
            chip:SetPoint("TOPLEFT", fs, "TOPLEFT", -CHIP_PAD_X, CHIP_PAD_Y)
            chip:SetPoint("BOTTOMRIGHT", fs, "BOTTOMRIGHT", CHIP_PAD_X, -CHIP_PAD_Y)
        end
        local br, bg, bb = D.color("bg")
        chip:SetVertexColor(br, bg, bb, 0.92)
        -- a 1 px frame in the danger colour: dark core, white number, red edge
        for i = 1, 4 do
            edges[i]:ClearAllPoints()
            edges[i]:SetVertexColor(r, g, bl, 1)
        end
        edges[1]:SetPoint("TOPLEFT", chip, "TOPLEFT", 0, 0)
        edges[1]:SetPoint("TOPRIGHT", chip, "TOPRIGHT", 0, 0)
        edges[1]:SetHeight(b)
        edges[2]:SetPoint("BOTTOMLEFT", chip, "BOTTOMLEFT", 0, 0)
        edges[2]:SetPoint("BOTTOMRIGHT", chip, "BOTTOMRIGHT", 0, 0)
        edges[2]:SetHeight(b)
        edges[3]:SetPoint("TOPLEFT", chip, "TOPLEFT", 0, 0)
        edges[3]:SetPoint("BOTTOMLEFT", chip, "BOTTOMLEFT", 0, 0)
        edges[3]:SetWidth(b)
        edges[4]:SetPoint("TOPRIGHT", chip, "TOPRIGHT", 0, 0)
        edges[4]:SetPoint("BOTTOMRIGHT", chip, "BOTTOMRIGHT", 0, 0)
        edges[4]:SetWidth(b)
    end
    chip:SetShown(on)
    for i = 1, 4 do
        edges[i]:SetShown(on)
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
        if frame.zuiKey == "player" then
            if not frame.zuiLowMark then
                makeMark(frame)
            end
            styleMark(frame)
        end
        local threshold = 0.35 -- fixed: 35 percent, as in the group frames
        if threshold ~= frame.zuiLowThreshold then
            frame.zuiLowThreshold = threshold
            frame.zuiLowCurve = C.guard(KEY, buildCurve, threshold)
        end
        if cfg.lowHealth.enabled ~= true then
            setAlpha(frame, 0)
            Anim.pulse(frame.zuiLow, false)
        end
    end,

    -- the health text may have moved or changed its box (the health element lays out before this one)
    Layout = function(frame)
        if frame.zuiLowMark then
            styleMark(frame)
        end
    end,

    Preview = function(frame, fake)
        local threshold = frame.zuiLowThreshold or 0.35
        setAlpha(frame, (fake.health < threshold and not fake.dead and not fake.offline) and 1 or 0)
    end,
})
