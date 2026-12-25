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
local PLATE_PAD = 1

-- A family with an identity: a symbol is not taller than the health box it sits in (the flat bar of the minimal recipe).
local function capToHealth(frame, size)
    local geo = frame.zuiGeo
    local box = geo and geo.identity and frame.zuiIdBox
    if box and box.health.shown then
        return math.min(size, math.max(6, box.health.h - 2 * PLATE_PAD))
    end
    return size
end

-- The height of the health bar the icons sit on.
local function healthHeight(frame)
    local geo = frame.zuiGeo
    local box = geo and geo.identity and frame.zuiIdBox
    if box and box.health.shown then
        return box.health.h
    end
    local bar = frame.zuiHealth
    local h = bar and bar.GetHeight and bar:GetHeight()
    return type(h) == "number" and h > 0 and h or frame.zuiH
end

-- A symbol never covers more than half the health bar.
local function iconSize(frame)
    local size = capToHealth(frame, math.min(18, math.max(11, math.floor(frame.zuiH * 0.36))))
    return math.min(size, math.max(8, math.floor(healthHeight(frame) * 0.5)))
end

-- A design with an identity leaves a column left of the bar (the shield of the horde and the alliance): the role icon and the
-- leader marker stand there, one above the other and without plates, so they do not cover the bar. Returns, in frame units, the
-- room (x0, y0, w, h) and the size of one icon; nil when the design has no such column or the role icon is set to a right corner.
local SIDE_MIN = 12
local function sideArea(frame)
    local geo = frame.zuiGeo
    local box = geo and geo.identity and not geo.mirror and frame.zuiIdBox
    if not (box and box.health.shown) then
        return nil
    end
    local position = frame.zuiGS.rolePosition
    if position ~= nil and position ~= "topleft" and position ~= "bottomleft" then
        return nil
    end
    local pl = box.plate.shown and box.plate or (box.plateFlat.shown and box.plateFlat) or nil
    if not pl or box.health.l - (pl.cl or 0) < SIDE_MIN then
        return nil
    end
    local x0 = pl.l + (pl.cl or 0)
    local w = box.health.l - x0
    local y0 = box.health.t
    local bottom = box.health.t + box.health.h
    if box.power.shown then
        bottom = box.power.t + box.power.h
    end
    local h = bottom - y0
    local size = math.min(math.min(18, math.max(11, math.floor(frame.zuiH * 0.36))), w - 2, math.floor((h - 2) / 2))
    if size < 6 then
        return nil
    end
    return x0, y0, w, h, size
end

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

-- Places of the icons ---------------------------------------------------------------------------------------------------------

-- The role icon, the raid marker and the debuff row each choose a corner (rolePosition, raidTargetPosition, debuffs.position);
-- the raid marker may also stay on the top edge ("top"). The leader marker (top left) and the own effects (top right) are fixed.
-- Symbols of one corner stand side by side, from the edge towards the middle, in this order:
--   top left      role icon, leader marker, raid marker, debuffs
--   top right     own effects, role icon, raid marker, debuffs
--   bottom        role icon, raid marker, debuffs
-- A fixed symbol keeps its place; a chosen one steps inward. The dispellable debuff sits at the right edge: a chosen symbol of a
-- right corner that would touch it moves inward too. Computed when a frame is styled or laid out, never per event.
local CORNER = {
    topleft = { "TOPLEFT", 1, -1 }, topright = { "TOPRIGHT", -1, -1 },
    bottomleft = { "BOTTOMLEFT", 1, 1 }, bottomright = { "BOTTOMRIGHT", -1, 1 },
}
GF.CORNER = CORNER
GF.CORNERS = { "topleft", "topright", "bottomleft", "bottomright" }
local STACK = {
    topleft = { "role", "leader", "raidTarget", "debuffs" },
    topright = { "ownBuffs", "role", "raidTarget", "debuffs" },
    bottomleft = { "role", "raidTarget", "debuffs" },
    bottomright = { "role", "raidTarget", "debuffs" },
}
local FIXED = { leader = true, ownBuffs = true }

