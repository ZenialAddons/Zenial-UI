local ADDON, ns = ...

local L = ns.L

local type, pcall, math, string = type, pcall, math, string

-- Shared text engine for the crit, heal, kill and kill-streak texts (see Engine.lua). This file holds the pure parts: font
-- styles, animation curves and gradient text. It never touches DAMAGE_TEXT_FONT.
local CT = {}
ns.CombatText = CT

CT.Animations = { "pop", "slam", "rise", "shake", "pulse", "fade" }

local STYLE_IDS = { "standard", "comic", "epic", "heavy" }

-- False on clients whose script the game fonts below do not cover.
local function latinLocale()
    local locale = "enUS"
    if type(GetLocale) == "function" then
        local ok, value = pcall(GetLocale)
        if ok and type(value) == "string" then
            locale = value
        end
    end
    return locale ~= "koKR" and locale ~= "zhCN" and locale ~= "zhTW"
end

local function standardPath()
    return STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
end

-- Returns path, size, flags and the style that was used ("standard" for unknown values).
function CT.FontStyle(style)
    local latin = latinLocale()
    local specs = {
        standard = { standardPath(), 55, "OUTLINE" },
        comic = { latin and "Fonts\\SKURRI_CYR.TTF" or standardPath(), 62, "THICKOUTLINE" },
        epic = { latin and "Fonts\\MORPHEUS_CYR.TTF" or standardPath(), 58, "THICKOUTLINE" },
        heavy = { "Fonts\\ARIALN.TTF", 64, "THICKOUTLINE" },
    }
    local used = type(style) == "string" and specs[style] and style or "standard"
    local spec = specs[used]
    return spec[1], spec[2], spec[3], used
end

-- The font styles to choose from: { id, label, path, size, flags } in a fixed order.
function CT.Fonts()
    local labels = {
        standard = L("Standard", "Standard"),
        comic = L("Comic", "Comic"),
        epic = L("Episch", "Epic"),
        heavy = L("Kräftig", "Heavy"),
    }
    local out = {}
    for i = 1, #STYLE_IDS do
        local id = STYLE_IDS[i]
        local path, size, flags = CT.FontStyle(id)
        out[i] = { id = id, label = labels[id], path = path, size = size, flags = flags }
    end
    return out
end

-- The animation level the texts and cards follow: the effective level of the settings (ns.Perf.k.animLevel, the animation
-- level limited by the performance profile). 0 off, 1 reduced, 2 standard, 3 prominent.
function CT.Level()
    local k = ns.Perf and ns.Perf.k
    local level = k and k.animLevel
    if type(level) ~= "number" or level ~= level then
        return 2
    end
    return math.max(0, math.min(3, math.floor(level)))
end

-- Below level 2 nothing moves or grows: the texts stand still and need fixed places beside each other (CT.StackOffset).
function CT.Static(level)
    return (level or CT.Level()) < 2
end

local PROMINENT = 1.25 -- level 3: the motion of a curve is that much stronger; the intensity a caller passes stays its own

-- Animation curves. Returns scale, alpha, dx, dy, done. No tables, no randomness; shaking uses math.sin of the time.
-- level (optional, default CT.Level()): 0 shows the end state (scale 1, full alpha, no offset) until the end; 1 keeps only the
-- fade of the curve (no motion, no growing); 2 is the curve as drawn; 3 draws it with a stronger intensity.
function CT.Animation(anim, age, duration, intensity, level)
    if type(duration) ~= "number" or duration ~= duration or duration <= 0 then
        duration = .85
    end
    if type(age) ~= "number" or age ~= age then
        age = 0
    end
    if type(intensity) ~= "number" or intensity ~= intensity then
        intensity = 2
    end
    if type(level) ~= "number" or level ~= level then
        level = CT.Level()
    end
    local done = age >= duration
    if level < 1 then
        return 1, 1, 0, 0, done
    end
    if level < 2 then
        local _, alpha = CT.Animation(anim, age, duration, intensity, 2)
        return 1, alpha, 0, 0, done
    end
    if level >= 3 then
        intensity = intensity * PROMINENT
    end
    local p = math.max(0, math.min(1, age / duration))
    if anim == "slam" then
        local inv = 1 - math.min(1, p / .15)
        local wobble = 0
        if p > .15 then
            wobble = math.max(0, 1 - (p - .15) / .25)
        end
        local tail = p > .6 and math.min(1, (p - .6) / .4) or 0
        return 1 + inv * inv * (.45 + intensity * .15), 1 - tail * tail,
            math.sin(age * 55) * intensity * 2.5 * wobble, inv * inv * (12 + intensity * 6), done
    elseif anim == "rise" then
        local tail = p > .6 and math.min(1, (p - .6) / .4) or 0
        return 1 + intensity * .04 * math.sin(math.min(1, p * 4) * math.pi), 1 - tail * tail,
            0, p * (30 + intensity * 20), done
    elseif anim == "shake" then
        local settle = (1 - p) * (1 - p)
        return 1 + (intensity * .12) * math.sin(math.min(1, p * 3) * math.pi), 1 - p * p,
            math.sin(age * 50) * intensity * 5 * settle, p * (8 + intensity * 4), done
    elseif anim == "pulse" then
        local tail = p > .7 and math.min(1, (p - .7) / .3) or 0
        return 1 + (.06 + intensity * .06) * math.abs(math.sin(p * 2 * math.pi)), 1 - tail * tail, 0, 0, done
    elseif anim == "fade" then
        local alpha = 1
        if p < .15 then
            alpha = p / .15
        elseif p > .65 then
            alpha = 1 - math.min(1, (p - .65) / .35) ^ 2
        end
        return 1, math.max(0, math.min(1, alpha)), 0, 0, done
    end
    local pop = 1 + (intensity * .12) * math.sin(math.min(1, p * 3) * math.pi)
    return pop, 1 - p * p, 0, p * (18 + intensity * 12), done
