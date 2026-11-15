local ADDON, ns = ...

local C, D, UF, Pixel = ns.C, ns.D, ns.UF, ns.Pixel
local GF = ns.GroupFrames

local UnitIsGroupLeader, UnitIsGroupAssistant, UnitIsDeadOrGhost = UnitIsGroupLeader, UnitIsGroupAssistant, UnitIsDeadOrGhost
local UnitGroupRolesAssigned, UnitThreatSituation = UnitGroupRolesAssigned, UnitThreatSituation
local secret = C.secret
local px = Pixel.px

-- Power bar by role, the leader marker, the places of the role icon and the raid marker, and the threat outline.

-- Power -------------------------------------------------------------------------------------------------------------

-- The library's power element, gated by `power.mode`: "all", "healers" (units whose assigned role is healer; the role of
-- a group member is readable) or "none". The role is read on a full update and when roles change; the unit events
-- of a unit without a bar cost one field test.
local base = UF.elements.power

local function gate(frame)
    local mode = frame.zuiGS.power.mode
    local wanted = false
    if mode == "all" then
        wanted = true
    elseif mode == "healers" then
        local role = UnitGroupRolesAssigned(frame.unit)
        frame.zuiRoleHealer = not secret(role) and role == "HEALER"
        wanted = frame.zuiRoleHealer
    end
    frame.zuiPowerOn = wanted
    if wanted ~= frame.zuiCfg.power.enabled then
        frame.zuiCfg.power.enabled = wanted
        frame.zuiPowerToken = nil
        UF.LayoutBars(frame)
    end
end

UF.Element("grouppower", {
    events = base.events,
    globalEvents = { "PLAYER_ROLES_ASSIGNED" },
    Update = function(frame, event)
        if event == nil or event == "PLAYER_ROLES_ASSIGNED" then
            gate(frame)
        end
        if frame.zuiPowerOn then
            base.Update(frame)
        end
    end,

    Enabled = function(frame)
        local power = frame.zuiGS.power
        return power.mode ~= "none" and power.height > 0
    end,

    Create = base.Create,
    Style = base.Style,
    Layout = base.Layout,

    Preview = function(frame, fake)
        frame.zuiRoleHealer = fake.role == "HEALER"
        local wanted = GF.PowerWanted(frame)
        frame.zuiPowerOn = wanted
        if wanted ~= frame.zuiCfg.power.enabled then
            frame.zuiCfg.power.enabled = wanted
            UF.LayoutBars(frame)
        end
        if wanted then
            base.Preview(frame, fake)
        end
    end,
})

-- Leader and assistant, and the places of the other marks -------------------------------------------------------------------

local ICON_GAP = 2

-- Large enough to read at a glance: 11 in the smallest raid cell, up to 18 in a party frame.
local function iconSize(frame)
    return math.min(18, math.max(11, math.floor(frame.zuiH * 0.36)))
end

local PLATE_PAD = 1

-- A dark plate behind an icon: the icons are drawn in role or accent colour on a bar in class colour.
local function plate(frame)
    local tex = UF.TextLayer(frame):CreateTexture(nil, "ARTWORK", nil, 2)
    tex:Hide()
    return tex
end

local function paintPlate(tex)
    local r, g, b = D.color("bg")
    tex:SetColorTexture(r, g, b, 0.78)
end

local function placePlate(tex, icon, size)
    tex:ClearAllPoints()
    tex:SetPoint("CENTER", icon, "CENTER", 0, 0)
    tex:SetSize(size + 2 * PLATE_PAD, size + 2 * PLATE_PAD)
end

local function readableTrue(value)
    return not secret(value) and value == true
end

local function showLeader(frame, which)
    if which == frame.zuiLeaderShown then
        return
    end
    frame.zuiLeaderShown = which
    local tex = frame.zuiLeader
    if which then
        D.setIcon(tex, which)
        tex:SetVertexColor(D.color("accent"))
        tex:Show()
    else
        tex:Hide()
    end
    frame.zuiLeaderPlate:SetShown(which ~= nil)
end

local function updateLeader(frame)
    local unit = frame.unit
    if readableTrue(UnitIsGroupLeader(unit)) then
        showLeader(frame, "leader")
    elseif readableTrue(UnitIsGroupAssistant(unit)) then
        showLeader(frame, "assist")
    else
        showLeader(frame, nil)
    end
end

