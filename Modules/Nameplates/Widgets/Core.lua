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

-- A long name (option `long`): "cut" leaves it to the client ("Purpurrote Ga..."), "over" lets it reach over the free side, "fit"
-- makes room in steps: the name as it is, then in a smaller font, then in two lines of the smaller font, broken at a space, or inside
-- a word that is wider than the line ("Fleischschinderräuber"; the row grows by a line,
-- the layout of the plate follows: Measure below). The name may be a secret string, so nothing here reads it: the client is asked
-- how wide the text it shows is (GetUnboundedStringWidth and IsTruncated answer plainly for a secret text by
-- SimpleFontStringAPIDocumentation.lua; unconfirmed in the game). GetNumLines is not asked: 2.5.4 did, to find out whether a word has
-- to be broken, and on a screenshot (2026-12-31) the row had grown while the word was still cut. Where the client gives no plain
-- answer the name stays as it was (cut).
local NAME_SMALLER, NAME_SMALLEST = 2, 9

-- A plain answer of the font string, nil when the method is missing, raises or answers with a secret.
local function ask(fs, method, kind)
    local f = fs[method]
    if not f then
        return nil
    end
    local ok, v = pcall(f, fs)
    if ok and not C.secret(v) and type(v) == kind then
        return v
    end
    return nil
end

-- Does the text of the font string fit `room` in one line? nil: the client does not say.
local function fits(fs, room)
    local w = ask(fs, "GetUnboundedStringWidth", "number")
    if w then
        return w <= room + 0.5
    end
    local cut = ask(fs, "IsTruncated", "boolean")
    if cut ~= nil then
        return not cut
    end
    return nil
end

-- Font and lines of the name (P.nameSize, P.nameWrap: what the font string has now). In two lines a word wider than the line is broken
-- inside; other lines still end at a space. P.nameStale: the text was not laid out with these lines yet (reflow).
local function nameLook(P, fs, size, lines)
    if P.nameSize ~= size then
        P.nameSize = size
        D.font(fs, "strong", size, "theme")
    end
    if P.nameWrap ~= lines then
        P.nameWrap = lines
        fs:SetWordWrap(lines > 1)
        if fs.SetMaxLines then
            fs:SetMaxLines(lines > 1 and lines or 0)
        end
        if fs.SetNonSpaceWrap then
            fs:SetNonSpaceWrap(lines > 1)
        end
        P.nameStale = true
    end
end

-- The client lays a text out again only when the text changes, not when just its way of wrapping does, and the same text again is no
-- change: it is taken out and written back. It may be a secret (written back without being read).
local function reflow(P, fs)
    if not P.nameStale then
        return
    end
    P.nameStale = nil
    local text = fs:GetText()
    if type(text) ~= "nil" then
        fs:SetText("")
        fs:SetText(text)
    end
end

local function smallSize(o)
    return math.max(NAME_SMALLEST, (D.type[o.font] or D.type.small) - NAME_SMALLER)
end

local function fitLook(P, inst, room)
    local fs, o = P.nameText, inst.options
    nameLook(P, fs, o.font, 1)
    if o.long ~= "fit" or not o.show then
        return 1
    end
    local fit = fits(fs, room)
    if fit == nil or fit then
        return 1
    end
    local small = smallSize(o)
    nameLook(P, fs, small, 1)
    if fits(fs, room) then
        return 1
    end
    nameLook(P, fs, small, 2)
    return 2
end

-- Gives the name the look that fits `room` and returns the lines it takes (1 or 2).
local function fitName(P, inst, room)
    local lines = fitLook(P, inst, room)
    reflow(P, P.nameText)
    return lines
end

-- The width of the name in a rect `w` wide and `h` high: the badge of a unit with a mark stands before it.
local function badgeSize(P, o, h)
    if NP.BadgeShown(P) and P.classBadge then
        return math.max(math.min(o.badge, h), 1)
    end
    return nil
end

-- The layout gave the name another number of lines than it takes now (another unit on a frame that keeps its style, a name that
-- arrived late, a badge that came or went): the plate is laid out again. Not while it is being bound or settled (P.nameHold).
local function settle(P)
    if P.nameHold or not P.bound or P.nameLines == P.nameLaid then
        return
    end
    P.nameHold = true
    for _ = 1, 2 do
        NP.RestylePlate(P)
        if P.nameLines == P.nameLaid then
            break
        end
    end
    P.nameHold = nil
end

