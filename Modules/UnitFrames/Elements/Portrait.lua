local ADDON, ns = ...

local C, D, UF, Pixel = ns.C, ns.D, ns.UF, ns.Pixel

local UnitClass, UnitIsPlayer, UnitGUID, GetTime = UnitClass, UnitIsPlayer, UnitGUID, GetTime
local secret = C.secret
local px = Pixel.px

-- Portrait: nothing, the class icon, or a model of the unit. Models are refreshed on the portrait events;
-- SetUnit needs a declassified unit identity (unverified in game), so it goes through a guard and the class
-- icon takes over when it fails. SetUnit restarts the model's animation, so a full update (frames without unit
-- events get one four times a second) only sets the unit again when it is another unit.

local UNKNOWN_GAP = 5 -- seconds between two model refreshes while the unit's identity cannot be read

local ATLAS = {}
for _, class in ipairs({ "WARRIOR", "PALADIN", "PRIEST", "SHAMAN", "DRUID", "ROGUE", "MAGE", "WARLOCK", "HUNTER" }) do
    ATLAS[class] = "classicon-" .. class:lower() -- GetClassAtlas(className) of Blizzard_SharedXML
end

local function modelUnit(model, unit)
    return model:SetUnit(unit)
end

local function showModel(frame, wantModel)
    local model, icon = frame.zuiPortraitModel, frame.zuiPortraitIcon
    if model then
        model:SetShown(wantModel)
    end
    icon:SetShown(not wantModel)
end

local function classIcon(frame, unit)
    local icon = frame.zuiPortraitIcon
    local _, class = UnitClass(unit)
    local key = "neutral"
    if not secret(class) and class and UnitIsPlayer(unit) and ATLAS[class] then
        key = class
    end
    if key ~= frame.zuiPortraitKey then
        frame.zuiPortraitKey = key
        if key == "neutral" then
            D.setIcon(icon, "units")
        else
            icon:SetTexCoord(0, 1, 0, 1)
            icon:SetAtlas(ATLAS[key])
        end
    end
end

local function createModel(frame)
    local model = CreateFrame("PlayerModel", nil, frame.zuiPortrait)
    model:SetAllPoints(frame.zuiPortrait)
    model:SetFrameLevel(frame.zuiPortrait:GetFrameLevel() + 1)
    C.guard("uf.portrait.model", model.SetPortraitZoom, model, 1)
    frame.zuiPortraitModel = model
    return model
end

-- The readable identity of the unit, or nil.
local function identity(unit)
    local guid = C.guard("uf.portrait.guid", UnitGUID, unit)
    if guid == nil or secret(guid) then
        return nil
    end
    return guid
end

local function refreshModel(frame)
    if frame.zuiPortraitStyle ~= "model" or not frame.zuiPortraitModelOn then
        return
    end
    local model = frame.zuiPortraitModel or createModel(frame)
    frame.zuiPortraitGuid, frame.zuiPortraitAt = identity(frame.unit), GetTime()
    if C.guard("uf.portrait.model", modelUnit, model, frame.unit) == true then
        showModel(frame, true)
    else
        showModel(frame, false)
        classIcon(frame, frame.unit)
    end
end

local function full(frame)
    local style = frame.zuiPortraitStyle
    if style == "none" then
        return
    end
    classIcon(frame, frame.unit)
    frame.zuiPortraitModelOn = style == "model"
    if style == "model" then
        local model = frame.zuiPortraitModel
        if model and model:IsShown() then
            local guid = identity(frame.unit)
            if guid then
                if guid == frame.zuiPortraitGuid then
                    return -- the same unit: the running animation is left alone
                end
            elseif frame.zuiPortraitAt and GetTime() - frame.zuiPortraitAt < UNKNOWN_GAP then
                return
            end
        end
        refreshModel(frame)
    else
        showModel(frame, false)
    end
end

UF.Element("portrait", {
    events = { "UNIT_PORTRAIT_UPDATE", "UNIT_MODEL_CHANGED" },
    on = { UNIT_PORTRAIT_UPDATE = refreshModel, UNIT_MODEL_CHANGED = refreshModel },
    Update = full,

    Enabled = function(frame)
        return UF.PortraitStyle(frame) ~= "none"
    end,

    Create = function(frame)
        local box = CreateFrame("Frame", nil, frame)
        box:SetFrameLevel(frame:GetFrameLevel() + 2)
        D.panel(box, { surface = "raised", shadow = false })
        local icon = box:CreateTexture(nil, "ARTWORK")
        icon:SetPoint("TOPLEFT", box, "TOPLEFT", px(1), -px(1))
        icon:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -px(1), px(1))
        frame.zuiPortrait, frame.zuiPortraitIcon = box, icon
    end,

    Style = function(frame)
        local style = UF.PortraitStyle(frame)
        frame.zuiPortraitStyle = style
        frame.zuiPortraitKey = nil
        frame.zuiPortraitGuid, frame.zuiPortraitAt = nil, nil
        frame.zuiPortrait:SetShown(style ~= "none")
        if frame.zuiPortraitModel and style ~= "model" then
            frame.zuiPortraitModel:Hide()
        end
    end,

    Layout = function(frame)
        local geo, box = frame.zuiGeo, frame.zuiPortrait
        box:ClearAllPoints()
        if geo.portraitW > 0 then
            local point = geo.mirror and "TOPRIGHT" or "TOPLEFT"
            box:SetPoint(point, frame, point, geo.mirror and -geo.portraitInset or geo.portraitInset, -geo.top)
            box:SetSize(geo.portraitW, geo.portraitW)
        end
    end,

    Preview = function(frame, fake)
        if frame.zuiPortraitStyle == "none" then
            return
        end
        showModel(frame, false)
        frame.zuiPortraitKey = nil
        if fake.class and ATLAS[fake.class] and not fake.hostile then
            frame.zuiPortraitKey = fake.class
            frame.zuiPortraitIcon:SetTexCoord(0, 1, 0, 1)
            frame.zuiPortraitIcon:SetAtlas(ATLAS[fake.class])
        else
            frame.zuiPortraitKey = "neutral"
            D.setIcon(frame.zuiPortraitIcon, "units")
        end
    end,
})
