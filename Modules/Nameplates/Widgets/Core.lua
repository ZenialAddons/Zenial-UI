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
-- Two ways to place an element: the legacy design sets `legacy` on the kinds whose old renderer knows more than the rect (the name
-- row beside the level, the cast bar that follows the flat settings) and keeps its exact old result; a stored design leaves it off
-- and gets the generic way: the element stands at its rect (NP.Layout.Anchor), has its size and takes its look from its own options.

-- The element of a plate and the anchor of a rect: the same SetPoint arguments the old code issued.
local function put(P, region, inst, rect, env)
    local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
    region:ClearAllPoints()
    region:SetPoint(point, P, relPoint, x, y)
end

-- A part that is switched off still has a rect (the layout arranges every instance): NP.Style hands it to Park, so a hidden
-- part keeps the size and the place its placement gives it, the way the plate was always measured by what hangs on it.

local function plateWidth()
    return NP.clamp(NP.M.db.width, 120, 40, 400)
end

-- A frame with four lines for its border (the highlight, the hover outline): the lines hang on the frame's edges.
local function placeLines(frame, lines, t)
    local sides = NP.SIDES
    for i = 1, #sides do
        lines[sides[i]]:ClearAllPoints()
    end
    lines.top:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    lines.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    lines.top:SetHeight(t)
    lines.bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    lines.bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    lines.bottom:SetHeight(t)
    lines.left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -t)
    lines.left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, t)
    lines.left:SetWidth(t)
    lines.right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -t)
    lines.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, t)
    lines.right:SetWidth(t)
end

-- The frame of an outline sits one pixel outside the plate: its two corners are the corners of the rect.
local function placeOutline(P, frame, rect, env)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", P, "TOPLEFT", rect.x, rect.y + rect.h - env.h)
    frame:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", rect.x + rect.w - env.w, rect.y)
end

-- Health bar ---------------------------------------------------------------------------------------------------------------

Widgets.Register("health", {
    title = L("Lebensbalken", "Health bar"),
    defaults = { width = 120, height = 12, placement = { mode = "fixed" }, bounds = {} },
    schema = {},
    capabilities = { "secretSafe" },
    events = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE", "UNIT_FACTION" },
    Acquire = function(P)
        P.bar:Show()
        P.border:Show()
        return P.bar
    end,
    Release = function(P)
        P.bar:Hide()
        P.border:Hide()
    end,
})

-- Name ---------------------------------------------------------------------------------------------------------------------

-- The fields of the name row that NP.PlaceName reads, and the ones other files read (the options hold the row the layout of
-- the legacy design worked out: where it starts and ends beside the level, how big the badge is, whether the name reaches over).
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
    local badge = P.classKind and P.classBadge
    if badge then
        local size = math.max(math.min(o.badge, rect.h), 1)
        badge:ClearAllPoints()
        badge:SetSize(size, size)
        badge:SetPoint("LEFT", P, "BOTTOMLEFT", rect.x, rect.y + rect.h / 2)
        name:SetPoint("LEFT", badge, "RIGHT", px(2), 0)
        name:SetWidth(math.max(rect.w - size - px(2), 1))
        name:SetJustifyH("LEFT")
        return
    end
    local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
    name:SetPoint(point, P, relPoint, x, y)
    local extra = 0
    if not o.shorten then
        extra = (point == "CENTER" or point == "TOP" or point == "BOTTOM") and 2 * NP.NAME_OVER or NP.NAME_OVER
    end
    name:SetWidth(rect.w + extra)
    name:SetJustifyH(o.justify)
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
        -- the legacy design sets the row options above and `legacy`; a stored design uses the generic ones below
        legacy = { type = "boolean", default = false },
        justify = { type = "string", default = "CENTER", values = { "LEFT", "CENTER", "RIGHT" } },
        shorten = { type = "boolean", default = true },
    },
    capabilities = { "secretSafe" },
    events = { "UNIT_NAME_UPDATE", "UNIT_FACTION" },
    Acquire = function(P, inst)
        local o = inst.options
        P.showName = o.show
        if o.legacy then
            P.nameGeneric = nil
            rowFields(P, o)
        else
            P.nameGeneric = inst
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
        P.nameGeneric = nil
        P.rowPos, P.rowY = nil, nil
        if o then
            rowFields(P, o)
        else
            P.rowX0, P.rowX1, P.rowBadge, P.rowWide = 0, plateWidth(), NP.BADGE, false
            P.nameColorMode = "default"
        end
        P.nameText:Hide()
    end,
})

