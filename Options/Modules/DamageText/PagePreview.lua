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
-- Below the animation level "Standard" nothing moves: the strip is a still picture, each number at a point of its path (the
-- direction, the arc and the fall stay readable), at its own size, without the crit pop, without a loop.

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
    local size = crit and DT.CritSize(cfg) or cfg.selfSize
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
    node.peak = floor(DT.CritSize(cfg) * cfg.critPop + 0.5)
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

local function moveSelf(stage, node, still)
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
    if node.crit and not still then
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
    fs:SetAlpha((still or left >= SELF_FADE) and 1 or left / SELF_FADE)
end

local function moveWorld(stage, node, still)
    local t = node.t
    if t >= node.life then
        stop(node)
        return
    end
    local x = ENEMY_X + node.vx * t
    local y = ENEMY_Y + JUMP * t - 0.5 * node.g * t * t
    local pop = still and 0 or node.crit and 0.6 or 0.25
    local height = node.size * (1 + pop * max(0, 1 - t / WORLD_POP_TIME))
    local fs = node.fs
    fs:SetTextHeight(max(1, floor(height)))
    fs:ClearAllPoints()
    fs:SetPoint("CENTER", stage.canvas, "BOTTOMLEFT", x, y)
    local fade = node.life * 0.3
    local left = node.life - t
    fs:SetAlpha((still or left >= fade) and 1 or left / fade)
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

-- The still picture: where on its path each number stands (share of its life).
local SELF_STILL = { 0.08, 0.36, 0.64, 0.92 }
local WORLD_STILL = { 0.1, 0.32, 0.54, 0.76 }
local WORLD_STILL_GAP = 12

local function drawStill(stage)
    reset(stage)
    stage.selfIndex, stage.worldIndex, stage.driftIndex, stage.selfDir = 0, 0, 0, 1
    local cfg = stage.cfg
    if cfg == nil then
        return
    end
    if cfg.selfShow then
        for i = 1, #SELF_STILL do
            spawnSelf(stage, cfg)
            local node = stage.selfPool[i]
            if node and node.live then
                node.t = SELF_LIFE * SELF_STILL[i]
                moveSelf(stage, node, true)
            end
        end
    end
    if cfg.showDamage then
        -- the samples with a crit among them (indexes 1 to 4) side by side over the enemy, each at the height of its point of the
        -- jump and the fall, so that none covers another
        local total, n = 0, 0
        for i = 1, #WORLD_STILL do
            spawnWorld(stage, cfg)
            local node = stage.worldPool[i]
            if node and node.live then
                node.t = node.life * WORLD_STILL[i]
                moveWorld(stage, node, true)
                local w = node.fs:GetStringWidth()
                node.width = (type(w) == "number" and w > 0) and w or node.size * 0.6 * #(node.fs:GetText() or "")
                total, n = total + node.width, n + 1
            end
        end
        local x = ENEMY_X - (total + WORLD_STILL_GAP * (n - 1)) / 2
        for i = 1, n do
            local node = stage.worldPool[i]
            local t = node.t
            local y = ENEMY_Y + JUMP * t - 0.5 * node.g * t * t
            y = max(node.size / 2 + LABEL_Y + 12, math.min(H - node.size / 2 - 4, y))
            node.fs:ClearAllPoints()
            node.fs:SetPoint("CENTER", stage.canvas, "BOTTOMLEFT", x + node.width / 2, y)
            x = x + node.width + WORLD_STILL_GAP
        end
    end
end

local stills = setmetatable({}, { __mode = "k" }) -- every built stage, for a change of the animation level

-- The loop while things move, the still picture (no loop) below level 2.
local function applyMotion(stage)
    if ns.CombatText.Static() then
        stage.frame:SetScript("OnUpdate", nil)
        stage.still = true
        drawStill(stage)
    else
        if stage.still then
            stage.still = false
            reset(stage)
        end
        stage.frame:SetScript("OnUpdate", stage.loop)
    end
