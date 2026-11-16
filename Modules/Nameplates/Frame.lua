local ADDON, ns = ...

local C, D, Pixel, Perf, NP = ns.C, ns.D, ns.Pixel, ns.Perf, ns.NP

local type = type
local CreateFrame = CreateFrame
local px = Pixel.px
local k = Perf.k

-- The ZenialUI plate frame: a plain, non-secure frame that is parented to the client's plate, anchored to the plate's
-- centre and never measured against it. One frame per visible plate, taken from a pool and bound to a unit.
-- Layout (root units, centre = the plate's centre):
--   health bar with hairline border, name above it, level to the left of the name, health text in the bar,
--   the auras above the name (debuffs in the lower row, buffs in the row above it), the raid marker above those,
--   the cast bar below the bar with the cast target under it, one large crowd control icon left of the bar.
-- Two plain child frames carry no art and take no mouse: `hit` (name and bar: the click area handed to the client,
-- Click.lua) and `extent` (everything the plate draws: the stacking bounds).

local LEVEL_W = 28 -- room for the level text left of the name
local NAME_H = 14  -- height reserved for one line of name text
local RAID_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"
local SIDES = { "top", "bottom", "left", "right" }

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

    -- no mouse on any of them: the client's plate takes the clicks, `hit` only says where
    P.hit = CreateFrame("Frame", nil, P)
    P.extent = CreateFrame("Frame", nil, P)

    -- target highlight: one frame whose alpha is driven by the (possibly secret) "is target" flag
    local hl = CreateFrame("Frame", nil, P)
    hl:SetFrameLevel(P:GetFrameLevel() + 15)
    hl:SetAlpha(0)
    P.hl, P.lines = hl, {}
    for i = 1, #SIDES do
        P.lines[SIDES[i]] = hl:CreateTexture(nil, "OVERLAY")
    end
    P.arrowL = hl:CreateTexture(nil, "OVERLAY")
    P.arrowR = hl:CreateTexture(nil, "OVERLAY")
    D.setIcon(P.arrowL, "right")
    D.setIcon(P.arrowR, "left")
    return P
end

-- Scale ----------------------------------------------------------------------------------------------------------------

-- With SetIgnoreParentScale the frame's own scale is its effective scale, so it takes the root's effective scale.
-- Without it the scale is computed without reading the plate: the root's own scale (root effective / UIParent
-- effective) on the assumption that the client gives the plate the scale of UIParent.
function NP.ApplyScale(P)
    local s = clamp(NP.M.db.scale, 1, 0.5, 2)
    local root = ns.Root
    local base = P.ignoreScale and root:GetEffectiveScale() or root:GetScale()
    if type(base) ~= "number" or base <= 0 then
        base = 1
    end
    P:SetScale(base * s)
end

-- Name and classification badge ------------------------------------------------------------------------------------------

local BADGE = 14

-- The name sits centred above the bar. With the level shown it starts after the level, left-aligned. An elite, rare or
-- boss unit puts its badge directly before the name: the name then starts after the badge, left-aligned (the width of
-- a name is never measured, so it cannot be centred around the badge).
function NP.PlaceName(P, w)
    w = w or clamp(NP.M.db.width, 120, 40, 400)
    local name = P.nameText
    name:ClearAllPoints()
    if not P.barOn then
        name:SetPoint("CENTER", P, "CENTER", 0, 0)
        name:SetWidth(w + 60)
        name:SetJustifyH("CENTER")
        return
    end
    local badge = P.classKind and P.classBadge
    if badge then
        local lead = P.showLevel and LEVEL_W or 0
        badge:ClearAllPoints()
        badge:SetSize(BADGE, BADGE)
        badge:SetPoint("BOTTOMLEFT", P, "TOPLEFT", lead, px(2))
        name:SetPoint("BOTTOMLEFT", badge, "BOTTOMRIGHT", px(2), 0)
        name:SetWidth(math.max(w - lead - BADGE - px(2), 20))
        name:SetJustifyH("LEFT")
    elseif P.showLevel then
        -- after the level, left-aligned, up to the right end of the bar: centred between two level widths the name
        -- had room for a handful of letters
        name:SetPoint("BOTTOMLEFT", P, "TOPLEFT", LEVEL_W, px(2))
        name:SetWidth(math.max(w - LEVEL_W, 20))
        name:SetJustifyH("LEFT")
    else
        name:SetPoint("BOTTOM", P, "TOP", 0, px(2))
        name:SetWidth(w)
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