-- Level and health text ----------------------------------------------------------------------------------------------------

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
        level:SetJustifyH(inst.options.justify)
        level:Show()
    end,
    Park = function(P, _, inst, rect, env)
        P.levelText:SetWidth(rect.w)
        put(P, P.levelText, inst, rect, env)
    end,
    Release = function(P, inst)
        P.showLevel = false
        if inst then
            P.levelRight = inst.options.right
        else
            P.levelRight = NP.M.db.levelPosition == "right"
        end
        P.levelText:Hide()
    end,
})

Widgets.Register("healthText", {
    title = L("Lebenstext", "Health text"),
    minDetail = 2, -- the old code showed it from detail 2 on
    defaults = { width = 34, height = 12, placement = { mode = "fixed" }, bounds = {} },
    schema = {
        format = { type = "string", default = "percent", values = { "none", "percent", "current", "both", "deficit" } },
        justify = { type = "string", default = "CENTER", values = { "LEFT", "CENTER", "RIGHT" } },
    },
    capabilities = { "secretSafe" },
    events = { "UNIT_HEALTH", "UNIT_MAXHEALTH" },
    Acquire = function(P, inst)
        local Text = ns.UF and ns.UF.Text
        local format = inst.options.format
        P.showHealthText = true
        P.healthRender = Text and Text.Health(format == "both" and "current-percent" or format) or nil
        D.font(P.healthText, "number", "tiny", "theme")
        return P.healthText
    end,
    Apply = function(P, health, inst, rect, env)
        put(P, health, inst, rect, env)
        health:SetWidth(rect.w)
        health:SetJustifyH(inst.options.justify)
        health:Show()
    end,
    Park = function(P, _, inst, rect, env)
        P.healthText:SetWidth(rect.w)
        put(P, P.healthText, inst, rect, env)
    end,
    Release = function(P)
        P.showHealthText = false
        P.healthText:Hide()
    end,
})

-- Class border and badge ---------------------------------------------------------------------------------------------------

-- The frame of the border covers the plate as it was created; a stored design may put it around another rect.
local function restoreClassFrame(P)
    if P.classMoved then
        P.classMoved = false
        P.classFrame:ClearAllPoints()
        P.classFrame:SetAllPoints(P)
    end
end

