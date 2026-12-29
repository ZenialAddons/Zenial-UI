local ADDON, ns = ...

local C, D, UF = ns.C, ns.D, ns.UF
local Identity = ns.Identity

local UnitClass, UnitIsPlayer, UnitLevel, UnitClassification = UnitClass, UnitIsPlayer, UnitLevel, UnitClassification
local secret = C.secret
local L = ns.L
local byte, sub, floor = string.byte, string.sub, math.floor

-- Name and level. The name of a foreign unit may be a secret string: it only goes to SetText and the client cuts it at the width of
-- its text. A readable name gets the room of its place (frame.zuiNameRoom, worked out with the layout from the boxes, the level, the
-- badge, the raid marker and the widest health text of the format) and is shortened to whole characters that fit, without the
-- client's "...": "Torva", not "To...". Measured on a new name, a layout or a level change, never on a health update.

-- Measuring (also used by the group frames) ----------------------------------------------------------------------------------

-- One probe font string without a width of its own: a font string with a width may answer with the width it shows after cutting.
local probe

-- The width of a plain text in the font of `fs`; nil for a secret or missing text, a font string without a font or an answer that is
-- not a plain number.
function UF.TextWidth(fs, text)
    if secret(text) or type(text) ~= "string" then
        return nil
    end
    if not probe then
        probe = UIParent:CreateFontString(nil, "OVERLAY")
        probe:SetWordWrap(false)
        probe:Hide()
    end
    local file, size, flags = fs:GetFont()
    if not file then
        return nil
    end
    probe:SetFont(file, size, flags or "")
    probe:SetText(text)
    local w = probe:GetStringWidth()
    if type(w) ~= "number" or secret(w) then
        return nil
    end
    return w
end

-- the byte where each character of a UTF-8 string starts (reused, one string at a time)
local STARTS = {}
local function charStarts(s)
    local n, i, len = 0, 1, #s
    while i <= len do
        n = n + 1
        STARTS[n] = i
        local b = byte(s, i)
        i = i + (b < 0x80 and 1 or b < 0xE0 and 2 or b < 0xF0 and 3 or 4)
    end
    return n
end

local function prefix(s, k, n)
    if k >= n then
        return s
    end
    return sub(s, 1, STARTS[k + 1] - 1)
end

-- A cut name does not end on a space or a hyphen ("Kenno", not "Kenno ").
local TRAIL = "[%s%-%.,']+$"
-- the characters between two words
local BREAK = { [32] = true, [45] = true }

-- The text that fits `width` in the font of `fs`: the whole text, else the longest run of whole characters from its start (UTF-8: an
-- umlaut is one character), without the client's "...", at the word boundary when that costs two letters at most. Returns the text, the number of characters kept (nil: the whole text) and
-- whether the whole text fits. A text that cannot be measured (secret, no font) comes back unchanged as if it fitted.
-- A text fits with FIT_RESERVE px to spare: the probe measures under UIParent, the font string of the name may raster a little wider under
-- another scale, and a difference below one pixel would bring back the client's "...".
local FIT_RESERVE = 1
function UF.FitText(fs, text, width)
    if type(width) ~= "number" then
        return text, nil, true
    end
    local fit = width - FIT_RESERVE
    local whole = UF.TextWidth(fs, text)
    if not whole or whole <= fit then
        return text, nil, true
    end
    local n = charStarts(text)
    -- the largest count k (0 .. n - 1) whose characters fit
    local lo, hi = 0, n - 1
    while lo < hi do
        local mid = floor((lo + hi + 1) / 2)
        local w = UF.TextWidth(fs, prefix(text, mid, n))
        if w and w <= fit then
            lo = mid
        else
            hi = mid - 1
        end
    end
    -- cut inside a word: end at the word boundary before it when that costs two letters at most ("Gorvath der", not "Gorvath der U";
    -- "Gorvath", not "Gorvath d"), as long as three characters stay
    if lo > 0 and lo < n and not BREAK[byte(text, STARTS[lo + 1])] then
        for i = lo, math.max(lo - 2, 1), -1 do
            if BREAK[byte(text, STARTS[i])] then
                if i - 1 >= 3 then
                    lo = i - 1
                end
                break
            end
        end
    end
    local out = prefix(text, lo, n)
    local trimmed = out:gsub(TRAIL, "")
    if trimmed ~= "" then
        out = trimmed
    end
    return out, lo, false
end