-- Extras: cast bar and auras --------------------------------------------------------------------------------------------

local function createCast(P)
    return ns.Cast.Create(P, NP.castCfg, { owner = NP.OWNER })
end

-- A display needs a unit token to be created with; a plate without a unit suspends it at once (IDLE_UNIT is only that
-- placeholder, a suspended display listens to nothing).
local function createAuras(P)
    local d = ns.Auras.Attach(P, P.unit or NP.IDLE_UNIT, NP.AuraSpec(P))
    if d and not P.unit then
        d:Suspend()
    end
    return d
end

local function castAvailable()
    local Cast = ns.Cast
    return type(Cast) == "table" and type(Cast.Create) == "function" and type(Cast.SetUnit) == "function"
end

local function aurasAvailable()
    local A = ns.Auras
    return type(A) == "table" and type(A.Attach) == "function"
end

-- The cast bar takes the colours of the target cast bar of the castbars module when it exists.
NP.castCfg = { width = 120, height = 10, icon = "left", showName = true, showTime = false, showShield = true,
    flashOnInterrupt = false, colorCast = { 1, 1, 1 }, colorChannel = { 1, 1, 1 }, colorShielded = { 1, 1, 1 } }

local function copyColor(into, from, key)
    local c = into[key]
    if type(from) == "table" and type(from[1]) == "number" and type(from[2]) == "number"
        and type(from[3]) == "number" then
        c[1], c[2], c[3] = from[1], from[2], from[3]
    else
        c[1], c[2], c[3] = D.color(key == "colorCast" and "accent" or (key == "colorChannel" and "info" or "muted"))
    end
end

local function refreshCastCfg(db, w, detail)
    local cfg = NP.castCfg
    cfg.width, cfg.height = w, clamp(db.castbar.height, 10, 4, 30)
    cfg.showTime = detail >= 3
    local profile = ns.DB.profile
    local cb = profile and profile.modules and profile.modules.castbars
    local source = cb and cb.target
    copyColor(cfg, source and source.colorCast, "colorCast")
    copyColor(cfg, source and source.colorChannel, "colorChannel")
    copyColor(cfg, source and source.colorShielded, "colorShielded")
    return cb and cb.emphasizeEnemy == true
end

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

local function debuffMode(db)
    local mode = db.auras.debuffs
    if mode == "all" or mode == "off" then
        return mode
    end
    return "own"
end

-- True when the plate shows any aura at all.
local function aurasWanted(P, db)
    local a = db.auras
    if P.hostile then
        return debuffMode(db) ~= "off" or a.removable == true or a.important == true or db.pvpAuras == true
    end
    return a.friendlyDispel == true
end

-- Where the crowd control icon sits: left of the bar, vertically centred on name and bar (relative to the plate).
local function crowdPlace(P, db)
    local h = clamp(db.height, 12, 4, 40)
    local nameBlock = (P.barOn and P.showName) and (NAME_H + px(2)) or 0
    local arrows = (P.barOn and db.target.arrows == true) and (clamp(h + 4, 12, 10, 20) + px(3)) or 0
    return { point = "RIGHT", relPoint = "LEFT", x = -(px(4) + arrows), y = nameBlock / 2 }
end

