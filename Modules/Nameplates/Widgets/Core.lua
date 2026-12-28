local ADDON, ns = ...

local C, D, Pixel, NP = ns.C, ns.D, ns.Pixel, ns.NP

local L = ns.L
local px = Pixel.px
local Widgets = NP.Widgets

-- The widget kinds of the parts every nameplate has: they put the existing elements of the plate (NP.NewPlate) on the places the
-- layout plan gives them. Acquire switches an element on and gives it its look (creating the cast bar, the aura display and the
-- forecast lazily, behind the same guard keys as before), Measure tells the layout what only the element knows, Apply places it
-- (through NP.Layout.Anchor wherever that gives the old SetPoint arguments, else with the renderer of the element) and writes
-- the plate fields other files read, Release switches it off the way the old style did when its setting was off, so a pooled
-- plate that is reused shows nothing of its old design. The calls come from NP.Style (Frame.lua), once per style change.
-- Two ways to place the name: the design of a name-only plate (Legacy.lua) sets `legacy` on it and keeps the old name row renderer
-- (NP.PlaceName); every other design gets the generic way: the element stands at its rect (NP.Layout.Anchor), has its size and takes
-- its look from its own options.

-- The element of a plate and the anchor of a rect: the same SetPoint arguments the old code issued.
local function put(P, region, inst, rect, env)
    local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
    region:ClearAllPoints()
    region:SetPoint(point, P, relPoint, x, y)
end

-- A part that is switched off still has a rect (the layout arranges every instance): NP.Style hands it to Park, so a hidden
-- part keeps the size and the place its placement gives it, the way the plate was always measured by what hangs on it.

local function plateWidth(P)
    return (NP.BaseSize(P))
end

-- Health bar ---------------------------------------------------------------------------------------------------------------

-- What is drawn on the bar itself are sections of the bar (Widgets/BarParts.lua), switched by the options below: the health text
-- (always there, "none" shows nothing), the rank border and the highlights. The bar hands its lifecycle on to them; its events are the ones of
-- the sections that are on (the bar itself is drawn by the core updates on the base events of the plate).
Widgets.Register("health", {
    title = L("Lebensbalken", "Health bar"),
    defaults = { width = 120, height = 12, placement = { mode = "fixed" }, bounds = {} },
    schema = {
        textFormat = { type = "string", default = "percent", values = { "none", "percent", "current", "both", "deficit" } },
        textJustify = { type = "string", default = "CENTER", values = { "LEFT", "CENTER", "RIGHT" } },
        rank = { type = "boolean", default = false },
        -- the visual design of the bar (Look.lua); `internal`: the value of a design that never chose, not offered as a choice
        look = { type = "string", default = "unset", values = { "unset", "global", "fixed", "own" }, internal = "unset" },
        lookDesign = { type = "string" },
        -- the style of the plate (PlateStyle.lua); "standard": what the visual design gives by itself
        style = { type = "string", default = "standard", values = { "standard", "blade", "double", "brackets", "rail", "cells" } },
        -- the highlights (Widgets/Effects.lua): a switch each, the look, the colour (none stored: the token of the section), the
        -- thickness of the lines
        target = { type = "boolean", default = false },
        targetStyle = { type = "string", default = "outline", values = { "outline", "glow" } },
        targetColor = { type = "color" },
        targetThickness = { type = "number", default = 1, min = 1, max = 4 },
        targetArrows = { type = "string", default = "none", values = { "none", "left", "right", "both" } },
        mouse = { type = "boolean", default = false },
        mouseStyle = { type = "string", default = "outline", values = { "outline", "glow" } },
        mouseColor = { type = "color" },
        mouseThickness = { type = "number", default = 1, min = 1, max = 4 },
        focus = { type = "boolean", default = false },
        focusStyle = { type = "string", default = "outline", values = { "outline", "glow" } },
        focusColor = { type = "color" },
        focusThickness = { type = "number", default = 1, min = 1, max = 4 },
        aggro = { type = "boolean", default = false },
        aggroStyle = { type = "string", default = "outline", values = { "outline", "glow" } },
        aggroColor = { type = "color" },
        aggroThickness = { type = "number", default = 1, min = 1, max = 4 },
        cast = { type = "boolean", default = false },
        castStyle = { type = "string", default = "outline", values = { "outline", "glow" } },
        castColor = { type = "color" },
        castThickness = { type = "number", default = 1, min = 1, max = 4 },
        low = { type = "boolean", default = false },
        lowStyle = { type = "string", default = "outline", values = { "outline", "glow" } },
        lowColor = { type = "color" },
        lowThickness = { type = "number", default = 1, min = 1, max = 4 },
        lowThreshold = { type = "number", default = 0.35, min = 0.05, max = 0.9 },
        boss = { type = "boolean", default = false },
        bossStyle = { type = "string", default = "outline", values = { "outline", "glow" } },
        bossColor = { type = "color" },
        bossThickness = { type = "number", default = 1, min = 1, max = 4 },
        -- the absorb (Widgets/Combat.lua): a bar on the health bar or the amount as text; the range veil with its strength
        absorb = { type = "boolean", default = false },
        absorbStyle = { type = "string", default = "bar", values = { "bar", "text" } },
        range = { type = "boolean", default = false },
        rangeStrength = { type = "number", default = 0.45, min = 0.1, max = 0.8 },
    },
    capabilities = { "secretSafe" },
    -- (for the dispatch EventsOf replaces this list: the bar listens to what its sections that are on listen to)
    events = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE", "UNIT_FACTION" },
    EventsOf = function(inst, view)
        return NP.BarParts.EventsOf(inst, view and view.detail)
    end,
    Acquire = function(P, inst)
        P.bar:Show()
        P.border:Show()
        NP.BarParts.Acquire(P, inst)
        return P.bar
    end,
    Bind = function(P, _, inst)
        NP.BarParts.Bind(P, inst)
    end,
    Unbind = function(P)
        NP.BarParts.Unbind(P)
    end,
    Update = function(P, _, inst, event)
        NP.BarParts.Update(P, inst, event)
    end,
    Preview = function(P, _, inst, sample)
        NP.BarParts.Preview(P, inst, sample)
    end,
    Release = function(P)
        P.bar:Hide()
        P.border:Hide()
        NP.BarParts.Release(P)
    end,
})

