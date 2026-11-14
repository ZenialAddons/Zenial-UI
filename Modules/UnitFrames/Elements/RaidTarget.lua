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
        local tex = frame.zuiRaid
        local size = math.min(18, math.max(10, math.floor(frame.zuiH * 0.4)))
        tex:SetSize(size, size)
        tex:ClearAllPoints()
        tex:SetPoint("BOTTOM", frame, "TOP", 0, 1)
        if cfg.raidTarget ~= true then
            tex:Hide()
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