function NP.AuraSpec(P)
    local db = NP.M.db
    local a = db.auras
    local detail = P.detail or k.plateDetail
    local cap = detail >= 3 and 6 or 4
    local size = clamp(a.size, 18, 10, 40)
    local count = clamp(a.max, 4, 1, cap)
    local w = clamp(db.width, 120, 40, 400)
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
                size = clamp(a.crowdSize, 32, 14, 64), showTime = true, place = crowdPlace(P, db) }
        end
    else
        groups[1] = { key = "dispel", filter = "HARMFUL|RAID_PLAYER_DISPELLABLE", max = count, size = size,
            border = "harmful", order = 1, forceNew = false }
    end
    -- rowWidth: no row is wider than the plate; the next icon wraps to a row above
    return { groups = groups, size = size, spacing = 2, rowWidth = w, growth = "RIGHT_UP", kind = "group",
        showTime = detail >= 3, showStacks = false, dispelBorder = false, tooltips = false, cancelable = false }
end

-- Everything the spec depends on in one number (no table, no string): a plate that is bound again compares it.
local function mix(sig, value, range)
    return sig * range + (value - value % 1)
end

local function auraSignature(P)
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
    sig = mix(sig, clamp(db.width, 120, 40, 400) - 40, 361)
    sig = mix(sig, clamp(db.height, 12, 4, 40) - 4, 37)
    sig = mix(sig, (P.barOn and P.showName) and 1 or 0, 2)
    sig = mix(sig, (P.barOn and db.target.arrows == true) and 1 or 0, 2)
    -- the shared expiry display is part of it: a plate that was pooled keeps no old look
    local expiry = ns.Auras.ExpiryMode()
    return mix(sig, expiry == "top" and 2 or (expiry == "off" and 0 or 1), 3)
end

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

-- The display follows the settings of the plate.
function NP.SyncAuras(P)
    local d = P.auras
    if not d then
        return
    end
    local sig = auraSignature(P)
    if sig ~= P.auraSig and C.guard("plates.auras", restyleAuras, d, NP.AuraSpec(P)) == true then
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
end

-- Style -------------------------------------------------------------------------------------------------------------------

local function place(region, point, relative, relativePoint, x, y)
    region:ClearAllPoints()
    region:SetPoint(point, relative, relativePoint, x, y)
end

local function styleHighlight(P, bar, w, h, db)
    local outline = bar and db.target.outline == true
    local arrows = bar and db.target.arrows == true
    P.hlOn = outline or arrows
    local hl = P.hl
    hl:SetShown(P.hlOn)
    if not P.hlOn then
        return
    end
    local o, t = px(1), px(2)
    hl:ClearAllPoints()
    hl:SetPoint("TOPLEFT", P, "TOPLEFT", -o, o)
    hl:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", o, -o)
    local lines = P.lines
    local r, g, b = D.color("accent")
    for i = 1, #SIDES do
        lines[SIDES[i]]:ClearAllPoints()
        lines[SIDES[i]]:SetColorTexture(r, g, b, 1)
        lines[SIDES[i]]:SetShown(outline)
    end
    lines.top:SetPoint("TOPLEFT", hl, "TOPLEFT", 0, 0)
    lines.top:SetPoint("TOPRIGHT", hl, "TOPRIGHT", 0, 0)
    lines.top:SetHeight(t)
    lines.bottom:SetPoint("BOTTOMLEFT", hl, "BOTTOMLEFT", 0, 0)
    lines.bottom:SetPoint("BOTTOMRIGHT", hl, "BOTTOMRIGHT", 0, 0)
    lines.bottom:SetHeight(t)
    lines.left:SetPoint("TOPLEFT", hl, "TOPLEFT", 0, -t)
    lines.left:SetPoint("BOTTOMLEFT", hl, "BOTTOMLEFT", 0, t)
    lines.left:SetWidth(t)
    lines.right:SetPoint("TOPRIGHT", hl, "TOPRIGHT", 0, -t)
    lines.right:SetPoint("BOTTOMRIGHT", hl, "BOTTOMRIGHT", 0, t)
    lines.right:SetWidth(t)
    local size = clamp(h + 4, 12, 10, 20)
    for _, arrow in ipairs({ P.arrowL, P.arrowR }) do
        arrow:SetSize(size, size)
        arrow:SetVertexColor(r, g, b)
        arrow:SetShown(arrows)
    end
    place(P.arrowL, "RIGHT", P, "LEFT", -px(3), 0)
    place(P.arrowR, "LEFT", P, "RIGHT", px(3), 0)