-- Name ---------------------------------------------------------------------------------------------------------------------

-- The fields of the name row that NP.PlaceName reads, and the ones other files read (the options of the name of a name-only plate
-- hold the row: where it starts and ends, how big the badge is, whether the name reaches over).
local function rowFields(P, o)
    P.rowX0, P.rowX1, P.rowBadge, P.rowWide = o.x0, o.x1, o.badge, o.wide
    P.nameColorMode = o.colorMode
end

-- The name of a stored design stands at its rect. A unit with a mark has its badge at the start of the rect and the name behind
-- it (the width of a name is never measured, so it is left-aligned then); without a mark the name is placed by its own anchor and
-- justification, and a name that is not shortened may reach over the free side by NAME_OVER (both sides when centred).
local function placeNameRect(P, inst, rect, env)
    local o = inst.options
    local name = P.nameText
    name:ClearAllPoints()
    local badge = NP.BadgeShown(P) and P.classBadge
    if badge then
        local size = math.max(math.min(o.badge, rect.h), 1)
        badge:ClearAllPoints()
        badge:SetSize(size, size)
        badge:SetPoint("LEFT", P, "BOTTOMLEFT", rect.x, rect.y + rect.h / 2)
        name:SetPoint("LEFT", badge, "RIGHT", px(2), 0)
        name:SetWidth(math.max(rect.w - size - px(2), 1))
        NP.Justify(P, name, "nameJustify", "LEFT")
        return
    end
    local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
    name:SetPoint(point, P, relPoint, x, y)
    local extra = 0
    if not o.shorten then
        extra = (point == "CENTER" or point == "TOP" or point == "BOTTOM") and 2 * NP.NAME_OVER or NP.NAME_OVER
    end
    name:SetWidth(rect.w + extra)
    NP.Justify(P, name, "nameJustify", o.justify)
end

-- For NP.PlaceName (Frame.lua): the name of a stored design is placed again after the badge came or went.
function NP.PlaceNameRect(P)
    local inst = P.nameGeneric
    local rect = P.rects and P.rects[inst.id]
    if rect then
        placeNameRect(P, inst, rect, P.metrics)
    end
end

