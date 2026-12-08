local ADDON, ns = ...

local L, Schema, DB, Auras = ns.L, ns.Schema, ns.DB, ns.Auras

-- The preview strip of the aura pages: a row (or grid) of real aura icons (Auras.NewIcon, Auras.FillPreview) filled with example
-- auras, in the size, number, spacing and direction of the settings, as many as fit in the strip. It reads no game data.
-- The two pages of the target show the whole picture seen from its frame: a sketch of the frame, both rows on the side each
-- has (above or below), and the running cast bar of the target directly under the frame; the rows below start under the bar
-- and may have several lines (they grow away from the frame).

local ICONS = "Interface\\Icons\\"
local SINGLE_ROW = { target = true, targetBuffs = true, focus = true }
local WRAPPED = { target = true, targetBuffs = true } -- these two wrap into more lines inside the width of the frame
local PAGES = { "buffs", "debuffs", "target", "targetBuffs", "focus", "boss" }
local DEBUFF_PAGES = { debuffs = true, target = true, focus = true, boss = true }
local MARGIN = 4

local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil

local function item(icon, duration, count, dispel, harmful, own)
    return { icon = ICONS .. icon, duration = duration, count = count, dispel = dispel, harmful = harmful, own = own }
end

local BUFFS = {
    item("Spell_Holy_WordFortitude", 1800, 1, nil, false, false), item("Spell_Holy_Renew", 15, 1, nil, false, true),
    item("Spell_Nature_Rejuvenation", 12, 1, nil, false, true), item("Spell_Holy_PowerWordShield", 20, 3, nil, false, false),
    item("Spell_Magic_MageArmor", 3600, 1, nil, false, false), item("Ability_Druid_Enrage", 45, 2, nil, false, false),
}
local DEBUFFS = {
    item("Spell_Shadow_CurseOfSargeras", 15, 1, nil, true, true), item("Spell_Shadow_ShadowWordPain", 12, 1, "Magic", true, true),
    item("Spell_Shadow_CurseOfTounges", 18, 1, "Curse", true, false), item("Spell_Nature_CorrosiveBreath", 20, 1, "Poison", true, false),
    item("Spell_Shadow_CallofBone", 30, 2, "Disease", true, false), item("Ability_Rogue_Rupture", 9, 2, nil, true, false),
}

local function copy(source)
    local out = {}
    for k, v in pairs(source) do
        out[k] = v
    end
    return out
end

local function dirs(growth)
    local h, v = string.match(tostring(growth), "^(%a+)_(%a+)$")
    return h == "LEFT" and "LEFT" or "RIGHT", v == "UP" and "UP" or "DOWN"
end

-- The number of icons the display shows: the maximum, for a one-row display at most what the row holds.
local function limit(name, cfg)
    local n = cfg.max
    local fits = SINGLE_ROW[name] and Auras.RowLimit and Auras.RowLimit(name)
    if type(fits) == "number" then
        n = min(n, fits)
    end
    return max(1, min(40, type(n) == "number" and n or 8))
end

