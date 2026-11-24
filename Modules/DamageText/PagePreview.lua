local ADDON, ns = ...

local C, D, L, Schema = ns.C, ns.D, ns.L, ns.Schema
local DT = ns.DT

-- The preview strip of the damage text page: two small scenes that play while the page is shown.
--   left, the combat text on the player: damage, spell damage, heal and a crit in turn, floating in the chosen direction, the
--   crit growing from its size to size x pop and back in Blizzard_CombatText's timing;
--   right, the numbers over an enemy: hits jump up and sideways and fall with the chosen gravity for the chosen display time,
--   crits larger. A sketch of the engine's motion, not a copy of it.
-- Every new number reads the settings at that moment. The loop is the OnUpdate of the stage frame: it runs only while the
-- stage is shown and stops on release or on its first error. Nothing of the game is touched.

local W, H = 600, 150
local SELF_X, SELF_LOW, SELF_HIGH, ARC_WIDTH = 150, 42, 138, 70
local SELF_EVERY, SELF_LIFE, SELF_FADE = 0.55, 1.9, 0.6
local ENEMY_X, ENEMY_Y = 440, 62
local WORLD_EVERY, WORLD_BASE, WORLD_CRIT = 0.45, 30, 1.5
local JUMP, DRIFT, GRAVITY, WORLD_POP_TIME = 130, 55, 480, 0.15
local POOL, MAX_STEP, LABEL_Y = 10, 0.1, 8
local FALLBACK_FILE = "Fonts\\FRIZQT__.TTF"

local max, floor = math.max, math.floor

local SELF_SAMPLES = {
    { key = "physical", text = "-1.234" },
    { key = "spell", text = "-642" },
    { key = "heal", text = "+856" },
    { key = "crit", text = "-3.702" },
}
local WORLD_SAMPLES = {
    { text = "1.234" }, { text = "987" }, { text = "2.468" }, { text = "5.102", crit = true },
    { text = "1.876" }, { text = "1.109" }, { text = "6.930", crit = true },
}
-- sideways speed of the world numbers in turn, as a share of DRIFT (sign: direction)
local WORLD_DRIFT = { -1, 0.75, -0.6, 1.05, -0.85, 0.55 }

-- Only the flags a plain font string understands the same way as the object; the object may carry more.
local PLAIN_FLAGS = { OUTLINE = true, THICKOUTLINE = true, MONOCHROME = true }