-- The first `chars` characters of a UTF-8 string.
function UF.FirstChars(text, chars)
    local n = charStarts(text)
    return prefix(text, chars, n)
end

-- FitText with a cache on the frame (field `key`): the same text in the same room and font is not measured again.
function UF.FitCached(frame, key, fs, text, width)
    local c = frame[key]
    if not c then
        c = {}
        frame[key] = c
    end
    local file, size = fs:GetFont()
    if c.text == text and c.width == width and c.file == file and c.size == size then
        return c.out, c.n, c.whole
    end
    c.text, c.width, c.file, c.size = text, width, file, size
    c.out, c.n, c.whole = UF.FitText(fs, text, width)
    c.floor, c.floorW = nil, nil -- the floor of the unit frames (showName) is worked out again for the new cut
    return c.out, c.n, c.whole
end

-- Four characters keep similar names apart ("Thal" / "Thor"). Not a rule of the cut: FitText keeps what fits its room, and a name that
-- keeps fewer than NAME_FLOOR characters shows those three (showName here, setName of the group frames); a one-line name in front of
-- the value keeps only what fits, the value goes first.
local NAME_MIN_CHARS = 4
UF.NAME_MIN_CHARS = NAME_MIN_CHARS
local NAME_FLOOR = 3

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

-- The room of the name: what the layout gave it (frame.zuiNameBase), less the level text where the level stands in the name's row
-- right after it (frame.zuiNameLevelGap: the gap between them). The level is measured as it reads ("60", "??", "60+"); called by the
-- layout and on a level change. True when the room changed.
local function levelRoom(frame)
    local base = frame.zuiNameBase
    if base == nil then
        return false
    end
    local room = base
    local gap = frame.zuiNameLevelGap
    if gap then
        -- measured once per level text and font (the ticker of the eventless frames updates the level four times a second)
        local level = frame.zuiLevel
        local text = level:GetText()
        local w = 0
        if not secret(text) then
            local file, size = level:GetFont()
            local c = frame.zuiLevelW
            if not c then
                c = {}
                frame.zuiLevelW = c
            end
            if c.text ~= text or c.file ~= file or c.size ~= size then
                c.text, c.file, c.size, c.w = text, file, size, UF.TextWidth(level, text) or 0
            end
            w = c.w
        end
        room = base - w - gap
    end
    room = math.max(room, 1)
    if room ~= frame.zuiNameRoom then
        frame.zuiNameRoom = room
        return true
    end
    return false
end

-- A name below the floor gets the width its three letters need where the layout gave it the width of its room: the letters reach over
-- the edge a little, as on the group frames (a name as wide as its text needs nothing). frame.zuiNameFloorW: the width set here, given
-- back to the room when the name fits again before the next layout.
local function floorWidth(frame, fs, need)
    local room, w = frame.zuiNameRoom, fs:GetWidth()
    if need and need > room and (w == room or w == frame.zuiNameFloorW) then
        if w ~= need then
            fs:SetWidth(need)
        end
        frame.zuiNameFloorW = need
    end
end
local function roomWidth(frame, fs)
    local widened = frame.zuiNameFloorW
    if widened then
        frame.zuiNameFloorW = nil
        if fs:GetWidth() == widened then -- no layout since: the width of the room again
            fs:SetWidth(frame.zuiNameRoom)
        end
    end
end

-- A name that does not fit its room is written in a smaller font before it is cut (the name boxes of the frames hold one line, so
-- there is no second line as on the nameplates). frame.zuiNameSmall: the name has the smaller font now; the layout sets the font of
-- its box (frame.zuiNameFit, frame.zuiNameOutline) and clears the flag.
local NAME_SMALLER, NAME_SMALLEST = 2, 9

local function sizeNumber(size)
    return type(size) == "number" and size or (D.type[size] or D.type.body)
end

-- The smaller size for the font of the layout, nil when that is as small as a name gets.
local function smallerSize(base)
    local n = sizeNumber(base)
    local small = math.max(NAME_SMALLEST, n - NAME_SMALLER)
    return small < n and small or nil
end

local function nameFont(frame, small)
    small = small == true
    if (frame.zuiNameSmall == true) == small then
        return
    end
    frame.zuiNameSmall = small
    local base = frame.zuiNameFit or "body"
    D.font(frame.zuiName, "strong", small and smallerSize(base) or base, frame.zuiNameOutline or "theme")
end

