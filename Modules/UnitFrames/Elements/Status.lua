local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF

local UnitAffectingCombat, IsResting, IsInGroup = UnitAffectingCombat, IsResting, IsInGroup
local UnitIsGroupLeader, UnitIsGroupAssistant, UnitIsPVP = UnitIsGroupLeader, UnitIsGroupAssistant, UnitIsPVP
local UnitIsDeadOrGhost, UnitIsConnected = UnitIsDeadOrGhost, UnitIsConnected
local UnitFactionGroup, UnitIsPVPFreeForAll = UnitFactionGroup, UnitIsPVPFreeForAll
local secret = C.secret
local type, pcall = type, pcall

-- Small status icons from the ZenialUI icon sheet. Values that are secret for foreign units (leader, assistant,
-- PvP flag) hide their icon; the plain ones (combat, resting, dead, offline) are read directly.

local ORDER = { "combat", "resting", "leader", "assist", "dead", "offline", "pvp" }
local ICON = { combat = "combat", resting = "resting", leader = "leader", assist = "assist", dead = "dead",
    offline = "offline", pvp = "pvp" }
local SIZE, GAP = 12, 2

-- The PvP flag is the faction badge the client shows on its own unit frames (Blizzard_UnitFrame/Camelot/
-- UnitFramePvPIndicatorStyle.lua): a small round emblem of the Horde or the Alliance, and the free-for-all icon. A unit
-- without a readable faction, or a client without the atlas, keeps the flag glyph of the icon sheet.
local PVP_ATLAS = { Horde = "UI-HUD-UnitFrame-SmallCircle-Horde", Alliance = "UI-HUD-UnitFrame-SmallCircle-Alliance",
    FFA = "UI-HUD-UnitFrame-Player-PVP-FFAIcon" }
local PVP_SIZE = 18
local atlasKnown = {}

local function hasAtlas(atlas)
    local known = atlasKnown[atlas]
    if known == nil then
        local get = type(C_Texture) == "table" and C_Texture.GetAtlasInfo
        known = false
        if type(get) == "function" then
            local ok, info = pcall(get, atlas)
            known = ok and info ~= nil
        end
        atlasKnown[atlas] = known
    end
    return known
end

-- The atlas of the unit's badge, or nil for the glyph.
local function pvpAtlas(unit)
    local kind
    local ffa = type(UnitIsPVPFreeForAll) == "function" and UnitIsPVPFreeForAll(unit)
    if not secret(ffa) and ffa == true then
        kind = "FFA"
    elseif type(UnitFactionGroup) == "function" then
        local faction = UnitFactionGroup(unit)
        if not secret(faction) and (faction == "Horde" or faction == "Alliance") then
            kind = faction
        end
    end
    local atlas = kind and PVP_ATLAS[kind]
    if atlas and hasAtlas(atlas) then
        return atlas
    end
end

-- Only when the badge changes: the texture of the PvP icon and its size.
local function paintPvp(frame, unit)
    local atlas = pvpAtlas(unit) or false
    if frame.zuiPvpAtlas == atlas then
        return
    end
    frame.zuiPvpAtlas = atlas
    local tex = frame.zuiStatus.pvp
    if atlas then
        tex:SetTexCoord(0, 1, 0, 1)
        tex:SetAtlas(atlas)
        tex:SetSize(PVP_SIZE, PVP_SIZE)
    else
        D.setIcon(tex, ICON.pvp)
        tex:SetSize(SIZE, SIZE)
    end
end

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
    if wanted.pvp then
        paintPvp(frame, unit)
    end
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
        frame.zuiPvpAtlas = nil
        for i = 1, #ORDER do
            frame.zuiStatus[ORDER[i]]:Hide()
        end
    end,

    Preview = function(frame, fake)
        local wanted, s = frame.zuiStatusWanted, frame.zuiCfg.status
        for i = 1, #ORDER do
            wanted[ORDER[i]] = false
        end
        -- combat and group leader show as samples when the preview unit says so (the settings page of the unit)
        wanted.combat = s.combat == true and fake.combat == true
        wanted.leader = s.leader == true and fake.leader == true
        wanted.dead = s.state and fake.dead == true
        wanted.offline = s.state and fake.offline == true
        frame.zuiStatusMask = nil
        place(frame, wanted)
    end,
})