-- what each symbol is right now: switched on, its corner (nil: not in a corner), the room it takes, and whether it is an icon
-- on the health bar (with a plate) or an aura row; reused, one fill per call
local ITEM = { role = {}, leader = {}, raidTarget = {}, debuffs = {}, ownBuffs = {} }
local SUM = { topleft = 0, topright = 0, bottomleft = 0, bottomright = 0 }

local function raidSize(frame)
    return capToHealth(frame, math.min(14, math.max(10, math.floor(frame.zuiH * 0.34))))
end

local function rowWidth(frame, which, cfg)
    local d = frame.zuiAura and frame.zuiAura[which]
    if d and d.width then
        return d.width
    end
    return cfg.max * GF.AuraSize(frame, which) + (cfg.max - 1) * 2
end

local function fill(frame)
    local gs, size = frame.zuiGS, iconSize(frame)
    local it = ITEM.role
    it.on, it.w, it.h, it.icon = gs.role == true, size + 2 * PLATE_PAD, size, true
    it.corner = CORNER[gs.rolePosition] and gs.rolePosition or "topleft"
    it = ITEM.leader
    it.on, it.w, it.h, it.icon, it.corner = gs.leader == true, size + 2 * PLATE_PAD, size, true, "topleft"
    if sideArea(frame) then
        -- in the column beside the bar: no corner of the bar, no room taken from the text
        ITEM.role.corner, ITEM.leader.corner = nil, nil
    end
    it = ITEM.raidTarget
    local rs = raidSize(frame)
    it.on, it.w, it.h, it.icon = gs.raidTarget == true, rs, rs, true
    -- a family with a name zone: the top edge belongs to the zone, the marker takes the far top corner (the setting stays)
    local position = gs.raidTargetPosition
    if position == "top" and GF.Family.HasZone(frame) then
        position = "topright"
    end
    it.corner = CORNER[position] and position or nil
    it = ITEM.debuffs
    it.on, it.w, it.h, it.icon = gs.debuffs.enabled == true, rowWidth(frame, "debuffs", gs.debuffs), GF.AuraSize(frame, "debuffs"), false
    it.corner = CORNER[gs.debuffs.position] and gs.debuffs.position or "bottomleft"
    it = ITEM.ownBuffs
    it.on, it.w, it.h, it.icon, it.corner = gs.ownBuffs.enabled == true, rowWidth(frame, "ownBuffs", gs.ownBuffs),
        GF.AuraSize(frame, "ownBuffs"), false, "topright"
    -- the rows that stand in the aura zone of the health bar (Style.lua) take no corner
    local z = frame.zuiAuraZone
    if z and z.on and frame.zuiGeo and frame.zuiGeo.identity then
        if z.debuffs then
            ITEM.debuffs.corner = nil
        end
        if z.ownBuffs then
            ITEM.ownBuffs.corner = nil
        end
    end
end

-- The room the icons take at the left and at the right edge (the text gives way): the widest of the two corners of a side,
-- each with one more gap after the last icon; 0 when nothing stands there. Aura rows do not count. `noLeader`: without the leader
-- marker (it shows on one frame of the group; GF.TextInset).
function GF.MarkInsets(frame, noLeader)
    fill(frame)
    for corner in pairs(SUM) do
        SUM[corner] = 0
    end
    for id, it in pairs(ITEM) do
        if it.on and it.icon and it.corner and not (noLeader and id == "leader") then
            SUM[it.corner] = SUM[it.corner] + it.w + ICON_GAP
        end
    end
    local left = math.max(SUM.topleft, SUM.bottomleft)
    local right = math.max(SUM.topright, SUM.bottomright)
    return left > 0 and left + ICON_GAP or 0, right > 0 and right + ICON_GAP or 0
end