end

ns.E.On("ZUI_PERF_CHANGED", function()
    for stage in pairs(stills) do
        if stage.cfg ~= nil then
            applyMotion(stage)
        end
    end
end, "config.preview.damagetext")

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
        stage.loop = function(frame, elapsed)
            local ok, err = pcall(step, stage, elapsed)
            if not ok then
                frame:SetScript("OnUpdate", nil)
                stage.loop = nil
                C.LogFailure("config.preview:damagetext", err)
                geterrorhandler()(err)
            end
        end
        stage.frame:SetScript("OnUpdate", stage.loop)
        stills[stage] = true
    end,
    update = function(stage)
        stage.cfg = DT.Cfg()
        stage:Fit(W, H)
        applyMotion(stage)
    end,
    release = function(stage)
        reset(stage)
    end,
}

Schema.Preview("damagetext", spec)

-- Text band -----------------------------------------------------------------------------------------------------------------------
-- The band of the crit, heal crit and kill texts and of the kill streak: the same fonts, colours, gradient, motion curves
-- (ns.CombatText) and sizes as in the game, drawn as plain font strings inside the band; the game's text frames and their pool are
-- not touched. At the nameplate place a simple enemy plate stands in the band and the texts hang over it. Every new text reads
-- the settings at that moment; the loop is the OnUpdate of the stage and runs only while the stage is shown.

local TB = {}
DT.TextBand = TB

local BW, BH = 600, 132
local TEXT_POOL = 8
local PLATE_W, PLATE_H, PLATE_X, PLATE_Y = 130, 12, 190, 14
local PLATE_LIFT = 45 -- the engine hangs a text this far over the top of the plate
local FIXED_X, FIXED_Y = BW / 2, BH / 2
local SIDE_X = 440 -- where the heal crit sits when the plate stands left (it is always at the fixed place)
local FIT_FIXED, MAX_HEIGHT = 0.6, 90
local DIM_OFF = 0.35

local function num(value, lo, hi, default)
    if type(value) ~= "number" or value ~= value then
        return default
    end
    return max(lo, math.min(hi, value))
end

local function rgb(value, default)
    if type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number" and type(value[3]) == "number" then
        return value
    end
    return default
end

local function newPlate(canvas)
    local plate = CreateFrame("Frame", nil, canvas)
    plate:SetSize(PLATE_W, PLATE_H)
    plate:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", PLATE_X - PLATE_W / 2, PLATE_Y)
    local bar = D.bar(plate, { kind = "health" })
    bar:SetAllPoints(plate)
    D.barColor(bar, D.tint(D.color("danger")))
    D.setBar(bar, 70, 100)
    local name = D.text(plate, "strong", "small", "theme")
    name:SetPoint("BOTTOM", plate, "TOP", 0, 3)
    name:SetText("Gorvath")
    name:SetTextColor(D.color("text"))
    plate:Hide()
    return plate
end

-- The example data of the plate under the texts: the plain enemy (name, level, health) without auras, crowd control, damage over
-- time and the data of the other kinds, so the crit and kill texts over the plate stand free (the preview only; in the game the
-- texts keep their place).
local function quietSample(sample)
    local out = {}
    for k, v in pairs(sample) do
        out[k] = v
    end
    out.debuffs, out.buffs, out.control, out.dots, out.quest = {}, {}, nil, nil, false
    return out
end