Widgets.Register("name", {
    title = L("Name", "Name"),
    defaults = { width = 120, height = 14, priority = 0, placement = { mode = "zone", zone = "above", gap = 0 },
        bounds = { stack = "y", visual = "y", hit = "y" } },
    schema = {
        row = { type = "string", default = "none", values = { "none", "above", "below", "inside" } },
        x0 = { type = "number", default = 0, min = 0, max = 1000 },
        x1 = { type = "number", default = 120, min = 0, max = 1000 },
        badge = { type = "number", default = 14, min = 0, max = 100 },
        wide = { type = "boolean", default = false },
        show = { type = "boolean", default = true },
        font = { type = "string", default = "small", values = { "tiny", "small", "label", "body" } },
        colorMode = { type = "string", default = "default", values = { "default", "white", "class", "reaction" } },
        -- the name of a name-only plate sets the row options above and `legacy`; every other design uses the generic ones below
        legacy = { type = "boolean", default = false },
        justify = { type = "string", default = "CENTER", values = { "LEFT", "CENTER", "RIGHT" } },
        shorten = { type = "boolean", default = true },
        -- the rank icon before the name (only while the name is shown, from detail 2 on as ever)
        rankIcon = { type = "boolean", default = true },
    },
    capabilities = { "secretSafe" },
    events = { "UNIT_NAME_UPDATE", "UNIT_FACTION" },
    Acquire = function(P, inst)
        local o = inst.options
        P.showName = o.show
        P.classBadgeOn = o.rankIcon and P.detail >= 2
        NP.ClassMarksChanged(P)
        if o.legacy then
            P.nameGeneric = nil
            rowFields(P, o)
        else
            P.nameGeneric = inst
            P.rowX0, P.rowX1, P.rowBadge, P.rowWide = nil, nil, nil, nil -- a reused frame keeps no row of a name-only plate
            P.nameColorMode = o.colorMode
        end
        D.font(P.nameText, "strong", o.font, "theme")
        return P.nameText
    end,
    -- the row has a place even while the name is hidden (the level stands in it); the name renderer does the rest
    Apply = function(P, name, inst, rect, env)
        local o = inst.options
        if not o.legacy then
            placeNameRect(P, inst, rect, env)
            name:SetShown(o.show)
            return
        end
        P.rowPos = o.row ~= "none" and o.row or nil
        if o.row == "above" then
            P.rowY = rect.y - env.h
        elseif o.row == "below" then
            P.rowY = -(rect.y + rect.h)
        else
            P.rowY = nil
        end
        NP.PlaceName(P, env.w)
        name:SetShown(o.show)
    end,
    Release = function(P, inst)
        local o = inst and inst.options
        P.showName = false
        P.classBadgeOn = false
        NP.ClassMarksChanged(P)
        P.nameGeneric = nil
        P.rowPos, P.rowY = nil, nil
        if o then
            rowFields(P, o)
        else
            P.rowX0, P.rowX1, P.rowBadge, P.rowWide = 0, plateWidth(P), NP.BADGE, false
            P.nameColorMode = "default"
        end
        P.nameText:Hide()
    end,
})

-- Level --------------------------------------------------------------------------------------------------------------------

Widgets.Register("level", {
    title = L("Stufe", "Level"),
    minDetail = 2, -- the old code showed it from detail 2 on
    defaults = { width = 28, height = 14, placement = { mode = "fixed" }, bounds = {} },
    schema = {
        right = { type = "boolean", default = false },
        justify = { type = "string", default = "LEFT", values = { "LEFT", "RIGHT" } },
        font = { type = "string", default = "small", values = { "tiny", "small", "label", "body" } },
    },
    capabilities = { "secretSafe" },
    events = { "UNIT_LEVEL", "UNIT_CLASSIFICATION_CHANGED" },
    Acquire = function(P, inst)
        P.showLevel = true
        P.levelRight = inst.options.right
        D.font(P.levelText, "number", inst.options.font, "theme")
        return P.levelText
    end,
    Apply = function(P, level, inst, rect, env)
        level:SetWidth(rect.w)
        put(P, level, inst, rect, env)
        NP.Justify(P, level, "levelJustify", inst.options.justify)
        level:Show()
    end,
    Park = function(P, _, inst, rect, env)
        P.levelText:SetWidth(rect.w)
        put(P, P.levelText, inst, rect, env)
    end,
    Release = function(P, inst)
        P.showLevel = false
        P.levelRight = inst ~= nil and inst.options.right or false
        P.levelText:Hide()
    end,
})

-- Raid marker and quest mark -----------------------------------------------------------------------------------------------

Widgets.Register("raidMarker", {
    title = L("Zielmarkierung", "Raid marker"),
    defaults = { width = 16, height = 16, placement = { mode = "zone", zone = "above", gap = 0, align = "center" },
        bounds = { stack = "y", visual = "y" } },
    schema = {},
    capabilities = { "secretSafe" },
    events = { "RAID_TARGET_UPDATE" },
    Acquire = function(P)
        P.raidOn = true
        return P.raidIcon
    end,
    -- shown by the update of the marker, only when the unit has one
    Apply = function(P, icon, inst, rect, env)
        icon:SetSize(rect.w, rect.h)
        put(P, icon, inst, rect, env)
    end,
    Park = function(P, _, inst, rect, env)
        P.raidIcon:SetSize(rect.w, rect.h)
        put(P, P.raidIcon, inst, rect, env)
    end,
    Release = function(P)
        P.raidOn = false
        P.raidIcon:Hide()
    end,
})