-- The places of every symbol of this frame: frame.zuiSlot[id] = { corner, x }, x the distance of the symbol's near edge from the
-- edge of the frame (an icon sits on the health bar: its edge is inside the bar). A symbol that is off still gets the place it
-- would take, without using room.
function GF.IconSlots(frame)
    fill(frame)
    local slot = frame.zuiSlot
    if not slot then
        slot = { role = {}, leader = {}, raidTarget = {}, debuffs = {}, ownBuffs = {} }
        frame.zuiSlot = slot
    end
    local gs, geo = frame.zuiGS, frame.zuiGeo
    local dispel = gs.dispel
    local dSize = GF.AuraSize(frame, "dispel")
    local dOn = dispel.enabled == true
    -- the aura zone of a family with an identity: the symbols of a right corner keep clear of it (the zone fills the height of the bar)
    local zone = frame.zuiAuraZone
    local zoneReach = nil
    if zone and zone.on and zone.n > 0 and geo.identity then
        zoneReach = frame.zuiW - zone.l + ICON_GAP
        dOn = false
    end
    local dTop = math.max((frame.zuiH - dSize) / 2, 2)
    local dReach = 3 + dSize + ICON_GAP
    -- a family with an identity measures the corners at the health box: geo.bottom already holds the power bar
    local bottom = 3 + (geo.bottom or 0)
    if not geo.identity then
        bottom = bottom + ((geo.powerH or 0) > 0 and geo.powerH + 1 or 0)
    end
    for c = 1, #GF.CORNERS do
        local corner = GF.CORNERS[c]
        local info = CORNER[corner]
        local right, top = info[2] < 0, info[3] < 0
        local side = right and (geo.barRight or 0) or (geo.barLeft or 0)
        local list, cursor = STACK[corner], nil
        for i = 1, #list do
            local id = list[i]
            local it = ITEM[id]
            if it.corner == corner then
                local x = cursor or (it.icon and side + 2 + PLATE_PAD or (right and 3 or math.max(3, side + 2)))
                if right and zoneReach and it.on and it.icon and x < zoneReach + PLATE_PAD then
                    x = zoneReach + PLATE_PAD
                end
                if right and dOn and it.on and not FIXED[id] then
                    -- does the symbol stand at the height of the dispellable debuff? then it keeps clear of it
                    local lo = top and 0 or frame.zuiH - bottom - it.h - 1
                    local hi = top and (geo.top or 0) + 3 + it.h + 1 or frame.zuiH
                    local reach = dReach + (it.icon and PLATE_PAD or 0)
                    if lo < dTop + dSize and hi > dTop and x < reach then
                        x = reach
                    end
                end
                local s = slot[id]
                s.corner, s.x = corner, x
                if it.on then
                    cursor = x + it.w + ICON_GAP + (it.icon and 0 or PLATE_PAD)
                end
            end
        end
    end
    for id, it in pairs(ITEM) do
        if not it.corner then
            slot[id].corner, slot[id].x = nil, nil
        end
    end
    return slot
end

-- The room the symbols of one corner take, from the frame edge: the far edge of the outermost symbol that is on, 0 when the
-- corner is empty. Reads what the last GF.IconSlots call filled in. Computed with the layout of a frame, never per event.
function GF.CornerReach(frame, corner)
    local slot, reach = frame.zuiSlot, 0
    if slot then
        for id, it in pairs(ITEM) do
            if it.on and it.corner == corner and slot[id] and slot[id].x then
                reach = math.max(reach, slot[id].x + it.w)
            end
        end
    end
    return reach
end

-- How many icons of the debuff row fit between its start and the nearest obstacle of its edge: the symbols of the opposite
-- corner of the same top or bottom edge (icons: the own effects row is not counted, a symbol standing behind it is),
-- else the edge of the frame. Reads what the last GF.IconSlots call filled in; nil when the row has no corner.
-- Computed with the layout of a frame, never per event.
local OPPOSITE = { topleft = "topright", topright = "topleft", bottomleft = "bottomright", bottomright = "bottomleft" }
function GF.DebuffFit(frame, slot)
    local s = slot.debuffs
    if not s.corner then
        return nil
    end
    local opposite, reach = OPPOSITE[s.corner], 0
    for id, it in pairs(ITEM) do
        if it.icon and it.on and it.corner == opposite and slot[id].x then
            reach = math.max(reach, slot[id].x + it.w)
        end
    end
    local far = frame.zuiW - (reach > 0 and reach + ICON_GAP or 3)
    local spacing, size = 2, ITEM.debuffs.h
    return math.max(0, math.floor((far - s.x + spacing) / (size + spacing)))
end