-- The name of a stored design stands at its rect. A unit with a mark has its badge at the start of the rect and the name behind
-- it (left-aligned then); without a mark the name is placed by its own anchor and justification, and a name that is not shortened
-- may reach over the free side by NAME_OVER (both sides when centred).
local function placeNameRect(P, inst, rect, env)
    local o = inst.options
    local name = P.nameText
    name:ClearAllPoints()
    local size = badgeSize(P, o, rect.h)
    if size then
        local badge = P.classBadge
        badge:ClearAllPoints()
        badge:SetSize(size, size)
        badge:SetPoint("LEFT", P, "BOTTOMLEFT", rect.x, rect.y + rect.h / 2)
        name:SetPoint("LEFT", badge, "RIGHT", px(2), 0)
        local room = math.max(rect.w - size - px(2), 1)
        name:SetWidth(room)
        NP.Justify(P, name, "nameJustify", "LEFT")
        P.nameLines = fitName(P, inst, room)
        return
    end
    local point, relPoint, x, y = NP.Layout.Anchor(inst, rect, env)
    name:SetPoint(point, P, relPoint, x, y)
    local extra = 0
    if o.long == "over" then
        extra = (point == "CENTER" or point == "TOP" or point == "BOTTOM") and 2 * NP.NAME_OVER or NP.NAME_OVER
    end
    name:SetWidth(rect.w + extra)
    NP.Justify(P, name, "nameJustify", o.justify)
    P.nameLines = fitName(P, inst, rect.w + extra)
end

-- For NP.PlaceName (Frame.lua): the name of a stored design is placed again after the badge came or went.
function NP.PlaceNameRect(P)
    local inst = P.nameGeneric
    local rect = P.rects and P.rects[inst.id]
    if rect then
        placeNameRect(P, inst, rect, P.metrics)
        settle(P)
    end
end

-- For NP.UpdateName (Update.lua): another text stands in the name of a stored design.
function NP.FitPlateName(P)
    local inst = P.nameGeneric
    if not inst or inst.options.long ~= "fit" then
        return
    end
    P.nameLines = fitName(P, inst, P.nameText:GetWidth())
    settle(P)
end

-- For bind (Module.lua): while a unit is bound to the frame the plate is not laid out again; once at the end.
function NP.HoldName(P, hold)
    P.nameHold = hold or nil
    if not hold then
        settle(P)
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
        -- a long name: cut by the client, made to fit (smaller, then two lines) or reaching over the free side
        long = { type = "string", default = "fit", values = { "cut", "fit", "over" } },
        -- what older versions stored in place of `long` (Stored below); no longer read
        shorten = { type = "boolean", default = true },
        -- the rank icon before the name (only while the name is shown, from detail 2 on as ever)
        rankIcon = { type = "boolean", default = true },
    },
    capabilities = { "secretSafe" },
    events = { "UNIT_NAME_UPDATE", "UNIT_FACTION" },
    -- a design stored before `long`: only "not shortened" was a choice of its own, every other name gets the default
    Stored = function(given, out)
        if given.long == nil and given.shorten == false then
            out.long = "over"
        end
    end,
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
        P.nameSize = nil
        nameLook(P, P.nameText, o.font, 1)
        return P.nameText
    end,
    -- a name in two lines needs a higher row: the name of the unit is written and fitted before the layout
    Measure = function(P, name, inst, env)
        local o = inst.options
        P.nameLaid, P.nameLines = 1, 1
        if o.legacy or o.long ~= "fit" or not o.show then
            return nil
        end
        if P.unit then
            C.SetUnitName(name, P.unit)
        end
        local w, h = inst.width or 0, inst.height or 0
        local size = badgeSize(P, o, h)
        local lines = fitName(P, inst, size and math.max(w - size - px(2), 1) or w)
        P.nameLaid, P.nameLines = lines, lines
        if lines < 2 then
            return nil
        end
        local tall = math.max(h, 2 * (smallSize(o) + 2))
        -- a name with a fixed place moves no row: what stands in the rows above the bar starts higher by the second line
        if inst.placement and inst.placement.mode ~= "zone" and (inst.y or 0) >= 0 then
            env.liftAbove = tall - h
        end
        return w, tall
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
        P.nameLaid, P.nameLines = nil, nil
        nameLook(P, P.nameText, P.nameSize, 1) -- (one line again; the next design sets its font)
        reflow(P, P.nameText)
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

-- The room of the time on the cast bar of a plate: "10.5" in the small font. The bar is short, and the spell name takes everything
-- up to the time (seen in the game on 2026-12-29: "Zomb…" beside a time with empty room on both sides).
local CAST_TIME_WIDTH = 28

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
    own.nameShare = nil -- (the table is reused: no share of an older style)
    own.timeWidth = CAST_TIME_WIDTH
    own.nameFit = true -- (a spell name too wide for its room: the smaller font first)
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
