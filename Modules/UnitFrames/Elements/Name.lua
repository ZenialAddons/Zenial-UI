local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF

local UnitName, UnitClass, UnitIsPlayer, UnitLevel, UnitClassification = UnitName, UnitClass, UnitIsPlayer, UnitLevel, UnitClassification
local secret = C.secret

-- Name and level. The name of a foreign unit may be a secret string: it only goes to SetText. A name that is too
-- long is cut by the width of the text (word wrap off), never by measuring it.

local MARK = { elite = "+", rare = "R", rareelite = "R+", worldboss = "B" }

local function setColor(frame, fs, key, r, g, b)
    local prev = frame[key]
    if not prev then
        prev = {}
        frame[key] = prev
    end
    if prev[1] ~= r or prev[2] ~= g or prev[3] ~= b then
        prev[1], prev[2], prev[3] = r, g, b
        fs:SetTextColor(r, g, b)
    end
end

local function updateName(frame)
    if not frame.zuiNameOn then
        return
    end
    local unit, fs = frame.unit, frame.zuiName
    fs:SetText((UnitName(unit)) or "")
    if frame.zuiNameClass then
        local _, class = UnitClass(unit)
        if not secret(class) and class and UnitIsPlayer(unit) then
            setColor(frame, fs, "zuiNameRGB", D.classColor(class))
            return
        end
    end
    setColor(frame, fs, "zuiNameRGB", D.color("text"))
end

-- The level sits on the health bar: the difficulty colour is lifted halfway to white, so a red level stays readable on
-- the red bar of a hostile unit.
local function onBar(r, g, b)
    return r + (1 - r) * 0.5, g + (1 - g) * 0.5, b + (1 - b) * 0.5
end

local function difficulty(level)
    if level < 1 then
        return onBar(D.color("danger"))
    end
    local color = GetCreatureDifficultyColor and GetCreatureDifficultyColor(level)
    if type(color) == "table" and type(color.r) == "number" then
        return onBar(color.r, color.g, color.b)
    end
    return D.color("text")
end

local function updateLevel(frame)
    if not frame.zuiLevelOn then
        return
    end
    local unit, fs = frame.unit, frame.zuiLevel
    local level = UnitLevel(unit)
    if level < 1 then
        fs:SetText("??")
    else
        fs:SetFormattedText("%d%s", level, MARK[UnitClassification(unit)] or "")
    end
    setColor(frame, fs, "zuiLevelRGB", difficulty(level))
end

local function full(frame)
    updateName(frame)
    updateLevel(frame)
end

UF.Element("name", {
    events = { "UNIT_NAME_UPDATE", "UNIT_LEVEL", "UNIT_CLASSIFICATION_CHANGED" },
    on = { UNIT_NAME_UPDATE = updateName, UNIT_LEVEL = updateLevel, UNIT_CLASSIFICATION_CHANGED = updateLevel },
    Update = full,

    Enabled = function(_, cfg)
        return cfg.name.enabled == true or cfg.level == true
    end,

    Create = function(frame)
        local layer = UF.TextLayer(frame)
        frame.zuiName = D.text(layer, "strong", "body", "theme")
        frame.zuiLevel = D.text(layer, "number", "small", "theme")
        frame.zuiName:SetWordWrap(false)
        frame.zuiLevel:SetWordWrap(false)
    end,

    Style = function(frame, cfg)
        frame.zuiNameOn = cfg.name.enabled == true
        frame.zuiNameClass = cfg.name.color == "class"
        -- two-line frames carry the level on the top line; compact frames have no room for it
        frame.zuiLevelOn = cfg.level == true and frame.zuiH >= 40
        frame.zuiName:SetShown(frame.zuiNameOn)
        frame.zuiLevel:SetShown(frame.zuiLevelOn)
        frame.zuiNameRGB, frame.zuiLevelRGB = nil, nil
    end,

    Layout = function(frame)
        local geo, hb = frame.zuiGeo, frame.zuiHealth
        local name, level = frame.zuiName, frame.zuiLevel
        local mirror = geo.mirror
        local lead, trail = mirror and "RIGHT" or "LEFT", mirror and "LEFT" or "RIGHT"
        local sign = mirror and -1 or 1
        -- the width decides where the name is cut
        local room = geo.barWidth - 8
        name:ClearAllPoints()
        level:ClearAllPoints()
        name:SetJustifyH(lead)
        if geo.twoLine then
            name:SetPoint("TOP" .. lead, hb, "TOP" .. lead, 4 * sign, -3)
            level:SetPoint("TOP" .. trail, hb, "TOP" .. trail, -4 * sign, -3)
            level:SetJustifyH(trail)
            name:SetWidth(math.max(room - (frame.zuiLevelOn and 30 or 0), 20))
        elseif frame.zuiLevelOn then
            -- one line: level, name, and the health text on the trailing side
            level:SetPoint(lead, hb, lead, 4 * sign, 0)
            level:SetJustifyH(lead)
            name:SetPoint(lead, level, trail, 4 * sign, 0)
            name:SetWidth((UF.NameRoom(frame)))
        else
            name:SetPoint(lead, hb, lead, 4 * sign, 0)
            level:SetPoint(trail, hb, trail, -4 * sign, 0)
            level:SetJustifyH(trail)
            name:SetWidth((UF.NameRoom(frame)))
        end
    end,

    Preview = function(frame, fake)
        frame.zuiNameRGB, frame.zuiLevelRGB = nil, nil
        if frame.zuiNameOn then
            frame.zuiName:SetText(fake.name or "")
            if frame.zuiNameClass and fake.class and not fake.hostile then
                setColor(frame, frame.zuiName, "zuiNameRGB", D.classColor(fake.class))
            else
                setColor(frame, frame.zuiName, "zuiNameRGB", D.color("text"))
            end
        end
        if frame.zuiLevelOn then
            local level = fake.level or 60
            if level < 1 then
                frame.zuiLevel:SetText("??")
            else
                frame.zuiLevel:SetFormattedText("%d%s", level, MARK[fake.classification] or "")
            end
            setColor(frame, frame.zuiLevel, "zuiLevelRGB", difficulty(level))
        end
    end,
})
