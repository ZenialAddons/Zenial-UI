local ADDON, ns = ...

local C, D, Pixel, Perf, NP = ns.C, ns.D, ns.Pixel, ns.Perf, ns.NP

local type = type
local CreateFrame = CreateFrame
local px = Pixel.px
local k = Perf.k

-- The ZenialUI plate frame: a plain, non-secure frame that is parented to the client's plate, anchored to the plate's
-- centre and never measured against it. One frame per visible plate, taken from a pool and bound to a unit.
-- NP.Style does not know where the parts stand: it asks for the plan of the plate's view (Legacy.lua: the design of the look as
-- data, compiled and arranged by WidgetLayout.lua) and lets one adapter per widget kind (Widgets/Core.lua) switch on, place and
-- switch off the elements that NP.NewPlate creates. The blocks have fixed places that the settings choose between and that
-- never overlap; the order from the bar outwards is the design's business.
-- Two plain child frames carry no art and take no mouse: `hit` (name and bar: the click area handed to the client,
-- Click.lua) and `extent` (everything the plate draws: the stacking bounds).

local EMPTY = {}
local RAID_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"
local SIDES = { "top", "bottom", "left", "right" }
NP.SIDES = SIDES
-- the name row renderer (NP.PlaceName) is told by the legacy design how far a name reaches and how big the badge is
local NAME_OVER, BADGE = NP.NAME_OVER, NP.BADGE

-- Event lists per plate shape; the module registers one of them through ns.E.UnitEvents.
NP.EV_FULL = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_NAME_UPDATE", "UNIT_LEVEL", "UNIT_CLASSIFICATION_CHANGED",
    "UNIT_FACTION", "UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE" }
NP.EV_BASIC = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_NAME_UPDATE", "UNIT_FACTION", "UNIT_THREAT_LIST_UPDATE",
    "UNIT_THREAT_SITUATION_UPDATE", "UNIT_CLASSIFICATION_CHANGED" }