-- The example plate of the nameplate designer (an enemy with the current design); false when the module code or its settings are
-- missing, then the simple plate stands in. Returns the height of the bar in canvas units.
local function realPlate(stage)
    local NP = ns.NP
    if not (NP and NP.NewPreviewPlate and NP.Style and NP.PreviewSample and NP.FillPreview and NP.BaseSize and NP.M and NP.M.db) then
        return false
    end
    if stage.realFailed then
        return false
    end
    local ok, height = pcall(function()
        local P = stage.realPlate
        if not P then
            P = NP.NewPreviewPlate(stage.canvas)
            stage.realPlate = P
        end
        P.previewDesign = nil
        NP.Style(P)
        NP.FillPreview(P, quietSample(NP.PreviewSample(nil, true)))
        -- nothing above the plate but its name: the text rises into free room (the raid marker sits there in most designs)
        if P.raidIcon then
            P.raidIcon:Hide()
        end
        local w, h = NP.BaseSize(P)
        local s = P.pscale or 1
        P:ClearAllPoints()
        P:SetPoint("CENTER", stage.canvas, "BOTTOMLEFT", PLATE_X / s, (PLATE_Y + h * s / 2) / s)
        P:Show()
        return h * s
    end)
    if not ok then
        stage.realFailed = true
        C.LogFailure("config.preview:" .. stage.pageId, height)
        if stage.realPlate then
            stage.realPlate:Hide()
        end
        return false
    end
    return height
end

local function stopText(node)
    node.live = false
    node.staticOffset = nil
    node.fs:Hide()
end

-- Below level 2 the texts stand still (CT.Animation): each gets a fixed place beside the others of its place, once.
local function settleText(node)
    if node.staticOffset == nil then
        local stage = node.stage
        node.staticOffset = ns.CombatText.StackOffset(node.staticHeight, node.spacingStep, stage.texts, TEXT_POOL, node.stackKey)
    end
    return node.staticOffset
end

-- Ends every text and starts the clock anew.
function TB.Reset(stage)
    for i = 1, TEXT_POOL do
        stopText(stage.texts[i])
    end
    stage.clock, stage.step = 0.15, 0
end

-- Starts a text. o: text, font, color, color2, gradient, size (final scale), anim, duration, alpha, spacing, maxEffects, plate
-- (true: over the plate, false: at the fixed place), side (fixed place beside the plate). Returns true when it started.
function TB.Spawn(stage, o)
    local live, taken = 0, {}
    for i = 1, TEXT_POOL do
        local node = stage.texts[i]
        if node.live then
            live = live + 1
            if node.plate == (o.plate == true) then
                taken[node.slot] = true
            end
        end
    end
    if live >= num(o.maxEffects, 1, 6, 3) then
        return false
    end
    local node
    for i = 1, TEXT_POOL do
        if not stage.texts[i].live then
            node = stage.texts[i]
            break
        end
    end
    if not node then
        return false
    end
    local slot = 0
    while taken[slot] do
        slot = slot + 1
    end
    local CT = ns.CombatText
    local path, base, flags = CT.FontStyle(o.font)
    local fs = node.fs
    setFont(fs, path, base, plainFlags(flags))
    local c1, c2 = rgb(o.color, { 1, 1, 1 }), rgb(o.color2, { 1, 1, 1 })
    if o.gradient == true then
        fs:SetTextColor(1, 1, 1, 1)
        fs:SetText(CT.GradientText(o.text, c1, c2))
    else
        fs:SetTextColor(c1[1], c1[2], c1[3], 1)
        fs:SetText(o.text)
    end
    node.live, node.t, node.slot, node.plate, node.side = true, 0, slot, o.plate == true, o.side == true
    node.base, node.size = base, o.size
    node.fit = node.plate and 1 or FIT_FIXED
    node.anim, node.duration = o.anim, num(o.duration, 0.4, 3, 0.85)
    node.alpha = num(o.alpha, 0.2, 1, 1)
    node.spacingStep = num(o.spacing, 0, 120, 0) * o.size * node.fit
    node.offset = slot * node.spacingStep
    node.stackKey = node.plate and "plate" or node.side and "side" or "fixed"
    node.staticHeight = math.min(MAX_HEIGHT, base * o.size * node.fit)
    if CT.Static() then
        settleText(node)
    end
    fs:Show()
    return true
end

