local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF

local UnitClass, UnitIsPlayer, UnitLevel, UnitClassification = UnitClass, UnitIsPlayer, UnitLevel, UnitClassification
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
    C.SetUnitName(fs, unit)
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
    elseif frame.zuiClassKind then
        -- the badge of the classification element says it: the level stays a plain number
        fs:SetFormattedText("%d", level)
    else
        fs:SetFormattedText("%d%s", level, MARK[UnitClassification(unit)] or "")
    end
    setColor(frame, fs, "zuiLevelRGB", difficulty(level))
end

-- One-line frames: the name runs up to what stands behind it, the raid marker, else the health text, whatever the width
-- of that text is. A name that does not fit is cut with "..." by the engine (word wrap off). Without such a neighbour
-- the name keeps the width UF.NameRoom gives it.
local function fitName(frame, name, lead, trail, sign)
    local after = frame.zuiCfg.raidTarget == true and frame.zuiRaid or frame.zuiHealthText
    if after then
        name:SetWidth(0)
        name:SetPoint(trail, after, lead, -3 * sign, 0)
    else
        name:SetWidth((UF.NameRoom(frame)))
    end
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
        local pad = geo.pad or 4 -- the room the round frames keep at the pill ends
        local lead, trail = mirror and "RIGHT" or "LEFT", mirror and "LEFT" or "RIGHT"
        local sign = mirror and -1 or 1
        -- the width decides where the name is cut
        local room = geo.barWidth - 2 * pad
        -- the badge of an elite, rare or boss unit (classification element): beside the level, else before the name
        local badge = frame.zuiClassKind and frame.zuiClassBadge
        local bs = badge and UF.Class.Room(frame) or 0
        name:ClearAllPoints()
        level:ClearAllPoints()
        if badge then
            badge:ClearAllPoints()
        end
        if geo.header and geo.header > 0 then
            -- the head row of a family plate: name left, level right (badge before it), centred in the row above the bars;
            -- the mirrored frame (target) has the level left and the name right, the text itself stays upright; the compact
            -- target of target keeps its name on the left (mockup) whatever side the portrait is on
            local y = -(geo.inset + geo.header / 2)
            local left, right = geo.barLeft + (geo.padLeft or pad), geo.barRight + (geo.padRight or pad)
            if mirror and frame.zuiKey ~= "targettarget" then
                name:SetJustifyH("RIGHT")
                level:SetJustifyH("LEFT")
                name:SetPoint("RIGHT", frame, "TOPRIGHT", -right, y)
                level:SetPoint("LEFT", frame, "TOPLEFT", left, y)
                local first
                if badge then
                    if frame.zuiLevelOn then
                        badge:SetPoint("LEFT", level, "RIGHT", 2, 0)
                    else
                        badge:SetPoint("LEFT", frame, "TOPLEFT", left, y)
                    end
                    first = badge
                elseif frame.zuiLevelOn then
                    first = level
                end
                if first then
                    name:SetWidth(0)
                    name:SetPoint("LEFT", first, "RIGHT", 4, 0)
                else
                    name:SetWidth(math.max(geo.barWidth - (geo.padLeft or pad) - (geo.padRight or pad), 20))
                end
                return
            end
            name:SetJustifyH("LEFT")
            level:SetJustifyH("RIGHT")
            name:SetPoint("LEFT", frame, "TOPLEFT", left, y)
            level:SetPoint("RIGHT", frame, "TOPRIGHT", -right, y)
            local last
            if badge then
                if frame.zuiLevelOn then
                    badge:SetPoint("RIGHT", level, "LEFT", -2, 0)
                else
                    badge:SetPoint("RIGHT", frame, "TOPRIGHT", -right, y)
                end
                last = badge
            elseif frame.zuiLevelOn then
                last = level
            end
            if last then
                -- the name has the room up to what stands behind it, whatever width the level has
                name:SetWidth(0)
                name:SetPoint("RIGHT", last, "LEFT", -4, 0)
            else
                name:SetWidth(math.max(geo.barWidth - (geo.padLeft or pad) - (geo.padRight or pad), 20))
            end
            return
        end
        name:SetJustifyH(lead)
        if geo.twoLine then
            level:SetPoint("TOP" .. trail, hb, "TOP" .. trail, -pad * sign, -3)
            level:SetJustifyH(trail)
            if badge and frame.zuiLevelOn then
                badge:SetPoint(trail, level, lead, -2 * sign, 0)
                name:SetPoint("TOP" .. lead, hb, "TOP" .. lead, pad * sign, -3)
            elseif badge then
                badge:SetPoint("TOP" .. lead, hb, "TOP" .. lead, pad * sign, -3)
                name:SetPoint("TOP" .. lead, hb, "TOP" .. lead, (pad + bs) * sign, -3)
            else
                name:SetPoint("TOP" .. lead, hb, "TOP" .. lead, pad * sign, -3)
            end
            if frame.zuiLevelOn then
                -- the name runs up to the level and the badge beside it, however wide the level text is
                name:SetWidth(0)
                name:SetPoint("TOP" .. trail, level, "TOP" .. lead, -(4 + bs) * sign, 0)
            else
                name:SetWidth(math.max(room - bs, 20))
            end
        elseif frame.zuiLevelOn then
            -- one line: level, badge, name, and the health text on the trailing side
            level:SetPoint(lead, hb, lead, pad * sign, 0)
            level:SetJustifyH(lead)
            if badge then
                badge:SetPoint(lead, level, trail, 2 * sign, 0)
                name:SetPoint(lead, badge, trail, 2 * sign, 0)
            else
                name:SetPoint(lead, level, trail, 4 * sign, 0)
            end
            fitName(frame, name, lead, trail, sign)
        else
            level:SetPoint(trail, hb, trail, -pad * sign, 0)
            level:SetJustifyH(trail)
            if badge then
                badge:SetPoint(lead, hb, lead, pad * sign, 0)
                name:SetPoint(lead, badge, trail, 2 * sign, 0)
            else
                name:SetPoint(lead, hb, lead, pad * sign, 0)
            end
            fitName(frame, name, lead, trail, sign)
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
            elseif frame.zuiClassKind then
                frame.zuiLevel:SetFormattedText("%d", level)
            else
                frame.zuiLevel:SetFormattedText("%d%s", level, MARK[fake.classification] or "")
            end
            setColor(frame, frame.zuiLevel, "zuiLevelRGB", difficulty(level))
        end
    end,
})
