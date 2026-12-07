local ADDON, ns = ...

local C, D, UF, Pixel = ns.C, ns.D, ns.UF, ns.Pixel

local UnitThreatSituation, UnitIsDeadOrGhost = UnitThreatSituation, UnitIsDeadOrGhost
local secret = C.secret
local px = Pixel.px

-- An outline in the threat colour. Player frame: the own threat situation; any other frame: the player's
-- situation against that unit. The status is secret against some units: then the outline stays hidden, and the
-- status never indexes the colour table.

local COLOR = { "threatHigh", "threatUnsafe", "threatAggro" }
local SIDES = { "top", "bottom", "left", "right" }

-- The colour of a threat status (1..3), for the line of the plate of a frame with an identity (Family.lua).
function UF.ThreatColor(status)
    return D.color(COLOR[status])
end

local function setStatus(frame, status)
    if status == frame.zuiThreatStatus then
        return
    end
    frame.zuiThreatStatus = status
    local lines = frame.zuiThreat.lines
    local geo = frame.zuiGeo
    if geo and geo.identity then
        -- a frame with an identity: no rectangle over the silhouette; the line of the plate takes the colour (a recipe without a line,
        -- minimal, shows nothing)
        frame.zuiThreat.box:Hide()
        UF.Family.PaintIdentityLine(frame)
        return
    end
    if status == 0 then
        frame.zuiThreat.box:Hide()
        return
    end
    local r, g, b = D.color(COLOR[status])
    for i = 1, 4 do
        lines[SIDES[i]]:SetColorTexture(r, g, b, 1)
    end
    frame.zuiThreat.box:Show()
end

local function update(frame)
    local unit = frame.unit
    local status
    if unit == "player" then
        status = UnitThreatSituation("player")
    else
        status = UnitThreatSituation("player", unit)
    end
    if secret(status) or not status or status < 1 or status > 3 or UnitIsDeadOrGhost(unit) then
        setStatus(frame, 0)
    else
        setStatus(frame, status)
    end
end

local function restyle(box)
    local t = px(2)
    local lines, frame = box.lines, box.owner
    for i = 1, 4 do
        lines[SIDES[i]]:ClearAllPoints()
    end
    lines.top:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    lines.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    lines.top:SetHeight(t)
    lines.bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    lines.bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    lines.bottom:SetHeight(t)
    lines.left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -t)
    lines.left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, t)
    lines.left:SetWidth(t)
    lines.right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -t)
    lines.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, t)
    lines.right:SetWidth(t)
    box.owner.zuiThreatStatus = nil -- the palette may have changed (colour vision): repaint
end

UF.Element("threat", {
    events = { "UNIT_THREAT_LIST_UPDATE" },
    feedbackEvents = { "UNIT_THREAT_SITUATION_UPDATE" },
    Update = update,

    Enabled = function(_, cfg)
        return cfg.threat == true
    end,

    Create = function(frame)
        local box = CreateFrame("Frame", nil, frame)
        box:SetAllPoints(frame)
        box:SetFrameLevel(frame:GetFrameLevel() + 30)
        local lines = {}
        for i = 1, 4 do
            lines[SIDES[i]] = box:CreateTexture(nil, "OVERLAY")
        end
        box.lines, box.owner = lines, frame
        box:Hide()
        frame.zuiThreat = { box = box, lines = lines }
        restyle(box)
        D.register(box, restyle)
    end,

    Style = function(frame, cfg)
        frame.zuiThreatStatus = nil
        if cfg.threat ~= true then
            frame.zuiThreat.box:Hide()
        end
    end,

    Preview = function(frame, fake)
        frame.zuiThreatStatus = nil
        local status = fake.threat or 0
        setStatus(frame, (status >= 1 and status <= 3) and status or 0)
    end,
})