NP.EV_NAME = { "UNIT_NAME_UPDATE", "UNIT_FACTION" }
-- Plates that show the target of the spell a unit casts also listen to the start and the end of its casts.
local CAST_EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_INTERRUPTED" }
local function withCast(list)
    local out = {}
    for i = 1, #list do
        out[i] = list[i]
    end
    for i = 1, #CAST_EVENTS do
        out[#out + 1] = CAST_EVENTS[i]
    end
    return out
end
NP.EV_FULL_CAST, NP.EV_BASIC_CAST = withCast(NP.EV_FULL), withCast(NP.EV_BASIC)

NP.version = 1 -- counts style changes; a pooled frame restyles when it is next used and its version is old

local function clamp(v, default, lo, hi)
    if type(v) ~= "number" or v ~= v then
        v = default
    end
    if v < lo then
        return lo
    elseif v > hi then
        return hi
    end
    return v
end
NP.clamp = clamp

-- The size of the base surface of a plate ("plate" in the placements, the bar itself): the width and height of the `health` instance
-- of the plan it is styled with (at least 20 x 2), or the flat settings for a plan without an enabled one and for name plates.
-- NP.Style sets it (P.baseW / P.baseH) before anything on the styling path reads it.
local MIN_BASE_W, MIN_BASE_H = 20, 2

function NP.SetBase(P, plan, bar)
    local w, h
    if bar then
        local list = plan.widgets
        for i = 1, #list do
            local inst = list[i]
            if inst.kind == "health" then
                if inst.enabled and inst.visible then
                    w, h = inst.width, inst.height
                    w = w < MIN_BASE_W and MIN_BASE_W or w
                    h = h < MIN_BASE_H and MIN_BASE_H or h
                end
                break
            end
        end
    end
    if not w then
        local db = NP.M.db
        w, h = clamp(db.width, 120, 40, 400), clamp(db.height, 12, 4, 40)
    end
    P.baseW, P.baseH = w, h
    return w, h
end

-- The base size of a plate: what NP.Style set; a plate that was never styled reads the flat settings.
function NP.BaseSize(P)
    local w, h = P.baseW, P.baseH
    if w then
        return w, h
    end
    local db = NP.M.db
    return clamp(db.width, 120, 40, 400), clamp(db.height, 12, 4, 40)
end

-- The value when it is one of the allowed words, else the default (a setting from an older or a hand-edited profile).
local function pick(set, value, default)
    if set[value] then
        return value
    end
    return default
end
NP.pick = pick

-- The sub-table of a setting; a missing one reads as empty.
local function sub(db, key)
    local t = db[key]
    return type(t) == "table" and t or EMPTY
end
NP.sub = sub

-- Creation -----------------------------------------------------------------------------------------------------------

local function setIgnoreScale(frame)
    frame:SetIgnoreParentScale(true)
    return true
end

function NP.NewPlate()
    local P = CreateFrame("Frame", nil, ns.Root)
    P.gen, P.styleVer = 0, 0
    -- plates live outside ns.Root: the frame ignores the plate's scale and takes the root's (see ApplyScale)
    P.ignoreScale = type(P.SetIgnoreParentScale) == "function" and C.guard("plates.scale", setIgnoreScale, P) == true
    P:Hide()

    local bar = D.bar(P, { kind = "health" })
    bar:SetAllPoints(P)
    P.bar = bar

    -- hairline border above the bar; the panel's own fill is switched off, the bar carries the tinted background
    local border = CreateFrame("Frame", nil, P)
    border:SetAllPoints(P)
    border:SetFrameLevel(P:GetFrameLevel() + 5)
    D.panel(border, { shadow = false })
    border.zuiPanel:SetBackgroundAlpha(0)
    P.border = border

    local over = CreateFrame("Frame", nil, P)
    over:SetAllPoints(P)
    over:SetFrameLevel(P:GetFrameLevel() + 10)
    P.nameText = D.text(over, "strong", "small", "theme")
    P.levelText = D.text(over, "number", "small", "theme")
    P.healthText = D.text(over, "number", "tiny", "theme")
    P.nameText:SetWordWrap(false)
    P.levelText:SetWordWrap(false)
    P.healthText:SetWordWrap(false)
    P.healthText:Hide() -- shown by the section "text" of the bar (Widgets/BarParts.lua)
    P.raidIcon = over:CreateTexture(nil, "OVERLAY")
    P.raidIcon:SetTexture(RAID_TEXTURE)
    P.raidIcon:Hide()
    P.quest = over:CreateTexture(nil, "OVERLAY")
    D.setIcon(P.quest, "quest")
    P.quest:Hide()
    -- elite, rare, boss: a badge before the name and a border around the bar (below the target highlight)
    P.classBadge = over:CreateTexture(nil, "OVERLAY")
    P.classBadge:Hide()
    local cf = CreateFrame("Frame", nil, P)
    cf:SetFrameLevel(P:GetFrameLevel() + 12)
    cf:SetAllPoints(P)
    cf.lines = {}
    for i = 1, #SIDES do
        cf.lines[SIDES[i]] = cf:CreateTexture(nil, "OVERLAY")
    end
    cf:Hide()
    P.classFrame = cf
    -- the switches of the text and the marks (the sections of the bar and the name set them)
    P.showHealthText, P.classBorderOn, P.classBadgeOn = false, false, false

    -- no mouse on any of them: the client's plate takes the clicks, `hit` only says where
    P.hit = CreateFrame("Frame", nil, P)
    P.extent = CreateFrame("Frame", nil, P)

    -- target highlight: one frame whose alpha is driven by the (possibly secret) "is target" flag
    local hl = CreateFrame("Frame", nil, P)
    hl:SetFrameLevel(P:GetFrameLevel() + 15)
    hl:SetAlpha(0)
    hl:Hide() -- (until the section "target" of the bar shows it)
    P.hl, P.lines, P.hlOn = hl, {}, false
    for i = 1, #SIDES do
        P.lines[SIDES[i]] = hl:CreateTexture(nil, "OVERLAY")
    end
    P.arrowL = hl:CreateTexture(nil, "OVERLAY")
    P.arrowR = hl:CreateTexture(nil, "OVERLAY")
    D.setIcon(P.arrowL, "right")
    D.setIcon(P.arrowR, "left")

    -- hover highlight: a light outline whose alpha follows "is under the mouse pointer" (the section "mouse", Widgets/Effects.lua)
    local hv = CreateFrame("Frame", nil, P)
    hv:SetFrameLevel(P:GetFrameLevel() + 14)
    hv:SetAlpha(0)
    hv:Hide()
    P.hover, P.hoverLines, P.hoverOn = hv, {}, false
    for i = 1, #SIDES do
        P.hoverLines[SIDES[i]] = hv:CreateTexture(nil, "OVERLAY")
    end
    P.tscale, P.scaledUp = 1, false
    -- the place other addons anchor to (AnchorAPI.lua)
    if NP.AnchorCreate then
        NP.AnchorCreate(P)
    end
    return P
end

-- Scale ----------------------------------------------------------------------------------------------------------------

-- With SetIgnoreParentScale the frame's own scale is its effective scale, so it takes the root's effective scale.
-- Without it the scale is computed without reading the plate: the root's own scale (root effective / UIParent
-- effective) on the assumption that the client gives the plate the scale of UIParent.
function NP.ApplyScale(P)
    local s = clamp(NP.M.db.scale, 1, 0.5, 2)
    if P.scaledUp then
        s = s * P.tscale -- the plate of the target is drawn larger (UpdateTarget)
    end
    if P.preview then
        -- the example plate of the settings page stands in a canvas that has its own scale
        P.pscale = s
        P:SetScale(s)
        return
    end
    local root = ns.Root
    local base = P.ignoreScale and root:GetEffectiveScale() or root:GetScale()
    if type(base) ~= "number" or base <= 0 then
        base = 1
    end
    -- remembered for the anchor provider, which tells its subscribers when the scale changed and never reads the frame
    P.appliedScale = base * s
    P:SetScale(P.appliedScale)
