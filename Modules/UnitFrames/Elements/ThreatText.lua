local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF

local UnitThreatSituation, UnitDetailedThreatSituation, UnitIsDeadOrGhost = UnitThreatSituation, UnitDetailedThreatSituation,
    UnitIsDeadOrGhost
local secret = C.secret

-- The own share of the threat against the unit of the frame (target and focus), as a percentage text. The value
-- (scaledPct of UnitDetailedThreatSituation("player", unit)) may be secret: it goes only into SetFormattedText and is
-- never compared or calculated with. The colour comes from the coarse state (UnitThreatSituation, 0 to 3); an unreadable
-- state gives the neutral text colour. No value (not on the threat list), a dead unit and the end of the fight leave the
-- text empty.

local KEY = "uf.threattext"
local COLOR = { "threatHigh", "threatUnsafe", "threatAggro" }

local function read(unit)
    local _, _, scaled = UnitDetailedThreatSituation("player", unit)
    return scaled, UnitThreatSituation("player", unit)
end

local function setColor(frame, status)
    if status == frame.zuiThreatTextStatus then
        return
    end
    frame.zuiThreatTextStatus = status
    local fs = frame.zuiThreatText
    if status then
        fs:SetTextColor(D.color(COLOR[status]))
    else
        fs:SetTextColor(D.color("text"))
    end
end

local function clear(frame)
    local fs = frame.zuiThreatText
    if fs and frame.zuiThreatTextOn then
        frame.zuiThreatTextOn = false
        fs:SetText("")
        fs:Hide()
    end
end

local function show(frame, scaled, status)
    local fs = frame.zuiThreatText
    fs:SetFormattedText("%.0f%%", scaled)
    setColor(frame, status)
    frame.zuiThreatTextOn = true
    fs:Show()
end

local function update(frame)
    local unit = frame.unit
    if not frame.zuiThreatText then
        return
    end
    if UnitIsDeadOrGhost(unit) then
        clear(frame)
        return
    end
    local scaled, status = UF.Soft(KEY, read, unit)
    if not secret(scaled) and type(scaled) ~= "number" then
        clear(frame)
        return
    end
    if secret(status) or type(status) ~= "number" or status < 1 or status > 3 then
        status = nil
    end
    show(frame, scaled, status)
end

UF.Element("threattext", {
    events = { "UNIT_THREAT_LIST_UPDATE" },
    feedbackEvents = { "UNIT_THREAT_SITUATION_UPDATE" },
    globalEvents = { "PLAYER_REGEN_ENABLED" },
    Update = update,
    on = { PLAYER_REGEN_ENABLED = clear },

    Enabled = function(_, cfg)
        return cfg.threatText == true
    end,

    Create = function(frame)
        local fs = D.text(UF.TextLayer(frame), "number", "small", "theme")
        fs:SetWordWrap(false)
        fs:Hide()
        frame.zuiThreatText = fs
    end,

    Style = function(frame, cfg)
        local fs, geo = frame.zuiThreatText, frame.zuiGeo
        fs:ClearAllPoints()
        -- the corner opposite the role icon
        if geo.mirror then
            fs:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -4, 1)
        else
            fs:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 4, 1)
        end
        frame.zuiThreatTextStatus = false
        if cfg.threatText ~= true then
            frame.zuiThreatTextOn = true
            clear(frame)
        end
    end,

    Preview = function(frame, fake)
        local fs = frame.zuiThreatText
        frame.zuiThreatTextStatus = false
        frame.zuiThreatTextOn = true
        clear(frame)
        if frame.zuiCfg.threatText == true then
            fs:SetText("85%")
            local status = fake.threat
            setColor(frame, (type(status) == "number" and status >= 1 and status <= 3) and status or nil)
            frame.zuiThreatTextOn = true
            fs:Show()
        end
    end,
})