-- The glyph of the quest mark sits in the middle of its cell with wide margins: a part narrower than tall shows the middle
-- of the cell (cropped, not squashed); any other shape shows the whole cell.
local function sizeQuest(P, rect)
    local quest = P.quest
    quest:SetSize(rect.w, rect.h)
    D.setIcon(quest, "quest")
    if rect.h > 0 and rect.w < rect.h then
        local col, row = D.icons.quest % 8, math.floor(D.icons.quest / 8)
        local r = rect.w / rect.h
        quest:SetTexCoord(col / 8 + (1 / 8) * (1 - r) / 2, col / 8 + (1 / 8) * (1 + r) / 2, row / 8, (row + 1) / 8)
    end
end

Widgets.Register("questMark", {
    title = L("Questmarkierung", "Quest mark"),
    minDetail = 2, -- the old code showed it from detail 2 on
    defaults = { width = 8, height = 14, placement = { mode = "fixed" }, bounds = { stack = "y", visual = "xy" } },
    schema = {},
    capabilities = { "secretSafe" },
    events = { "QUEST_LOG_UPDATE" },
    -- hostile plates only: on any other plate the instance is off
    Acquire = function(P)
        if not P.hostile then
            return nil
        end
        P.questOn = true
        local r, g, b = D.color("accent")
        P.quest:SetVertexColor(r, g, b)
        return P.quest
    end,
    Apply = function(P, quest, inst, rect, env)
        sizeQuest(P, rect)
        put(P, quest, inst, rect, env)
    end,
    Park = function(P, _, inst, rect, env)
        sizeQuest(P, rect)
        put(P, P.quest, inst, rect, env)
    end,
    Release = function(P)
        P.questOn = false
        P.quest:Hide()
    end,
})

-- Cast bar -----------------------------------------------------------------------------------------------------------------

local function castAvailable()
    return NP.CastAvailable()
end

local function createCast(P)
    return ns.Cast.Create(P, NP.castCfg, { owner = NP.OWNER })
end

local function copyColor(into, from, key)
    local c = into[key]
    if type(from) == "table" and type(from[1]) == "number" and type(from[2]) == "number"
        and type(from[3]) == "number" then
        c[1], c[2], c[3] = from[1], from[2], from[3]
    else
        c[1], c[2], c[3] = D.color(key == "colorCast" and "accent" or (key == "colorChannel" and "info" or "muted"))
    end
end

-- The cast bar takes the colours of the target cast bar of the castbars module when it exists. The configuration is shared by
-- every plate (each cast bar takes its own copy with the options of its design, ownCastCfg), so a plate without a cast bar
-- refreshes it as well.
local function refreshCastCfg(P)
    local cfg = NP.castCfg
    cfg.width, cfg.height = plateWidth(P), 10
    -- the time of the cast only at the performance level "Visual"
    cfg.showTime = P.detail >= 3
    cfg.showName = true
    cfg.icon = "left"
    local profile = ns.DB.profile
    local shared = profile and profile.modules and profile.modules.castbars
    local source = shared and shared.target
    copyColor(cfg, source and source.colorCast, "colorCast")
    copyColor(cfg, source and source.colorChannel, "colorChannel")
    copyColor(cfg, source and source.colorShielded, "colorShielded")
    return ns.DB.Get("modules.auras.pvpEmphasis") == true
end

-- The line under (or over) the cast bar with the target of the spell. Text only: the client's value goes to SetText unread.
-- Where it sits follows the cast bar (Apply of the cast bar).
local function styleCastTarget(P, cast, w)
    local fs = P.castTarget
    if P.castTargetOn and not fs then
        fs = D.text(cast, "body", "tiny", "theme")
        fs:SetWordWrap(false)
        fs:SetJustifyH("CENTER")
        P.castTarget = fs
    end
    if not fs then
        return
    end
    fs:SetText("")
    if P.castTargetOn then
        D.font(fs, "body", "tiny", "theme")
        fs:SetWidth(w)
        fs:Show()
    else
        fs:Hide()
    end
end

-- The cast bar takes its height from its rect (less the line of the target when it shows one) and its look from the options of the
-- design. The bar keeps the table it was styled with and the shared table is shared by every plate, so each plate has a table of
-- its own: the settings every plate shares (colours, art) are copied from the shared one each time the plate is styled.
local function castHeight(inst, rectHeight)
    return math.max(rectHeight - (inst.options.target and px(12) or 0), 4)