end

-- Name and classification badge ------------------------------------------------------------------------------------------


-- The name sits in its row: above the bar, below it (under the cast bar when that is below as well) or inside the bar,
-- decided by NP.Style (P.rowPos, P.rowY, the region P.rowX0 .. P.rowX1 that is left for it beside the level). Centred
-- when it stands alone in a row, else left-aligned. An elite, rare or boss unit puts its badge directly before the name: the
-- name then starts after the badge, left-aligned (the width of a name is never measured, so it cannot be centred around the
-- badge). A name that is not shortened has more room on the free sides (P.rowWide).
local ROW = {
    above = { "BOTTOMLEFT", "TOPLEFT", "BOTTOMRIGHT", "BOTTOM", "TOP", 1 },
    below = { "TOPLEFT", "BOTTOMLEFT", "TOPRIGHT", "TOP", "BOTTOM", -1 },
    inside = { "LEFT", "LEFT", "RIGHT", "CENTER", "CENTER", 0 },
}

function NP.PlaceName(P, w)
    if P.nameGeneric then
        return NP.PlaceNameRect(P) -- the name of a stored design stands at its rect (Widgets/Core.lua)
    end
    w = w or (NP.BaseSize(P))
    local name = P.nameText
    name:ClearAllPoints()
    if not P.barOn then
        name:SetPoint("CENTER", P, "CENTER", 0, 0)
        name:SetWidth(w + 60)
        name:SetJustifyH("CENTER")
        return
    end
    local pos = P.rowPos or "above"
    local row = ROW[pos]
    local y = (P.rowY or px(2)) * row[6]
    local x0, x1 = P.rowX0 or 0, P.rowX1 or w
    local extra = (P.rowWide and not P.levelRight) and NAME_OVER or 0
    local badge = NP.BadgeShown(P) and P.classBadge
    -- a name needs 20 units to be of any use; inside the bar it takes what the level and the health text leave, however little
    local least = pos == "inside" and 1 or 20
    if badge then
        local size = P.rowBadge or BADGE
        badge:ClearAllPoints()
        badge:SetSize(size, size)
        badge:SetPoint(row[1], P, row[2], x0, y)
        name:SetPoint(row[1], badge, row[3], px(2), 0)
        name:SetWidth(math.max(x1 - x0 - size - px(2) + extra, least))
        name:SetJustifyH("LEFT")
    elseif P.showLevel or pos == "inside" then
        -- after the level, left-aligned, up to the right end of the bar: centred between two level widths the name
        -- had room for a handful of letters
        name:SetPoint(row[1], P, row[2], x0, y)
        name:SetWidth(math.max(x1 - x0 + extra, least))
        name:SetJustifyH("LEFT")
    else
        name:SetPoint(row[4], P, row[5], 0, y)
        name:SetWidth(w + (P.rowWide and 2 * NAME_OVER or 0))
        name:SetJustifyH("CENTER")
    end
end

-- The four lines of the border, inside the edge of the bar.
function NP.StyleClassBorder(P)
    local cf = P.classFrame
    local lines, t = cf.lines, px(2)
    for i = 1, #SIDES do
        lines[SIDES[i]]:ClearAllPoints()
    end
    lines.top:SetPoint("TOPLEFT", cf, "TOPLEFT", 0, 0)
    lines.top:SetPoint("TOPRIGHT", cf, "TOPRIGHT", 0, 0)
    lines.top:SetHeight(t)
    lines.bottom:SetPoint("BOTTOMLEFT", cf, "BOTTOMLEFT", 0, 0)
    lines.bottom:SetPoint("BOTTOMRIGHT", cf, "BOTTOMRIGHT", 0, 0)
    lines.bottom:SetHeight(t)
    lines.left:SetPoint("TOPLEFT", cf, "TOPLEFT", 0, -t)
    lines.left:SetPoint("BOTTOMLEFT", cf, "BOTTOMLEFT", 0, t)
    lines.left:SetWidth(t)
    lines.right:SetPoint("TOPRIGHT", cf, "TOPRIGHT", 0, -t)
    lines.right:SetPoint("BOTTOMRIGHT", cf, "BOTTOMRIGHT", 0, t)
    lines.right:SetWidth(t)
    -- the marks are painted again with the next update
    P.classShown = nil