local function moveText(node)
    local CT = ns.CombatText
    local level = CT.Level()
    local scale, alpha, dx, dy, done = CT.Animation(node.anim, node.t, node.duration, DT.Texts.INTENSITY, level)
    if done then
        stopText(node)
        return
    end
    local fs = node.fs
    fs:SetTextHeight(max(1, math.min(MAX_HEIGHT, floor(node.base * node.size * node.fit * scale))))
    local offset = CT.Static(level) and settleText(node) or node.offset
    local x, y
    if node.plate then
        x, y = PLATE_X + dx, node.stage.plateTop + PLATE_LIFT + dy + offset
    else
        x, y = (node.side and SIDE_X or FIXED_X) + dx, FIXED_Y + dy + offset
    end
    fs:ClearAllPoints()
    fs:SetPoint("CENTER", node.canvas, "BOTTOMLEFT", x, math.min(y, BH))
    fs:SetAlpha(max(0, math.min(1, alpha)) * node.alpha)
end

-- tick(stage) runs when the clock of the band has run out and returns the seconds until the next call.
function TB.Build(stage, tick)
    local canvas = stage.canvas
    stage.texts = {}
    for i = 1, TEXT_POOL do
        local fs = canvas:CreateFontString(nil, "OVERLAY")
        fs:SetShadowOffset(2, -2)
        fs:Hide()
        stage.texts[i] = { fs = fs, canvas = canvas, stage = stage, live = false }
    end
    stage.plate = newPlate(canvas)
    stage.plateTop = PLATE_Y + PLATE_H
    stage.hint = D.text(canvas, "body", "small")
    stage.hint:SetPoint("CENTER", canvas, "CENTER", 0, 0)
    stage.hint:Hide()
    local function paint()
        stage.hint:SetTextColor(D.color("muted"))
    end
    paint()
    D.register(stage.frame, paint)
    TB.Reset(stage)
    stage.frame:SetScript("OnUpdate", function(frame, elapsed)
        local ok, err = pcall(function()
            elapsed = elapsed > MAX_STEP and MAX_STEP or elapsed
            stage.clock = stage.clock - elapsed
            if stage.clock <= 0 then
                stage.clock = stage.clock + (tick(stage) or 1)
            end
            for i = 1, TEXT_POOL do
                local node = stage.texts[i]
                if node.live then
                    node.t = node.t + elapsed
                    moveText(node)
                end
            end
        end)
        if not ok then
            frame:SetScript("OnUpdate", nil)
            C.LogFailure("config.preview:" .. stage.pageId, err)
            geterrorhandler()(err)
        end
    end)
end

-- Per update: place of the plate, dimming, hint text (nil shows none).
function TB.Update(stage, o)
    stage:Fit(BW, BH)
    if stage.platePlace ~= o.plate then
        stage.platePlace = o.plate
        TB.Reset(stage)
    end
    local height = o.plate == true and realPlate(stage)
    if height then
        stage.plate:Hide()
        stage.plateTop = PLATE_Y + height
    else
        if stage.realPlate then
            stage.realPlate:Hide()
        end
        stage.plate:SetShown(o.plate == true)
        stage.plateTop = PLATE_Y + PLATE_H
    end
    stage.canvas:SetAlpha(o.dim and DIM_OFF or 1)
    stage.hint:SetText(o.hint or "")
    stage.hint:SetShown(o.hint ~= nil)
end

-- Crit, heal crit and kill ---------------------------------------------------------------------------------------------------

local KINDS = { "crit", "heal", "kill" }
local TEXT_EVERY = 1.1

local function line(stage, kind, set)
    local Texts = DT.Texts
    local list = Texts.Split(set.text)
    if #list == 0 then
        list = Texts.Split(DT.defaults.texts[kind].text)
    end
    if #list == 0 then
        return nil
    end
    stage.lines[kind] = (stage.lines[kind] or 0) % #list + 1
    return list[stage.lines[kind]]
