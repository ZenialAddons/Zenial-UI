local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF
local Identity = ns.Identity

local UnitClass, UnitIsPlayer, UnitLevel, UnitClassification = UnitClass, UnitIsPlayer, UnitLevel, UnitClassification
local secret = C.secret
local L = ns.L

-- Name and level. The name of a foreign unit may be a secret string: it only goes to SetText. A name that is too
-- long is cut by the width of the text (word wrap off), never by measuring it.

local MARK = { elite = "+", rare = "R", rareelite = "R+", worldboss = "B" }

-- The level of the tactical family: "LV 60", "LV 60 R" (spec 4.2). Constants, no string work on an update. Under an identity there is
-- no elite suffix: the elite ornament of the family says it.
local LV = L("St.", "LV")
local SUFFIX = { rare = " R" }
-- the mark behind the plain level number: a frame with an identity keeps only the rare mark (the elite ornament shows elite and boss)
local ID_MARK = { rare = "R", rareelite = "R" }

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

-- The name in the standard colour: the ink of a light name zone (a family with an identity), else the text colour.
local function plainName(frame, fs)
    local ink = frame.zuiIdInk
    if ink then
        setColor(frame, fs, "zuiNameRGB", ink[1], ink[2], ink[3])
    else
        setColor(frame, fs, "zuiNameRGB", D.color("text"))
    end
end

local layoutIdentity

-- The small target frame (recipe C): a name wider than its box drops the value of the health text, the name then takes its room
-- (Health.lua decided the static part). A name whose width is not readable (secret) keeps the last state. Runs on a new name only.
local function fitValue(frame)
    if not frame.zuiIdValueCheck or not frame.zuiNameOn then
        return
    end
    local fs = frame.zuiName
    local w = C.guard("uf.namefit", fs.GetStringWidth, fs) -- guarded: a secret text may refuse the measure
    if type(w) ~= "number" or secret(w) then
        return
    end
    local cut = w > frame.zuiIdBox.name.w
    if cut ~= (frame.zuiIdValueCut == true) then
        frame.zuiIdValueCut = cut or nil
        frame.zuiHealthText:SetShown(frame.zuiHealthShowText == true and not cut)
        layoutIdentity(frame)
    end
end

local function updateName(frame)
    if not frame.zuiNameOn then
        return
    end
    local unit, fs = frame.unit, frame.zuiName
    C.SetUnitName(fs, unit)
    fitValue(frame)
    if frame.zuiNameClass then
        local _, class = UnitClass(unit)
        if not secret(class) and class and UnitIsPlayer(unit) then
            setColor(frame, fs, "zuiNameRGB", D.classColor(class))
            return
        end
    end
    plainName(frame, fs)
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

-- The level text. kind: the classification (UF.Class.Of), only read for the tactical format.
local function levelText(frame, fs, level, kind)
    local art = frame.zuiIdArt
    if art and art.level and art.level.format == "tactical" then
        if level < 1 then
            fs:SetFormattedText("%s ??%s", LV, SUFFIX[kind] or "")
        else
            fs:SetFormattedText("%s %d%s", LV, level, SUFFIX[kind] or "")
        end
        return true
    end
    return false
end

-- The difficulty colour; the level text in the name zone (a frame without a portrait) takes the ink of a light zone like the name.
local function levelColor(frame, fs, level)
    local ink = frame.zuiIdLevelFb and frame.zuiIdInk
    if ink then
        setColor(frame, fs, "zuiLevelRGB", ink[1], ink[2], ink[3])
    else
        setColor(frame, fs, "zuiLevelRGB", difficulty(level))
    end
end

-- The plain number of the level with the mark of the classification (a frame without a recipe), "??" without a level.
local function plainLevel(frame, fs, level, classification)
    if level < 1 then
        fs:SetText("??")
    elseif frame.zuiClassKind then
        -- the badge of the classification element says it: the level stays a plain number
        fs:SetFormattedText("%d", level)
    else
        fs:SetFormattedText("%d%s", level, (frame.zuiIdArt and ID_MARK or MARK)[classification] or "")
    end
end

local function updateLevel(frame)
    -- the elite ornament of a family with an identity follows the classification, with or without a level text
    local kind
    if frame.zuiIdArt then
        kind = UF.Class.Of(UnitClassification(frame.unit))
        UF.Family.SetElite(frame, UF.Family.EliteMode(kind))
    end
    if not frame.zuiLevelOn then
        return
    end
    local unit, fs = frame.unit, frame.zuiLevel
    local level = UnitLevel(unit)
    if levelText(frame, fs, level, kind) then
        -- written
    else
        plainLevel(frame, fs, level, UnitClassification(unit))
    end
    levelColor(frame, fs, level)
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

-- A family with an identity (Design/Identity.lua): name and level sit in the boxes of the recipe (frame.zuiIdBox). The name is cut at the
-- start of the level box when the two share a row; the light name zone takes the ink of the family, a name colour of the user the
-- dark one (Family.LayoutIdentity draws the zone). A mirrored frame swaps LEFT and RIGHT.
local SWAP = { LEFT = "RIGHT", RIGHT = "LEFT", CENTER = "CENTER" }