UF.Element("groupmarks", {
    globalEvents = { "PARTY_LEADER_CHANGED" },
    Update = function(frame)
        if frame.zuiGS.leader then
            updateLeader(frame)
        end
    end,

    Create = function(frame)
        local tex = UF.TextLayer(frame):CreateTexture(nil, "OVERLAY")
        tex:Hide()
        frame.zuiLeader = tex
        frame.zuiLeaderPlate = plate(frame)
        frame.zuiRolePlate = plate(frame)
    end,

    -- the width the text area gives up on the left for the icons that may show there
    Style = function(frame)
        local gs, size = frame.zuiGS, iconSize(frame)
        local inset = 0
        if gs.role then
            inset = inset + size + ICON_GAP + 2 * PLATE_PAD
        end
        if gs.leader then
            inset = inset + size + ICON_GAP + 2 * PLATE_PAD
        end
        frame.zuiMarkInset = inset > 0 and inset + ICON_GAP or 0
        frame.zuiLeader:SetSize(size, size)
        paintPlate(frame.zuiLeaderPlate)
        paintPlate(frame.zuiRolePlate)
        -- the next update shows them again when they apply; the library's role element resets its own cache on a
        -- restyle but not its texture, which would stay up when the role turns unreadable
        frame.zuiLeaderShown = nil
        frame.zuiLeader:Hide()
        frame.zuiLeaderPlate:Hide()
        if frame.zuiRole and frame.zuiRoleShown == nil then
            frame.zuiRole:Hide()
            frame.zuiRolePlate:Hide()
        end
        if not gs.role then
            frame.zuiRolePlate:Hide()
        end
    end,

    -- role icon and leader marker side by side in the top left corner; the raid marker straddles the top edge
    Layout = function(frame)
        local gs, hb, size = frame.zuiGS, frame.zuiHealth, iconSize(frame)
        local x = 2 + PLATE_PAD
        local role = frame.zuiRole
        if role then
            role:ClearAllPoints()
            role:SetSize(size, size)
            role:SetPoint("TOPLEFT", hb, "TOPLEFT", x, -2 - PLATE_PAD)
            placePlate(frame.zuiRolePlate, role, size)
        end
        if gs.role then
            x = x + size + ICON_GAP + 2 * PLATE_PAD
        end
        frame.zuiLeader:ClearAllPoints()
        frame.zuiLeader:SetPoint("TOPLEFT", hb, "TOPLEFT", x, -2 - PLATE_PAD)
        placePlate(frame.zuiLeaderPlate, frame.zuiLeader, size)
        local raid = frame.zuiRaid
        if raid then
            local rs = math.min(14, math.max(10, math.floor(frame.zuiH * 0.34)))
            raid:ClearAllPoints()
            raid:SetSize(rs, rs)
            raid:SetPoint("CENTER", frame, "TOP", 0, 0)
        end
    end,

    Preview = function(frame)
        showLeader(frame, frame.zuiGS.leader and frame.zuiPrevLeader or nil)
    end,
})

-- Threat ------------------------------------------------------------------------------------------------------------------

-- An outline in the threat colour: the unit's own situation (UnitThreatSituation(unit)), hidden when the client
-- hides it. The outline sits inside the one of the target highlight.
local COLOR = { "threatHigh", "threatUnsafe", "threatAggro" }
local SIDES = { "top", "bottom", "left", "right" }

local function setStatus(frame, status)
    if status == frame.zuiThreatStatus then
        return
    end
    frame.zuiThreatStatus = status
    local box = frame.zuiThreat
    if status == 0 then
        box:Hide()
        return
    end
    local r, g, b = D.color(COLOR[status])
    for i = 1, 4 do
        box.lines[SIDES[i]]:SetColorTexture(r, g, b, 1)
    end
    box:Show()
end

local function updateThreat(frame)
    local unit = frame.unit
    local status = UnitThreatSituation(unit)
    if secret(status) or not status or status < 1 or status > 3 or UnitIsDeadOrGhost(unit) then
        setStatus(frame, 0)
    else
        setStatus(frame, status)
    end
end

local function styleThreat(box)
    local t, inset = px(2), px(2)
    local lines, frame = box.lines, box.owner
    for i = 1, 4 do
        lines[SIDES[i]]:ClearAllPoints()
    end
    lines.top:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -inset)
    lines.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -inset, -inset)
    lines.top:SetHeight(t)
    lines.bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", inset, inset)
    lines.bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset)
    lines.bottom:SetHeight(t)
    lines.left:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -inset - t)
    lines.left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", inset, inset + t)
    lines.left:SetWidth(t)
    lines.right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -inset, -inset - t)
    lines.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset + t)
    lines.right:SetWidth(t)
    box.owner.zuiThreatStatus = nil -- the palette may have changed (colour vision): repaint
end

UF.Element("groupthreat", {
    events = { "UNIT_THREAT_SITUATION_UPDATE" },
    Update = updateThreat,

    Enabled = function(frame)
        return frame.zuiGS.threat == true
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
        frame.zuiThreat = box
        styleThreat(box)
        D.register(box, styleThreat)
    end,

    Style = function(frame)
        frame.zuiThreatStatus = nil
        if frame.zuiGS.threat ~= true then
            frame.zuiThreat:Hide()
        end
    end,

    Preview = function(frame, fake)
        frame.zuiThreatStatus = nil
        local status = frame.zuiGS.threat and fake.threat or 0
        setStatus(frame, (status >= 1 and status <= 3) and status or 0)
    end,
})