end

-- The line under the cast bar with the target of the spell. Text only: the client's value goes to SetText unread.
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
        fs:ClearAllPoints()
        fs:SetPoint("TOP", cast, "BOTTOM", 0, -px(1))
        fs:SetWidth(w)
        fs:Show()
    else
        fs:Hide()
    end
end

local function styleCast(P, bar, w, db, detail)
    local Cast = ns.Cast
    P.castOn = bar and detail >= 2 and db.castbar.enabled == true and castAvailable()
    P.castTargetOn = false
    local emphasisOn = refreshCastCfg(db, w, detail)
    if P.castOn and not P.cast then
        P.cast = C.guard("plates.cast", createCast, P)
    end
    local cast = P.cast
    if not cast then
        P.castOn = false
        return
    end
    if not P.castOn then
        if castAvailable() then
            Cast.SetUnit(cast, nil)
        end
        cast:Hide()
        styleCastTarget(P, cast, w)
        return
    end
    P.castTargetOn = db.castbar.targetName == true
    styleCastTarget(P, cast, w)
    local cfg = NP.castCfg
    cast:ClearAllPoints()
    cast:SetPoint("TOPLEFT", P, "BOTTOMLEFT", 0, -px(3))
    Cast.Style(cast, cfg)
    Cast.SetSize(cast, w, cfg.height)
    Cast.SetEmphasis(cast, P.hostile and (emphasisOn or db.castbar.large == true))
end

local function styleAuras(P, bar, db, detail, y)
    P.aurasOn = bar and detail >= 2 and aurasWanted(P, db) and aurasAvailable()
    if P.aurasOn and not P.auras then
        P.auras = C.guard("plates.auras", createAuras, P)
        P.auraSig = P.auras and auraSignature(P) or nil
    end
    local d = P.auras
    if not d then
        P.aurasOn = false
        return
    end
    if not P.aurasOn then
        d.frame:Hide()
        return
    end
    NP.SyncAuras(P)
    d:SetAnchor(P, "TOPLEFT", 0, y)
    d.frame:Show()
end

