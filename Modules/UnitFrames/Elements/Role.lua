local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF

local UnitGroupRolesAssigned = UnitGroupRolesAssigned
local secret = C.secret

-- Role icon for group members. The assigned role is secret for units outside the own group: then the icon
-- stays hidden, and the value never indexes a table.

local ICON = { TANK = "tank", HEALER = "healer", DAMAGER = "damage" }

local function show(frame, role)
    local tex = frame.zuiRole
    if role == frame.zuiRoleShown then
        return
    end
    frame.zuiRoleShown = role
    if role then
        D.setIcon(tex, ICON[role])
        tex:SetVertexColor(D.color(role))
        tex:Show()
    else
        tex:Hide()
    end
    -- group frames put a dark plate behind the icon (the icon sits on a bar in class colour there)
    local plate = frame.zuiRolePlate
    if plate then
        plate:SetShown(role ~= nil and not frame.zuiMarkSide)
    end
end

local function update(frame)
    local role = UnitGroupRolesAssigned(frame.unit)
    if secret(role) or not ICON[role] then
        show(frame, nil)
    else
        show(frame, role)
    end
end

UF.Element("role", {
    globalEvents = { "PLAYER_ROLES_ASSIGNED" },
    Update = update,

    Enabled = function(_, cfg)
        return cfg.role == true
    end,

    Create = function(frame)
        local tex = UF.TextLayer(frame):CreateTexture(nil, "OVERLAY")
        tex:SetSize(14, 14)
        tex:Hide()
        frame.zuiRole = tex
    end,

    Style = function(frame, cfg)
        local tex, geo = frame.zuiRole, frame.zuiGeo
        tex:ClearAllPoints()
        local point = geo.mirror and "BOTTOMLEFT" or "BOTTOMRIGHT"
        tex:SetPoint(point, frame, geo.mirror and "TOPLEFT" or "TOPRIGHT", geo.mirror and 4 or -4, 1)
        -- the next update decides again; a role that has become unreadable or NONE must not leave the old icon behind
        frame.zuiRoleShown = nil
        tex:Hide()
    end,

    Preview = function(frame, fake)
        frame.zuiRoleShown = nil
        frame.zuiRole:Hide()
        show(frame, ICON[fake.role] and fake.role or nil)
    end,
})