-- The width of the text the font string shows, uncut; nil when the client does not say (a secret text may refuse the measure).
local function shownWidth(fs)
    local f = fs.GetUnboundedStringWidth
    if not f then
        return nil
    end
    local ok, w = pcall(f, fs)
    if ok and not secret(w) and type(w) == "number" then
        return w
    end
    return nil
end

-- Picks the font of the name for its room. A readable name is measured once per name, room and font; a secret one is written and
-- the client is asked for the width of what it shows (at the font it has: the other size is tried only when it would change).
local function stepName(frame)
    local fs, room = frame.zuiName, frame.zuiNameRoom
    local base = frame.zuiNameFit or "body"
    local smaller = smallerSize(base)
    if type(room) ~= "number" or not smaller then
        nameFont(frame, false)
        return
    end
    local plain = frame.zuiNamePlain
    if plain ~= nil then
        local c = frame.zuiNameStep
        if not c then
            c = {}
            frame.zuiNameStep = c
        end
        local scale = ns.Theme and ns.Theme.fontScale
        if c.text ~= plain or c.room ~= room or c.base ~= base or c.scale ~= scale then
            nameFont(frame, false)
            local w = UF.TextWidth(fs, plain)
            c.text, c.room, c.base, c.scale = plain, room, base, scale
            c.small = w ~= nil and w > room - FIT_RESERVE
        end
        nameFont(frame, c.small)
        return
    end
    frame.zuiNameStep = nil
    if not frame.unit then
        return
    end
    C.SetUnitName(fs, frame.unit)
    local w = shownWidth(fs)
    if not w then
        return -- no plain answer: the font stays as it is
    end
    if frame.zuiNameSmall then
        -- back to the font of the layout when the name would fit in it (the widths follow the sizes)
        if w ~= frame.zuiNameSmallW and w * sizeNumber(base) / smaller <= room - FIT_RESERVE then
            nameFont(frame, false)
            local wide = shownWidth(fs)
            if wide and wide > room - FIT_RESERVE then
                frame.zuiNameSmallW = w -- (it does not after all: this width is not tried again)
                nameFont(frame, true)
            end
        end
    elseif w > room - FIT_RESERVE then
        frame.zuiNameSmallW = nil
        nameFont(frame, true)
    end
end

-- The name in its room: a readable name (frame.zuiNamePlain) cut to whole characters, a secret one as the client cuts it. A cut that
-- keeps fewer than NAME_FLOOR characters shows the first three, never an empty name (measured once per cut, FitCached). Not a name
-- between two anchors (one line, in front of the value or the raid marker): there the letters would run into the value, which goes
-- first.
local function showName(frame)
    local fs, plain = frame.zuiName, frame.zuiNamePlain
    stepName(frame) -- (a name too wide for its room: the smaller font first; a secret name is written there)
    if plain == nil then
        return
    end
    local out, kept, whole = UF.FitCached(frame, "zuiNameFitCache", fs, plain, frame.zuiNameRoom)
    if not whole and (kept or 0) < NAME_FLOOR and fs:GetNumPoints() == 1 then
        local c = frame.zuiNameFitCache
        if not c.floor then
            local first = UF.FirstChars(plain, NAME_FLOOR)
            local trimmed = first:gsub(TRAIL, "")
            c.floor = trimmed ~= "" and trimmed or first
            local w = UF.TextWidth(fs, c.floor)
            c.floorW = w and math.ceil(w + FIT_RESERVE) or nil
        end
        out = c.floor
        floorWidth(frame, fs, c.floorW)
    else
        roomWidth(frame, fs)
    end
    fs:SetText(out)
end

