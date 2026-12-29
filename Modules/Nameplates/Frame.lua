local ADDON, ns = ...

local C, D, Pixel, Perf, NP = ns.C, ns.D, ns.Pixel, ns.Perf, ns.NP

local type = type
local CreateFrame = CreateFrame
local px = Pixel.px
local k = Perf.k

-- The ZenialUI plate frame: a plain, non-secure frame that is parented to the client's plate, anchored to the plate's
-- centre and never measured against it. One frame per visible plate, taken from a pool and bound to a unit.
-- NP.Style does not know where the parts stand: it asks for the plan of the plate's view (Legacy.lua: the design of the plate,
-- compiled and arranged by WidgetLayout.lua) and lets one adapter per widget kind (Widgets/Core.lua) switch on, place and
-- switch off the elements that NP.NewPlate creates. The blocks have fixed places that the settings choose between and that
-- never overlap; the order from the bar outwards is the design's business.
-- Two plain child frames carry no art and take no mouse: `hit` (name and bar: the click area handed to the client,
-- Click.lua) and `extent` (everything the plate draws: the stacking bounds).

local EMPTY = {}
local RAID_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"
local SIDES = { "top", "bottom", "left", "right" }
NP.SIDES = SIDES
-- the name row renderer (NP.PlaceName) is told by the design of name-only plates how far a name reaches and how big the badge is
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
    P.baseInst = nil -- the bar of the plan (nil: none, or switched off)
    if bar then
        local list = plan.widgets
        for i = 1, #list do
            local inst = list[i]
            if inst.kind == "health" then
                if inst.enabled and inst.visible then
                    P.baseInst = inst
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
    NP.ResolveLook(P) -- the visual design and the shape of the bar: everything that is placed on it asks for them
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

-- The justification of a text of the plate; `key` = the field of the plate that remembers it. Seen in the game (2026-12-28): after
-- another design became the standard, the names stood centred in their new room until /reload, although the left justification
-- had been set. Anchor and justification had changed, width and text had not: the client kept the line where it had laid it out.
-- So a justification that changes sets the text anew, emptied first (the same text again is no change for the client, as in
-- Design/Fonts.lua). A secret text is handed back untouched.
function NP.Justify(P, fs, key, value)
    fs:SetJustifyH(value)
    local was = P[key]
    if was == value then
        return
    end
    P[key] = value
    if was == nil then
        return -- (the first one of this frame: nothing was laid out with another)
    end
    local text = fs:GetText()
    if text == nil or (not C.secret(text) and text == "") then
        return
    end
    fs:SetText("")
    fs:SetText(text)
end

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
        NP.Justify(P, name, "nameJustify", "CENTER")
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
        NP.Justify(P, name, "nameJustify", "LEFT")
    elseif P.showLevel or pos == "inside" then
        -- after the level, left-aligned, up to the right end of the bar: centred between two level widths the name
        -- had room for a handful of letters
        name:SetPoint(row[1], P, row[2], x0, y)
        name:SetWidth(math.max(x1 - x0 + extra, least))
        NP.Justify(P, name, "nameJustify", "LEFT")
    else
        name:SetPoint(row[4], P, row[5], 0, y)
        name:SetWidth(w + (P.rowWide and 2 * NAME_OVER or 0))
        NP.Justify(P, name, "nameJustify", "CENTER")
    end
end

-- The four lines of the border, inside the edge of the bar.
function NP.StyleClassBorder(P)
    local cf = P.classFrame
    local lines, t = cf.lines, px(2)
    P.classShown = nil -- the marks are painted again with the next update
    if P.shape then
        cf.contour = cf.contour or ns.BarShape.Contour(cf, "OVERLAY")
        local style = P.plateStyle
        if style and style.brackets then
            -- a second pair of corner pieces outside the first
            cf.contour:Put(P, P.shape:Brackets(px(7), px(1), P.baseW * 0.14, P.baseH * 0.5))
        elseif style and not style.tab then
            -- a second line outside the form (the highlights lie on the form itself); not where a name plate stands on the bar
            local anchor, shape = NP.Outer(P)
            cf.contour:Place(anchor, shape, px(4), px(1))
        else
            cf.contour:Place(P, P.shape, 0, t)
        end
        cf.contour:SetShown(true)
        for i = 1, #SIDES do
            lines[SIDES[i]]:Hide()
        end
        return
    elseif cf.contour then
        cf.contour:SetShown(false)
        for i = 1, #SIDES do
            lines[SIDES[i]]:Show()
        end
    end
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

