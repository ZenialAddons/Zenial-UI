local ADDON, ns = ...

local C, E = ns.C, ns.E
local Kit, SK = ns.Kit, ns.Skins

local type, ipairs, pairs = type, ipairs, pairs

-- Area "alerts": the toasts of the alert system (Blizzard_FrameXML/Mainline/AlertFrames.lua and AlertFrameSystems.lua).
-- The client shows an alert through AlertFrame_ShowNewAlert(frame), which is the one post-hook of this area. Timing,
-- queueing and position stay the client's: the area only gives the frame a ZenialUI panel behind it, makes its
-- background art transparent and puts the design fonts on its texts. The alert frames are pooled and shown again and
-- again, so the panel exists once per frame and the rest is idempotent.
--
-- Templates differ a lot. The area styles those that have the key "Background" for their art (the loot, money, honor,
-- achievement, criteria, pet, mount, toy and mission toasts among them, AlertFrameSystems.xml); a toast without it keeps
-- the client's look.
local AREA = "alerts"

local ART = { "Background", "PvPBackground", "RatedPvPBackground" }
-- keys of the texts in the templates above, by weight
local STRONG = { "Name", "ItemName", "Title", "TitleText", "GuildName", "BaseQualityItemName", "UpgradeQualityItemName" }
local BODY = { "Label", "Amount", "Unlocked", "Description", "WhiteText", "WhiteText2", "RollValue" }

local state = { frames = setmetatable({}, { __mode = "k" }) }

local function isTexture(region)
    return type(region) == "table" and type(region.GetObjectType) == "function" and region:GetObjectType() == "Texture"
end

local function fonts(frame, keys, role)
    for _, key in ipairs(keys) do
        if type(frame[key]) == "table" then
            Kit.SetFont(frame[key], role)
        end
    end
end

local function style(frame)
    if type(frame) ~= "table" or not isTexture(frame.Background) then
        return
    end
    local rec = state.frames[frame]
    if not rec then
        if C.inCombat() then
            return E.AfterCombat("zui_skins_alerts_" .. tostring(frame), function()
                SK.Run(AREA, style, frame)
            end)
        end
        rec = {}
        rec.host = Kit.Host(frame, { surface = "panel", family = true })
        state.frames[frame] = rec
    end
    rec.host:Show()
    for _, key in ipairs(ART) do
        Kit.HideArt(frame[key])
    end
    fonts(frame, STRONG, "strong")
    fonts(frame, BODY, "body")
end

local function install()
    if type(_G.AlertFrame_ShowNewAlert) ~= "function" then
        error(ns.L("Dem Client fehlt das Meldungssystem.", "The client lacks the alert system."))
    end
    if not state.hooked then
        state.hooked = true
        SK.Hook(AREA, nil, "AlertFrame_ShowNewAlert", style)
    end
end

local function restore()
    for frame, rec in pairs(state.frames) do
        rec.host:Hide()
        for _, key in ipairs(ART) do
            Kit.RestoreArt(frame[key])
        end
        for _, key in ipairs(STRONG) do
            Kit.RestoreFont(frame[key])
        end
        for _, key in ipairs(BODY) do
            Kit.RestoreFont(frame[key])
        end
    end
end

SK.Register(AREA, { Install = install, Apply = function() end, Restore = restore })
