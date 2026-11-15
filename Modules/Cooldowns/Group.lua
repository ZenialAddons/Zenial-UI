local ADDON, ns = ...

local C, D, L, CD = ns.C, ns.D, ns.L, ns.CD

local floor, ceil = math.floor, math.ceil

-- The cooldown groups: one holder (layout item "cooldowns<n>") with a row or column of icons. The holder reports the
-- size of the whole set of known spells, so the editor overlay matches; icons that a display mode hides leave no gap
-- (the visible ones move up), the holder keeps its size. Spells the character does not know take no place.

local groups = {}
CD.groups = groups

local MIN_SAMPLES = 4

-- Centres of the HUD, left and right of the class bar area, below the screen middle; the procs sit between them.
local PLACE = {
    { point = "CENTER", anchor = "hud", x = -260, y = -150 },
    { point = "CENTER", anchor = "hud", x = -260, y = -196 },
    { point = "CENTER", anchor = "hud", x = 260, y = -150 },
    { point = "CENTER", anchor = "hud", x = 260, y = -196 },
}

-- Size of the holder for `total` icons (at least one cell, so an empty group stays selectable in the editor).
function CD.Dimensions(cfg, total)
    local size, spacing, per = cfg.size, cfg.spacing, cfg.perRow
    if total < 1 then
        total = 1
    end
    local along = total < per and total or per
    local across = ceil(total / per)
    local horizontal = cfg.growth == "RIGHT" or cfg.growth == "LEFT"
    local cols, rows = horizontal and along or across, horizontal and across or along
    return cols * size + (cols - 1) * spacing, rows * size + (rows - 1) * spacing
end

local function spec(g, w, h)
    return { title = CD.Title(g.n), group = "cooldowns", size = { w, h }, default = PLACE[g.n],
        resizable = false, protected = false }
end

-- Registers the item again whenever its size or title changed (the layout moves the holder, never the module).
local function report(g, cfg)
    local w, h = CD.Dimensions(cfg, g.shown)
    local title = CD.Title(g.n)
    if w ~= g.w or h ~= g.h or title ~= g.title then
        g.w, g.h, g.title = w, h, title
        g.holder = ns.Layout.Register(g.id, spec(g, w, h))
    end
end

local function create(n)
    local g = { n = n, id = "cooldowns" .. n, icons = {}, count = 0, shown = 0, w = 0, h = 0, preview = false }
    local cfg = CD.Cfg(n)
    local w, h = CD.Dimensions(cfg, 0)
    g.w, g.h, g.title = w, h, CD.Title(n)
    g.holder = ns.Layout.Register(g.id, spec(g, w, h))
    local content = CreateFrame("Frame", nil, g.holder)
    content:SetAllPoints(g.holder)
    g.content = content
    groups[n] = g
    return g
end

-- Placing ---------------------------------------------------------------------------------------------------------------

-- Visible icons in order, packed from the start corner; the others are hidden.
local function place(g, cfg)
    local content, icons = g.content, g.icons
    local step, per, growth = cfg.size + cfg.spacing, cfg.perRow, cfg.growth
    local j = 0
    for i = 1, g.shown do
        local icon = icons[i]
        if icon.zuiVis then
            local along, across = j % per, floor(j / per)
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
            icon:SetPoint(point, content, point, x, y)
            icon:Show()
            j = j + 1
        else
            icon:Hide()
        end
    end
end

-- Alpha only: out of combat the group can fade out (never while it is being placed in the editor).
function CD.ApplyAlpha(g)
    local cfg = CD.Cfg(g.n)
    local alpha = 1
    if cfg and cfg.hideOutOfCombat == true and not g.preview and not C.fighting() then
        alpha = 0
    end
    if g.alpha ~= alpha then
        g.alpha = alpha
        g.content:SetAlpha(alpha)
    end
end

-- Update ----------------------------------------------------------------------------------------------------------------