-- The small target frame (recipe C): a name wider than its box drops the value of the health text, the name then takes its room
-- (layoutIdentity; Health.lua decided the static part): name and value are not both cut. A readable name is measured whole, a secret
-- one as the client shows it; a width that is not readable keeps the last state. Runs on a new name and a layout only.
local function fitValue(frame)
    if not frame.zuiIdValueCheck or not frame.zuiNameOn then
        return
    end
    local fs, plain = frame.zuiName, frame.zuiNamePlain
    local cut
    if plain ~= nil then
        -- measured once per name and font: the ticker of the eventless frames updates the name four times a second
        local file, size = fs:GetFont()
        local c = frame.zuiNameWide
        if not c then
            c = {}
            frame.zuiNameWide = c
        end
        if c.text ~= plain or c.file ~= file or c.size ~= size then
            c.text, c.file, c.size, c.w = plain, file, size, UF.TextWidth(fs, plain)
        end
        local w, own = c.w, frame.zuiNameRoomOwn
        if not w or not own then
            return
        end
        cut = w > own
    else
        if frame.unit then
            C.SetUnitName(fs, frame.unit)
        end
        local w = C.guard("uf.namefit", fs.GetStringWidth, fs) -- guarded: a secret text may refuse the measure
        if type(w) ~= "number" or secret(w) then
            return
        end
        cut = w > frame.zuiIdBox.name.w
    end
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
    frame.zuiNamePlain = C.FullName(unit)
    stepName(frame) -- (before the value of the small frame is weighed against the name)
    if frame.zuiNameValueFixed then
        -- another unit (or name): the widest health text of this one
        local base = frame.zuiNameValueFixed - UF.HealthTextWidth(frame, frame.zuiNamePlain)
        if base ~= frame.zuiNameBase then
            frame.zuiNameBase = base
            levelRoom(frame)
        end
    end
    fitValue(frame)
    showName(frame)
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
    -- a level of another width gives the name in its row another room
    if levelRoom(frame) and frame.zuiNamePlain ~= nil and frame.zuiNameOn then
        showName(frame)
    end
end

-- One-line frames: the name runs up to what stands behind it, the raid marker, else the health text, whatever the width
-- of that text is. A secret name that does not fit is cut with "..." by the engine (word wrap off); a readable one is cut to
-- what fits in front of the widest health text of the format, so it does not change with the health. Without such a neighbour
-- the name keeps the width UF.NameRoom gives it. `before`: the room the badge and the gaps take before the name; `levelGap`:
-- set when the level text stands before it too (levelRoom takes its width off).
local function fitName(frame, name, lead, trail, sign, before, levelGap)
    local after = frame.zuiCfg.raidTarget == true and frame.zuiRaid or frame.zuiHealthText
    local geo = frame.zuiGeo
    if after then
        name:SetWidth(0)
        name:SetPoint(trail, after, lead, -3 * sign, 0)
        local pad = geo.pad or 4
        local behind = 3 + pad
        if after == frame.zuiRaid then
            -- the size RaidTarget.lua gives the marker on one line
            behind = behind + math.min(14, math.max(10, floor(frame.zuiH * 0.4))) + 3
        end
        -- `before` holds the pad at the lead end already
        local fixed = geo.barWidth - before - behind
        frame.zuiNameLevelGap = levelGap
        if frame.zuiHealthShowText and UF.HealthTextWidth then
            -- the health text shares the line: the widest text it can show for this unit comes off (UF.RefitNameValue)
            frame.zuiNameValueFixed = fixed
            frame.zuiNameBase = fixed - UF.HealthTextWidth(frame)
        else
            frame.zuiNameBase = fixed
        end
    else
        local width = UF.NameRoom(frame)
        name:SetWidth(width)
        frame.zuiNameBase = width
    end
end

-- A one-line name in front of the health text (fitName): its room again from the widest health text of the unit, on a new unit or name
-- and a new maximum; measured only when the maximum text changes (UF.HealthTextWidth caches).
function UF.RefitNameValue(frame)
    local fixed = frame.zuiNameValueFixed
    if not fixed then
        return
    end
    local base = fixed - UF.HealthTextWidth(frame)
    if base ~= frame.zuiNameBase then
        frame.zuiNameBase = base
        if levelRoom(frame) and frame.zuiNamePlain ~= nil and frame.zuiNameOn then
            showName(frame)
        end
    end
end

-- The room of the name on a path of the layout without boxes (levelRoom takes the level off where it shares the row).
local function setRoom(frame, base, gap)
    frame.zuiNameBase, frame.zuiNameLevelGap = base, gap
end

local function finishRoom(frame)
    levelRoom(frame)
    if frame.zuiNamePlain ~= nil then
        showName(frame)
    end
end

