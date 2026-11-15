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
--   the player's debuffs above the name, the raid marker above those, the cast bar below the bar.

local LEVEL_W = 28 -- room for the level text left of the name
local NAME_H = 14  -- height reserved for one line of name text
local RAID_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"
local SIDES = { "top", "bottom", "left", "right" }

-- Event lists per plate shape; the module registers one of them through ns.E.UnitEvents.
NP.EV_FULL = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_NAME_UPDATE", "UNIT_LEVEL", "UNIT_CLASSIFICATION_CHANGED",
    "UNIT_FACTION", "UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE" }
NP.EV_BASIC = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_NAME_UPDATE", "UNIT_FACTION", "UNIT_THREAT_LIST_UPDATE",
    "UNIT_THREAT_SITUATION_UPDATE" }
NP.EV_NAME = { "UNIT_NAME_UPDATE", "UNIT_FACTION" }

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

-- Aura display spec: the player's own debuffs on the unit; an optional second group with crowd control on players.
-- INCLUDE_NAME_PLATE_ONLY is not added: it widens the filter by auras the client marks as nameplate-only
-- (Blizzard_FrameXMLUtil/AuraUtil.lua:279), which are not the player's own debuffs.
function NP.AuraSpec(P)
    local db = NP.M.db
    local detail = P.detail or k.plateDetail
    local cap = detail >= 3 and 6 or 4
    local size = clamp(db.auras.size, 18, 10, 40)
    local count = clamp(db.auras.max, 4, 1, cap)
    local groups = { { key = "own", filter = "HARMFUL|PLAYER", max = count, size = size, own = true } }
    if db.pvpAuras == true and P.isPlayer then
        groups[2] = { key = "cc", filter = "HARMFUL|CROWD_CONTROL", max = 3, size = size + 4, emphasis = true }
    end
    return { groups = groups, size = size, spacing = 2, perRow = 6, growth = "RIGHT_UP", kind = "group",
        showDuration = true, showTime = detail >= 3, showStacks = false, dispelBorder = false, tooltips = false,
        cancelable = false }
end

local function auraSignature(P)
    local db = NP.M.db
    local detail = P.detail
    return clamp(db.auras.max, 4, 1, detail >= 3 and 6 or 4) * 1000 + clamp(db.auras.size, 18, 10, 40) * 10
        + (db.pvpAuras == true and P.isPlayer and 1 or 0) + detail * 100000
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

-- The display follows the settings and, for the crowd control group, whether the bound unit is a player.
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
end

function NP.UnbindExtras(P)
    local cast = P.cast
    if cast and castAvailable() then
        ns.Cast.SetUnit(cast, nil)
    end
    local d = P.auras
    if d then
        d:Suspend()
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

local function styleCast(P, bar, w, db, detail)
    local Cast = ns.Cast
    P.castOn = bar and detail >= 2 and db.castbar.enabled == true and castAvailable()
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
        return
    end
    local cfg = NP.castCfg
    cast:ClearAllPoints()
    cast:SetPoint("TOPLEFT", P, "BOTTOMLEFT", 0, -px(3))
    Cast.Style(cast, cfg)
    Cast.SetSize(cast, w, cfg.height)
    Cast.SetEmphasis(cast, P.hostile and (emphasisOn or db.castbar.large == true))
end

local function styleAuras(P, bar, db, detail, y)
    P.aurasOn = bar and P.hostile and detail >= 2 and db.auras.enabled == true and aurasAvailable()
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
    P.eventNames = (not bar) and NP.EV_NAME or (detail >= 2 and NP.EV_FULL or NP.EV_BASIC)

    P.bar:SetShown(bar)
    P.border:SetShown(bar)

    -- name, level and health text
    D.font(P.nameText, "strong", bar and "small" or "body", "theme")
    D.font(P.levelText, "number", "small", "theme")
    D.font(P.healthText, "number", "tiny", "theme")
    local name = P.nameText
    name:ClearAllPoints()
    if bar then
        name:SetPoint("BOTTOM", P, "TOP", 0, px(2))
        name:SetWidth(P.showLevel and (w - 2 * LEVEL_W) or w)
    else
        name:SetPoint("CENTER", P, "CENTER", 0, 0)
        name:SetWidth(w + 60)
    end
    name:SetJustifyH("CENTER")
    name:SetShown(P.showName)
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
    styleAuras(P, bar, db, detail, auraY)
    local auraBlock = P.aurasOn and (clamp(db.auras.size, 18, 10, 40) + 3) or 0
    local raidSize = clamp(h * 1.6, 16, 14, 24)
    P.raidIcon:SetSize(raidSize, raidSize)
    place(P.raidIcon, "BOTTOM", P, "TOP", 0, auraY + auraBlock + px(2))
    if not P.raidOn then
        P.raidIcon:Hide()
    end
end

-- Colours the frame caches are dropped when the palette changed.
function NP.ResetColors(P)
    P.cr, P.cg, P.cb = nil, nil, nil
    P.nameR, P.nameRg, P.nameRb = nil, nil, nil
    P.levelR, P.levelRg, P.levelRb, P.colorLevel = nil, nil, nil, nil
end