-- Aura display spec (built from the options of the `auras` part by NP.GenericAuraSpec, Widgets/Auras.lua). All of it is client
-- filters and candidate options, nothing is matched in Lua.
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
NP.AURA_LIMITS = { fallback = 2 } -- the most icons of the second own group (the room rule of the generic spec)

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

-- The spec of the plate's aura display from the options of its `auras` part (P.auraOpts, set while the part is acquired).
function NP.AuraSpec(P)
    return NP.GenericAuraSpec(P, P.auraOpts)
end

-- Everything the spec depends on in one number (no table, no string): a plate that is bound again compares it.
local function auraSignature(P)
    return NP.GenericAuraSignature(P, P.auraOpts)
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
        -- a kind that needs a higher detail than the plate has counts as off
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
            elseif spec.Room and spec.Room(P, handle, inst) == false then
                -- acquired, but nothing of it is to be seen on this plate now: it keeps its handle (it still listens and
                -- asks for a new arrangement when that changes) and takes no room and no gap, the next parts move up
                off[inst.id] = true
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

-- Visual design families (Design/VisualDesigns.lua) on the plain standard plaque. The plaque wears the compact plate of the family
-- (Panel:SetFamilyPlate on the hairline panel the plate already has: edge, inner line and the angled or bevelled ends of the
-- material in one 9-slice; the panel keeps its transparent fill, the bar carries the tinted background). The target line sits on
-- P.hl, the frame whose alpha follows "is the target" (NP.UpdateTarget), so it shows exactly with the user's target highlight and
-- a secret answer keeps it off. Both are made once and kept in the plate's pool. Nothing is written to the book or the settings.
-- Which visual design a plate wears is P.lookView (Look.lua); "legacy", the raid compatibility design and an unknown id give none.
-- A family with a shape of the bar (params.barShape) draws none of this: the contour of the bar is its frame (NP.StyleShape).
-- The end piece of the family (params.plateEnd { texture, ratio }: the cut of Signature, the notch of the Horde, the point of the
-- Alliance, the round cap of UwU, the brass cap of Classic, the cut nose of Tactical) outside the far end of the plaque, as on the cast
-- bar: one texture on the border frame (above the bar, beside it), made once and kept in the plate's pool, width = ratio x height. Only
-- where the family draws the plaque (styleFamily); NP.Style places the number of the DoT forecast behind it.
local function familyEndSpec(view)
    local spec = view and view.params and view.params.plateEnd
    if type(spec) == "table" and type(spec.texture) == "string" then
        return spec
    end
    return nil
end

local function familyEndWidth(spec, h)
    return spec and math.max(1, math.floor(h * (spec.ratio or 0.5) + 0.5)) or 0
end

local function familyEnd(P, spec)
    local tex = P.famEnd
    if not spec then
        if tex and tex.zuiKey ~= false then
            tex.zuiKey = false
            tex:Hide()
        end
        return
    end
    if not tex then
        tex = P.border:CreateTexture(nil, "BORDER", nil, 3)
        P.famEnd = tex
    end
    local w = familyEndWidth(spec, P.baseH or 0)
    local alpha = D.surfaceAlpha(ns.Theme.borderAlpha)
    if tex.zuiKey ~= spec or tex.zuiW ~= w or tex.zuiAlpha ~= alpha then
        tex.zuiKey, tex.zuiW, tex.zuiAlpha = spec, w, alpha
        tex:SetTexture(spec.texture)
        tex:SetTexCoord(0, 1, 0, 1)
        tex:SetVertexColor(1, 1, 1, alpha)
        tex:ClearAllPoints()
        tex:SetPoint("TOPLEFT", P.border, "TOPRIGHT", 0, 0)
        tex:SetPoint("BOTTOMLEFT", P.border, "BOTTOMRIGHT", 0, 0)
        tex:SetWidth(w)
    end
    tex:Show()
end

local function familyHide(P)
    familyEnd(P, nil)
    if P.zuiDeco then
        P.zuiDeco:Hide()
    end
    if P.border and P.border.zuiPanel then
        P.border.zuiPanel:SetFamilyPlate(nil)
        P.border.zuiPanel:SetFamilyEdge(nil)
    end
    if P.famTarget then
        P.famTarget:Hide()
    end
    P.familyId = nil
end