local function full(frame)
    -- the level first: its width is part of the room of the name in a shared row
    updateLevel(frame)
    updateName(frame)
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
        frame.zuiNameSmall, frame.zuiNameStep = nil, nil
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
    local ownWidth = right - left
    -- the target of target of a frame style keeps the side of its name when mirrored: the name changes often in a fight, so
    -- it starts at the same place whatever its length (the arts of the designs keep the name at the portrait). With the
    -- health text off it starts at the edge of the bar, in the room of the value, and not in the middle of the bar.
    local keep = mirror and art.zuiStyle ~= nil and frame.zuiKey == "targettarget"
    local free = frame.zuiIdValueCut or (keep and frame.zuiHealthShowText ~= true)
    if free and vb.shown and vb.t < nb.t + nb.h and vb.t + vb.h > nb.t then
        left = math.min(left, vb.l)
        right = math.max(right, vb.l + vb.w)
    end
    frame.zuiNameRoomOwn = ownWidth - bs
    local justify = spec and spec.justify or "LEFT"
    if mirror and not keep then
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
    -- the room of the readable name: the box, less the level that follows the text of the name (minimal)
    frame.zuiNameBase = math.max(right - left, 1)
    frame.zuiNameLevelGap = (after and frame.zuiLevelOn) and (lvl.gap or 4) or nil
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
            -- the level text in a box of the plate: the letters stay inside the box, and the widest level ("88") fits its width
            -- (a number too wide for the box would be cut to dots)
            local levelSize = Identity.FitSize("small", lb.h)
            if frame.zuiLevelBoxFit ~= levelSize or frame.zuiLevelBoxW ~= lb.w then
                frame.zuiLevelBoxFit, frame.zuiLevelBoxW, frame.zuiLevelFit = levelSize, lb.w, nil
                D.font(level, "number", levelSize, wantLevel)
                if type(level.GetStringWidth) == "function" then
                    local keep = level:GetText()
                    level:SetText("88")
                    local w = level:GetStringWidth()
                    level:SetText(keep or "")
                    if type(w) == "number" and not C.secret(w) and w > lb.w and w > 0 then
                        local base = type(levelSize) == "number" and levelSize or (D.type.small or 10)
                        D.font(level, "number", math.max(6, math.floor(base * lb.w / w)), wantLevel) -- (whole sizes: rounded up it would not fit)
                    end
                end
            end
            placed = true
        end
    end
    level:SetShown(frame.zuiLevelOn == true and placed)
    levelRoom(frame)
    if frame.zuiNamePlain ~= nil then
        showName(frame)
    end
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
            frame.zuiNameValueFixed = nil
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
            frame.zuiNameSmall, frame.zuiNameStep = nil, nil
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
        -- the room of a readable name (levelRoom takes the level off where it shares the row), set again on every path below
        frame.zuiNameLevelGap, frame.zuiNameValueFixed = nil, nil
        if geo.header and geo.header > 0 then
            local padL, padR = geo.padLeft or pad, geo.padRight or pad
            local inner = geo.barWidth - padL - padR
            if frame.zuiLevelOn then
                setRoom(frame, inner - bs, 4)
            elseif badge then
                setRoom(frame, inner - bs - 2, nil)
            else
                setRoom(frame, math.max(inner, 20), nil)
            end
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
                finishRoom(frame)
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
            finishRoom(frame)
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
                setRoom(frame, room - bs, 4)
            else
                name:SetWidth(math.max(room - bs, 20))
                setRoom(frame, math.max(room - bs, 20), nil)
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
            fitName(frame, name, lead, trail, sign, pad + (badge and 2 + bs or 4), 0)
        else
            level:SetPoint(trail, hb, trail, -pad * sign, 0)
            level:SetJustifyH(trail)
            if badge then
                badge:SetPoint(lead, hb, lead, pad * sign, 0)
                name:SetPoint(lead, badge, trail, 2 * sign, 0)
            else
                name:SetPoint(lead, hb, lead, pad * sign, 0)
            end
            fitName(frame, name, lead, trail, sign, pad + bs, nil)
        end
        finishRoom(frame)
    end,

    Preview = function(frame, fake)
        frame.zuiNameRGB, frame.zuiLevelRGB = nil, nil
        local kind = UF.Class.Of(fake.classification)
        if frame.zuiIdArt then
            UF.Family.SetElite(frame, UF.Family.EliteMode(kind))
        end
        if frame.zuiLevelOn then
            local level = fake.level or 60
            if levelText(frame, frame.zuiLevel, level, kind) then
                -- written
            else
                plainLevel(frame, frame.zuiLevel, level, fake.classification)
            end
            levelColor(frame, frame.zuiLevel, level)
            levelRoom(frame)
        end
        if frame.zuiNameOn then
            frame.zuiNamePlain = fake.name or ""
            fitValue(frame)
            showName(frame)
            if frame.zuiNameClass and fake.class and not fake.hostile then
                setColor(frame, frame.zuiName, "zuiNameRGB", D.classColor(fake.class))
            else
                plainName(frame, frame.zuiName)
            end
        end
    end,
})