end

-- Takes the marks away and puts the name back (the plate lets go of its unit, or the highlight is off).
function NP.ClearClass(P, quiet)
    local was = P.classKind
    P.classKind, P.classShown = nil, nil
    P.classBadge:Hide()
    P.classFrame:Hide()
    if was and not quiet then
        NP.PlaceName(P)
    end
end

-- The two rank marks have their own switches: the border is a section of the bar (P.classBorderOn, Widgets/BarParts.lua), the
-- icon a setting of the name (P.classBadgeOn), and the icon shows only while the name is shown.
function NP.BadgeShown(P)
    return P.classKind ~= nil and P.classBadgeOn == true and P.showName == true
end

-- A switch of the marks changed: what is off goes at once, what is on is painted again by the next NP.UpdateClass; with both off
-- the unit has no marks any more (quietly: the style that changed the switch places the name itself).
function NP.ClassMarksChanged(P)
    P.classShown = nil
    if not P.classBorderOn then
        P.classFrame:Hide()
    end
    if not (P.classBadgeOn and P.showName) then
        P.classBadge:Hide()
    end
    if P.classKind and not (P.classBorderOn or P.classBadgeOn) then
        NP.ClearClass(P, true)
    end
end

-- Extras: cast bar and auras --------------------------------------------------------------------------------------------

local function castAvailable()
    local Cast = ns.Cast
    return type(Cast) == "table" and type(Cast.Create) == "function" and type(Cast.SetUnit) == "function"
end

local function aurasAvailable()
    local A = ns.Auras
    return type(A) == "table" and type(A.Attach) == "function"
end
NP.CastAvailable, NP.AurasAvailable = castAvailable, aurasAvailable

-- The cast bar takes the colours of the target cast bar of the castbars module when it exists.
NP.castCfg = { width = 120, height = 10, icon = "left", showName = true, showTime = false, showShield = true,
    flashOnInterrupt = false, colorCast = { 1, 1, 1 }, colorChannel = { 1, 1, 1 }, colorShielded = { 1, 1, 1 } }

-- Aura display spec. All of it is client filters and candidate options, nothing is matched in Lua.
--   enemies: the debuffs (own or all) in the lower row, in the row above it the buffs worth acting on:
--     purge    HELPFUL|RAID_PLAYER_DISPELLABLE   what the player's group can dispel (including enrages)
--     steal    HELPFUL|!RAID_PLAYER_DISPELLABLE  + candidate isStealable: what can be stolen but not dispelled
--     important HELPFUL|IMPORTANT                the buffs the client itself marks as worth acting on
--   An aura must not show twice: the groups exclude each other with negated tokens ("!RAID_PLAYER_DISPELLABLE",
--   "!IMPORTANT"), as far as the neighbour group is switched on. The crowd control slot (HARMFUL|CROWD_CONTROL) is
--   excluded from the debuff row the same way.
--   allies: the debuffs the group can dispel.
-- Own debuffs depend on the source of the aura (token PLAYER). On a map with addon restrictions (a dungeon) that source
-- cannot be told to the addon's filter and a PLAYER group stayed empty (owner's game test, probe P-01.restriction.Map).
-- So "own" is two groups, as the target display has them: HARMFUL|PLAYER, and HARMFUL|!PLAYER with the candidate
-- nameplateShowPersonal and INCLUDE_NAME_PLATE_ONLY, which is what Blizzard's own plates use for enemy debuffs
-- (Blizzard_NamePlateAuras.lua:49-53, 176): auras whose source is not PLAYER, or cannot be told, show when the client flags
-- them as relevant on a plate. Where the source is known the first group takes the own debuffs and the second only adds
-- what the client itself flags for plates.
local BUFFS_PURGE, BUFFS_STEAL, BUFFS_IMPORTANT = 2, 1, 2
local FALLBACK_MAX = 2
NP.AURA_LIMITS = { fallback = FALLBACK_MAX } -- the generic spec of Widgets/Auras.lua shares the room rule of the second own group