local function plainFlags(flags)
    local parts = {}
    for token in string.gmatch(flags or "", "[^,%s]+") do
        if PLAIN_FLAGS[token] then
            parts[#parts + 1] = token
        end
    end
    return table.concat(parts, ",")
end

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

local function free(pool)
    for i = 1, #pool do
        if not pool[i].live then
            return pool[i]
        end
    end
end

local function stop(node)
    node.live = false
    node.fs:Hide()
end

-- Spawning ---------------------------------------------------------------------------------------------------------------------

local function spawnSelf(stage, cfg)
    stage.selfIndex = stage.selfIndex % #SELF_SAMPLES + 1
    local node = free(stage.selfPool)
    if not node then
        return
    end
    local sample = SELF_SAMPLES[stage.selfIndex]
    local crit = sample.key == "crit"
    local file, flags, ox, oy = DT.Look.Face(cfg)
    local size = crit and cfg.critSize or cfg.selfSize
    local fs = node.fs
    setFont(fs, file, size, plainFlags(flags))
    if ox ~= nil then
        fs:SetShadowOffset(ox, oy)
        fs:SetShadowColor(0, 0, 0, cfg.selfShadow == "none" and 0 or 1)
    end
    fs:SetText(sample.text)
    fs:SetTextColor(color(cfg, sample.key))
    stage.selfDir = -stage.selfDir
    node.live, node.t, node.crit, node.size = true, 0, crit, size
    node.peak = floor(cfg.critSize * cfg.critPop + 0.5)
    node.mode, node.dir = cfg.floatMode, stage.selfDir
    node.key = sample.key
    fs:Show()
end

local function spawnWorld(stage, cfg)
    stage.worldIndex = stage.worldIndex % #WORLD_SAMPLES + 1
    local node = free(stage.worldPool)
    if not node then
        return
    end
    local sample = WORLD_SAMPLES[stage.worldIndex]
    stage.driftIndex = stage.driftIndex % #WORLD_DRIFT + 1
    local size = WORLD_BASE * cfg.worldScale * (sample.crit and WORLD_CRIT or 1)
    local fs = node.fs
    setFont(fs, worldFile(cfg), floor(size + 0.5), "OUTLINE")
    fs:SetText(sample.text)
    fs:SetTextColor(1, 1, 1)
    node.live, node.t, node.crit, node.size = true, 0, sample.crit == true, size
    node.vx = DRIFT * WORLD_DRIFT[stage.driftIndex]
    node.g = GRAVITY * cfg.worldGravity
    node.life = max(0.3, cfg.worldDuration)
    fs:Show()
end

-- Motion -----------------------------------------------------------------------------------------------------------------------

local function moveSelf(stage, node)
    local t = node.t
    if t >= SELF_LIFE then
        stop(node)
        return
    end
    local p = t / SELF_LIFE
    local x, y = SELF_X, SELF_LOW + (SELF_HIGH - SELF_LOW) * p
    if node.mode == "down" then
        y = SELF_HIGH - (SELF_HIGH - SELF_LOW) * p
    elseif node.mode == "arc" then
        x = SELF_X + node.dir * ARC_WIDTH * (1 - (1 - p) * (1 - p))
    end
    local height = node.size
    if node.crit then
        local B = DT.BLIZZARD
        local constants = _G.CombatTextConstants
        local scaleTime = constants and constants.CriticalHitScaleTime or B.scaleTime
        local shrinkTime = constants and constants.CriticalHitShrinkTime or B.shrinkTime
        local low, peak = node.size, node.peak
        if t <= scaleTime then
            height = low + (peak - low) * t / scaleTime
        elseif t <= shrinkTime then
            height = peak - (peak - low) * (t - scaleTime) / (shrinkTime - scaleTime)
        end
    end
    local fs = node.fs
    fs:SetTextHeight(max(1, floor(height)))
    fs:ClearAllPoints()
    fs:SetPoint("CENTER", stage.canvas, "BOTTOMLEFT", x, y)
    local left = SELF_LIFE - t
    fs:SetAlpha(left < SELF_FADE and left / SELF_FADE or 1)
end

local function moveWorld(stage, node)
    local t = node.t
    if t >= node.life then
        stop(node)
        return
    end
    local x = ENEMY_X + node.vx * t
    local y = ENEMY_Y + JUMP * t - 0.5 * node.g * t * t
    local pop = node.crit and 0.6 or 0.25
    local height = node.size * (1 + pop * max(0, 1 - t / WORLD_POP_TIME))
    local fs = node.fs
    fs:SetTextHeight(max(1, floor(height)))
    fs:ClearAllPoints()
    fs:SetPoint("CENTER", stage.canvas, "BOTTOMLEFT", x, y)
    local fade = node.life * 0.3
    local left = node.life - t
    fs:SetAlpha(left < fade and left / fade or 1)
end

local function step(stage, elapsed)
    local cfg = stage.cfg
    if cfg == nil then
        return
    end
    elapsed = elapsed > MAX_STEP and MAX_STEP or elapsed
    stage.selfClock = stage.selfClock - elapsed
    if stage.selfClock <= 0 then
        stage.selfClock = stage.selfClock + SELF_EVERY
        if cfg.selfShow then
            spawnSelf(stage, cfg)
        end
    end
    stage.worldClock = stage.worldClock - elapsed
    if stage.worldClock <= 0 then
        stage.worldClock = stage.worldClock + WORLD_EVERY
        if cfg.showDamage then
            spawnWorld(stage, cfg)
        end
    end
    for i = 1, POOL do
        local node = stage.selfPool[i]
        if node.live then
            node.t = node.t + elapsed
            moveSelf(stage, node)
        end
        node = stage.worldPool[i]
        if node.live then
            node.t = node.t + elapsed
            moveWorld(stage, node)
        end
    end
end

local function reset(stage)
    for i = 1, POOL do
        stop(stage.selfPool[i])
        stop(stage.worldPool[i])
    end
    stage.selfClock, stage.worldClock = 0, 0.2
end

-- Spec -------------------------------------------------------------------------------------------------------------------------

local function newPool(canvas)
    local pool = {}
    for i = 1, POOL do
        local fs = canvas:CreateFontString(nil, "OVERLAY")
        fs:Hide()
        pool[i] = { fs = fs, live = false }
    end
    return pool
end

local spec = {
    height = 140,
    build = function(stage)
        local canvas = stage.canvas
        stage.selfPool = newPool(canvas)
        stage.worldPool = newPool(canvas)
        stage.selfIndex, stage.worldIndex, stage.driftIndex, stage.selfDir = 0, 0, 0, 1
        stage.labels = {
            D.text(canvas, "body", "tiny"),
            D.text(canvas, "body", "tiny"),
        }
        stage.labels[1]:SetText(L("Kampftext am Spieler", "Combat text on you"))
        stage.labels[1]:SetPoint("BOTTOM", canvas, "BOTTOMLEFT", SELF_X, LABEL_Y)
        stage.labels[2]:SetText(L("Zahlen über Gegnern", "Numbers over enemies"))
        stage.labels[2]:SetPoint("BOTTOM", canvas, "BOTTOMLEFT", ENEMY_X, LABEL_Y)
        local function paint()
            for i = 1, #stage.labels do
                stage.labels[i]:SetTextColor(D.color("muted"))
            end
        end
        paint()
        D.register(stage.frame, paint)
        reset(stage)
        stage.frame:SetScript("OnUpdate", function(frame, elapsed)
            local ok, err = pcall(step, stage, elapsed)
            if not ok then
                frame:SetScript("OnUpdate", nil)
                C.LogFailure("config.preview:damagetext", err)
                geterrorhandler()(err)
            end
        end)
    end,
    update = function(stage)
        stage.cfg = DT.Cfg()
        stage:Fit(W, H)
    end,
    release = function(stage)
        reset(stage)
    end,
}

Schema.Preview("damagetext", spec)
