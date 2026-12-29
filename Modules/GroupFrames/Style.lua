local ADDON, ns = ...

local D, UF = ns.D, ns.UF
local GF = ns.GroupFrames

local type = type

-- One group frame is a library frame (ns.UF) whose settings table is a private copy in the shape the library
-- elements read; the group settings (modules.groupframes.<kind>) stay behind `frame.zuiGS` for the elements of
-- this module. The same functions style the buttons of the secure header and the plain preview frames.

GF.ELEMENTS = { "groupbody", "health", "grouppower", "healprediction", "lowhealth", "groupstatus", "grouptext", "role",
    "raidtarget", "groupmarks", "groupthreat", "grouptarget", "highlight", "grouprange", "groupauras", "groupmissing" }

local function report(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(err)
    end
end
GF.report = report

-- The settings table of one kind; nil while the module has no settings.
function GF.settings(kind)
    local m = GF.module
    return m and m.db and m.db[kind]
end

local function newCfg()
    return {
        width = 100, height = 40, powerHeight = 3,
        health = { color = "class", staticAccent = false, staticColor = { 0.26, 0.55, 0.78 }, text = "none" },
        power = { enabled = false, text = "none" },
        name = { enabled = false, color = "white" },
        level = false, portrait = "none", threat = false, raidTarget = true, role = true,
        status = { combat = false, resting = false, leader = false, assist = false, state = false, pvp = false },
        healPrediction = false, lowHealth = { enabled = false, threshold = 0.35 },
        mirror = false,
        groupCell = true, -- a member cell: never mirrored, and its power bar follows its role (UF.MirrorOf, UF.PowerOn)
        shadow = false, -- no drop shadow: up to 40 frames sit close together (UF.CreateChrome honours it)
    }
end

-- Does this frame show a power bar? `mode` is the setting; for "healers" the cached role of the unit decides.
function GF.PowerWanted(frame)
    local mode = frame.zuiGS.power.mode
    if mode == "all" then
        return true
    end
    return mode == "healers" and frame.zuiRoleHealer == true
end

-- Group settings -> the library's settings shape, in place (the frame keeps its tables).
local function map(frame)
    local gs, cfg = frame.zuiGS, frame.zuiCfg
    cfg.width, cfg.height = frame.zuiW, frame.zuiH
    cfg.powerHeight = gs.power.height
    local health = cfg.health
    health.color = gs.healthColor == "single" and "static" or "class"
    health.staticColor = gs.healthSingle
    cfg.power.enabled = GF.PowerWanted(frame)
    cfg.raidTarget, cfg.role = gs.raidTarget == true, gs.role == true
    cfg.healPrediction = gs.healPrediction == true
    cfg.lowHealth.enabled = gs.lowHealth == true
end

-- Re-reads the settings and restyles every element. Touches child regions only, so it runs in combat too.
function GF.Restyle(frame)
    local gs = GF.settings(frame.zuiKind)
    if not gs then
        return
    end
    frame.zuiGS = gs
    map(frame)
    UF.Restyle(frame, frame.zuiCfg)
end

-- Visual design families ----------------------------------------------------------------------------------------------------

-- The family of the active design (Design/VisualDesigns.lua) on group and raid frames. Every member wears the compact plate of the
-- family (Panel:SetFamilyPlate: edge, inner line and body in one 9-slice, 1 texel = 1 screen pixel; the body follows the user's
-- background transparency). The content area lies inside the edge. Above the health bar a head row holds the name on the left and
-- the percentage or deficit on the right, when the text setting shows a name and the health bar keeps at least Family.MIN_HEALTH
-- px (the head row gives way first). Everything is drawn from child regions of the button without a click area and restyled
-- together with the other elements (the groupbody element calls Layout), so it runs in combat through the usual restyle. Nothing
-- here writes a setting, and headers, attributes, grouping, clicks, range and dispel display stay as they are. Legacy and the raid
-- compatibility design give no view: the frame is drawn as before. Group frames have no portrait and no class icon in a socket.
--   party        compact plate, head row where there is room
--   raid         up to 10: as the party; up to 25: the plate without head row; more: only the line of the plate (no body)
-- The target (target highlight) and a threat colour the inner line of the plate (accent / warning); the outlines of the module itself
-- stay. A family tints no surface.
-- A family with an identity (Design/Identity.lua, recipes in Design/IdentityRecipes.lua) gives a frame of sufficient size its own
-- silhouette instead: the plate, the name zone, the ornaments and the bar masks of its recipe (Family.LayoutIdentity of the unit
-- frames draws them), the bars and texts sit in the boxes of the recipe, the outline of a threat follows the plate (the target keeps
-- its four corner angles at the edge of the frame).
-- A frame that is too small for the recipe keeps the compact plate described above. Everything is a child region without a click
-- area, laid out in the usual restyle (also in combat).
local Family = {}
GF.Family = Family

local STAGE = "zui_gf_stage_"
Family.MIN_HEALTH = 4 -- px the health bar keeps at least
Family.MIN_HEAD = 8 -- px a head row needs at least (less: it is gone)
local px = ns.Pixel.px
local Identity = ns.Identity

local VIEW_REAL, VIEW_STAGE = { preview = false }, { preview = true }

-- The bracket of a frame: the preview of the settings page sets its own (GF.AdoptPreview), the real frames follow the group.
local function bracketOf(frame)
    return frame.zuiBracket or GF.bracket or "small"
end
Family.Bracket = bracketOf

-- The view of the active design for this frame, or nil. The preview of the settings page reads the chosen but not yet
-- applied design.
function Family.View(frame)
    local VD = ns.VisualDesigns
    if not VD or frame.zuiOwner ~= "groupframes" then
        return nil
    end
    local key = frame.zuiKey
    local stage = type(key) == "string" and key:sub(1, #STAGE) == STAGE
    return VD.ViewFor(stage and VIEW_STAGE or VIEW_REAL)
end

-- The recipe of the identity of the design for this frame (art, letter), nil = the compact plate or the look of before.
-- Allocates nothing.
function Family.Identity(frame, view)
    view = view or Family.View(frame)
    if not view then
        return nil
    end
    return Identity.Recipe(view, frame.zuiKind == "raid" and "raid" or "party", nil, frame.zuiW, frame.zuiH, bracketOf(frame))
end

-- Has the recipe of this frame a name zone (then the raid marker leaves the top edge, Elements/Marks.lua).
function Family.HasZone(frame)
    local art = Family.Identity(frame)
    return art ~= nil and art.name ~= nil and art.name.zone ~= nil
end

-- The spec with the plate art of the family variant `name` (Design/VisualDesigns.lua params.variants), when the family has one: its
-- plate, and the geometry of its inner line with the colour of the style. Otherwise the spec as it is.
local function plateVariant(spec, view, name)
    local v = view and view.params and view.params.variants and view.params.variants[name]
    if not (v and spec) then
        return spec
    end
    local out = {}
    for k, x in pairs(spec) do
        out[k] = x
    end
    out.plate = v.plate
    if v.line and spec.line then
        local line = {}
        for k, x in pairs(spec.line) do
            line[k] = x
        end
        for k, x in pairs(v.line) do
            line[k] = x
        end
        out.line = line
    end
    return out
end

-- "normal" | "compact" | "simple"
function Family.Mode(frame, view)
    local compactHeight = view.params.compactHeight or 36
    local small = frame.zuiH < compactHeight
    if frame.zuiKind == "raid" then
        local bracket = bracketOf(frame)
        if bracket == "large" then
            return "simple"
        elseif bracket == "medium" then
            return "compact"
        end
    end
    return small and "compact" or "normal"
end

-- The plate on the panel that is shown and none on the others (the chrome of the other side, the pill).
local function setPlate(frame, spec)
    local active = frame.zuiPanel
    for _, chrome in pairs(frame.zuiChromes or {}) do
        local panel = chrome.zuiPanel
        if panel and panel ~= active then
            panel:SetFamilyPlate(nil)
            panel:SetFamilyEdge(nil)
        end
    end
    local pill = frame.zuiPill and frame.zuiPill.zuiPanel
    if pill and pill ~= active then
        pill:SetFamilyPlate(nil)
        pill:SetFamilyEdge(nil)
    end
    if active then
        active:SetFamilyEdge(nil)
        active:SetFamilyPlate(spec, { mirror = frame.zuiGeo and frame.zuiGeo.mirror == true })
        active.zuiGFLine = nil
    end
end

-- The accent edge strip of the panel gives way to the plate (the line takes the colour of the state); it comes back with the
-- other designs.
local function accentEdge(frame, on)
    local list = {}
    for _, chrome in pairs(frame.zuiChromes or {}) do
        list[#list + 1] = chrome.zuiPanel
    end
    for _, panel in ipairs(list) do
        if on then
            if panel.zuiEdgeHeld then
                panel.edgeTex, panel.zuiEdgeHeld = panel.zuiEdgeHeld, nil
                panel:SetEdgeColor(panel.er, panel.eg, panel.eb)
            end
        elseif panel.edgeTex then
            panel.zuiEdgeHeld = panel.edgeTex
            panel.edgeTex:Hide()
            panel.edgeTex = nil
        end
    end
end

-- The inner line of the plate: the family colour, the accent for the target, the warning colour for a threat (it wins).
local function clamp01(v)
    v = type(v) == "number" and v or 1
    return v < 0 and 0 or (v > 1 and 1 or v)
end

-- The line of the plate of a family with an identity (only the recipes that have a line part): the same decision as paintLine below,
-- the family line colour (when it shows) otherwise; the opacity of the borders stays.
local function paintIdentityLine(frame)
    local tex, view = frame.zuiIdLineTex, frame.zuiFamView
    if not tex or not view then
        return
    end
    local key = frame.zuiFamWarn and "warn" or (frame.zuiFamTarget and "target") or "-"
    if frame.zuiGFIdLine == key then
        return
    end
    frame.zuiGFIdLine = key
    local rim = D.surfaceAlpha(clamp01(view.settings.borderAlpha))
    local r, g, b, a = 1, 1, 1, 0
    if key == "warn" then
        r, g, b = D.color("warning")
        a = rim
    elseif key == "target" then
        r, g, b = D.color("accent")
        a = rim
    else
        -- (the line of the family, or none on a frame style: Identity.Of)
        local id = Identity.Of(view, frame.zuiIdArt)
        local line = id and id.line
        if line and line.show then
            local c = line.color
            r, g, b, a = c[1], c[2], c[3], (c[4] or 1) * rim
        end
    end
    for i = 1, 3 do
        if tex[i] then
            tex[i]:SetVertexColor(r, g, b, a)
        end
    end
end

local function paintLine(frame)
    if frame.zuiGFIdentity then
        paintIdentityLine(frame)
        return
    end
    local panel = frame.zuiPanel
    if not panel or not frame.zuiFamPlated then
        return
    end
    local key = frame.zuiFamWarn and "warn" or (frame.zuiFamTarget and "target") or "-"
    if panel.zuiGFLine == key then
        return
    end
    panel.zuiGFLine = key
    if key == "warn" then
        local r, g, b = D.color("warning")
        panel:SetFamilyLineColor(r, g, b, 1)
    elseif key == "target" then
        local r, g, b = D.color("accent")
        panel:SetFamilyLineColor(r, g, b, 1)
    else
        panel:SetFamilyLineColor(nil)
    end
end

local function textHasName(frame)
    local m = frame.zuiGS and frame.zuiGS.text
    return m == "name" or m == "name-deficit" or m == "name-percent" or m == "name-health-percent"
end

-- Content area of a plated frame: where the bars stand (absolute from the frame size, so a layout that runs again gives the same
-- numbers) and the head row. Re-anchors the health and power bar the way UF.LayoutBars did with the plain geometry.
local function plateGeometry(frame, border, mode)
    local geo, hb, pb = frame.zuiGeo, frame.zuiHealth, frame.zuiPower
    local I = (border.line and ((border.line.start or 0) + (border.line.show ~= false and 1 or 0))) or 1
    local H = frame.zuiH
    local wantedPower = (frame.zuiCfg.power and frame.zuiCfg.power.enabled and (frame.zuiCfg.powerHeight or 0) > 0
        and frame.zuiPowerAvail ~= false) and (frame.zuiCfg.powerHeight + px(1)) or 0
    local head = 0
    local headAllowed = mode ~= "simple" and not (frame.zuiKind == "raid" and bracketOf(frame) ~= "small")
    if headAllowed and textHasName(frame) and border.header and border.header.height then
        local room = H - 2 * I - wantedPower - Family.MIN_HEALTH
        head = math.min(border.header.height, room)
        if head < Family.MIN_HEAD then
            head = 0
        end
    end
    local ph = geo.powerH or 0
    if ph > 0 then
        ph = math.max(0, math.min(ph, H - 2 * I - head - Family.MIN_HEALTH - px(1)))
    end
    local side = I
    local variant = frame.zuiFamView and frame.zuiFamView.params.variants and frame.zuiFamView.params.variants.group
    if variant and variant.sideInset then
        side = math.max(I, variant.sideInset) -- the round ends of a soft plate: the bars keep clear of them
    end
    local far = side
    if border.plate and border.plate.endTexture and border.plate.endWidth then
        far = math.max(I, math.floor(border.plate.endWidth / 2))
    end
    local mirror = geo.mirror == true
    geo.inset, geo.header = I, head
    geo.top, geo.bottom = I + head, I
    geo.barLeft, geo.barRight = mirror and far or side, mirror and side or far
    geo.barWidth = frame.zuiW - geo.barLeft - geo.barRight
    geo.powerH = ph
    frame.zuiHeadRow = head > 0
    if hb then
        hb:ClearAllPoints()
        hb:SetPoint("TOPLEFT", frame, "TOPLEFT", geo.barLeft, -geo.top)
        hb:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -geo.barRight, geo.bottom + (ph > 0 and ph + px(1) or 0))
    end
    if pb then
        pb:ClearAllPoints()
        if ph > 0 then
            pb:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", geo.barLeft, geo.bottom)
            pb:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -geo.barRight, geo.bottom)
            pb:SetHeight(ph)
        end
        pb:SetShown(ph > 0)
    end
end

-- A family with an identity ---------------------------------------------------------------------------------------------------

local TOP_LEVEL = 13

-- The place of the aura icons of a family with an identity (recipe field `aura`, box `aura`: one icon at the far end of the health bar,
-- inside the outline with the clearance of the recipe). frame.zuiAuraZone (one table per frame, filled again by every layout, no
-- allocation after the first):
--   on, s      the recipe has a zone; the side of an icon: the box, at most the height of the health box minus 2. Where no icon
--              fits (the display library draws none under MIN_ICON) the rows of the right side are off (counts 0), never smaller
--   t          top of the icons (in the middle of the health box); right  right edge of the first icon; l  left edge of the zone
--   n          the number of icon places, from the right edge to the left; the value text ends before `l` when it shares a row
--   dispel, debuffs, ownBuffs   the places of each row (priority in this order); nil: the row stays where it was (the debuffs of a
--                               left corner)
--   key        a number that changes with the size or the counts (Elements/Auras.lua styles the displays again on a change)
-- The icons stay left of the far edge and keep to the places that are left after the value text, never more than MAX_PLACES.
local AURA_GAP, MAX_PLACES, VALUE_CHARS, VALUE_GLYPH, MIN_ICON = 2, 2, 4, 0.62, 8
local RIGHT_CORNER = { topright = true, bottomright = true }

local function auraZone(frame, art, box)
    local z = frame.zuiAuraZone
    if not z then
        z = { on = false, s = 0, t = 0, right = 0, l = 0, n = 0, key = 0 }
        frame.zuiAuraZone = z
    end
    z.on, z.n, z.key, z.dispel, z.debuffs, z.ownBuffs = false, 0, 0, nil, nil, nil
    local ab, hb, vb = box.aura, box.health, box.value
    local gs = frame.zuiGS
    if not (art.aura and ab and ab.shown and hb.shown and gs) then
        return z
    end
    local s = math.min(ab.w, ab.h, hb.h - 2)
    local dispel = gs.dispel and gs.dispel.enabled == true
    local debuffs = gs.debuffs and gs.debuffs.enabled == true and RIGHT_CORNER[gs.debuffs.position] == true
    local own = gs.ownBuffs and gs.ownBuffs.enabled == true
    local wanted = (dispel and 1 or 0) + (debuffs and gs.debuffs.max or 0) + (own and gs.ownBuffs.max or 0)
    -- the box of the recipe, and never closer than 2 px to the far end of the bar (the rounding of small frames)
    z.on, z.s, z.right = true, s, math.min(ab.l + ab.w, hb.l + hb.w - AURA_GAP)
    -- no room for the rows of the right side: they are off (their count is 0), the debuffs of a left corner stay
    z.dispel, z.debuffs, z.ownBuffs = 0, debuffs and 0 or nil, 0
    z.l, z.t = z.right, hb.t
    z.key = 1
    if s < MIN_ICON or wanted < 1 then
        return z
    end
    local right = z.right
    local t = hb.t + math.floor((hb.h - s) / 2)
    -- a value text in the same row (not the readout box of the tactical recipe) needs its width; the icons never take that
    local shares = vb and vb.shown and not (art.value and art.value.readout) and vb.t < t + s and vb.t + vb.h > t
    local need = 0
    if shares then
        local scale = ns.Theme and ns.Theme.fontScale
        scale = type(scale) == "number" and scale > 0 and scale or 1
        need = math.ceil(VALUE_CHARS * VALUE_GLYPH * math.max(6, math.min(D.type.small * scale, vb.h - 2)))
    end
    local room = right - (hb.l + need + 2 * AURA_GAP)
    local n = math.min(MAX_PLACES, wanted, math.floor((room + AURA_GAP) / (s + AURA_GAP)))
    if n < 1 then
        return z
    end
    local used = 0
    if dispel then
        z.dispel, used = 1, 1
    end
    if debuffs and used < n then
        z.debuffs = math.min(gs.debuffs.max, n - used)
        used = used + z.debuffs
    end
    if own and used < n then
        z.ownBuffs = math.min(gs.ownBuffs.max, n - used)
        used = used + z.ownBuffs
    end
    n = used
    if n < 1 then
        return z
    end
    z.t, z.n = t, n
    z.l = right - (n * s + (n - 1) * AURA_GAP)
    z.key = ((s * 8 + n) * 8 + z.dispel) * 64 + (z.debuffs or 0) * 8 + z.ownBuffs + 2
    -- the value text ends before the icons: it moves to the left by what it would reach into them, never past the bar
    if shares and vb.l + vb.w > z.l - AURA_GAP then
        vb.l = math.max(hb.l, z.l - AURA_GAP - vb.w)
        vb.w = math.min(vb.w, z.l - AURA_GAP - vb.l)
    end
    return z
end

-- The bars in the boxes of the recipe (Identity.Place): the same as UF.LayoutBars does for a unit frame with an identity, and the
-- geometry numbers the other elements read (top, bottom, barLeft, barRight, barWidth, powerH) from the health box. A group frame is
-- never mirrored and never free at the top.
local function placeIdentity(frame, art, letter)
    local geo, cfg = frame.zuiGeo, frame.zuiCfg
    local box = frame.zuiIdBox
    if not box then
        box = {}
        frame.zuiIdBox = box
    end
    local height, power, want = cfg.powerHeight, cfg.power, 0
    if power and power.enabled and type(height) == "number" and height > 0 and frame.zuiPowerAvail ~= false then
        want = height
    end
    geo.identity, geo.idLetter, geo.mirror = art, letter, false
    geo.plated, geo.header, geo.round, geo.medal = true, 0, nil, nil
    geo.pad, geo.padLeft, geo.padRight = 4, 4, 4
    geo.portraitW, geo.portraitInset, geo.twoLine = 0, 0, false
    Identity.Place(art, frame.zuiW, frame.zuiH, false, false, want, box)
    local health, bar = box.health, box.power
    geo.top = health.t
    geo.bottom = frame.zuiH - (health.t + health.h)
    geo.barLeft = health.l
    geo.barRight = frame.zuiW - (health.l + health.w)
    geo.barWidth = health.w
    geo.powerH = bar.shown and bar.h or 0
    auraZone(frame, art, box)
    local hb, pb = frame.zuiHealth, frame.zuiPower
    if hb then
        hb:ClearAllPoints()
        hb:SetPoint("TOPLEFT", frame, "TOPLEFT", health.l, -health.t)
        hb:SetSize(health.w, health.h)
    end
    if pb then
        pb:ClearAllPoints()
        if bar.shown then
            pb:SetPoint("TOPLEFT", frame, "TOPLEFT", bar.l, -bar.t)
            pb:SetSize(bar.w, bar.h)
        end
        pb:SetShown(bar.shown)
    end
    return box
end

-- The target frame of the member beside it (MemberTarget.lua) follows the silhouette.
local function followTarget(frame)
    local mt = GF.MemberTarget
    if mt and frame.zuiMT then
        mt.Follow(frame)
    end
    if GF.Actions and GF.Actions.Follow then
        GF.Actions.Follow(frame)
    end
end

-- Everything the identity put on a frame goes (another design, a frame too small for the recipe, legacy). Creates nothing.
local function dropIdentity(frame)
    UF.Family.HideIdentity(frame)
    frame.zuiGFIdentity, frame.zuiGFIdLine, frame.zuiIdArt, frame.zuiIdLetter = nil, nil, nil, nil
    if frame.zuiAuraZone then
        frame.zuiAuraZone.on, frame.zuiAuraZone.key = false, 0
    end
    local geo = frame.zuiGeo
    if geo then
        geo.identity, geo.idLetter = nil, nil
    end
    if frame.zuiTarget and GF.StyleTargetOutline then
        GF.StyleTargetOutline(frame.zuiTarget)
    end
    if frame.zuiThreat and GF.StyleThreatOutline then
        GF.StyleThreatOutline(frame.zuiThreat)
    end
    followTarget(frame)
end

local function layoutIdentity(frame, view, art, letter)
    local geo = frame.zuiGeo
    local deco = frame.zuiGroupFamily
    if deco then
        deco:Hide()
    end
    setPlate(frame, nil)
    accentEdge(frame, false)
    for _, chrome in pairs(frame.zuiChromes or {}) do
        chrome:SetShown(false)
    end
    frame.zuiFamPlated, frame.zuiHeadRow = nil, false
    frame.zuiGFIdentity = true
    frame.zuiIdArt, frame.zuiIdLetter = art, letter
    placeIdentity(frame, art, letter)
    frame.zuiNameOn = textHasName(frame)
    -- the small shield sits on the end of the name strap: no strap, no shield (and no crest on it)
    local ibox = frame.zuiIdBox
    if ibox and not (frame.zuiNameOn and ibox.zone.shown) then
        for i = 1, ibox.nOrn or 0 do
            if art.orn[i].name == "Shield" then
                ibox.orn[i].shown = false
                ibox.crest.shown = false
            end
        end
    end
    UF.Family.LayoutIdentity(frame, view)
    -- the crest of the client on the small shield (alliance): the unit frames draw it with the portrait, here it has no portrait
    local box = frame.zuiIdBox
    local crest = art.crest
    local top = frame.zuiIdPaintTop
    if crest and box.crest.shown and ns.Perf.profile ~= "performance" and view.params.cap and view.params.cap.crest then
        top = Identity.Painter(frame, "Top", TOP_LEVEL)
        frame.zuiIdPaintTop = top
        top:Begin()
        Identity.Crest(top, "Crest", view.params.cap.crest, box.crest)
    end
    frame.zuiGFIdLine = nil
    paintIdentityLine(frame)
    if frame.zuiTarget and GF.StyleTargetOutline then
        GF.StyleTargetOutline(frame.zuiTarget)
    end
    if frame.zuiThreat and GF.StyleThreatOutline then
        GF.StyleThreatOutline(frame.zuiThreat)
    end
    followTarget(frame)
end

-- The outline of a threat on a family with an identity: the strip PlateOutline of the plate (inside the plate edge,
-- Design/IdentityRecipes.lua parts.Outline, or OutlineWarn where the recipe has one: a double ring) in a painter of the outline box.
-- True: it is drawn, the four edges stay away. False: the outline box draws its four edges as before (no identity, or the recipe has
-- no outline part). The target draws four corner angles at the edge of the frame in every design instead (Elements/Body.lua).
local OUTLINE_TEX = { "Outline1", "Outline2", "Outline3" }
function Family.PlateOutline(frame, box, r, g, b, normal)
    local base = frame:GetFrameLevel()
    local art, ibox = frame.zuiGFIdentity and frame.zuiIdArt or nil, frame.zuiIdBox
    local shape, pbox, element
    if art and ibox then
        if ibox.plate.shown then
            shape, pbox, element = art.plate, ibox.plate, "Plate"
        elseif ibox.plateFlat.shown then
            shape, pbox, element = art.plate.flat, ibox.plateFlat, "PlateFlat"
        end
    end
    if shape and shape.parts and shape.parts.Outline then
        -- under the decoration (+9) and the texts: the name zone and its name stay readable where the outline crosses them (the strap of
        -- the horde); the box of the outline lies at +34 / +30 when it draws the four edges
        local level = base + (normal == 34 and 8 or 7)
        box:SetFrameLevel(level)
        local painter = Identity.Painter(box, "Outline", 0)
        painter.frame:SetFrameLevel(level)
        painter:Begin()
        local part = (normal == 30 and shape.parts.OutlineWarn) and "OutlineWarn" or "Outline"
        if painter:Strip("Outline", Identity.File(art, element, part), shape.rect, shape.atlas, art.plate.capL or 0,
            art.plate.capR or 0, pbox, false, "OVERLAY", 0, r, g, b, 1) then
            return true
        end
    end
    box:SetFrameLevel(base + (normal or 34))
    local painter = box.zuiIdPaintOutline
    if painter then
        painter:Hide()
    end
    return false
end

-- A new colour for the strip of an outline (a threat changes its colour); no layout.
function Family.TintOutline(box, r, g, b)
    local painter = box.zuiIdPaintOutline
    if not painter then
        return
    end
    for i = 1, 3 do
        local t = painter.tex[OUTLINE_TEX[i]]
        if t then
            t:SetVertexColor(r, g, b, 1)
        end
    end
end

-- Draws (or takes back) the family of one frame. No tint, no fill of the surfaces. `view` is optional: a state change reuses the
-- one of the last layout.
function Family.Layout(frame, view)
    local geo = frame.zuiGeo
    local deco = frame.zuiGroupFamily
    view = view or (geo and Family.View(frame)) or nil
    frame.zuiFamView = view
    local VD = ns.VisualDesigns
    local art, letter
    if view and geo then
        art, letter = Family.Identity(frame, view)
    end
    if art then
        layoutIdentity(frame, view, art, letter)
        return
    end
    local wasIdentity = frame.zuiGFIdentity
    if wasIdentity then
        dropIdentity(frame)
    end
    local mode = view and Family.Mode(frame, view)
    local border = view and plateVariant(VD.Style(view, "borderCompact", "compact"), view, "group") or nil
    if not (view and border and border.plate) then
        -- legacy, raid compatibility and modern: as before
        if view then
            deco = D.FamilyDeco(frame)
            frame.zuiGroupFamily = deco
            deco:Begin()
        elseif deco then
            deco:Hide()
        end
        local was = frame.zuiFamPlated or wasIdentity
        frame.zuiFamPlated, frame.zuiHeadRow = nil, nil
        setPlate(frame, nil)
        accentEdge(frame, true)
        if was and geo and UF.Geometry and not frame.zuiFamRestoring then
            -- the plain geometry and bars again (the plated layout had moved them)
            frame.zuiFamRestoring = true
            UF.Geometry(frame)
            UF.LayoutBars(frame)
            frame.zuiFamRestoring = nil
        end
        return
    end
    deco = D.FamilyDeco(frame)
    frame.zuiGroupFamily = deco
    deco:Begin() -- no ornaments on group frames: the plate is the whole family
    if wasIdentity then
        -- back from the silhouette of the identity: the plain geometry and the bars again, then the compact plate
        local plain = geo and UF.Geometry and not frame.zuiFamRestoring
        if plain then
            frame.zuiFamRestoring = true
            UF.Geometry(frame)
            UF.LayoutBars(frame)
            frame.zuiFamRestoring = nil
        end
    end
    local spec = border
    if mode == "simple" then
        -- 40 frames: only the line of the plate, no body
        spec = {}
        for k, v in pairs(border) do
            spec[k] = v
        end
        spec.body = nil
    end
    frame.zuiFamPlated = true
    setPlate(frame, spec)
    accentEdge(frame, false)
    plateGeometry(frame, border, mode)
    paintLine(frame)
end

-- `which`: "target" | "warn". Only the inner line of the plate changes with it; a frame without a view just remembers it.
function Family.State(frame, which, on)
    on = on == true
    local key = which == "warn" and "zuiFamWarn" or "zuiFamTarget"
    if (frame[key] == true) == on then
        return
    end
    frame[key] = on or nil
    paintLine(frame)
end

-- A new size of the frame (root units). The caller resizes the button itself (protected, out of combat).
function GF.SetFrameSize(frame, w, h)
    frame.zuiW, frame.zuiH = w, h
end

-- The size a frame of `kind` has right now: the bracket of the current group (or of the preview).
function GF.CurrentSize(kind)
    local gs = GF.settings(kind)
    return GF.FrameSize(kind, gs, GF.bracket or "small")
end

-- The size the buttons of a header really have: what its configuration snippet gives a new button.
function GF.AppliedSize(kind)
    local header = GF.AnyHeader(kind)
    local w = header and header:GetAttribute("zuiWidth")
    local h = header and header:GetAttribute("zuiHeight")
    if type(w) == "number" and type(h) == "number" then
        return w, h
    end
    return GF.CurrentSize(kind)
end

local function onAttribute(frame, name, value)
    if name == "unit" then
        UF.Retarget(frame, type(value) == "string" and value or nil)
        if frame.zuiMT then
            GF.MemberTarget.SetUnit(frame.zuiMT, value)
        end
        if frame.zuiMC then
            GF.MemberCast.SetUnit(frame.zuiMC, value)
        end
        if frame.zuiActionSlots then
            GF.Actions.UnitChanged(frame)
        end
    end
end

-- RegisterForClicks is a protected function on a protected button (no restricted-environment equivalent). The
-- buttons are created out of combat (Header.lua pre-creates every button a header can need), so it runs right here;
-- a button that appears in combat anyway gets it after combat, one entry per button.
local function registerClicks(child)
    if not ns.C.inCombat() then
        child:RegisterForClicks("AnyUp")
        return
    end
    ns.E.AfterCombat("zui_gf_clicks_" .. tostring(child:GetName() or child), function()
        child:RegisterForClicks("AnyUp")
    end)
end

-- Styles one button of a secure header. Called from the header's configuration snippet (through CallMethod, so
-- insecure; normally out of combat): only child regions, scripts and plain fields, apart from the protected
-- RegisterForClicks above. Size, anchors, attributes and visibility belong to the secure header and its snippet.
function GF.AdoptChild(child, kind)
    local gs = GF.settings(kind)
    child.zuiKind, child.zuiGS = kind, gs
    child.zuiW, child.zuiH = GF.AppliedSize(kind)
    local cfg = newCfg()
    child.zuiCfg = cfg
    map(child)
    child.zuiIsGroup = true
    UF.Adopt(child, child:GetName() or ("zui_group_" .. tostring(child)), nil, cfg, GF.ELEMENTS, "groupframes")
    registerClicks(child)
    child:SetScript("OnAttributeChanged", onAttribute)
    local unit = child:GetAttribute("unit")
    if type(unit) == "string" then
        UF.Retarget(child, unit)
    end
    return child
end

-- A plain, non-secure frame for the preview. `bracket` (optional): the preview shows the frame of this bracket of the raid
-- (small, medium, large) whatever the real group is; without it the frame is the one of the current group.
function GF.AdoptPreview(frame, kind, key, bracket)
    local gs = GF.settings(kind)
    frame.zuiKind, frame.zuiGS, frame.zuiBracket = kind, gs, bracket
    if bracket then
        frame.zuiW, frame.zuiH = GF.FrameSize(kind, gs, bracket)
    else
        frame.zuiW, frame.zuiH = GF.CurrentSize(kind)
    end
    local cfg = newCfg()
    frame.zuiCfg = cfg
    map(frame)
    UF.Adopt(frame, key, nil, cfg, GF.ELEMENTS, "groupframes")
    return frame
end

-- Calls fn(frame) for every real group frame of `kind` (nil: both).
function GF.EachChild(kind, fn)
    for i = 1, #GF.KINDS do
        local k = GF.KINDS[i]
        if kind == nil or kind == k then
            local list = GF.children[k]
            for j = 1, #list do
                fn(list[j])
            end
        end
    end
end

GF.children = { party = {}, raid = {} }
GF.previews = { party = {}, raid = {} }