-- An icon of the health bar at its place: from the corner of the bar, inward by the distance of the slot.
local function placeIcon(region, frame, s)
    local info, geo = CORNER[s.corner], frame.zuiGeo
    local side = info[2] > 0 and geo.barLeft or geo.barRight
    region:ClearAllPoints()
    local dy = 2 + PLATE_PAD
    local box = frame.zuiGeo.identity and frame.zuiIdBox
    if box and box.health.shown then
        -- in the middle of a flat health box
        dy = math.max(0, math.min(dy, math.floor((box.health.h - region:GetHeight()) / 2)))
    end
    region:SetPoint(info[1], frame.zuiHealth, info[1], info[2] * (s.x - side), info[3] * dy)
end


-- The symbols on the health bar beside a text box of a family with an identity (Elements/Text.lua): the left edge the box must keep
-- clear of (from the left edge of the frame, 0: nothing there) and the right edge it may reach (frame.zuiW: nothing there), counting
-- the icons (role, leader marker, raid marker) whose height meets the rows t .. t + h of the box, the leader marker only on the frame
-- that shows it. Computed with the layout of a frame (and when the leader marker comes or goes), never per event.
function GF.IconReach(frame, t, h)
    local slot = GF.IconSlots(frame)
    local geo, box = frame.zuiGeo, frame.zuiIdBox
    local hb = box and box.health
    local lo, hi = 0, frame.zuiW
    if not (geo and geo.identity and hb and hb.shown) then
        return lo, hi
    end
    for id, it in pairs(ITEM) do
        local s = slot[id]
        if it.on and it.icon and it.corner and s.x and (id ~= "leader" or frame.zuiLeaderShown) then
            local dy = math.max(0, math.min(2 + PLATE_PAD, math.floor((hb.h - it.h) / 2)))
            local top = CORNER[it.corner][3] < 0 and hb.t + dy or hb.t + hb.h - dy - it.h
            if top - PLATE_PAD < t + h and top + it.h + PLATE_PAD > t then
                if CORNER[it.corner][2] > 0 then
                    lo = math.max(lo, s.x + it.w + ICON_GAP - PLATE_PAD)
                else
                    hi = math.min(hi, frame.zuiW - (s.x + it.w + ICON_GAP - PLATE_PAD))
                end
            end
        end
    end
    return lo, hi
end

-- The room the text gives up at the sides and the shift of its centre: the leader marker counts only on the frame that shows it, so
-- the other cells of a raid keep that room for the name.
function GF.TextInset(frame)
    if frame.zuiLeaderShown or frame.zuiMarkInsetFree == nil then
        return frame.zuiMarkInset or 0, frame.zuiMarkShift or 0
    end
    return frame.zuiMarkInsetFree, frame.zuiMarkShiftFree
end