Widgets.Register("classification", {
    title = L("Elite-Markierung", "Elite mark"),
    minDetail = 2, -- the old code showed it from detail 2 on
    defaults = { width = 120, height = 12, placement = { mode = "fixed" }, bounds = {} },
    schema = {},
    capabilities = { "secretSafe" },
    events = { "UNIT_CLASSIFICATION_CHANGED" },
    Acquire = function(P)
        P.classOn = true
        return P.classFrame
    end,
    -- the four lines of the border, around the rect (a rect that is the plate leaves the frame as it was created); the badge itself
    -- is placed with the name (NP.PlaceName)
    Apply = function(P, _, _, rect, env)
        if rect.x == 0 and rect.y == 0 and rect.w == env.w and rect.h == env.h then
            restoreClassFrame(P)
        else
            placeOutline(P, P.classFrame, rect, env)
            P.classMoved = true
        end
        NP.StyleClassBorder(P)
        -- a badge before a name that is not in the layout (no row at all) still follows the row
        local row = P.rects.name
        if P.classKind and not (row and row.shown) then
            NP.PlaceName(P, env.w)
        end
    end,
    Release = function(P)
        P.classOn = false
        restoreClassFrame(P)
        if P.classKind then
            NP.ClearClass(P, true)
        end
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

Widgets.Register("questMark", {
    title = L("Questmarkierung", "Quest mark"),
    minDetail = 2, -- the old code showed it from detail 2 on
    defaults = { width = 14, height = 14, placement = { mode = "fixed" }, bounds = { stack = "y", visual = "xy" } },
    schema = {},
    capabilities = { "secretSafe" },
    events = { "QUEST_LOG_UPDATE" },
    Acquire = function(P)
        P.questOn = true
        local r, g, b = D.color("accent")
        P.quest:SetVertexColor(r, g, b)
        return P.quest
    end,
    Apply = function(P, quest, inst, rect, env)
        quest:SetSize(rect.w, rect.h)
        put(P, quest, inst, rect, env)
    end,
    Park = function(P, _, inst, rect, env)
        P.quest:SetSize(rect.w, rect.h)
        put(P, P.quest, inst, rect, env)
    end,
    Release = function(P)
        P.questOn = false
        P.quest:Hide()
    end,
})

-- Target highlight, arrows and the outline under the mouse pointer -------------------------------------------------------------

-- The highlight frame (its alpha follows "is the target") holds the outline lines and the arrows: it is shown while the
-- highlight kind is acquired, and the arrows and the lines show or hide inside it.
Widgets.Register("targetHighlight", {
    title = L("Zielumrandung", "Target outline"),
    defaults = { width = 122, height = 14, placement = { mode = "fixed" }, bounds = {} },
    schema = { outline = { type = "boolean", default = true } },
    capabilities = { "secretSafe" },
    events = { "PLAYER_TARGET_CHANGED" },
    Acquire = function(P, inst)
        local sides, lines = NP.SIDES, P.lines
        local r, g, b = D.color("accent")
        P.hlOn = true
        P.hl:Show()
        for i = 1, #sides do
            lines[sides[i]]:SetColorTexture(r, g, b, 1)
            lines[sides[i]]:SetShown(inst.options.outline)
        end
        return P.hl
    end,
    Apply = function(P, hl, inst, rect, env)
        placeOutline(P, hl, rect, env)
        placeLines(hl, P.lines, px(2))
    end,
    Release = function(P)
        P.hlOn = false
        P.hl:Hide()
    end,
})

Widgets.Register("targetArrows", {
    title = L("Zielpfeile", "Target arrows"),
    max = 2,
    defaults = { width = 12, height = 12, placement = { mode = "fixed" }, bounds = { visual = "x" } },
    schema = {
        side = { type = "string", default = "left", values = { "left", "right" } },
        show = { type = "boolean", default = true },
    },
    capabilities = { "secretSafe" },
    events = { "PLAYER_TARGET_CHANGED" },
    Acquire = function(P, inst)
        local arrow = inst.options.side == "left" and P.arrowL or P.arrowR
        local r, g, b = D.color("accent")
        arrow:SetVertexColor(r, g, b)
        arrow:SetShown(inst.options.show)
        return arrow
    end,
    Apply = function(P, arrow, inst, rect, env)
        arrow:SetSize(rect.w, rect.h)
        put(P, arrow, inst, rect, env)
    end,
    -- while the highlight frame is off, it hides the arrows with everything else
    Release = function(P, inst)
        if not P.hlOn then
            return
        end
        if not inst or inst.options.side == "left" then
            P.arrowL:Hide()
        end
        if not inst or inst.options.side == "right" then
            P.arrowR:Hide()
        end
    end,
})

Widgets.Register("hoverHighlight", {
    title = L("Hover-Umrandung", "Hover outline"),
    minDetail = 2, -- the old code showed it from detail 2 on
    defaults = { width = 122, height = 14, placement = { mode = "fixed" }, bounds = {} },
    schema = {},
    capabilities = { "secretSafe" },
    events = { "UPDATE_MOUSEOVER_UNIT" },
    Acquire = function(P)
        local sides, lines = NP.SIDES, P.hoverLines
        local r, g, b = D.color("text")
        P.hoverOn = true
        P.hover:SetAlpha(0)
        P.hover:Show()
        for i = 1, #sides do
            lines[sides[i]]:SetColorTexture(r, g, b, 1)
        end
        return P.hover
    end,
    Apply = function(P, hover, inst, rect, env)
        placeOutline(P, hover, rect, env)
        placeLines(hover, P.hoverLines, px(1))
    end,
    Release = function(P)
        P.hoverOn = false
        P.hover:SetAlpha(0)
        P.hover:Hide()
    end,
})

-- Cast bar -----------------------------------------------------------------------------------------------------------------

local ICON_SIDES = { left = true, right = true, off = true }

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
-- every plate and follows the settings, so a plate without a cast bar refreshes it as well.
local function refreshCastCfg(P)
    local db = NP.M.db
    local cfg = NP.castCfg
    local cb = NP.sub(db, "castbar")
    cfg.width, cfg.height = plateWidth(), NP.clamp(cb.height, 10, 4, 30)
    -- the time of the cast only at the performance level "Visual", as before the setting existed
    cfg.showTime = P.detail >= 3 and cb.showTime ~= false
    cfg.showName = cb.showName ~= false
    local side = NP.pick(ICON_SIDES, cb.icon, "left")
    cfg.icon = side == "off" and "none" or side
    local profile = ns.DB.profile
    local shared = profile and profile.modules and profile.modules.castbars
    local source = shared and shared.target
    copyColor(cfg, source and source.colorCast, "colorCast")
    copyColor(cfg, source and source.colorChannel, "colorChannel")
    copyColor(cfg, source and source.colorShielded, "colorShielded")
    return shared and shared.emphasizeEnemy == true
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

-- The cast bar of a stored design takes its height from its rect (less the line of the target when it shows one) and its look from
-- the options of the design. The bar keeps the table it was styled with, and the table of the legacy plates is shared, so a plate
-- of its own: the settings every plate shares (colours, art) are copied from the shared one each time the plate is styled.
local function castHeight(inst, rectHeight)
    return math.max(rectHeight - (inst.options.target and px(12) or 0), 4)
end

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
    own.showTime = o.showTime and P.detail >= 3 -- (the time of the cast only at the performance level "Visual", as ever)
    own.height = castHeight(inst, inst.height or own.height)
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
        -- the legacy design takes icon, name and time from the flat settings; a stored design says them itself
        legacy = { type = "boolean", default = false },
        icon = { type = "string", default = "left", values = { "left", "right", "off" } },
        showName = { type = "boolean", default = true },
        showTime = { type = "boolean", default = true },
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
        local cfg = NP.castCfg
        if not inst.options.legacy then
            cfg = ownCastCfg(P, inst, cfg)
        end
        Cast.Style(cast, cfg)
        Cast.SetSize(cast, inst.width, cfg.height)
        Cast.SetEmphasis(cast, P.hostile and (emphasisOn or inst.options.large))
        return cast
    end,
    Apply = function(P, cast, inst, rect, env)
        if not inst.options.legacy then
            ns.Cast.SetSize(cast, rect.w, castHeight(inst, rect.h))
        end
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
        styleCastTarget(P, cast, plateWidth())
    end,
})

