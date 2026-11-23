local ADDON, ns = ...

local Schema = ns.Schema
local DT = ns.DT

-- The preview strip of the damage text page: four samples of the combat text on the player (damage, spell damage, heal, crit) in
-- the chosen font, outline, shadow, size and colours, and one larger sample in the font of the numbers over enemies. Plain font
-- strings, drawn again whenever a setting changes; nothing moves, nothing runs on its own. The sizes shrink together to the room
-- of the strip.

local MARGIN, GAP = 10, 14
local WORLD_BASE = 30
local WIDTH_PER_CHAR = 0.62
local FALLBACK_FILE = "Fonts\\FRIZQT__.TTF"

local max, floor = math.max, math.floor

local SAMPLES = {
    { key = "physical", text = "-1.234" },
    { key = "spell", text = "-642" },
    { key = "heal", text = "+856" },
    { key = "crit", text = "-3.702" },
}

local function color(cfg, key)
    local B = DT.BLIZZARD
    if key == "crit" then
        if cfg.critColorOn then
            return cfg.critColor[1], cfg.critColor[2], cfg.critColor[3]
        end
        key = "physical"
    end
    if cfg.colorsOn then
        local c = key == "physical" and cfg.colorPhysical or key == "spell" and cfg.colorSpell or cfg.colorHeal
        return c[1], c[2], c[3]
    end
    local c = B[key]
    return c[1], c[2], c[3]
end

local function setFont(fs, file, size, flags)
    local ok, set = pcall(fs.SetFont, fs, file, size, flags)
    if not (ok and set == true) then
        pcall(fs.SetFont, fs, _G.STANDARD_TEXT_FONT or FALLBACK_FILE, size, flags)
    end
end

local function worldFile(cfg)
    local path = DT.UsablePath(cfg.worldFont)
    if path then
        return path
    end
    if DT.world.has then
        return DT.world.original or FALLBACK_FILE
    end
    return _G.DAMAGE_TEXT_FONT or FALLBACK_FILE
end

local spec = {
    height = 84,
    build = function(stage)
        stage.texts = {}
        for i = 1, #SAMPLES do
            stage.texts[i] = stage.canvas:CreateFontString(nil, "OVERLAY")
        end
        stage.world = stage.canvas:CreateFontString(nil, "OVERLAY")
    end,
    update = function(stage)
        local cfg = DT.Cfg()
        if cfg == nil then
            return
        end
        local file, flags, ox, oy = DT.Look.Face(cfg)
        local x, tallest = MARGIN, 0
        for i = 1, #SAMPLES do
            local sample, fs = SAMPLES[i], stage.texts[i]
            local size = sample.key == "crit" and cfg.critSize or cfg.selfSize
            setFont(fs, file, size, flags)
            fs:SetText(sample.text)
            fs:SetTextColor(color(cfg, sample.key))
            if ox ~= nil then
                fs:SetShadowOffset(ox, oy)
                fs:SetShadowColor(0, 0, 0, cfg.selfShadow == "none" and 0 or 1)
            end
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", stage.canvas, "LEFT", x, 0)
            x = x + #sample.text * size * WIDTH_PER_CHAR + GAP
            tallest = max(tallest, size)
        end
        local world = stage.world
        local worldSize = floor(WORLD_BASE * cfg.worldScale + 0.5)
        setFont(world, worldFile(cfg), worldSize, "OUTLINE")
        world:SetText("12.345")
        world:SetTextColor(1, 1, 1)
        world:ClearAllPoints()
        world:SetPoint("LEFT", stage.canvas, "LEFT", x + GAP, 0)
        x = x + GAP + 6 * worldSize * WIDTH_PER_CHAR
        tallest = max(tallest, worldSize)
        stage:Fit(x + MARGIN, tallest * 1.4)
    end,
}

Schema.Preview("damagetext", spec)