-- The line of the target plaque: accent colour, under the bar, a child of the target highlight frame.
local function familyTargetLine(P)
    local line = P.famTarget
    if not line then
        line = P.hl:CreateTexture(nil, "OVERLAY", nil, 3)
        P.famTarget = line
    end
    local r, g, b = D.color("accent")
    line:SetColorTexture(r, g, b, 1)
    line:ClearAllPoints()
    local inset = px(3) -- inside the bevel of the plate
    line:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", inset, 0)
    line:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", -inset, 0)
    line:SetHeight(px(2))
    line:Show()
end

local function styleFamily(P)
    local VD = ns.VisualDesigns
    local view = P.lookView
    if NP.StyleShape(P) then
        familyHide(P)
        P.border:Hide() -- (the health bar shows it again with every style)
        P.familyId = view and view.id or nil
        return
    end
    if not view then
        return familyHide(P)
    end
    -- the bar of a nameplate is a small surface: always the compact plate
    local border = VD.Style(view, "borderCompact", "compact")
    if not border then
        return familyHide(P)
    end
    -- (a low bar has no room for the end piece: its corners would lie on top of each other)
    if view.family == "comic" and border.plate and not border.plate.endTexture and P.baseH >= 14 then
        -- the compact comic plate has no slant of its own: the plaque takes the slanted end piece of the large plate (copies, the
        -- shared parameters stay as they are)
        local big = ns.VisualDesigns.PARAMS.comic
        local spec = {}
        for key, value in pairs(border) do spec[key] = value end
        spec.plate = {}
        for key, value in pairs(border.plate) do spec.plate[key] = value end
        spec.plate.endTexture, spec.plate.endWidth = big.plate.endTexture, 12
        if border.line then
            spec.line = {}
            for key, value in pairs(border.line) do spec.line[key] = value end
            spec.line.endTexture, spec.line.endWidth = big.line.endTexture, 12
        end
        border = spec
    end
    P.familyId = view.id
    D.FamilyDeco(P):Begin() -- the pooled decoration frame stays, nothing is drawn on it: the plate is the whole family
    local panel = P.border and P.border.zuiPanel
    if panel then
        panel:SetFamilyEdge(nil)
        panel:SetFamilyPlate(border.plate and border or nil, {})
    end
    if border.plate then
        familyTargetLine(P)
    elseif P.famTarget then
        P.famTarget:Hide()
    end
    familyEnd(P, border.plate and familyEndSpec(view) or nil)
end

-- The width the end piece of the family takes beside the plaque (0 where none is drawn): the same decision as styleFamily.
local function familyEndRoom(P)
    local VD = ns.VisualDesigns
    local view = P.lookView
    local spec = not P.shape and familyEndSpec(view) or nil
    if not spec then
        return 0
    end
    local border = VD.Style(view, "borderCompact", "compact")
    return border and border.plate and familyEndWidth(spec, P.baseH or 0) or 0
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
    local oldBaseW, oldBaseH, oldInst = P.baseW, P.baseH, P.baseInst
    local w, h = NP.SetBase(P, plan, bar)

    P.barOn = bar
    P.colorLevel = nil -- the level colour depends on the player's level, which may have changed
    P:SetSize(w, h)
    -- the plate of the target is drawn larger; UpdateTarget switches that on
    P.tscale = bar and clamp(sub(db, "target").scale, 1, 1, 1.5) or 1
    P.scaledUp = false
    NP.ApplyScale(P)
    P.threatOn = bar and P.hostile and sub(db, "threat").enabled == true
    P.classColors = db.classColors == true and (db.classColorScope ~= "hostile" or P.hostile == true)
    local names = db.playerNames
    P.playerNames = (names == "hostile" or names == "both") and names or nil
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
                P.baseW, P.baseH, P.baseInst = oldBaseW, oldBaseH, oldInst
                NP.ResolveLook(P)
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
                styleFamily(P)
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
    metrics.liftAbove = nil -- (set by the name when it takes a second line at a fixed place, Widgets/Core.lua)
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
    metrics.detail = P.detail -- (the lowest level draws no body of a style: no room for it)
    local rects, boxes = NP.Layout.Arrange(plan, metrics)
    P.rects, P.boxes = rects, boxes
    P.dotShift = (metrics.tailX or metrics.w) - metrics.w
    if P.dotPlace then
        P.dotShift = P.dotShift + familyEndRoom(P) -- the number stands behind the end piece of the family
    end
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
    styleFamily(P)
end

-- Colours the frame caches are dropped when the palette changed.
function NP.ResetColors(P)
    P.cr, P.cg, P.cb = nil, nil, nil
    P.nameR, P.nameRg, P.nameRb = nil, nil, nil
    P.levelR, P.levelRg, P.levelRb, P.colorLevel = nil, nil, nil, nil
end
