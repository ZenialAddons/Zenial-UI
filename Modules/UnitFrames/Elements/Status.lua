local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF

local UnitAffectingCombat, IsResting, IsInGroup = UnitAffectingCombat, IsResting, IsInGroup
local UnitIsGroupLeader, UnitIsGroupAssistant, UnitIsPVP = UnitIsGroupLeader, UnitIsGroupAssistant, UnitIsPVP
local UnitIsDeadOrGhost, UnitIsConnected = UnitIsDeadOrGhost, UnitIsConnected
local secret = C.secret

-- Small status icons from the ZenialUI icon sheet. Values that are secret for foreign units (leader, assistant,
-- PvP flag) hide their icon; the plain ones (combat, resting, dead, offline) are read directly.

local ORDER = { "combat", "resting", "leader", "assist", "dead", "offline", "pvp" }
local ICON = { combat = "combat", resting = "resting", leader = "leader", assist = "assist", dead = "dead",
    offline = "offline", pvp = "pvp" }
local SIZE, GAP = 12, 2

-- A boolean that may be a secret: only a readable true counts.
local function readableTrue(value)
    return not secret(value) and value == true
end

local function compute(frame, unit, s, wanted)
    local player = unit == "player"
    wanted.combat = player and s.combat and UnitAffectingCombat("player") == true
    wanted.resting = player and s.resting and IsResting() == true
    local grouped = IsInGroup()
    wanted.leader = s.leader and grouped and readableTrue(UnitIsGroupLeader(unit))
    wanted.assist = s.assist and grouped and readableTrue(UnitIsGroupAssistant(unit))
    wanted.dead = s.state and UnitIsDeadOrGhost(unit) == true
    wanted.offline = s.state and UnitIsConnected(unit) == false
    wanted.pvp = s.pvp and readableTrue(UnitIsPVP(unit))
end

-- Icons keep their order; hidden ones leave no gap. Anchors move only when the set changes.
local function place(frame, wanted)
    local mask = 0
    for i = 1, #ORDER do
        if wanted[ORDER[i]] then
            mask = mask + 2 ^ (i - 1)
        end
    end
    if mask == frame.zuiStatusMask then
        return
    end
    frame.zuiStatusMask = mask
    local geo, hb, mirror = frame.zuiGeo, frame.zuiHealth, frame.zuiGeo.mirror
    local x = 3
    for i = 1, #ORDER do
        local tex = frame.zuiStatus[ORDER[i]]
        if wanted[ORDER[i]] then
            tex:ClearAllPoints()
            local point = mirror and "BOTTOMRIGHT" or "BOTTOMLEFT"
            tex:SetPoint(point, hb, point, mirror and -x or x, 3)
            tex:Show()
            x = x + SIZE + GAP
        else
            tex:Hide()
        end
    end
end

local function update(frame)
    local wanted = frame.zuiStatusWanted
    compute(frame, frame.unit, frame.zuiCfg.status, wanted)
    place(frame, wanted)
end

-- Health events only matter for the dead marker.
local function life(frame)
    if frame.zuiCfg.status.state then
        local wanted = frame.zuiStatusWanted
        local dead = UnitIsDeadOrGhost(frame.unit) == true
        if dead ~= wanted.dead then
            wanted.dead = dead
            place(frame, wanted)
        end
    end
end

UF.Element("status", {
    events = { "UNIT_FLAGS", "UNIT_CONNECTION", "UNIT_HEALTH" },
    on = { UNIT_HEALTH = life },
    globalEvents = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_UPDATE_RESTING", "PARTY_LEADER_CHANGED" },
    Update = update,

    Enabled = function(_, cfg)
        local s = cfg.status
        return s.combat or s.resting or s.leader or s.assist or s.state or s.pvp
    end,

    Create = function(frame)
        local layer = UF.TextLayer(frame)
        local icons = {}
        for i = 1, #ORDER do
            local tex = layer:CreateTexture(nil, "OVERLAY")
            tex:SetSize(SIZE, SIZE)
            D.setIcon(tex, ICON[ORDER[i]])
            tex:Hide()
            icons[ORDER[i]] = tex
        end
        frame.zuiStatus = icons
        frame.zuiStatusWanted = {}
    end,

    Style = function(frame)
        frame.zuiStatusMask = nil
        for i = 1, #ORDER do
            frame.zuiStatus[ORDER[i]]:Hide()
        end
    end,

    Preview = function(frame, fake)
        local wanted, s = frame.zuiStatusWanted, frame.zuiCfg.status
        for i = 1, #ORDER do
            wanted[ORDER[i]] = false
        end
        wanted.dead = s.state and fake.dead == true
        wanted.offline = s.state and fake.offline == true
        frame.zuiStatusMask = nil
        place(frame, wanted)
    end,
})