-- The widest level ("88") has to fit into the sprite: the size is measured once per layout (never in the update path) and only
-- made smaller. The numeric size is kept by D.font, so a theme change keeps the ratio.
local FIT_MARGIN = 4
local function fitLevel(frame, level, width, outline)
    local room = math.max(4, width - FIT_MARGIN)
    if frame.zuiLevelFit == room and frame.zuiLevelFitOutline == outline then
        return
    end
    frame.zuiLevelFit, frame.zuiLevelFitOutline = room, outline
    D.font(level, "number", "small", outline)
    if type(level.GetStringWidth) ~= "function" then
        return
    end
    local keep = level:GetText()
    level:SetText("88")
    local w = level:GetStringWidth()
    level:SetText(keep or "")
    if type(w) == "number" and w > room then
        D.font(level, "number", (D.type.small or 10) * room / w, outline)
    end
end

function layoutIdentity(frame)
    local geo, art, box = frame.zuiGeo, frame.zuiIdArt, frame.zuiIdBox
    local mirror = geo.mirror == true
    local name, level = frame.zuiName, frame.zuiLevel
    local spec, lvl = art.name, art.level
    local nb, lb, sb = box.name, box.level, box.levelSprite
    local badge = frame.zuiClassKind and frame.zuiClassBadge
    local bs = badge and UF.Class.Room(frame) or 0
    name:ClearAllPoints()
    level:ClearAllPoints()
    if badge then
        badge:ClearAllPoints()
        UF.Class.Fit(frame) -- the badge is not higher than the name row of the plate
    end
    frame.zuiIdSized = true
    -- the ink of the light zone
    local ink = spec and spec.zone and spec.ink and frame.zuiCfg.name.color == "white" and spec.ink or nil
    if frame.zuiIdInk ~= ink then
        frame.zuiIdInk = ink
        frame.zuiNameRGB, frame.zuiLevelRGB = nil, nil
    end
    -- ink on a light zone: no outline round the letters (the outline of the theme belongs to light text); else the theme's.
    -- The letters stay inside the box of the recipe: the font is cut to the height of the box (a name zone and a row in a plate
    -- hold only so much), never above its size.
    local want = ink and "none" or "theme"
    local nameSize = nb.shown and Identity.FitSize("body", nb.h) or "body"
    if frame.zuiNameOutline ~= want or frame.zuiNameFit ~= nameSize then
        frame.zuiNameOutline, frame.zuiNameFit = want, nameSize
        D.font(name, "strong", nameSize, want)
    end
    -- the level text in the name zone sits on the light zone like the name: ink, no outline
    local wantLevel = (ink and frame.zuiIdLevelFb) and "none" or "theme"
    if frame.zuiLevelOutline ~= wantLevel then
        frame.zuiLevelOutline = wantLevel
        frame.zuiLevelFit, frame.zuiLevelBoxFit = nil, nil
        D.font(level, "number", "small", wantLevel)
    end
    -- the name: its box, cut at the start of the level when both are on one row
    local nameShown = frame.zuiNameOn == true and nb.shown
    name:SetShown(nameShown)
    local left, right = nb.l, nb.l + nb.w
    if frame.zuiLevelOn then
        local other = sb.shown and sb or (lb.shown and lb or nil)
        if other and other.t < nb.t + nb.h and other.t + other.h > nb.t then
            -- the level text in the name zone (no portrait): 4 px between it and the name
            local gap = frame.zuiIdLevelFb and 4 or 0
            if other.l + other.w / 2 > (left + right) / 2 then
                if other.l - gap < right then
                    right = math.max(left, other.l - gap)
                end
            elseif other.l + other.w + gap > left then
                left = math.min(right, other.l + other.w + gap)
            end
        end
    end
    -- the value of the small frame was dropped (Health.lua): the name takes its room when both are on one row
    local vb = box.value
    if frame.zuiIdValueCut and vb.shown and vb.t < nb.t + nb.h and vb.t + vb.h > nb.t then
        left = math.min(left, vb.l)
        right = math.max(right, vb.l + vb.w)
    end
    local justify = spec and spec.justify or "LEFT"
    if mirror then
        justify = SWAP[justify]
    end
    local y = -nb.t
    local after = lvl and lvl.after == "name"
    name:SetJustifyH(justify)
    name:SetJustifyV("MIDDLE")
    if badge then
        if justify == "RIGHT" then
            badge:SetPoint("RIGHT", frame, "TOPLEFT", right, -(nb.t + nb.h / 2))
            right = right - bs
        else
            badge:SetPoint("LEFT", frame, "TOPLEFT", left, -(nb.t + nb.h / 2))
            left = left + bs
        end
    end
    if after then
        -- the level follows the text of the name (minimal); the name is as wide as its text
        local anchor = mirror and "TOPRIGHT" or "TOPLEFT"
        name:SetPoint(anchor, frame, "TOPLEFT", mirror and right or left, y)
        name:SetSize(0, nb.h)
    else
        name:SetPoint("TOPLEFT", frame, "TOPLEFT", left, y)
        name:SetSize(math.max(right - left, 1), nb.h)
    end
    -- the level
    local placed = false
    if lvl then
        local lj = frame.zuiIdLevelFb and "RIGHT" or lvl.justify or "CENTER" -- at the far end of the zone
        if mirror then
            lj = SWAP[lj]
        end
        local ground = sb.shown and lvl.sprite and not frame.zuiIdLevelFb and not after and sb or nil
        if ground then
            lj = "CENTER" -- the text sits exactly on the middle of the sprite (coin, burst, rhombus, notch), mirrored or not
        end
        level:SetJustifyH(lj)
        level:SetJustifyV("MIDDLE")
        if ground then
            level:SetPoint("TOPLEFT", frame, "TOPLEFT", ground.l, -ground.t)
            level:SetSize(ground.w, ground.h)
            frame.zuiLevelBoxFit = nil
            fitLevel(frame, level, ground.w, wantLevel)
            placed = true
        elseif after then
            local gap = lvl.gap or 4
            if mirror then
                level:SetPoint("RIGHT", name, "LEFT", -gap, 0)
            else
                level:SetPoint("LEFT", name, "RIGHT", gap, 0)
            end
            placed = true
        elseif lb.shown then
            level:SetPoint("TOPLEFT", frame, "TOPLEFT", lb.l, -lb.t)
            level:SetSize(lb.w, lb.h)
            -- the level text in a box of the plate: the letters stay inside the box
            local levelSize = Identity.FitSize("small", lb.h)
            if frame.zuiLevelBoxFit ~= levelSize then
                frame.zuiLevelBoxFit, frame.zuiLevelFit = levelSize, nil
                D.font(level, "number", levelSize, wantLevel)
            end
            placed = true
        end
    end
    level:SetShown(frame.zuiLevelOn == true and placed)
