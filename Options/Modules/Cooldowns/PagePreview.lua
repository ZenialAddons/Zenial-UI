local ADDON, ns = ...

local D, Schema, CD = ns.D, ns.Schema, ns.CD

-- The preview strip of the cooldown group pages: the icons of the group drawn from its settings, because the real group is
-- one holder with its own icons. The arrangement is that of the group (CD.Dimensions and the placing of the real group:
-- size, spacing, icons per row, growth direction). The textures come from the list the group shows (the spells
-- the character knows); a group without such a spell shows neutral squares. One icon shows a running cooldown (swipe and
-- numbers as the settings ask), the others are ready; the display mode dims the icons it would hide. A group that is
-- switched off is dimmed. The icons are plain frames of the design system.

local MARGIN = 8
local PLACEHOLDERS = 4
local MIN_SCALE = 0.5   -- below this the icons are too small to read: fewer are drawn
local DIM_OFF, DIM_MODE = 0.35, 0.3
local COOLING_AT, COOLING_LENGTH = 1, 30

local floor, max = math.floor, math.max

-- The textures of the group: the known spells of the stored list, nil entries for the placeholders.
local function textures(n)
    local list, out = CD.Effective(n), {}
    for i = 1, #list do
        if CD.Known(list[i]) then
            out[#out + 1] = CD.Texture(list[i])
        end
    end
    if #out == 0 then
        for i = 1, PLACEHOLDERS do
            out[i] = false
        end
    end
    return out
end

local function spec(n)
    return {
        height = 96,
        build = function(stage)
            stage.icons = {}
        end,
        update = function(stage)
            local cfg = CD.Cfg(n)
            for i = 1, #stage.icons do
                stage.icons[i]:Hide()
            end
            if not cfg then
                stage.canvas:Hide()
                return
            end
            stage.canvas:Show()
            local tex = textures(n)
            -- as many as fit the strip at a readable size
            local total = #tex
            local room = stage.width - 2 * MARGIN
            local roomH = stage.height - 2 * MARGIN
            while total > 1 do
                local w, h = CD.Dimensions(cfg, total)
                if math.min(room / w, roomH / h) >= MIN_SCALE then
                    break
                end
                total = total - 1
            end
            local w, h = CD.Dimensions(cfg, total)
            local canvas = stage:Fit(w + 2 * MARGIN, h + 2 * MARGIN)
            local step, per, growth = cfg.size + cfg.spacing, max(1, cfg.perRow), cfg.growth
            for i = 1, total do
                local icon = stage.icons[i]
                if not icon then
                    icon = D.icon(canvas, cfg.size)
                    stage.icons[i] = icon
                end
                icon:SetSize2(cfg.size)
                local along, across = (i - 1) % per, floor((i - 1) / per)
                local point, x, y
                if growth == "RIGHT" then
                    point, x, y = "TOPLEFT", along * step, -across * step
                elseif growth == "LEFT" then
                    point, x, y = "TOPRIGHT", -along * step, -across * step
                elseif growth == "DOWN" then
                    point, x, y = "TOPLEFT", across * step, -along * step
                else
                    point, x, y = "BOTTOMLEFT", across * step, along * step
                end
                icon:ClearAllPoints()
                icon:SetPoint(point, canvas, point, (point:find("RIGHT") and -MARGIN or MARGIN) + x,
                    (point:find("BOTTOM") and MARGIN or -MARGIN) + y)
                if tex[i] then
                    icon.tex:SetTexture(tex[i])
                else
                    icon.tex:SetColorTexture(D.color("raised"))
                end
                local cooling = i == COOLING_AT
                local cd = icon.cd
                if cd.SetDrawSwipe then
                    cd:SetDrawSwipe(cfg.showSwipe == true)
                end
                if cd.SetHideCountdownNumbers then
                    cd:SetHideCountdownNumbers(cfg.showCountdown ~= true)
                end
                if cooling then
                    cd:SetCooldown(GetTime() - 10, COOLING_LENGTH)
                else
                    cd:Clear()
                end
                icon.tex:SetDesaturated(cooling and cfg.desaturate == true)
                -- the display mode: the icons it would hide stand dimmed
                local hidden = (cfg.mode == "cooling" and not cooling) or (cfg.mode == "ready" and cooling)
                icon:SetAlpha(hidden and DIM_MODE or 1)
                icon:Show()
            end
            canvas:SetAlpha(cfg.enabled == true and 1 or DIM_OFF)
        end,
    }
end

for n = 1, CD.GROUPS do
    if Schema.GetPage("cooldowns.group" .. n) then
        Schema.Preview("cooldowns.group" .. n, spec(n))
    end
end

-- The strip of the tracked elements: the effects of the element (its list, else neutral squares) as samples, in the
-- arrangement the element has (size or width and height, spacing, icons per row, growth direction). An element that is
-- switched off is dimmed.
local function trackedSpec(kind)
    local icons = kind == "buffs"
    return {
        height = icons and 96 or 120,
        build = function(stage)
            stage.items = {}
        end,
        update = function(stage)
            local cfg = CD.TrackedCfg(kind)
            local TE = CD.TrackedEl
            for i = 1, #stage.items do
                stage.items[i]:Hide()
            end
            if not cfg or not TE then
                stage.canvas:Hide()
                return
            end
            stage.canvas:Show()
            local entries = TE.Resolve(kind)
            local total = math.max(#entries, PLACEHOLDERS)
            local room, roomH = stage.width - 2 * MARGIN, stage.height - 2 * MARGIN
            while total > 1 do
                local w, h = TE.Dims(cfg, icons, total)
                if math.min(room / w, roomH / h) >= MIN_SCALE then
                    break
                end
                total = total - 1
            end
            local w, h = TE.Dims(cfg, icons, total)
            local canvas = stage:Fit(w + 2 * MARGIN, h + 2 * MARGIN)
            for i = 1, total do
                local item = stage.items[i]
                if not item then
                    item = TE.NewSymbol(canvas, icons, cfg)
                    stage.items[i] = item
                end
                local point, x, y = TE.Cell(cfg, icons, i - 1)
                item:ClearAllPoints()
                item:SetPoint(point, canvas, point, (point:find("RIGHT") and -MARGIN or MARGIN) + x,
                    (point:find("BOTTOM") and MARGIN or -MARGIN) + y)
                TE.StyleSymbol(item, icons, cfg, entries[i], true)
            end
            canvas:SetAlpha(cfg.enabled == true and 1 or DIM_OFF)
        end,
    }
end

for _, kind in ipairs(CD.TRACKED) do
    local pageId = kind == "buffs" and "cooldowns.trackedbuffs" or "cooldowns.trackedbars"
    if Schema.GetPage(pageId) then
        Schema.Preview(pageId, trackedSpec(kind))
    end
end