end

local STACK_GAP = 4

-- The fixed place of a standing text (levels 0 and 1): the lowest offset (upwards from the place of the owner, >= 0) at which a
-- text of `height` overlaps none of the standing texts in list[1..n] with the same stackKey. A standing text carries stackKey,
-- staticOffset and staticHeight (others are skipped). `spacing` is the least distance of two centres (the spacing setting).
-- No tables: the candidates are 0 and the places right above each standing text.
local function stackDistance(other, height, spacing)
    return math.max(spacing, (other.staticHeight + height) / 2 + STACK_GAP)
end

local function stackFree(offset, height, spacing, list, n, key)
    for i = 1, n do
        local other = list[i]
        if other.stackKey == key and other.staticOffset
            and math.abs(offset - other.staticOffset) < stackDistance(other, height, spacing) - 1e-6 then
            return false
        end
    end
    return true
end

function CT.StackOffset(height, spacing, list, n, key)
    if type(height) ~= "number" or height ~= height or height < 0 then
        height = 0
    end
    spacing = type(spacing) == "number" and spacing > 0 and spacing or 0
    if stackFree(0, height, spacing, list, n, key) then
        return 0
    end
    local best
    for i = 1, n do
        local other = list[i]
        if other.stackKey == key and other.staticOffset then
            local offset = other.staticOffset + stackDistance(other, height, spacing)
            if (best == nil or offset < best) and stackFree(offset, height, spacing, list, n, key) then
                best = offset
            end
        end
    end
    return best or 0
end

local function channel(v, fallback)
    if type(v) ~= "number" or v ~= v then
        return fallback
    end
    return math.max(0, math.min(1, v))
end

-- Colors each visible character from color 1 to color 2. UTF-8 characters stay whole, spaces carry no color code and "|"
-- is escaped. Colors are { r, g, b } tables.
function CT.GradientText(text, c1, c2)
    if type(text) ~= "string" or text == "" then
        return ""
    end
    c1, c2 = type(c1) == "table" and c1 or {}, type(c2) == "table" and c2 or {}
    local first = { channel(c1[1], 1), channel(c1[2], 1), channel(c1[3], 1) }
    local second = { channel(c2[1], 1), channel(c2[2], 1), channel(c2[3], 1) }
    local chars, visible = {}, 0
    for char in text:gmatch("[^\128-\191][\128-\191]*") do
        chars[#chars + 1] = char
        if not char:find("^%s$") then
            visible = visible + 1
        end
    end
    local parts, index = {}, 0
    for _, char in ipairs(chars) do
        if char:find("^%s$") then
            parts[#parts + 1] = char
        else
            local t = visible > 1 and index / (visible - 1) or 0
            index = index + 1
            parts[#parts + 1] = string.format("|cff%02x%02x%02x%s|r",
                math.floor((first[1] + (second[1] - first[1]) * t) * 255 + .5),
                math.floor((first[2] + (second[2] - first[2]) * t) * 255 + .5),
                math.floor((first[3] + (second[3] - first[3]) * t) * 255 + .5),
                char == "|" and "||" or char)
        end
    end
    return table.concat(parts)
end