-- Applies settings, theme, scale and performance detail to one frame. Never a hot path.
function NP.Style(P)
    local db = NP.M.db
    local mode = P.mode
    local bar = mode == "bar"
    local detail = clamp(k.plateDetail, 2, 1, 3)
    detail = detail - detail % 1
    local w = clamp(db.width, 120, 40, 400)
    local h = clamp(db.height, 12, 4, 40)
    P.detail, P.styleVer, P.barOn = detail, NP.version, bar
    P.colorLevel = nil -- the level colour depends on the player's level, which may have changed
    P.styledMode, P.styledHostile, P.styledDetail = mode, P.hostile, detail
    P:SetSize(w, h)
    NP.ApplyScale(P)

    local Text = ns.UF and ns.UF.Text
    P.showName = (not bar) or db.showName == true
    P.showLevel = bar and detail >= 2 and db.showLevel == true
    P.showHealthText = bar and detail >= 2 and db.healthText ~= "none" and Text ~= nil and Text.available == true
    P.healthRender = Text and Text.Health(db.healthText) or nil
    P.raidOn = bar and db.raidTarget == true
    P.threatOn = bar and P.hostile and db.threat.enabled == true
    P.classColors = db.classColors == true
    P.dim = clamp(db.nonTargetAlpha, 1, 0.1, 1)
    if P.dim >= 0.999 then
        P:SetAlpha(1)
    end

    P.bar:SetShown(bar)
    P.border:SetShown(bar)

    -- name, level and health text
    D.font(P.nameText, "strong", bar and "small" or "body", "theme")
    D.font(P.levelText, "number", "small", "theme")
    D.font(P.healthText, "number", "tiny", "theme")
    local name = P.nameText
    P.classOn = bar and detail >= 2 and db.highlightElite == true
    if not P.classOn and P.classKind then
        NP.ClearClass(P, true)
    end
    NP.PlaceName(P, w)
    name:SetShown(P.showName)
    NP.StyleClassBorder(P)
    place(P.levelText, "BOTTOMLEFT", P, "TOPLEFT", 0, px(2))
    P.levelText:SetWidth(LEVEL_W)
    P.levelText:SetJustifyH("LEFT")
    P.levelText:SetShown(P.showLevel)
    place(P.healthText, "CENTER", P, "CENTER", 0, 0)
    P.healthText:SetWidth(w)
    P.healthText:SetJustifyH("CENTER")
    P.healthText:SetShown(P.showHealthText)

    -- stack above the bar: name, auras, raid marker
    local nameBlock = (bar and P.showName) and NAME_H or 0
    local auraY = px(2) + nameBlock
    styleHighlight(P, bar, w, h, db)
    styleCast(P, bar, w, db, detail)
    -- the events follow what the plate shows: the cast target needs the casts of the unit
    if not bar then
        P.eventNames = NP.EV_NAME
    elseif P.castTargetOn then
        P.eventNames = detail >= 2 and NP.EV_FULL_CAST or NP.EV_BASIC_CAST
    else
        P.eventNames = detail >= 2 and NP.EV_FULL or NP.EV_BASIC
    end
    styleAuras(P, bar, db, detail, auraY)
    -- the rows of auras take the height their display needs (both rows, the largest case)
    local auraBlock = 0
    if P.aurasOn then
        local _, rows = P.auras:Size()
        auraBlock = (rows or 0) + 3
    end
    local raidSize = clamp(h * 1.6, 16, 14, 24)
    P.raidIcon:SetSize(raidSize, raidSize)
    place(P.raidIcon, "BOTTOM", P, "TOP", 0, auraY + auraBlock + px(2))
    if not P.raidOn then
        P.raidIcon:Hide()
    end
    -- quest mark: right of the bar at the height of the name
    P.questOn = bar and P.hostile and detail >= 2 and db.questMark == true
    local qsize = clamp(NAME_H, 14, 10, 20)
    P.quest:SetSize(qsize, qsize)
    local qr, qg, qb = D.color("accent")
    P.quest:SetVertexColor(qr, qg, qb)
    place(P.quest, "BOTTOMLEFT", P, "TOPRIGHT", px(2), px(2))
    if not P.questOn then
        P.quest:Hide()
    end

    -- click area (name and bar) and stacking bounds (everything drawn), both plain regions without mouse input
    local top = (bar and P.showName) and (px(2) + NAME_H) or 0
    local hit = P.hit
    hit:ClearAllPoints()
    if bar then
        hit:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", 0, 0)
        hit:SetPoint("TOPRIGHT", P, "TOPRIGHT", 0, top)
    else
        -- a name plate: the name is wider than the frame
        hit:SetPoint("TOPLEFT", P, "TOPLEFT", -30, 0)
        hit:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", 30, 0)
    end
    local up = math.max(top, P.aurasOn and (auraY + auraBlock) or 0,
        P.raidOn and (auraY + auraBlock + px(2) + raidSize) or 0)
    local down = P.castOn and (px(3) + clamp(db.castbar.height, 10, 4, 30) + (P.castTargetOn and px(12) or 0)) or 0
    local extent = P.extent
    extent:ClearAllPoints()
    extent:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", 0, -down)
    extent:SetPoint("TOPRIGHT", P, "TOPRIGHT", 0, up)
    if NP.DotStyle then
        NP.DotStyle(P, w, h)
    end
end

-- Colours the frame caches are dropped when the palette changed.
function NP.ResetColors(P)
    P.cr, P.cg, P.cb = nil, nil, nil
    P.nameR, P.nameRg, P.nameRb = nil, nil, nil
    P.levelR, P.levelRg, P.levelRb, P.colorLevel = nil, nil, nil, nil
end