-- Aura rows and the crowd control icon ---------------------------------------------------------------------------------------

-- A display needs a unit token to be created with; a plate without a unit suspends it at once (IDLE_UNIT is only that
-- placeholder, a suspended display listens to nothing).
local function createAuras(P)
    if P.preview then
        return NP.NewPreviewAuras(P) -- the example plate of the settings page draws its rows itself (PagePreview.lua)
    end
    local d = ns.Auras.Attach(P, P.unit or NP.IDLE_UNIT, NP.AuraSpec(P))
    if d and not P.unit then
        d:Suspend()
    end
    return d
end

Widgets.Register("auras", {
    title = L("Auren", "Auras"),
    minDetail = 2, -- the old code showed it from detail 2 on
    defaults = { width = 120, height = 0, priority = 20, placement = { mode = "zone", zone = "above", gap = 0 },
        bounds = { stack = "y", visual = "y" } },
    schema = {},
    capabilities = { "secretSafe" },
    events = { "UNIT_AURA" },
    -- the display follows the settings of the plate; nil when it cannot be created
    Acquire = function(P)
        P.aurasOn = false
        if not P.auras then
            P.auras = C.guard("plates.auras", createAuras, P)
            P.auraSig = P.auras and NP.AuraSignature(P) or nil
        end
        local d = P.auras
        if not d then
            return nil
        end
        P.aurasOn = true
        NP.SyncAuras(P)
        return d
    end,
    -- the rows take the height their display needs (both rows, the largest case)
    Measure = function(P, d, inst, env)
        local _, rows = d:Size()
        return env.w, (rows or 0) + 3
    end,
    Apply = function(P, d, inst, rect, env)
        local _, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
        d:SetAnchor(P, relPoint, x, y)
        d.frame:Show()
    end,
    Release = function(P)
        P.aurasOn = false
        local d = P.auras
        if d then
            d.frame:Hide()
        end
    end,
})

