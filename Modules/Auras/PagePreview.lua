local ADDON, ns = ...

local L, Schema, DB, Auras = ns.L, ns.Schema, ns.DB, ns.Auras

-- The preview strip of the aura pages: a row (or grid) of real aura icons (Auras.NewIcon, Auras.FillPreview) filled with example
-- auras, in the size, number, spacing and direction of the settings, as many as fit in the strip. It reads no game data.

local ICONS = "Interface\Icons\\"
local SINGLE_ROW = { target = true, targetBuffs = true, focus = true }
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

local function spec(name)
    local function cfgOf()
        local db = DB.profile and DB.profile.modules and DB.profile.modules.auras
        return db and db[name], db
    end
    local list = DEBUFF_PAGES[name] and DEBUFFS or BUFFS
    return {
        height = 76,
        build = function(stage)
            stage.icons = {}
        end,
        update = function(stage)
            local cfg, db = cfgOf()
            local icons = stage.icons
            if not cfg then
                for i = 1, #icons do
                    icons[i]:Hide()
                end
                return
            end
            local size, sp = cfg.size, cfg.spacing
            local single = SINGLE_ROW[name]
            local ownFirst = single and cfg.ownFirst and type(cfg.ownSize) == "number"
            local fit = stage.width - 2 * MARGIN
            local cols = max(1, floor((fit + sp) / (size + sp)))
            local want = limit(name, cfg)
            local count, perRow
            if single then
                perRow, count = want, want
            else
                perRow = max(1, min(cfg.perRow or want, cols, want))
                local rows = max(1, min(floor((stage.height - 2 * MARGIN + sp) / (size + sp)), ceil(want / perRow)))
                count = min(want, perRow * rows)
            end
            local s = copy(cfg)
            s.expiry = db.expiry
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
            local canvas = stage:Fit(w + 2 * MARGIN, h + 2 * MARGIN)
            for i = 1, count do
                local p = places[i]
                local icon = icons[i]
                if not icon then
                    icon = Auras.NewIcon(canvas, p.size)
                    icons[i] = icon
                end
                Auras.StyleIcon(icon, s, p.size)
                icon:ClearAllPoints()
                icon:SetPoint("TOPLEFT", canvas, "TOPLEFT", MARGIN + p.x, -(MARGIN + p.y))
                Auras.FillPreview(icon, p.item, s)
            end
            for i = count + 1, #icons do
                icons[i]:Hide()
            end
        end,
        parts = function(stage)
            local first = stage.icons[1]
            return { { frame = first, path = "modules.auras." .. name .. ".size" } }
        end,
    }
end

for _, name in ipairs(PAGES) do
    if Schema.GetPage("auras." .. name) then
        Schema.Preview("auras." .. name, spec(name))
    end
end
