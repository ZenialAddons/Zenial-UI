local ADDON, ns = ...

local C, D, Pixel, Perf, NP = ns.C, ns.D, ns.Pixel, ns.Perf, ns.NP

local type = type
local CreateFrame = CreateFrame
local px = Pixel.px
local k = Perf.k

-- The ZenialUI plate frame: a plain, non-secure frame that is parented to the client's plate, anchored to the plate's
-- centre and never measured against it. One frame per visible plate, taken from a pool and bound to a unit.
-- Layout (root units, centre = the plate's centre). The blocks have fixed places that the settings choose between and
-- that never overlap (NP.Style stacks them once per style change):
--   above the bar, from the bar upwards: name, cast bar, aura rows, crowd control icon, raid marker (each only when
--   its setting puts it above); below the bar, downwards: cast bar with the cast target line, name, aura rows;
--   left and right of the bar, outwards: target arrows, crowd control icon, raid marker (the marker is outermost); the
--   quest mark and the DoT forecast give way to what stands on the right.
--   The name can also sit inside the bar; the level stands beside the name, the health text inside the bar.
-- Two plain child frames carry no art and take no mouse: `hit` (name and bar: the click area handed to the client,
-- Click.lua) and `extent` (everything the plate draws: the stacking bounds).

local LEVEL_W = 28 -- room for the level text left of the name
local NAME_H = 14  -- height reserved for one line of name text (size "normal")
local NAME_OVER = 40 -- how far a name that is not shortened reaches over each side of the bar
local NUM_W = 36   -- room for the number of the DoT forecast
-- name sizes: font size key and the height of the line
local NAME_SIZES = { small = { font = "tiny", h = 12 }, normal = { font = "small", h = NAME_H }, large = { font = "label", h = 16 } }
-- width of the health text per format
local HEALTH_W = { percent = 34, current = 38, both = 70, deficit = 42 }
local HEALTH_FORMATS = { none = true, percent = true, current = true, both = true, deficit = true }
local POS_NAME = { above = true, inside = true, below = true }
local POS_HEALTH = { left = true, center = true, right = true }
local POS_RAID = { above = true, left = true, right = true }
local POS_CROWD = { above = true, left = true, right = true }
local COLORS_NAME = { default = true, white = true, class = true, reaction = true }
local ICON_SIDES = { left = true, right = true, off = true }
local EMPTY = {}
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

    -- hover highlight: a light outline whose alpha follows "is under the mouse pointer" (Update.lua, UpdateHover)
    local hv = CreateFrame("Frame", nil, P)
    hv:SetFrameLevel(P:GetFrameLevel() + 14)
    hv:SetAlpha(0)
    hv:Hide()
    P.hover, P.hoverLines = hv, {}
    for i = 1, #SIDES do
        P.hoverLines[SIDES[i]] = hv:CreateTexture(nil, "OVERLAY")
    end
    P.tscale, P.scaledUp = 1, false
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
    P:SetScale(base * s)
end

-- Name and classification badge ------------------------------------------------------------------------------------------

local BADGE = 14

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
    w = w or clamp(NP.M.db.width, 120, 40, 400)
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
    local badge = P.classKind and P.classBadge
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

-- Extras: cast bar and auras --------------------------------------------------------------------------------------------

local function createCast(P)
    return ns.Cast.Create(P, NP.castCfg, { owner = NP.OWNER })
end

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
    local cb = db.castbar
    cfg.width, cfg.height = w, clamp(cb.height, 10, 4, 30)
    -- the time of the cast only at the performance level "Visual", as before the setting existed
    cfg.showTime = detail >= 3 and cb.showTime ~= false
    cfg.showName = cb.showName ~= false
    local side = pick(ICON_SIDES, cb.icon, "left")
    cfg.icon = side == "off" and "none" or side
    local profile = ns.DB.profile
    local shared = profile and profile.modules and profile.modules.castbars
    local source = shared and shared.target
    copyColor(cfg, source and source.colorCast, "colorCast")
    copyColor(cfg, source and source.colorChannel, "colorChannel")
    copyColor(cfg, source and source.colorShielded, "colorShielded")
    return shared and shared.emphasizeEnemy == true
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

-- Where the crowd control icon sits (relative to the plate): the plate owns the table, NP.Style writes the place into it
-- (left or right of the bar, vertically centred on name and bar, or above the bar) and restyles the display when it moved.
local function crowdPlace(P)
    local place = P.ccPlace
    if not place then
        place = { point = "RIGHT", relPoint = "LEFT", x = -px(4), y = 0 }
        P.ccPlace = place
    end
    return place
end

function NP.AuraSpec(P)
    local db = NP.M.db
    local a = db.auras
    local detail = P.detail or k.plateDetail
    local below = a.position == "below"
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
    sig = mix(sig, a.position == "below" and 1 or 0, 2)
    sig = mix(sig, (P.detail >= 3 and a.showTime ~= false) and 1 or 0, 2)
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
end

-- Style -------------------------------------------------------------------------------------------------------------------

local function place(region, point, relative, relativePoint, x, y)
    region:ClearAllPoints()
    region:SetPoint(point, relative, relativePoint, x, y)
end

local function styleHighlight(P, bar, w, h, db)
    local target = sub(db, "target")
    local outline = bar and target.outline == true
    local arrows = bar and target.arrows == true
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

-- The light outline of the plate under the mouse pointer: one pixel wide, outside the bar. Its alpha follows the pointer
-- (UpdateHover); the frame is only shown while the setting is on and the performance level is not "Performance".
local function styleHover(P, bar, db, detail)
    P.hoverOn = bar and detail >= 2 and db.hoverHighlight == true
    local hv = P.hover
    hv:SetAlpha(0)
    hv:SetShown(P.hoverOn)
    if not P.hoverOn then
        return
    end
    local o, t = px(1), px(1)
    hv:ClearAllPoints()
    hv:SetPoint("TOPLEFT", P, "TOPLEFT", -o, o)
    hv:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", o, -o)
    local lines = P.hoverLines
    local r, g, b = D.color("text")
    for i = 1, #SIDES do
        lines[SIDES[i]]:ClearAllPoints()
        lines[SIDES[i]]:SetColorTexture(r, g, b, 1)
    end
    lines.top:SetPoint("TOPLEFT", hv, "TOPLEFT", 0, 0)
    lines.top:SetPoint("TOPRIGHT", hv, "TOPRIGHT", 0, 0)
    lines.top:SetHeight(t)
    lines.bottom:SetPoint("BOTTOMLEFT", hv, "BOTTOMLEFT", 0, 0)
    lines.bottom:SetPoint("BOTTOMRIGHT", hv, "BOTTOMRIGHT", 0, 0)
    lines.bottom:SetHeight(t)
    lines.left:SetPoint("TOPLEFT", hv, "TOPLEFT", 0, -t)
    lines.left:SetPoint("BOTTOMLEFT", hv, "BOTTOMLEFT", 0, t)
    lines.left:SetWidth(t)
    lines.right:SetPoint("TOPRIGHT", hv, "TOPRIGHT", 0, -t)
    lines.right:SetPoint("BOTTOMRIGHT", hv, "BOTTOMRIGHT", 0, t)
    lines.right:SetWidth(t)
end

-- The line under (or over) the cast bar with the target of the spell. Text only: the client's value goes to SetText unread.
-- Where it sits follows the cast bar (NP.Style anchors it).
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

-- Switches the cast bar on or off and gives it its look and size; where it sits is decided by NP.Style.
local function styleCast(P, bar, w, db, detail)
    local Cast = ns.Cast
    local cb = sub(db, "castbar")
    P.castOn = bar and detail >= 2 and cb.enabled == true and castAvailable()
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
    P.castTargetOn = cb.targetName == true
    styleCastTarget(P, cast, w)
    local cfg = NP.castCfg
    Cast.Style(cast, cfg)
    Cast.SetSize(cast, w, cfg.height)
    Cast.SetEmphasis(cast, P.hostile and (emphasisOn or cb.large == true))
end

-- Switches the aura display on or off and brings its spec up to date; where it sits is decided by NP.Style.
local function styleAuras(P, bar, db, detail)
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
end

-- Applies settings, theme, scale and performance detail to one frame, and works out where every block goes. Never a hot path.
-- Distances are root units: "up" counts from the upper edge of the bar, "down" from its lower edge, the sides from the side
-- edges.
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
    -- the plate of the target is drawn larger; UpdateTarget switches that on
    P.tscale = bar and clamp(sub(db, "target").scale, 1, 1, 1.5) or 1
    P.scaledUp = false
    NP.ApplyScale(P)

    local Text = ns.UF and ns.UF.Text
    local nm, au, cb = sub(db, "name"), sub(db, "auras"), sub(db, "castbar")
    local format = pick(HEALTH_FORMATS, db.healthText, "percent")
    local namePos = pick(POS_NAME, nm.position, "above")
    local nameSize = NAME_SIZES[nm.size] or NAME_SIZES.normal
    local nameH = nameSize.h
    P.showName = (not bar) or db.showName == true
    P.showLevel = bar and detail >= 2 and db.showLevel == true
    P.levelRight = db.levelPosition == "right"
    P.showHealthText = bar and detail >= 2 and format ~= "none" and Text ~= nil and Text.available == true
    P.healthRender = Text and Text.Health(format == "both" and "current-percent" or format) or nil
    P.nameColorMode = bar and pick(COLORS_NAME, nm.color, "default") or "default"
    P.raidOn = bar and db.raidTarget == true
    P.threatOn = bar and P.hostile and sub(db, "threat").enabled == true
    P.classColors = db.classColors == true
    P.dim = clamp(db.nonTargetAlpha, 1, 0.1, 1)
    if P.dim >= 0.999 then
        P:SetAlpha(1)
    end

    P.bar:SetShown(bar)
    P.border:SetShown(bar)

    D.font(P.nameText, "strong", bar and nameSize.font or "body", "theme")
    D.font(P.levelText, "number", "small", "theme")
    D.font(P.healthText, "number", "tiny", "theme")
    local name = P.nameText
    P.classOn = bar and detail >= 2 and db.highlightElite == true
    if not P.classOn and P.classKind then
        NP.ClearClass(P, true)
    end
    NP.StyleClassBorder(P)
    styleHighlight(P, bar, w, h, db)
    styleHover(P, bar, db, detail)
    styleCast(P, bar, w, db, detail)
    -- the events follow what the plate shows: the cast target needs the casts of the unit
    if not bar then
        P.eventNames = NP.EV_NAME
    elseif P.castTargetOn then
        P.eventNames = detail >= 2 and NP.EV_FULL_CAST or NP.EV_BASIC_CAST
    else
        P.eventNames = detail >= 2 and NP.EV_FULL or NP.EV_BASIC
    end
    styleAuras(P, bar, db, detail)

    -- What is wanted ...
    local rowOn = bar and (P.showName or P.showLevel)
    local castPos = cb.position == "above" and "above" or "below"
    local castH = clamp(cb.height, 10, 4, 30)
    local targetH = P.castTargetOn and px(12) or 0
    local auraPos = au.position == "below" and "below" or "above"
    local auraBlock = 0 -- the rows of auras take the height their display needs (both rows, the largest case)
    if P.aurasOn then
        local _, rows = P.auras:Size()
        auraBlock = (rows or 0) + 3
    end
    local crowdOn = P.aurasOn and P.hostile and db.pvpAuras == true
    local crowdS = clamp(au.crowdSize, 32, 14, 64)
    local crowdPos = pick(POS_CROWD, au.crowdPosition, "left")
    local raidPos = pick(POS_RAID, db.raidTargetPosition, "above")
    local raidSize = clamp(h * 1.6, 16, 14, 24)
    if type(db.raidTargetSize) == "number" and db.raidTargetSize > 0 then
        raidSize = clamp(db.raidTargetSize, 12, 12, 32)
    end
    P.questOn = bar and P.hostile and detail >= 2 and db.questMark == true
    local qsize = clamp(NAME_H, 14, 10, 20)
    local arrowOn = bar and sub(db, "target").arrows == true
    local arrowsW = arrowOn and (clamp(h + 4, 12, 10, 20) + px(3)) or 0
    local dotNumber = NP.DotNumberPlace()
    NP.dotSig = dotNumber or false
    local dotPlace = (bar and P.hostile) and dotNumber or nil
    -- a name that is not shortened reaches over the sides of the bar: everything on the sides starts behind it
    P.rowWide = rowOn and namePos ~= "inside" and nm.shorten == false
    local side0 = P.rowWide and NAME_OVER or 0

    -- ... above the bar, from the bar upwards: name, cast bar, aura rows, crowd control icon, raid marker
    local up, upEnd = px(2), 0
    local castY, auraY, crowdY, raidY
    P.rowPos, P.rowY = nil, nil
    if rowOn then
        P.rowPos = namePos
        if namePos == "above" then
            P.rowY = up
            up = up + nameH
            upEnd = up
        end
    end
    if P.castOn and castPos == "above" then
        castY = up + px(2)
        up = castY + castH + targetH
        upEnd = up
    end
    if P.aurasOn and auraPos == "above" then
        auraY = up
        up = up + auraBlock
        upEnd = up
    end
    if crowdOn and crowdPos == "above" then
        crowdY = up + px(2)
        up = crowdY + crowdS
        upEnd = up
    end
    if P.raidOn and raidPos == "above" then
        raidY = up + px(2)
        up = raidY + raidSize
        upEnd = up
    end
    -- ... below the bar, from the bar downwards: cast bar with its target line, name, aura rows
    local down, downEnd = 0, 0
    if P.castOn and castPos == "below" then
        castY = down + px(3)
        down = castY + castH + targetH
        downEnd = down
    end
    if rowOn and namePos == "below" then
        P.rowY = down + px(2)
        down = P.rowY + nameH
        downEnd = down
    end
    if P.aurasOn and auraPos == "below" then
        auraY = down + px(2)
        down = auraY + auraBlock
        downEnd = down
    end
    -- ... left and right of the bar, outwards: arrows, crowd control icon, raid marker (outermost)
    local nameShift = (rowOn and namePos == "above") and (nameH + px(2)) / 2 or 0
    local leftEnd, rightEnd = side0 + arrowsW, side0 + arrowsW
    local crowdNear, raidNear = px(4), px(3)
    if crowdOn and crowdPos == "left" then
        crowdNear = leftEnd + px(4)
        leftEnd = crowdNear + crowdS
    end
    if P.raidOn and raidPos == "left" then
        raidNear = leftEnd > 0 and leftEnd + px(2) or px(3)
        leftEnd = raidNear + raidSize
    end
    if crowdOn and crowdPos == "right" then
        crowdNear = rightEnd + px(4)
        rightEnd = crowdNear + crowdS
    end
    if P.raidOn and raidPos == "right" then
        raidNear = rightEnd > 0 and rightEnd + px(2) or px(3)
        rightEnd = raidNear + raidSize
    end
    -- the forecast of the DoTs and the quest mark stand behind what is on the right (and the quest mark behind a number
    -- that stands above the forecast)
    P.dotShift, P.dotPlace = rightEnd, dotPlace
    -- (the target arrows do not reach the height of the quest mark)
    local questNear = rightEnd > side0 + arrowsW and rightEnd + px(2) or side0 + px(2)
    if dotPlace == "above" then
        questNear = math.max(questNear, px(2) + rightEnd + NUM_W + px(2))
    end

    -- the name row: where the name and the level stand (inside the bar: together with the health text)
    local pad = px(3)
    local healthPos = pick(POS_HEALTH, db.healthTextPosition, "center")
    if rowOn and namePos == "inside" then
        healthPos = "right" -- the name takes the left, the health text goes right
    end
    local healthW = HEALTH_W[format] or HEALTH_W.percent
    local bandR = w - ((dotPlace == "inside") and (NUM_W + pad) or 0)
    P.rowX0, P.rowX1, P.rowBadge = 0, w, BADGE
    local level = P.levelText
    level:SetWidth(LEVEL_W)
    if rowOn and namePos == "inside" then
        -- from the left: level (or not), name; from the right: number of the forecast, health text, level (or not). The
        -- health text gives way when the bar is too narrow for all of it, the name keeps what is left
        P.rowBadge = math.min(BADGE, math.max(h - 2, 8))
        local right = bandR - pad
        P.rowX0 = pad
        if not P.levelRight then
            place(level, "LEFT", P, "LEFT", pad, 0)
            level:SetJustifyH("LEFT")
            P.rowX0 = pad + LEVEL_W
        end
        local tail = P.levelRight and (LEVEL_W + px(2)) or 0
        if P.showHealthText then
            healthW = math.max(1, math.min(healthW, right - P.rowX0 - tail - px(3)))
            right = right - healthW - px(2)
        end
        if P.levelRight then
            place(level, "RIGHT", P, "RIGHT", -(w - right), 0)
            level:SetJustifyH("RIGHT")
            right = right - LEVEL_W - px(2)
        end
        P.rowX1 = math.max(right, P.rowX0 + 1)
    else
        if P.showLevel then
            if P.levelRight then
                P.rowX1 = w - LEVEL_W
            else
                P.rowX0 = LEVEL_W
            end
        end
        local y = P.rowY or px(2)
        local right = P.levelRight
        if P.rowPos == "below" then
            place(level, right and "TOPRIGHT" or "TOPLEFT", P, right and "BOTTOMRIGHT" or "BOTTOMLEFT", 0, -y)
        else
            place(level, right and "BOTTOMRIGHT" or "BOTTOMLEFT", P, right and "TOPRIGHT" or "TOPLEFT", 0, y)
        end
        level:SetJustifyH(right and "RIGHT" or "LEFT")
    end
    level:SetShown(P.showLevel)
    NP.PlaceName(P, w)
    name:SetShown(P.showName)

    -- health text
    local health = P.healthText
    if healthPos == "left" then
        place(health, "LEFT", P, "LEFT", pad, 0)
        health:SetWidth(healthW)
        health:SetJustifyH("LEFT")
    elseif healthPos == "right" then
        place(health, "RIGHT", P, "RIGHT", -(w - bandR + pad), 0)
        health:SetWidth(healthW)
        health:SetJustifyH("RIGHT")
    else
        place(health, "CENTER", P, "CENTER", (bandR - w) / 2, 0)
        health:SetWidth(bandR)
        health:SetJustifyH("CENTER")
    end
    health:SetShown(P.showHealthText)

    -- cast bar and its target line
    if P.castOn then
        local cast, fs = P.cast, P.castTarget
        cast:ClearAllPoints()
        if castPos == "above" then
            cast:SetPoint("BOTTOMLEFT", P, "TOPLEFT", 0, castY)
        else
            cast:SetPoint("TOPLEFT", P, "BOTTOMLEFT", 0, -castY)
        end
        if fs and P.castTargetOn then
            fs:ClearAllPoints()
            if castPos == "above" then
                fs:SetPoint("BOTTOM", cast, "TOP", 0, px(1))
            else
                fs:SetPoint("TOP", cast, "BOTTOM", 0, -px(1))
            end
        end
    end

    -- aura rows
    if P.aurasOn then
        local d = P.auras
        if auraPos == "below" then
            d:SetAnchor(P, "BOTTOMLEFT", 0, -auraY)
        else
            d:SetAnchor(P, "TOPLEFT", 0, auraY)
        end
        d.frame:Show()
    end
    -- crowd control icon (a slot of the aura display: its place is part of the spec)
    if P.hostile and db.pvpAuras == true then
        local cc = crowdPlace(P)
        local point, relPoint, x, y
        if crowdPos == "left" then
            point, relPoint, x, y = "RIGHT", "LEFT", -crowdNear, nameShift
        elseif crowdPos == "right" then
            point, relPoint, x, y = "LEFT", "RIGHT", crowdNear, nameShift
        else
            point, relPoint, x, y = "BOTTOM", "TOP", 0, crowdY
        end
        if cc.point ~= point or cc.relPoint ~= relPoint or cc.x ~= x or cc.y ~= y then
            cc.point, cc.relPoint, cc.x, cc.y = point, relPoint, x, y
            if P.aurasOn then
                NP.SyncAuras(P, true)
            end
        end
    end

    -- raid marker
    P.raidIcon:SetSize(raidSize, raidSize)
    if raidPos == "left" then
        place(P.raidIcon, "RIGHT", P, "LEFT", -raidNear, 0)
    elseif raidPos == "right" then
        place(P.raidIcon, "LEFT", P, "RIGHT", raidNear, 0)
    else
        place(P.raidIcon, "BOTTOM", P, "TOP", 0, raidY or (up + px(2)))
    end
    if not P.raidOn then
        P.raidIcon:Hide()
    end
    -- quest mark: right of the bar at the height of the name, behind what stands on the right
    P.quest:SetSize(qsize, qsize)
    local qr, qg, qb = D.color("accent")
    P.quest:SetVertexColor(qr, qg, qb)
    place(P.quest, "BOTTOMLEFT", P, "TOPRIGHT", questNear, px(2))
    if not P.questOn then
        P.quest:Hide()
    end

    -- click area (name and bar) and stacking bounds (everything drawn), both plain regions without mouse input
    local hit = P.hit
    hit:ClearAllPoints()
    if bar then
        local above, below = 0, 0
        if P.showName and namePos == "above" then
            above = P.rowY + nameH
        elseif P.showName and namePos == "below" then
            below = P.rowY + nameH
        end
        hit:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", 0, below > 0 and -below or 0)
        hit:SetPoint("TOPRIGHT", P, "TOPRIGHT", 0, above)
    else
        -- a name plate: the name is wider than the frame
        hit:SetPoint("TOPLEFT", P, "TOPLEFT", -30, 0)
        hit:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", 30, 0)
    end
    -- the stack reaches as far as the rows above and below; the icons on the sides count with their height
    local top, bottom = upEnd, downEnd
    if crowdOn and crowdPos ~= "above" then
        local middle = h / 2 + nameShift
        top = math.max(top, middle + crowdS / 2)
        bottom = math.max(bottom, crowdS / 2 - middle)
    end
    if P.raidOn and raidPos ~= "above" then
        top = math.max(top, h / 2 + raidSize / 2)
        bottom = math.max(bottom, raidSize / 2 - h / 2)
    end
    if P.questOn then
        top = math.max(top, h + px(2) + qsize)
    end
    local extent = P.extent
    extent:ClearAllPoints()
    extent:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", side0 > 0 and -side0 or 0, -bottom)
    extent:SetPoint("TOPRIGHT", P, "TOPRIGHT", side0, top)
    -- what the plate draws around the bar on every side (the example plate of the settings page fits itself to it)
    local right = math.max(side0, rightEnd)
    if P.questOn then
        right = math.max(right, questNear + qsize)
    end
    if dotPlace == "right" or dotPlace == "above" then
        right = math.max(right, rightEnd + px(2) + NUM_W + 24)
    end
    P.extL, P.extR, P.extT, P.extB = math.max(side0, leftEnd), right, top, bottom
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