-- The crowd control icon is a slot of the aura display: its place is part of the spec, so the display is restyled when it moved.
local function moveCrowd(P, point, relPoint, x, y)
    local cc = NP.CrowdPlace(P)
    if cc.point ~= point or cc.relPoint ~= relPoint or cc.x ~= x or cc.y ~= y then
        cc.point, cc.relPoint, cc.x, cc.y = point, relPoint, x, y
        if P.aurasOn then
            NP.SyncAuras(P, true)
        end
    end
end

Widgets.Register("crowdControl", {
    title = L("Kontrollverlust-Symbol", "Crowd control icon"),
    minDetail = 2, -- the old code showed it from detail 2 on
    defaults = { width = 32, height = 32, priority = 0, placement = { mode = "zone", zone = "left", gap = 0, align = "center" },
        bounds = { stack = "y", visual = "xy" } },
    schema = {},
    capabilities = { "secretSafe" },
    events = { "UNIT_AURA" },
    Acquire = function(P)
        return NP.CrowdPlace(P)
    end,
    Apply = function(P, cc, inst, rect, env)
        local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
        moveCrowd(P, point, relPoint, x, y)
    end,
    -- a plate that does not show the icon keeps the place the design gives it (the spec holds it)
    Park = function(P, cc, inst, rect, env)
        local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
        moveCrowd(P, point, relPoint, x, y)
    end,
    -- the icon is a slot of the aura display: it is gone with the rows
    Release = function() end,
})

-- Forecast of the DoTs -----------------------------------------------------------------------------------------------------

-- The widget itself is created and fed by the hooks of Dots.lua (NP.DotBind, DotUpdate, DotHealth, DotStyle, DotUnbind). This
-- kind stands at the end of the right side and hands them what the layout worked out: how far the forecast is shifted behind
-- what stands right of the bar, and where its number stands.
Widgets.Register("dotForecast", {
    title = L("DoT-Vorschau", "DoT forecast"),
    defaults = { width = 0, height = 12, priority = 100, placement = { mode = "zone", zone = "right", gap = 0 },
        bounds = { visual = "x" } },
    schema = { place = { type = "string", default = "none", values = { "none", "right", "inside", "above" } } },
    capabilities = { "secretSafe" },
    events = { "UNIT_HEALTH", "UNIT_MAXHEALTH" },
    Acquire = function(P)
        return P
    end,
    Apply = function(P, _, inst, rect, env)
        local place = inst.options.place
        P.dotShift = rect.x - env.w
        P.dotPlace = place ~= "none" and place or nil
    end,
    Release = function(P)
        P.dotPlace = nil
        local d = P.dotW
        if d and d.on and ns.Dots and ns.Dots.Widget then
            ns.Dots.Widget.Hide(d)
        end
    end,
})