end

UF.Element("name", {
    events = { "UNIT_NAME_UPDATE", "UNIT_LEVEL", "UNIT_CLASSIFICATION_CHANGED" },
    on = { UNIT_NAME_UPDATE = updateName, UNIT_LEVEL = updateLevel, UNIT_CLASSIFICATION_CHANGED = updateLevel },
    Update = full,

    Enabled = function(frame, cfg)
        -- a family with elite ornaments needs the classification even when name and level are off
        local art = frame.zuiIdArt
        return cfg.name.enabled == true or cfg.level == true or (art ~= nil and art.elite ~= nil)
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
        -- a family with a level box shows the level on any height; otherwise the level is on the top line of a two-line frame
        local art = frame.zuiIdArt
        frame.zuiLevelOn = cfg.level == true and (frame.zuiH >= 40 or (art ~= nil and art.level ~= nil))
        frame.zuiName:SetShown(frame.zuiNameOn)
        frame.zuiLevel:SetShown(frame.zuiLevelOn)
        frame.zuiNameRGB, frame.zuiLevelRGB = nil, nil
    end,

    Layout = function(frame)
        local geo, hb = frame.zuiGeo, frame.zuiHealth
        local name, level = frame.zuiName, frame.zuiLevel
        if geo.identity then
            layoutIdentity(frame)
            fitValue(frame)
            return
        end
        if frame.zuiIdSized then
            -- the boxes of a family with an identity gave the texts a size: back to the size of their text
            frame.zuiIdSized = nil
            name:SetSize(0, 0)
            level:SetSize(0, 0)
        end
        if frame.zuiIdInk then
            frame.zuiIdInk, frame.zuiNameRGB = nil, nil
        end
        if frame.zuiNameOutline == "none" or frame.zuiNameFit ~= nil then
            frame.zuiNameOutline, frame.zuiNameFit = "theme", nil
            D.font(name, "strong", "body", "theme")
        end
        if frame.zuiLevelOutline == "none" or frame.zuiLevelBoxFit ~= nil or frame.zuiLevelFit ~= nil then
            frame.zuiLevelOutline, frame.zuiLevelBoxFit, frame.zuiLevelFit = "theme", nil, nil
            D.font(level, "number", "small", "theme")
        end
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
        local kind = UF.Class.Of(fake.classification)
        if frame.zuiIdArt then
            UF.Family.SetElite(frame, UF.Family.EliteMode(kind))
        end
        if frame.zuiNameOn then
            frame.zuiName:SetText(fake.name or "")
            fitValue(frame)
            if frame.zuiNameClass and fake.class and not fake.hostile then
                setColor(frame, frame.zuiName, "zuiNameRGB", D.classColor(fake.class))
            else
                plainName(frame, frame.zuiName)
            end
        end
        if frame.zuiLevelOn then
            local level = fake.level or 60
            if levelText(frame, frame.zuiLevel, level, kind) then
                -- written
            else
                plainLevel(frame, frame.zuiLevel, level, fake.classification)
            end
            levelColor(frame, frame.zuiLevel, level)
        end
    end,
})