-- The lines of a row of the target (top left origin of its box): icons wrap inside `fit`; the first line is the one next to the
-- frame, so a row above (vertical "UP") has it at the bottom and a row below at the top. places, width, height, count.
local function planLines(cfg, fit, list, side)
    local size, sp = cfg.size, cfg.spacing
    local want = max(1, min(40, type(cfg.max) == "number" and cfg.max or 8))
    local ownFirst = cfg.ownFirst and type(cfg.ownSize) == "number"
    local dh = dirs(cfg.growth)
    local places, lines, x, w = {}, {}, 0, 0
    local line = { h = 0, from = 1 }
    lines[1] = line
    for i = 1, want do
        local it = list[(i - 1) % #list + 1]
        local sz = ownFirst and it.own and cfg.ownSize or size
        if x > 0 and x + sz > fit then
            line = { h = 0, from = i }
            lines[#lines + 1] = line
            x = 0
        end
        places[i] = { x = x, size = sz, item = it, line = #lines }
        line.h = max(line.h, sz)
        x = x + sz + sp
        w = max(w, x - sp)
    end
    w = max(1, w)
    local y, h = 0, 0
    for k = 1, #lines do
        lines[k].y = y
        y = y + lines[k].h + sp
    end
    h = y - sp
    local up = side ~= "below"
    for i = 1, want do
        local p, ln = places[i], lines[places[i].line]
        -- the first line stands at the frame: at the bottom of the box above it, at the top below it
        local offset = up and (h - ln.y - ln.h) or ln.y
        p.y = offset + (up and (ln.h - p.size) or 0)
        if dh == "LEFT" then
            p.x = w - p.x - p.size
        end
    end
    return places, w, h, want
end

-- Sizes and places of the icons of one display (top left origin of its box), at most `fit` wide: places, width, height, count.
local function plan(name, cfg, fit, list, stageHeight, side)
    if WRAPPED[name] then
        return planLines(cfg, fit, list, side)
    end
    local size, sp = cfg.size, cfg.spacing
    local single = SINGLE_ROW[name]
    local ownFirst = single and cfg.ownFirst and type(cfg.ownSize) == "number"
    local cols = max(1, floor((fit + sp) / (size + sp)))
    local want = limit(name, cfg)
    local count, perRow
    if single then
        perRow, count = want, want
    else
        perRow = max(1, min(cfg.perRow or want, cols, want))
        local rows = max(1, min(floor((stageHeight - 2 * MARGIN + sp) / (size + sp)), ceil(want / perRow)))
        count = min(want, perRow * rows)
    end
    -- sizes and places of the icons (top left origin of the canvas)
    local places, w, h = {}, 0, 0
    local dh, dv = dirs(cfg.growth)
    if single then
        local x = 0
        for i = 1, count do
            local it = list[(i - 1) % #list + 1]
            local own = ownFirst and it.own
            local sz = own and cfg.ownSize or size
            if i > 1 and x + sz > fit then
                count = i - 1
                break
            end
            places[i] = { x = x, y = 0, size = sz, item = it }
            x = x + sz + sp
            h = max(h, sz)
        end
        w = max(1, x - sp)
        if dh == "LEFT" then
            for i = 1, count do
                places[i].x = w - places[i].x - places[i].size
            end
        end
        if dv == "UP" then
            for i = 1, count do
                places[i].y = h - places[i].size
            end
        end
    else
        local columns = min(perRow, count)
        local rows = ceil(count / columns)
        w, h = columns * size + (columns - 1) * sp, rows * size + (rows - 1) * sp
        for i = 1, count do
            local col, row = (i - 1) % columns, floor((i - 1) / columns)
            places[i] = { x = dh == "RIGHT" and col * (size + sp) or w - size - col * (size + sp),
                y = dv == "DOWN" and row * (size + sp) or h - size - row * (size + sp), size = size,
                item = list[(i - 1) % #list + 1] }
        end
    end
    return places, w, h, count
end

-- Puts the icons of a plan on `canvas` with their box at (left, top) (top left origin), reusing the icons in `icons`.
local function paint(canvas, icons, places, count, s, left, top)
    for i = 1, count do
        local p = places[i]
        local icon = icons[i]
        if not icon then
            icon = Auras.NewIcon(canvas, p.size)
            icons[i] = icon
        end
        icon:SetParent(canvas)
        Auras.StyleIcon(icon, s, p.size)
        icon:ClearAllPoints()
        icon:SetPoint("TOPLEFT", canvas, "TOPLEFT", left + p.x, -(top + p.y))
        Auras.FillPreview(icon, p.item, s)
    end
    for i = count + 1, #icons do
        icons[i]:Hide()
    end
end

local function cfgOf(name)
    local db = DB.profile and DB.profile.modules and DB.profile.modules.auras
    return db and db[name], db
end

local function spec(name)
    local list = DEBUFF_PAGES[name] and DEBUFFS or BUFFS
    return {
        height = 76,
        build = function(stage)
            stage.icons = {}
        end,
        update = function(stage)
            local cfg, db = cfgOf(name)
            local icons = stage.icons
            if not cfg then
                for i = 1, #icons do
                    icons[i]:Hide()
                end
                return
            end
            local s = copy(cfg)
            s.expiry = db.expiry
            local places, w, h, count = plan(name, cfg, stage.width - 2 * MARGIN, list, stage.height)
            local canvas = stage:Fit(w + 2 * MARGIN, h + 2 * MARGIN)
            paint(canvas, icons, places, count, s, MARGIN, MARGIN)
        end,
        parts = function(stage)
            local first = stage.icons[1]
            return { { frame = first, path = "modules.auras." .. name .. ".size" } }
        end,
    }
end

-- The two pages of the target ---------------------------------------------------------------------------------------------------

local ROWS = { "target", "targetBuffs" } -- the debuffs stand closer to the frame
local FRAME_H, CAST_GAP = 30, 2
local SIDE_LIST = { target = DEBUFFS, targetBuffs = BUFFS }

local function castFake()
    return { name = L("Feuerball", "Fireball"), icon = ICONS .. "Spell_Fire_FlameBolt", duration = 3, progress = 0.55,
        interruptible = true }
end

-- The sketch: the target frame as a plain panel, the rows on the side each stands, the cast bar under everything.
local function targetSpec(page)
    return {
        height = 190,
        build = function(stage)
            local canvas = stage.canvas
            stage.rows = { target = {}, targetBuffs = {} }
            stage.icons = stage.rows[page] -- the icons of the row this page is about
            local panel = canvas:CreateTexture(nil, "BACKGROUND")
            panel:SetColorTexture(ns.D.color("raised"))
            stage.panel = panel
            stage.label = ns.D.text(canvas, "body", "small")
            stage.label:SetTextColor(ns.D.color("muted"))
            stage.label:SetText(L("Zielframe", "Target frame"))
            local cast, cb = ns.Cast, ns.Castbars and ns.Castbars.db and ns.Castbars.db.target
            if cast and cb then
                stage.bar = cast.Create(canvas, cb, { owner = "auras.preview" })
                stage.bar.unit = nil
            end
        end,
        update = function(stage)
            local db = DB.profile and DB.profile.modules and DB.profile.modules.auras
            local canvas = stage.canvas
            if not db then
                return
            end
            local frameW = Auras.RowWidth("target")
            local edge, gap = Auras.EdgeGap(), Auras.RowGap()
            local bar = stage.bar
            local cb = ns.Castbars and ns.Castbars.db and ns.Castbars.db.target
            local showBar = bar ~= nil and cb ~= nil and cb.enabled ~= false
            local barH = showBar and cb.height or 0
            -- a bar in its default place stands directly under the frame, the rows below start under it; otherwise the rows sit
            -- on the frame edge and the bar is drawn after them
            local under = showBar and Auras.CastbarMode() == "default"
            local room = under and CAST_GAP + barH + gap or edge
            -- each row: its plan and the side it stands (the side it really takes when the module knows it)
            local rows, above, below = {}, 0, 0
            for _, name in ipairs(ROWS) do
                local cfg = db[name]
                if cfg and cfg.enabled ~= false then
                    local side = Auras.UsedSide and Auras.UsedSide(name) or Auras.SideOf(cfg)
                    local places, w, h, count = plan(name, cfg, min(frameW, stage.width - 2 * MARGIN), SIDE_LIST[name], stage.height, side)
                    local row = { name = name, cfg = cfg, places = places, w = w, h = h, count = count, side = side }
                    if side == "below" then
                        row.offset = below == 0 and room or below + gap
                        below = row.offset + h
                    else
                        row.offset = above == 0 and edge or above + gap
                        above = row.offset + h
                    end
                    rows[#rows + 1] = row
                else
                    for i = 1, #stage.rows[name] do
                        stage.rows[name][i]:Hide()
                    end
                end
            end
            local belowEnd = max(below, under and CAST_GAP + barH or 0)
            local total = above + FRAME_H + belowEnd + ((showBar and not under) and CAST_GAP + barH or 0)
            canvas = stage:Fit(frameW + 2 * MARGIN, total + 2 * MARGIN)
            local top = MARGIN + above -- the top edge of the frame sketch
            stage.panel:ClearAllPoints()
            stage.panel:SetPoint("TOPLEFT", canvas, "TOPLEFT", MARGIN, -top)
            stage.panel:SetSize(frameW, FRAME_H)
            stage.label:ClearAllPoints()
            stage.label:SetPoint("CENTER", stage.panel, "CENTER", 0, 0)
            for _, row in ipairs(rows) do
                local s = copy(row.cfg)
                s.expiry = db.expiry
                local left = MARGIN + (string.find(row.cfg.growth, "LEFT", 1, true) == 1 and frameW - row.w or 0)
                local y = row.side == "below" and top + FRAME_H + row.offset or top - row.offset - row.h
                paint(canvas, stage.rows[row.name], row.places, row.count, s, left, y)
            end
            if bar then
                bar:SetShown(showBar)
                if showBar then
                    bar:ClearAllPoints()
                    bar:SetPoint("TOPLEFT", canvas, "TOPLEFT", MARGIN, -(top + FRAME_H + (under and 0 or below) + CAST_GAP))
                    ns.Cast.Style(bar, cb)
                    ns.Cast.SetSize(bar, frameW, barH)
                    ns.Cast.SetPreview(bar, castFake())
                end
            end
        end,
        parts = function(stage)
            local first = stage.rows[page][1]
            return { { frame = first, path = "modules.auras." .. page .. ".size" } }
        end,
    }
end

for _, name in ipairs(PAGES) do
    if Schema.GetPage("auras." .. name) then
        Schema.Preview("auras." .. name, (name == "target" or name == "targetBuffs") and targetSpec(name) or spec(name))
    end
end