local function showLeader(frame, which)
    if which == frame.zuiLeaderShown then
        return
    end
    local before = (frame.zuiLeaderShown ~= nil)
    frame.zuiLeaderShown = which
    if before ~= (which ~= nil) and frame.zuiMarkInsetFree ~= nil and frame.zuiMarkInsetFree ~= frame.zuiMarkInset then
        -- the text of this cell gives way to the marker or takes its room back
        if GF.RefitText then
            GF.RefitText(frame)
        end
        if GF.RefitWord then
            GF.RefitWord(frame)
        end
    end
    local tex = frame.zuiLeader
    if which then
        D.setIcon(tex, which)
        tex:SetVertexColor(D.color("accent"))
        tex:Show()
    else
        tex:Hide()
    end
    frame.zuiLeaderPlate:SetShown(which ~= nil and not frame.zuiMarkSide)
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

    -- the width the text area gives up at the sides for the icons that may show there; the text moves by the shift
    Style = function(frame)
        local gs, size = frame.zuiGS, iconSize(frame)
        local left, right = GF.MarkInsets(frame)
        frame.zuiMarkInset, frame.zuiMarkShift = left + right, (left - right) / 2
        left, right = GF.MarkInsets(frame, true)
        frame.zuiMarkInsetFree, frame.zuiMarkShiftFree = left + right, (left - right) / 2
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

    -- role icon, leader marker and raid marker at their places (see above); the raid marker may straddle the top edge
    Layout = function(frame)
        local size = iconSize(frame)
        local slot = GF.IconSlots(frame)
        local role = frame.zuiRole
        local x0, y0, w, _, sideSize = sideArea(frame)
        local side = x0 ~= nil
        if side ~= (frame.zuiMarkSide == true) then
            -- the plates come or go with the column; the next update shows them again where they apply
            frame.zuiMarkSide = side
            frame.zuiRolePlate:SetShown(not side and frame.zuiRoleShown ~= nil)
            frame.zuiLeaderPlate:SetShown(not side and frame.zuiLeaderShown ~= nil)
        end
        if side then
            -- role on top, leader below, centred in the column
            local x = x0 + math.floor((w - sideSize) / 2)
            if role then
                role:SetSize(sideSize, sideSize)
                role:ClearAllPoints()
                role:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -(y0 + 1))
            end
            frame.zuiLeader:SetSize(sideSize, sideSize)
            frame.zuiLeader:ClearAllPoints()
            frame.zuiLeader:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -(y0 + 1 + sideSize + 1))
        else
            if role then
                role:SetSize(size, size)
                placeIcon(role, frame, slot.role)
                placePlate(frame.zuiRolePlate, role, size)
            end
            frame.zuiLeader:SetSize(size, size)
            placeIcon(frame.zuiLeader, frame, slot.leader)
            placePlate(frame.zuiLeaderPlate, frame.zuiLeader, size)
        end
        local raid = frame.zuiRaid
        if raid then
            local rs = raidSize(frame)
            raid:SetSize(rs, rs)
            if slot.raidTarget.corner then
                placeIcon(raid, frame, slot.raidTarget)
            else
                raid:ClearAllPoints()
                raid:SetPoint("CENTER", frame, "TOP", 0, 0)
            end
        end
    end,

    Preview = function(frame)
        showLeader(frame, frame.zuiGS.leader and frame.zuiPrevLeader and "leader" or nil)
    end,
})

-- Threat ------------------------------------------------------------------------------------------------------------------

-- An outline in the threat colour: the unit's own situation (UnitThreatSituation(unit)), hidden when the client
-- hides it. The outline sits inside the corners of the target highlight.
local COLOR = { "threatHigh", "threatUnsafe", "threatAggro" }
local SIDES = { "top", "bottom", "left", "right" }

local function setStatus(frame, status)
    if status == frame.zuiThreatStatus then
        return
    end
    frame.zuiThreatStatus = status
    GF.Family.State(frame, "warn", status ~= 0)
    local box = frame.zuiThreat
    if status == 0 then
        box:Hide()
        return
    end
    local r, g, b = D.color(COLOR[status])
    for i = 1, 4 do
        box.lines[SIDES[i]]:SetColorTexture(r, g, b, 1)
    end
    GF.Family.TintOutline(box, r, g, b)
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

-- The threat is a continuous outline (the target has four corner angles at the edge of the frame, Body.lua): thick, and one pixel
-- inside the corners, so both read at once and without their colours.
local function styleThreat(box)
    local t, inset = px(3), px(3)
    local lines, frame = box.lines, box.owner
    -- a family with an identity: the strip PlateOutline of the plate (Style.lua), coloured by the next status
    local status = frame.zuiThreatStatus
    local sr, sg, sb = D.color(COLOR[(status and status >= 1 and status <= 3) and status or 1])
    local strip = GF.Family.PlateOutline(frame, box, sr, sg, sb, 30)
    for i = 1, 4 do
        lines[SIDES[i]]:SetShown(not strip)
    end
    box.owner.zuiThreatStatus = nil -- the palette may have changed (colour vision): repaint
    if strip then
        return
    end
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
end
-- A layout of the frame (design, size, recipe) redraws the outline; the status of the threat stays, it is not a change of the palette.
GF.StyleThreatOutline = function(box)
    local status = box.owner.zuiThreatStatus
    styleThreat(box)
    box.owner.zuiThreatStatus = status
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
            GF.Family.State(frame, "warn", false)
        end
    end,

    Preview = function(frame, fake)
        frame.zuiThreatStatus = nil
        local status = frame.zuiGS.threat and fake.threat or 0
        setStatus(frame, (status >= 1 and status <= 3) and status or 0)
    end,
})