local function debuffMode(db)
    local mode = db.auras.debuffs
    if mode == "all" or mode == "off" then
        return mode
    end
    return "own"
end
NP.DebuffMode = debuffMode

-- Where the crowd control icon sits (relative to the plate): the plate owns the table, the crowd control widget writes the
-- place into it (left or right of the bar, vertically centred on name and bar, or above the bar) and restyles the display when
-- it moved.
local function crowdPlace(P)
    local place = P.ccPlace
    if not place then
        place = { point = "RIGHT", relPoint = "LEFT", x = -px(4), y = 0 }
        P.ccPlace = place
    end
    return place
end
NP.CrowdPlace = crowdPlace

function NP.AuraSpec(P)
    local opts = P.auraOpts
    if opts and not opts.legacy then
        return NP.GenericAuraSpec(P, opts) -- a stored design: the options of the instance (Widgets/Auras.lua)
    end
    local db = NP.M.db
    local a = db.auras
    local detail = P.detail or k.plateDetail
    local below = a.position == "below"
    local cap = detail >= 3 and 6 or 4
    local size = clamp(a.size, 18, 10, 40)
    local count = clamp(a.max, 4, 1, cap)
    local w = NP.BaseSize(P)
    local groups = {}
    if P.hostile then
        local crowd = db.pvpAuras == true
        local mode = debuffMode(db)
        if mode ~= "off" then
            groups[#groups + 1] = { key = "own", filter = (mode == "all" and "HARMFUL" or "HARMFUL|PLAYER")
                .. (crowd and "|!CROWD_CONTROL" or ""), max = count, size = size, own = mode == "own", order = 1,
                forceNew = false }
        end
        if mode == "own" then
            -- room in the row: the first group's icons and these share one line when they fit
            local perLine = math.floor((w + 2) / (size + 2))
            groups[#groups + 1] = { key = "ownx", filter = "HARMFUL|INCLUDE_NAME_PLATE_ONLY|!PLAYER"
                .. (crowd and "|!CROWD_CONTROL" or ""), candidate = { nameplateShowPersonal = true },
                max = math.max(1, math.min(FALLBACK_MAX, perLine - count)), size = size, order = 1.5, forceNew = false }
        end
        local removable, important = a.removable == true, a.important == true
        local bsize = clamp(a.buffSize, 14, 10, 40)
        local newRow = true -- the first buff group starts the upper row
        if removable then
            groups[#groups + 1] = { key = "purge", filter = "HELPFUL|RAID_PLAYER_DISPELLABLE",
                max = math.min(BUFFS_PURGE, count), size = bsize, border = "helpful", order = 2, forceNew = newRow }
            newRow = false
            groups[#groups + 1] = { key = "steal",
                filter = "HELPFUL|!RAID_PLAYER_DISPELLABLE" .. (important and "|!IMPORTANT" or ""),
                candidate = { isStealable = true }, max = BUFFS_STEAL, size = bsize, border = "steal", order = 3,
                forceNew = false }
        end
        if important then
            groups[#groups + 1] = { key = "important",
                filter = "HELPFUL|IMPORTANT" .. (removable and "|!RAID_PLAYER_DISPELLABLE" or ""),
                max = math.min(BUFFS_IMPORTANT, count), size = bsize, order = 4, forceNew = newRow }
        end
        if crowd then
            groups[#groups + 1] = { key = "cc", slot = true, filter = "HARMFUL|CROWD_CONTROL",
                size = clamp(a.crowdSize, 32, 14, 64), showTime = true, place = crowdPlace(P) }
        end
    else
        groups[1] = { key = "dispel", filter = "HARMFUL|RAID_PLAYER_DISPELLABLE", max = count, size = size,
            border = "harmful", order = 1, forceNew = false }
    end
    -- rowWidth: no row is wider than the plate; the next icon wraps to a row above
    -- above the bar the rows grow upwards (debuffs in the lower row), below it downwards (debuffs in the upper row)
    return { groups = groups, size = size, spacing = 2, rowWidth = w, growth = below and "RIGHT_DOWN" or "RIGHT_UP",
        kind = "group", showTime = detail >= 3 and a.showTime ~= false, showStacks = false, dispelBorder = false,
        tooltips = false, cancelable = false }
end

-- Everything the spec depends on in one number (no table, no string): a plate that is bound again compares it.
local function mix(sig, value, range)
    return sig * range + (value - value % 1)
end

