local ADDON, ns = ...

local UF = ns.UF

local GetRaidTargetIndex = GetRaidTargetIndex

-- Raid marker. GetRaidTargetIndex is secret for many units: the value is a number or nil, so it is only
-- truth-tested (allowed for non-boolean secrets) and handed to SetSpriteSheetCell. The sheet is the client's
-- marker texture, 4 rows by 4 columns (SetRaidTargetIconTexture in Blizzard_UnitFrame/Mainline/TargetFrame.lua).

local TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"
local ROWS, COLUMNS = 4, 4

local function update(frame)
    local index = GetRaidTargetIndex(frame.unit)
    local tex = frame.zuiRaid
    if index then
        tex:SetSpriteSheetCell(index, ROWS, COLUMNS)
        tex:Show()
    else
        tex:Hide()
    end
end

UF.Element("raidtarget", {
    globalEvents = { "RAID_TARGET_UPDATE" },
    Update = update,

    Enabled = function(_, cfg)
        return cfg.raidTarget == true
    end,

    Create = function(frame)
        local tex = UF.TextLayer(frame):CreateTexture(nil, "OVERLAY")
        tex:SetTexture(TEXTURE)
        tex:Hide()
        frame.zuiRaid = tex
    end,

    Style = function(frame, cfg)
        if cfg.raidTarget ~= true then
            frame.zuiRaid:Hide()
        end
    end,

    -- Inside the health bar, where no text sits: the space above the frame belongs to the aura rows of target and focus.
    Layout = function(frame)
        local geo, hb, tex = frame.zuiGeo, frame.zuiHealth, frame.zuiRaid
        tex:ClearAllPoints()
        if geo.twoLine then
            -- bottom line, centred: the name runs along the top, the health text sits in the trailing corner
            tex:SetSize(14, 14)
            tex:SetPoint("BOTTOM", hb, "BOTTOM", 0, 2)
            return
        end
        -- one line: behind the level and the name, in front of the health text (the name ends at the marker)
        local size = math.min(14, math.max(10, math.floor(frame.zuiH * 0.4)))
        local lead, trail = geo.mirror and "RIGHT" or "LEFT", geo.mirror and "LEFT" or "RIGHT"
        local sign = geo.mirror and -1 or 1
        tex:SetSize(size, size)
        if frame.zuiHealthText then
            tex:SetPoint(trail, frame.zuiHealthText, lead, -3 * sign, 0)
        else
            local width, level = UF.NameRoom(frame)
            tex:SetPoint(lead, hb, lead, (4 + level + width + 3) * sign, 0)
        end
    end,

    Preview = function(frame, fake)
        local tex = frame.zuiRaid
        if fake.raidTarget then
            tex:SetSpriteSheetCell(fake.raidTarget, ROWS, COLUMNS)
            tex:Show()
        else
            tex:Hide()
        end
    end,
})