end

local function textsTick(stage)
    local texts = stage.cfgTexts
    if type(texts) ~= "table" then
        return TEXT_EVERY
    end
    for _ = 1, #KINDS do
        stage.step = stage.step % #KINDS + 1
        local kind = KINDS[stage.step]
        local set = texts[kind]
        if type(set) == "table" and set.show == true then
            local text = line(stage, kind, set)
            if text then
                -- a heal crit always sits at the fixed place, also when the others hang on the plate
                local plate = texts.place == "nameplate" and kind ~= "heal"
                local size = num(set.size, 0.5, 3, 1)
                if plate then
                    size = size * DT.Texts.PLATE_FACTOR * num(texts.plateSize, 0.6, 4.2, 1)
                end
                TB.Spawn(stage, {
                    text = text, font = set.font, color = set.color, color2 = set.color2, gradient = set.gradient == true,
                    size = size, anim = set.anim, duration = set.duration, alpha = 1,
                    spacing = num(texts.spacing, 0, 120, 60), maxEffects = num(texts.maxEffects, 1, 6, 3),
                    plate = plate, side = texts.place == "nameplate" and not plate,
                })
                break
            end
        end
    end
    return TEXT_EVERY
end

Schema.Preview("damagetext.texts", {
    height = 140,
    build = function(stage)
        stage.lines = {}
        TB.Build(stage, textsTick)
    end,
    update = function(stage)
        local cfg = DT.Cfg()
        local texts = cfg and cfg.texts
        stage.cfgTexts = type(texts) == "table" and texts or nil
        texts = stage.cfgTexts or {}
        local any = false
        for _, kind in ipairs(KINDS) do
            any = any or (type(texts[kind]) == "table" and texts[kind].show == true)
        end
        TB.Update(stage, {
            plate = texts.place == "nameplate", dim = texts.enabled ~= true,
            hint = not any and L("Keine Art eingeschaltet", "No type switched on") or nil,
        })
    end,
    release = function(stage)
        TB.Reset(stage)
    end,
})

-- Kill streak ----------------------------------------------------------------------------------------------------------------

-- The band of the kill streak page (Modules/KillStreak/Page.lua): step 1 to n one after the other, without sound.
local STEP_PAUSE = 0.9

function TB.StreakSpec()
    local KS = ns.KS
    return {
        height = 120,
        build = function(stage)
            TB.Build(stage, function(s)
                local cfg = s.cfgStreak
                if type(cfg) ~= "table" or cfg.text ~= true then
                    return 1
                end
                s.step = s.step + 1
                if s.step > #KS.Steps(cfg.steps) then
                    s.step = 0
                    return STEP_PAUSE
                end
                local list = DT.Texts.Split(cfg.texts)
                if #list == 0 then
                    list = DT.Texts.Split(KS.defaults.texts)
                end
                local text = KS.TextFor(list, s.step)
                local duration = num(cfg.duration, 0.4, 3, 1.6)
                if text then
                    TB.Spawn(s, {
                        text = text, font = cfg.font, color = cfg.color, color2 = cfg.color2, gradient = cfg.gradient == true,
                        size = num(cfg.size, 0.5, 3, 1) * (cfg.escalate == true and KS.SizeFactor(s.step) or 1),
                        anim = cfg.anim, duration = duration, alpha = 1, spacing = 0, maxEffects = 6, plate = false,
                    })
                end
                return duration + 0.3
            end)
        end,
        update = function(stage)
            local cfg = KS.Cfg()
            stage.cfgStreak = type(cfg) == "table" and cfg or KS.defaults
            local on = stage.cfgStreak.text == true
            TB.Update(stage, { plate = false, dim = not on, hint = not on and L("Text ausgeschaltet", "Text switched off") or nil })
        end,
        release = function(stage)
            TB.Reset(stage)
        end,
    }
end