local function auraSignature(P)
    local opts = P.auraOpts
    if opts and not opts.legacy then
        return NP.GenericAuraSignature(P, opts)
    end
    local db = NP.M.db
    local a = db.auras
    local mode = debuffMode(db)
    local sig = P.detail - 1
    sig = mix(sig, P.hostile and 1 or 0, 2)
    sig = mix(sig, mode == "all" and 2 or (mode == "off" and 0 or 1), 3)
    sig = mix(sig, a.removable == true and 1 or 0, 2)
    sig = mix(sig, a.important == true and 1 or 0, 2)
    sig = mix(sig, db.pvpAuras == true and 1 or 0, 2)
    sig = mix(sig, a.friendlyDispel == true and 1 or 0, 2)
    sig = mix(sig, clamp(a.max, 4, 1, P.detail >= 3 and 6 or 4) - 1, 6)
    sig = mix(sig, clamp(a.size, 18, 10, 40) - 10, 31)
    sig = mix(sig, clamp(a.buffSize, 14, 10, 40) - 10, 31)
    sig = mix(sig, clamp(a.crowdSize, 32, 14, 64) - 14, 51)
    local baseW, baseH = NP.BaseSize(P)
    sig = mix(sig, baseW - 40, 361)
    sig = mix(sig, baseH - 4, 37)
    -- (the name widget may not have been styled yet when the aura display is: the setting says what it will be)
    sig = mix(sig, (P.barOn and db.showName == true) and 1 or 0, 2)
    sig = mix(sig, (P.barOn and db.target.arrows == true) and 1 or 0, 2)
    sig = mix(sig, a.position == "below" and 1 or 0, 2)
    sig = mix(sig, (P.detail >= 3 and a.showTime ~= false) and 1 or 0, 2)
    -- the shared expiry display is part of it: a plate that was pooled keeps no old look
    local expiry = ns.Auras.ExpiryMode()
    return mix(sig, expiry == "top" and 2 or (expiry == "off" and 0 or 1), 3)
end

NP.AuraSignature = auraSignature

local function restyleAuras(d, spec)
    d:Restyle(spec)
    return true
end