end

local function castShield(height)
    return math.max(height + 2, 10)
end

local CAST_NAME_SHARE = 0.55

local function ownCastCfg(P, inst, shared)
    local own = P.castCfgOwn
    if not own then
        own = {}
        P.castCfgOwn = own
    end
    for key, value in pairs(shared) do
        if type(value) == "table" then
            local c = own[key]
            if type(c) ~= "table" then
                c = {}
                own[key] = c
            end
            for i = 1, #value do
                c[i] = value[i]
            end
        else
            own[key] = value
        end
    end
    local o = inst.options
    own.icon = o.icon == "off" and "none" or o.icon
    own.showName = o.showName
    own.targetsYou = o.targetsYou == true -- a frame around the bar while the spell is aimed at you (Castbars/Extras.lua)
    own.showTime = o.showTime and P.detail >= 3 -- (the time of the cast only at the performance level "Visual", as ever)
    own.height = castHeight(inst, inst.height or own.height)
    -- not interruptible: the place of the shield, what the bar does, a shield a little taller than the bar
    own.shieldSide = o.shield
    own.shieldBar = o.shieldBar
    own.shieldSize = castShield(own.height)
    -- the spell name ends a little past the middle of the bar: the plates of a pack overlap, and a full-width name ran into the
    -- name of the plate beside (the client cuts it with "…")
    own.nameShare = CAST_NAME_SHARE
    return own
end

Widgets.Register("castbar", {
    title = L("Zauberleiste", "Cast bar"),
    minDetail = 2, -- the old code showed it from detail 2 on
    defaults = { width = 120, height = 10, priority = 0, placement = { mode = "zone", zone = "below", gap = 0 },
        bounds = { stack = "y", visual = "y" } },
    schema = {
        target = { type = "boolean", default = false },
        large = { type = "boolean", default = false },
        targetsYou = { type = "boolean", default = false },
        icon = { type = "string", default = "left", values = { "left", "right", "off" } },
        showName = { type = "boolean", default = true },
        showTime = { type = "boolean", default = true },
        shield = { type = "string", default = "right", values = { "icon", "left", "right" } },
        shieldBar = { type = "string", default = "hatch", values = { "gray", "hatch", "none" } },
    },
    capabilities = { "secretSafe" },
    events = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_CHANNEL_STOP",
        "UNIT_SPELLCAST_INTERRUPTED" },
    Acquire = function(P, inst)
        local Cast = ns.Cast
        local emphasisOn = refreshCastCfg(P)
        P.castOn, P.castTargetOn = false, false
        if not P.cast then
            P.cast = C.guard("plates.cast", createCast, P)
        end
        local cast = P.cast
        if not cast then
            return nil
        end
        P.castOn, P.castTargetOn = true, inst.options.target
        styleCastTarget(P, cast, inst.width)
        local cfg = ownCastCfg(P, inst, NP.castCfg)
        Cast.Style(cast, cfg)
        Cast.SetSize(cast, inst.width, cfg.height)
        Cast.SetEmphasis(cast, P.hostile and (emphasisOn or inst.options.large))
        -- enemy casts: taller, interruptible by form (the setting of the castbars module, Cast.SetEnemy). Its switch lives on the page
        -- of that module, which shows no settings while the module is off: off with the module.
        local DB = ns.DB
        Cast.SetEnemy(cast, P.hostile == true and DB.Get("modules.castbars.enabled") == true
            and DB.Get("modules.castbars.emphasizeEnemy") == true)
        return cast
    end,
    Apply = function(P, cast, inst, rect, env)
        local height = castHeight(inst, rect.h)
        local own = P.castCfgOwn
        if own and cast.zuiCfg == own then
            own.shieldSize = castShield(height)
        end
        ns.Cast.SetSize(cast, rect.w, height)
        put(P, cast, inst, rect, env)
        local fs = P.castTarget
        if fs and P.castTargetOn then
            fs:ClearAllPoints()
            if inst.placement.zone == "above" then
                fs:SetPoint("BOTTOM", cast, "TOP", 0, px(1))
            else
                fs:SetPoint("TOP", cast, "BOTTOM", 0, -px(1))
            end
        end
    end,
    Release = function(P)
        refreshCastCfg(P)
        P.castOn, P.castTargetOn = false, false
        local cast = P.cast
        if not cast then
            return
        end
        if castAvailable() then
            ns.Cast.SetUnit(cast, nil)
        end
        cast:Hide()
        styleCastTarget(P, cast, plateWidth(P))
    end,
})