-- One pass over the icons of a group: plain loop, no allocation.
function CD.UpdateGroup(g)
    local cfg = CD.Cfg(g.n)
    if not cfg or not g.on then
        return
    end
    local icons, mode, preview, changed = g.icons, cfg.mode, g.preview, false
    for i = 1, g.count do
        local icon = icons[i]
        local active = CD.UpdateIcon(icon, cfg)
        local vis = preview or CD.ShowsIn(mode, active)
        if icon.zuiVis ~= vis then
            icon.zuiVis = vis
            changed = true
        end
    end
    if changed then
        place(g, cfg)
    end
end

-- Rebuild ---------------------------------------------------------------------------------------------------------------

-- Assigns icons to the known spells of the stored list, styles them and places them. Called when the list, the
-- spell book, the options or the preview change.
function CD.RebuildGroup(g)
    local cfg = CD.Cfg(g.n)
    if not cfg then
        return
    end
    local list = CD.List(g.n) or {}
    local icons, count = g.icons, 0
    for i = 1, #list do
        local id = list[i]
        if CD.Known(id) then
            count = count + 1
            local icon = icons[count]
            if not icon then
                icon = CD.NewIcon(g.content, cfg.size)
                icons[count] = icon
            end
            CD.BindIcon(icon, id)
            icon.zuiVis = nil
        end
    end
    g.count = count
    local shown = count
    if g.preview and shown < MIN_SAMPLES then
        shown = MIN_SAMPLES
        for i = count + 1, shown do
            local icon = icons[i]
            if not icon then
                icon = CD.NewIcon(g.content, cfg.size)
                icons[i] = icon
            end
            CD.BindIcon(icon, nil)
            CD.SampleIcon(icon)
            icon.zuiVis = true
        end
    end
    g.shown = shown
    for i = shown + 1, #icons do
        icons[i]:Hide()
        icons[i].zuiVis = false
    end
    for i = 1, shown do
        CD.StyleIcon(icons[i], cfg, cfg.size)
    end
    report(g, cfg)
    CD.UpdateGroup(g)
    place(g, cfg)
    CD.ApplyAlpha(g)
end

-- Switching ---------------------------------------------------------------------------------------------------------------

-- A group that is enabled has frames; a group that never was enabled has none and no layout item.
function CD.StartGroup(n)
    local cfg = CD.Cfg(n)
    if not cfg or cfg.enabled ~= true then
        CD.StopGroup(n)
        return
    end
    local g = groups[n] or create(n)
    g.on = true
    g.content:Show()
    CD.RebuildGroup(g)
end

function CD.StopGroup(n)
    local g = groups[n]
    if g and g.on then
        g.on = false
        g.content:Hide()
    end
end

function CD.StartGroups()
    for n = 1, CD.GROUPS do
        CD.StartGroup(n)
    end
end

function CD.StopGroups()
    for n = 1, CD.GROUPS do
        CD.StopGroup(n)
    end
end

function CD.UpdateGroups()
    for n = 1, CD.GROUPS do
        local g = groups[n]
        if g and g.on then
            CD.UpdateGroup(g)
        end
    end
end

function CD.SetGroupPreview(on)
    for n = 1, CD.GROUPS do
        local g = groups[n]
        if g and g.on and g.preview ~= on then
            g.preview = on
            CD.RebuildGroup(g)
        elseif g then
            g.preview = on
        end
    end
end

-- A settings change below modules.cooldowns.groups.<n>.
function CD.GroupSetting(n, key)
    local g = groups[n]
    if key == "enabled" then
        CD.StartGroup(n)
        return
    end
    if not g or not g.on then
        return
    end
    if key == "hideOutOfCombat" then
        CD.ApplyAlpha(g)
    else
        CD.RebuildGroup(g)
    end
end

-- The theme changed: D.icon restyles itself; only the glow colour of a running glow is not covered.
function CD.RestyleGroups()
    for n = 1, CD.GROUPS do
        local g = groups[n]
        if g and g.on then
            CD.RebuildGroup(g)
        end
    end
end