-- A suspended display resumes on the unit; a running one (created for this plate's unit) follows it or updates.
local function resumeAuras(d, unit)
    if d.suspended then
        d:Resume(unit)
    elseif d.unit == unit then
        d:Update()
    else
        d:SetUnit(unit)
    end
    return true
end

-- The display follows the settings of the plate. `force`: also when nothing but the place of the crowd control icon moved.
function NP.SyncAuras(P, force)
    local d = P.auras
    if not d then
        return
    end
    local sig = auraSignature(P)
    if (force or sig ~= P.auraSig) and C.guard("plates.auras", restyleAuras, d, NP.AuraSpec(P)) == true then
        P.auraSig = sig
    end
end

-- Binds the cast bar and the aura display to the plate's unit, or suspends them when the plate does not use them.
function NP.BindExtras(P)
    local unit = P.unit
    local cast = P.cast
    if cast and castAvailable() then
        ns.Cast.SetUnit(cast, P.castOn and unit or nil)
    end
    local d = P.auras
    if d then
        if P.aurasOn and unit then
            NP.SyncAuras(P)
            C.guard("plates.auras", resumeAuras, d, unit)
        else
            d:Suspend()
        end
    end
    if NP.DotBind then
        NP.DotBind(P)
    end
end

function NP.UnbindExtras(P)
    NP.ClearCastTarget(P)
    NP.ClearClass(P)
    P.scaledUp = false
    P.hover:SetAlpha(0)
    local cast = P.cast
    if cast and castAvailable() then
        ns.Cast.SetUnit(cast, nil)
    end
    local d = P.auras
    if d then
        d:Suspend()
    end
    if NP.DotUnbind then
        NP.DotUnbind(P)
    end
    NP.UnbindWidgets(P)
end

-- Style -------------------------------------------------------------------------------------------------------------------

-- The distance behind the edge of the plate, as a negative number (a plain 0, never -0, where there is none).
local function neg(v)
    return v > 0 and -v or 0
end

-- The widget kinds a plate releases when its plan holds none of them (their elements show nothing of an older design).
local kindList

-- Switches on what the plan shows, measures what only the elements know, arranges the plan and lets every widget place its
-- element. Returns whether the cast bar or the aura display was wanted and could not be created.
local function acquire(P, plan, metrics)
    local handles, off = P.handles, metrics.off
    local widgets = plan.widgets
    local detail = P.detail
    local cast, auras = false, false
    metrics.plan = plan -- the aura display asks it whether the design holds a crowd control icon
    for id in pairs(off) do
        off[id] = nil
    end
    for i = 1, #widgets do
        local inst = widgets[i]
        local spec = NP.Widgets.Get(inst.kind)
        local handle
        -- a kind that needs a higher detail than the plate has counts as off (the legacy design leaves those out itself)
        -- (and a kind whose breaker is open counts as off, so nothing of it stays visible)
        if inst.enabled and inst.visible and not (spec.minDetail and detail < spec.minDetail) and not C.broken[spec.guardKey] then
            if spec.Acquire then
                handle = spec.Acquire(P, inst, metrics)
            else
                handle = P -- nothing to switch on
            end
            if not handle then
                cast = cast or inst.kind == "castbar"
                auras = auras or inst.kind == "auras"
            end
        end
        handles[inst.id] = handle
        if not handle then
            off[inst.id] = true
            if spec.Release then
                spec.Release(P, inst)
            end
        end
    end
    return cast, auras
end

-- A design that does not compile is a mistake of the code. A plate that was styled before for this very view keeps its plan and
-- its look and carries on; a plate that never was (or whose last look was for another view: a pooled plate) has nothing right to
-- show, so its bind fails (the module's own way: the client keeps the plate).
local function styledForView(P)
    return P.plan ~= nil and P.styledMode == P.mode and P.styledHostile == P.hostile
end

local function noPlan(P, text)
    if styledForView(P) then
        return
    end
    error("nameplates: " .. tostring(text), 0)
end

-- The place of the number of the DoT forecast on this plate: bar plates of hostile units only, from the DoT module's setting.
local function dotPlaceOf(P)
    return (P.mode == "bar" and P.hostile) and NP.DotNumberPlace() or nil
end

-- Applies settings, theme, scale and performance detail to one frame. Never a hot path, but it runs for every bound plate on a
-- settings change. Distances are root units: the plan (Legacy.lua) says where every part stands, "up" counts from the upper edge
-- of the bar, "down" from its lower edge, the sides from the side edges.
function NP.Style(P)
    local db = NP.M.db
    local mode = P.mode
    local bar = mode == "bar"
    local detail = clamp(k.plateDetail, 2, 1, 3)
    detail = detail - detail % 1

    -- the plan of this view first: when it does not exist the plate is left as it was. An element that cannot be created is
    -- tried again on every style; one whose breaker is open is not tried and gives the plate the layout it has without it.
    local oldDetail = P.detail
    P.detail = detail
    P.noCast = not P.cast and C.broken["plates.cast"] == true
    P.noAuras = not P.auras and C.broken["plates.auras"] == true
    local plan, kinds, run, used = NP.PlanFor(P)
    if not plan then
        P.detail = oldDetail
        return noPlan(P, kinds)
    end

    -- the base surface of the plate: the size of the design's bar (the flat settings when it has none); every reader below takes it
    -- from P.baseW / P.baseH
    local oldBaseW, oldBaseH = P.baseW, P.baseH
    local w, h = NP.SetBase(P, plan, bar)

    P.barOn = bar
    P.colorLevel = nil -- the level colour depends on the player's level, which may have changed
    P:SetSize(w, h)
    -- the plate of the target is drawn larger; UpdateTarget switches that on
    P.tscale = bar and clamp(sub(db, "target").scale, 1, 1, 1.5) or 1
    P.scaledUp = false
    NP.ApplyScale(P)
    P.threatOn = bar and P.hostile and sub(db, "threat").enabled == true
    P.classColors = db.classColors == true
    P.dim = clamp(db.nonTargetAlpha, 1, 0.1, 1)
    if P.dim >= 0.999 then
        P:SetAlpha(1)
        P.alphaSecret = false -- (Update.lua keeps this flag: true exactly while the alpha of the plate came from a secret boolean)
    end

    local metrics = P.metrics
    if not metrics then
        metrics = { sizes = {}, off = {} }
        P.metrics, P.handles = metrics, {}
    end
    metrics.w, metrics.h = w, h
    -- a cast bar or an aura display that cannot be created gives the plate the layout it has without it
    for pass = 1, 2 do
        local failedCast, failedAuras = acquire(P, plan, metrics)
        if pass == 2 or not (failedCast or failedAuras) then
            break
        end
        local wasCast, wasAuras = P.noCast, P.noAuras
        P.noCast, P.noAuras = wasCast or failedCast, wasAuras or failedAuras
        local second, secondKinds, secondRun, secondUsed = NP.PlanFor(P)
        if not second then
            -- undo the first pass: the elements go back to what the plate's own plan shows, as the first failure path does
            P.noCast, P.noAuras, P.detail = wasCast, wasAuras, oldDetail
            if oldBaseW then
                P.baseW, P.baseH = oldBaseW, oldBaseH
                P:SetSize(oldBaseW, oldBaseH)
                metrics.w, metrics.h = oldBaseW, oldBaseH
            end
            if styledForView(P) then
                -- what only the first pass's plan holds goes off again (as after any style), then the old plan is switched back on
                local had = {}
                for _, inst in ipairs(P.plan.widgets) do
                    had[inst.kind] = true
                end
                for _, inst in ipairs(plan.widgets) do
                    local spec = NP.Widgets.Get(inst.kind)
                    if not had[inst.kind] and spec.Release then
                        spec.Release(P, inst)
                    end
                end
                acquire(P, P.plan, metrics)
            end
            return noPlan(P, secondKinds)
        end
        plan, kinds, run, used = second, secondKinds, secondRun, secondUsed
        w, h = NP.SetBase(P, plan, bar)
        P:SetSize(w, h)
        metrics.w, metrics.h = w, h
    end
    P.plan = plan
    local all = kindList
    if not all then
        all = NP.Widgets.Kinds()
        kindList = all
    end
    for i = 1, #all do
        if not kinds[all[i]] then
            local spec = NP.Widgets.Get(all[i])
            if spec.Release then
                spec.Release(P, nil)
            end
        end
    end

    -- the events follow what the plan shows (NP.LegacyEvents, extended by the kinds that listen); the kinds get them by dispatch
    P.eventNames, P.dispatch = run.events, run.dispatch

    -- sizes only the elements know (the tables of the plate are reused)
    local widgets, handles, sizes = plan.widgets, P.handles, metrics.sizes
    for _, size in pairs(sizes) do
        size.w, size.h = nil, nil
    end
    for i = 1, #widgets do
        local inst = widgets[i]
        local spec = NP.Widgets.Get(inst.kind)
        if spec.Measure and handles[inst.id] then
            local size = sizes[inst.id]
            if not size then
                size = {}
                sizes[inst.id] = size
            end
            size.w, size.h = spec.Measure(P, handles[inst.id], inst, metrics)
        end
    end
    -- the layout keeps the room for the number of the DoT forecast free behind the right row and says where it starts
    P.dotPlace = dotPlaceOf(P)
    metrics.tailRight = NP.DotReserve(P.dotPlace)
    local rects, boxes = NP.Layout.Arrange(plan, metrics)
    P.rects, P.boxes = rects, boxes
    P.dotShift = (metrics.tailX or metrics.w) - metrics.w
    for i = 1, #widgets do
        local inst = widgets[i]
        local rect = rects[inst.id]
        local spec = NP.Widgets.Get(inst.kind)
        if rect.shown then
            if spec.Apply then
                spec.Apply(P, handles[inst.id], inst, rect, metrics)
            end
        elseif spec.Park then
            spec.Park(P, handles[inst.id], inst, rect, metrics)
        end
    end

    -- click area (name and bar) and stacking bounds (everything drawn), both plain regions without mouse input
    local box = boxes.hit
    local hit = P.hit
    hit:ClearAllPoints()
    if bar then
        hit:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", neg(box.l), neg(box.b))
        hit:SetPoint("TOPRIGHT", P, "TOPRIGHT", box.r, box.t)
    else
        -- a name plate: the name is wider than the frame
        hit:SetPoint("TOPLEFT", P, "TOPLEFT", neg(box.l), box.t)
        hit:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", box.r, neg(box.b))
    end
    box = boxes.stack
    local extent = P.extent
    extent:ClearAllPoints()
    extent:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", neg(box.l), -box.b)
    extent:SetPoint("TOPRIGHT", P, "TOPRIGHT", box.r, box.t)
    -- what the plate draws around the bar on every side (the example plate of the settings page fits itself to it)
    box = boxes.visual
    P.extL, P.extR, P.extT, P.extB = box.l, box.r, box.t, box.b
    if NP.DotStyle then
        NP.DotStyle(P, w, h)
    end
    -- styled: only now does the plate count as up to date
    P.styleVer = NP.version
    P.styledMode, P.styledHostile, P.styledDetail = mode, P.hostile, detail
    P.styledDesign = used -- (the design the plan was built from, as PlanFor used it: the frame restyles when its unit picks another)
end

-- Colours the frame caches are dropped when the palette changed.
function NP.ResetColors(P)
    P.cr, P.cg, P.cb = nil, nil, nil
    P.nameR, P.nameRg, P.nameRb = nil, nil, nil
    P.levelR, P.levelRg, P.levelRb, P.colorLevel = nil, nil, nil, nil
end
