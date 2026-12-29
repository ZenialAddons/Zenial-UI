local ADDON, ns = ...

local D, UF = ns.D, ns.UF
local px = ns.Pixel.px
local Identity = ns.Identity

-- The visual design families (Design/VisualDesigns.lua) on every frame of the unit frames module. UF.Geometry asks for the view
-- (UF.Family.View) and keeps it in geo.design, UF.LayoutBars calls Layout. A family is a frame plate (Panel:SetFamilyPlate): the
-- edge, the inner line and the body of the family sit in one 9-slice on the chrome panel, 1 texel = 1 screen pixel. The content
-- area lies inside the edge (Family.Inset), above it a head row (name left, level right, the user's font and colours; both off:
-- no row), below it the health bar and the power bar. A square portrait is followed by a divider, a round one is a medallion of the
-- height of the frame whose socket (Elements/Portrait.lua) stands over the plate that begins at its centre.
-- Nothing here writes a setting, fills a surface or tints one; the decoration is children without a click area.
--   modern:   without a recipe (frames too small for one) the geometry and the panel edge as before; portrait and bars end in one
--             seam (accent colour), the socket ring of the round portrait replaces its dark rim. With its recipe (issue #55) the
--             identity path below: head row, value on the bar, one accent rail under the frame (the place of the class colour)
--   classic / suess / comic / minimal / tactical / alliance / horde: plate, head row, divider or socket, ornaments of the family
-- The classification (elite, rare, boss) and the class edge colour only the inner line (and the inner bevel of the socket); the
-- accent colours the divider. Rounded frames (pill) keep their geometry and wear the plate on the pill panel.
local Family = {}
UF.Family = Family

-- every frame of the module wears its family: player and target the full art, the others (target of target, focus, focus target,
-- pet, the boss frames) the compact one (Identity.Recipe); a frame too small for it the family plate of before (Family.Geometry)
local UNITS = { player = true, target = true, targettarget = true, focus = true, focustarget = true, pet = true }
for i = 1, 8 do
    UNITS["boss" .. i] = true
end
local PREVIEW_OWNER = "unitframes.preview"
local OVERLAP = 6 -- px of the bars that lie under a round portrait
Family.OVERLAP = OVERLAP
Family.MIN_HEALTH = 4 -- px the health bar keeps at least
Family.MIN_HEAD = 8 -- px a head row needs at least (less: it is gone)

-- The view of the active design for this frame, or nil: another unit, a legacy, raid or unknown selection. The preview frames
-- of the settings read the chosen but not yet applied design (Resolve with preview = true).
function Family.View(frame)
    if not UNITS[frame.zuiKey] or not ns.VisualDesigns then
        return nil
    end
    local preview = frame.zuiOwner == PREVIEW_OWNER
    if frame.zuiAdopted and not preview then
        return nil
    end
    return ns.VisualDesigns.ViewFor({ preview = preview })
end

-- The recipe of the identity of the design (Design/Identity.lua) for this frame: art, letter; nil = the family look of before.
-- UF.Geometry keeps it in frame.zuiIdArt / zuiIdLetter.
function Family.Identity(frame)
    local view = Family.View(frame)
    if not view then
        return nil
    end
    return Identity.Recipe(view, "unit", frame.zuiKey, frame.zuiW, frame.zuiH)
end

-- A design with a plate of its own (every family except modern without an identity recipe; modern with its recipe has one too).
function Family.Plated(frame)
    local geo = frame.zuiGeo
    local view = geo and geo.design
    return view ~= nil and (view.family ~= "modern" or geo.identity ~= nil)
end

local function isCompact(frame, view)
    return frame.zuiKey == "targettarget" or frame.zuiH < view.params.compactHeight
end

-- The border description (plate, line, divider, socket, head row) the frame wears, and whether it is the compact one.
function Family.Border(frame, view)
    local compact = isCompact(frame, view)
    return ns.VisualDesigns.Style(view, compact and "borderCompact" or "border", compact and "compact" or "normal"), compact
end

-- Depth of the edge in px: where the content area begins (the inner line is part of the edge).
function Family.Inset(border)
    local line = border and border.line
    if not line then
        return 1
    end
    return (line.start or 0) + (line.show ~= false and 1 or 0)
end

-- The power bar the settings ask for (px incl. the gap above it; 0 without), whether or not it has room: UF.LayoutBars shrinks it
-- when the frame is too small (Family.PowerRoom), the stored height stays.
function Family.PowerWanted(frame)
    local cfg = frame.zuiCfg
    local height = cfg.powerHeight
    if UF.PowerOn(cfg) then
        return height + px(1)
    end
    return 0
end

-- The power bar height a plated frame can show: what is left under the head row after MIN_HEALTH px of health bar; nil when
-- the frame is not plated (the bar keeps its set height). 0 hides the bar.
function Family.PowerRoom(frame, ph)
    local geo = frame.zuiGeo
    if not (geo and geo.plated) or ph <= 0 then
        return ph
    end
    local room = frame.zuiH - geo.top - geo.bottom - Family.MIN_HEALTH - px(1)
    return math.max(0, math.min(ph, room))
end

-- Geometry of a plated frame (called by UF.Geometry; nil when this frame is not plated). Returns the inset of the chrome panel
-- (a round portrait: the plate begins at its centre).
function Family.Geometry(frame, view, style, medal, mirror)
    local geo = frame.zuiGeo
    local border, compact = Family.Border(frame, view)
    if not border or not border.plate then
        return nil
    end
    local H = frame.zuiH
    local I = Family.Inset(border)
    local cfg = frame.zuiCfg
    local head, cut = 0, false
    local nameOn = cfg.name ~= nil and cfg.name.enabled == true
    local levelOn = cfg.level == true and H >= 40
    if (nameOn or levelOn) and border.header and border.header.height then
        -- sizes follow the frame: the stock values are 240 x 52 and 120 x 28
        local scaled = math.max(10, math.floor(border.header.height * H / (compact and 28 or 52) + 0.5))
        -- the health bar keeps Family.MIN_HEALTH px under the power bar (as set) and the head row: the head row gives way first,
        -- smaller and from MIN_HEAD px down not at all (then name and level sit where they do without a family)
        local room = H - 2 * I - Family.PowerWanted(frame) - Family.MIN_HEALTH
        head = math.min(scaled, room)
        if head < Family.MIN_HEAD then
            head = 0
        end
        cut = head < scaled
    end
    geo.plated, geo.inset, geo.header, geo.headCut = true, I, head, cut
    geo.top, geo.bottom, geo.portraitTop = I + head, I, I
    -- a slanted far end (comic) cuts into the content area: the bars end where the slant is deepest, half the width of the end sprite
    local far = I
    if border.plate.endTexture and border.plate.endWidth then
        far = math.max(I, math.floor(border.plate.endWidth / 2))
    end
    geo.far = far
    if medal then
        local d = medal.diameter
        local outer = d - medal.overlap
        geo.portraitW, geo.portraitInset = d, 0
        geo.barLeft, geo.barRight = mirror and far or outer, mirror and outer or far
        geo.padLeft, geo.padRight = mirror and 4 or 4 + medal.overlap, mirror and 4 + medal.overlap or 4
        geo.pad = 4 + medal.overlap
        geo.barWidth = frame.zuiW - geo.barLeft - geo.barRight
        return math.floor(d / 2)
    end
    local portrait = style ~= "none" and math.max(0, H - 2 * I) or 0
    local divider = border.divider and border.divider.width or 1
    local gap = portrait > 0 and divider or 0
    geo.portraitW, geo.portraitInset = portrait, I
    geo.barLeft = mirror and far or I + portrait + gap
    geo.barRight = mirror and I + portrait + gap or far
    geo.barWidth = frame.zuiW - geo.barLeft - geo.barRight
    geo.pad, geo.padLeft, geo.padRight = 4, 4, 4
    return 0
end

-- The panels: the plate on the one that is shown and none on the others (the chrome of the other side, the pill).
local function panelsOf(frame)
    local list = {}
    for _, chrome in pairs(frame.zuiChromes) do
        if chrome.zuiPanel then
            list[#list + 1] = chrome.zuiPanel
        end
    end
    local pill = frame.zuiPill and frame.zuiPill.zuiPanel
    if pill then
        list[#list + 1] = pill
    end
    return list
end

local function setPlate(frame, border, opts)
    local active = frame.zuiPanel
    for _, panel in ipairs(panelsOf(frame)) do
        if panel ~= active then
            panel:SetFamilyPlate(nil)
        end
    end
    if active then
        active:SetFamilyPlate(border, opts)
        active.zuiFamLineSig = nil
    end
end

-- The pill panel wears the edge colour of the family (in the opacity of the edges) as its border colour; every other panel and every
-- other design gets the colour of its own back.
local function pillEdge(frame, border)
    local active = frame.zuiPanel
    for _, panel in ipairs(panelsOf(frame)) do
        local c = panel == active and border and border.edge or nil
        if c then
            local sig = c[1] + c[2] * 3 + c[3] * 7 + (c[4] or 1) * 11
            if panel.zuiFamBorderSig ~= sig then
                panel.zuiFamBorderSig = sig
                panel:SetBorderColor(c[1], c[2], c[3], c[4] or 1)
            end
        elseif panel.zuiFamBorderSig ~= nil then
            panel.zuiFamBorderSig = nil
            panel:SetBorderColor(nil)
        end
    end
end

-- The accent edge strip of the panel gives way to the plate of a family (the accent colours the divider and the socket instead);
-- it comes back with the other designs.
local function accentEdge(frame, on)
    for _, panel in ipairs(panelsOf(frame)) do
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

-- Own textures of the family art on the decoration frame (the divider), created once.
local function art(frame, name)
    local pool = frame.zuiFamilyArt
    if not pool then
        pool = {}
        frame.zuiFamilyArt = pool
    end
    local t = pool[name]
    if not t then
        t = frame.zuiFamily.frame:CreateTexture(nil, "OVERLAY", nil, 3)
        t:SetTexture(D.tex.white)
        t:Hide()
        pool[name] = t
    end
    return t
end

local function hideArt(frame)
    frame.zuiDividerSig = nil
    if frame.zuiFamilyArt then
        for _, t in pairs(frame.zuiFamilyArt) do
            t:Hide()
        end
    end
end

-- The colour the edge of the legacy look would have: classification, class colour (both only with the accent edge on) or accent.
local function classColor(frame)
    local fake = frame.zuiPreview
    local class
    if fake then
        class = fake.class and not fake.hostile and fake.class or nil
    elseif frame.unit then
        -- frames without a unit yet (settings page previews, fresh frames) have no class colour
        local secret = ns.C.secret
        local _, value = UnitClass(frame.unit)
        local isPlayer = UnitIsPlayer(frame.unit)
        if not secret(value) and not secret(isPlayer) and value and isPlayer then
            class = value
        end
    end
    if class then
        return D.classColor(class)
    end
    return nil
end

-- The opacity of the family's edges (theme.borderAlpha; high contrast: opaque), also for the divider and the socket.
local function edgeAlpha()
    return D.surfaceAlpha(ns.Theme.borderAlpha)
end

-- Divider between a square portrait and the bars. With the accent edge on, the accent (or the class and classification colour on
-- it) is drawn as ONE strip as wide as the setting says (theme.edgeWidth, 1-4 px) from the portrait edge on, opaque like the accent
-- edge of the other looks; it takes the place of the divider colours, so there is never a second stripe, and the bars stay where they
-- are (a wider strip lies over the first pixels of the bar, a narrower one leaves the rest of the divider in the family colour).
-- Without the accent edge the divider has the colours of the family, in the opacity of the edges.
local function placeDivider(frame, geo, mirror, t, x, w)
    t:ClearAllPoints()
    if mirror then
        t:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -x, -geo.portraitTop)
        t:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -x, geo.inset)
    else
        t:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -geo.portraitTop)
        t:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x, geo.inset)
    end
    t:SetWidth(w)
    t:Show()
end

-- The divider is drawn again only when its signature changed (frame.zuiDividerSig = the numbers of the last drawing, nil after a
-- layout). The signature is plain numbers in one table per frame, so a tick without a change allocates nothing.
local function drawDivider(frame)
    local geo = frame.zuiGeo
    if not geo or geo.portraitW <= 0 or geo.medal then
        return
    end
    local mirror = geo.mirror == true
    local r, g, b, width
    if ns.Themes.EdgeOn(ns.Theme) then
        if frame.zuiClassKind then
            r, g, b = UF.Class.Colors(frame.zuiClassKind)
        elseif ns.Theme.classColorEdge == true then
            r, g, b = classColor(frame)
        end
        if not r then
            r, g, b = D.color("accent")
        end
        width = ns.Theme.edgeWidth
        width = type(width) ~= "number" and 2 or (width < 1 and 1 or (width > 4 and 4 or math.floor(width)))
    end
    local alpha = edgeAlpha()
    local at = geo.portraitInset + geo.portraitW
    local colorKey = r and (r + g * 3 + b * 7) or false
    local sig = frame.zuiDividerSig
    if sig and sig.at == at and sig.mirror == mirror and sig.color == colorKey and sig.width == (width or false)
        and sig.inset == geo.inset and sig.top == (geo.portraitTop or 0) and sig.alpha == alpha then
        return
    end
    local view = geo.design
    local border = view and Family.Border(frame, view)
    local spec = border and border.divider
    if not spec then
        return
    end
    if not sig then
        sig = {}
        frame.zuiDividerSig = sig
    end
    sig.at, sig.mirror, sig.color, sig.width = at, mirror, colorKey, width or false
    sig.inset, sig.top, sig.alpha = geo.inset, geo.portraitTop or 0, alpha
    if r then
        local t = art(frame, "accent")
        t:SetVertexColor(r, g, b, 1)
        placeDivider(frame, geo, mirror, t, at, px(width))
    end
    for i = (r and width or 0) + 1, spec.width or 1 do
        local color = (i == 1 and spec.color) or spec.color2 or spec.color
        local t = art(frame, "divider" .. i)
        t:SetVertexColor(color[1], color[2], color[3], (color[4] or 1) * alpha)
        placeDivider(frame, geo, mirror, t, at + px(i - 1), px(1))
    end
end

-- The inner line of the plate and the divider take the colour of the classification (two px wide) or, with the class edge on, the
-- class. Called after every change of the edge colour.
function Family.PaintLine(frame)
    local geo, panel = frame.zuiGeo, frame.zuiPanel
    if not panel or not Family.Plated(frame) then
        return
    end
    if geo.identity then
        Family.PaintIdentityLine(frame)
        return
    end
    local r, g, b, w
    if frame.zuiClassKind then
        r, g, b = UF.Class.Colors(frame.zuiClassKind)
        w = 2
    elseif ns.Themes.EdgeOn(ns.Theme) and ns.Theme.classColorEdge == true then
        r, g, b = classColor(frame)
    end
    local key, line = r and (r + g * 3 + b * 7) or false, w or false
    if panel.zuiFamLineSig ~= true or panel.zuiFamLineKey ~= key or panel.zuiFamLineW ~= line then
        panel.zuiFamLineSig, panel.zuiFamLineKey, panel.zuiFamLineW = true, key, line
        if r then
            panel:SetFamilyLineColor(r, g, b, 1, w)
        else
            panel:SetFamilyLineColor(nil)
        end
    end
    -- a pill is a round contour of its own: no divider (the first layout had none either, a later colour change must not add one)
    if geo.round then
        return
    end
    if geo.plated and geo.design and frame.zuiFamilyArt then
        drawDivider(frame)
    end
end

function Family.Layout(frame)
    local geo = frame.zuiGeo
    local view = geo and geo.design
    local deco = frame.zuiFamily
    if UF.RefreshPortraitRing then
        UF.RefreshPortraitRing(frame) -- the socket of the family, or the standard ring again
    end
    if frame.zuiOwner == "groupframes" then
        return -- group and raid frames wear their own family (Modules/GroupFrames/Style.lua) and its edge on the same panel
    end
    if geo and geo.identity then
        -- a family with an identity: the plate, the zone, the ornaments and the masks of its recipe, none of the older family look
        if deco then
            deco:Hide()
            hideArt(frame)
        end
        setPlate(frame, nil)
        accentEdge(frame, false)
        Family.LayoutIdentity(frame, view)
        return
    end
    Family.HideIdentity(frame)
    if not view then
        if deco then
            deco:Hide()
            hideArt(frame)
        end
        setPlate(frame, nil)
        accentEdge(frame, true)
        return
    end
    local VD = ns.VisualDesigns
    deco = D.FamilyDeco(frame)
    frame.zuiFamily = deco
    deco:Begin()
    hideArt(frame)
    local mirror = geo.mirror == true
    local border, compact = Family.Border(frame, view)
    local plated = view.family ~= "modern"
    -- a pill is a round contour of its own: the family gives it its edge colour instead of a square plate beside it
    local pill = geo.round ~= nil
    setPlate(frame, plated and not pill and border or nil, { mirror = mirror, round = geo.medal ~= nil and geo.round == nil })
    pillEdge(frame, plated and pill and border or nil)
    accentEdge(frame, not plated)

    if geo.round then
        Family.PaintLine(frame)
        return -- the pill keeps its own geometry: no divider, no ornament
    end

    if not plated then
        -- modern: the seam between a square portrait and the bars, one inner edge in the accent colour
        if geo.portraitW > 0 and not geo.medal then
            local at = geo.portraitInset + geo.portraitW
            local accent = ns.Themes.EdgeOn(ns.Theme) and px(math.max(1, ns.Themes.EdgeWidth(ns.Theme))) or 0
            if at > accent then
                deco:Seam(VD.Style(view, mirror and "joinRight" or "joinLeft", compact and "compact" or "normal"), at, geo.top, geo.bottom, mirror)
            end
        end
        return
    end

    -- the divider of a square portrait is drawn by PaintLine (its colour follows the edge colour)
    art(frame, "divider1")
    -- the star on the far top corner (suess), the gloss line on the health bar, the short gloss of the compact tactical frame, the
    -- scale marks: decorative, the first to go on a compact frame
    -- a head row that had to shrink or go takes the ornaments with it
    if not geo.headCut then
        deco:Frame(border, { onEdge = true, mirror = mirror, free = px(3) })
        deco:Shine(border, geo.barLeft, geo.barRight, geo.top)
        deco:TopShine(border, 4, 4, 0, mirror)
        deco:Segments(frame.zuiHealth, border and border.segments, border, geo.barWidth)
    end
    frame.zuiPanel.zuiFamLineSig = nil
    Family.PaintLine(frame)
end

-- A family with an identity (Design/Identity.lua, Design/IdentityRecipes.lua) ---------------------------------------------------

-- The colour of a piece of art: white for a family (its art is painted), for a piece of a frame style that names a tint ("edge",
-- "accent", "body") that colour of the identity the frame is drawn with (Identity.Of).
local function tintOf(id, key, alpha)
    local c = key and id[key]
    if c then
        return c[1], c[2], c[3], alpha
    end
    return 1, 1, 1, alpha
end
-- UF.LayoutBars has placed the boxes (frame.zuiIdBox, Identity.Place); the elements have laid out their parts (name, level, health
-- text, portrait). This draws the rest on painter frames without a click area, as children of the unit frame:
--   Plate (+0, under the bars)  shadow, body, rim and line of the plate (3-slice strips)
--   Deco  (+9, over the bars)   name zone, ornaments, elite ornaments, level sprite, readout, lines, bar segments
--   Top   (+13, over the portrait frame)  ornaments that lie "above", the crest of the client
-- plus the masks of the bars and the pattern under the health fill. The performance profile keeps plate, zone, portrait frame,
-- level ground and readout and drops masks, patterns, ornaments, lines, segments and shadows.

local PLATE_LEVEL, DECO_LEVEL, TOP_LEVEL = 0, 9, 13
local LINE_NAMES = { "PlateLine1", "PlateLine2", "PlateLine3" }
local FLASH_NAMES = { "PlateFlash1", "PlateFlash2", "PlateFlash3" }
local HOVER_NAMES = { "PlateHover1", "PlateHover2", "PlateHover3" }

local function clamp01(v)
    v = type(v) == "number" and v or 1
    return v < 0 and 0 or (v > 1 and 1 or v)
end

local names = {}
local function numbered(prefix, i)
    local byPrefix = names[prefix]
    if not byPrefix then
        byPrefix = {}
        names[prefix] = byPrefix
    end
    local n = byPrefix[i]
    if not n then
        n = prefix .. i
        byPrefix[i] = n
    end
    return n
end

-- Which ornament (index) or the level a elite element replaces: 0 = nothing, -1 = the level sprite. Worked out once per recipe.
local function replacedBy(art, i)
    local cache = art.zuiRepl
    if not cache then
        cache = {}
        art.zuiRepl = cache
        for j = 1, #(art.elite or {}) do
            local what = art.elite[j].replaces
            local index = 0
            if what == "level" then
                index = -1
            elseif what then
                for k = 1, #(art.orn or {}) do
                    if "orn:" .. art.orn[k].name == what then
                        index = k
                    end
                end
            end
            cache[j] = index
        end
    end
    return cache[i] or 0
end

-- Shows the elite ornaments and hides what they replace (and the other way round). Only Show / Hide, and for the silver ornaments of a
-- rare unit a swap to the silver file of the same shape (the media names were worked out at the layout).
local function applyElite(frame, mode)
    local n = frame.zuiIdEliteN
    if not n then
        return
    end
    local on = mode ~= nil and mode ~= false
    local elite, replaced = frame.zuiIdEliteTex, frame.zuiIdReplaced
    local files = mode == "silver" and frame.zuiIdEliteSilver or frame.zuiIdEliteGold
    for i = 1, n do
        local t = elite[i]
        if t then
            if on and files and files[i] and t.zuiEliteFile ~= files[i] then
                t.zuiEliteFile = files[i]
                D.FamilyDecoLoads(t, files[i])
            end
            t:SetShown(on)
        end
        t = replaced[i]
        if t then
            t:SetShown(not on)
        end
    end
end

-- Elite, rare elite and boss units wear the elite ornament of the family in gold (spec 5.6), a rare unit the same ornament in silver.
-- mode: false = none, true = gold, "silver" = silver (Family.EliteMode).
function Family.SetElite(frame, mode)
    if mode ~= "silver" then
        mode = mode == true
    end
    if frame.zuiIdElite == mode then
        return
    end
    frame.zuiIdElite = mode
    applyElite(frame, mode)
end

-- Is this classification kind (UF.Class.Of) one that wears the elite ornament in gold.
function Family.IsEliteKind(kind)
    return kind == "elite" or kind == "rareelite" or kind == "boss"
end

-- What a classification kind wears: gold (elite, rare elite, boss), silver (rare), nothing.
function Family.EliteMode(kind)
    if kind == "rare" then
        return "silver"
    end
    return Family.IsEliteKind(kind)
end

-- The colour of the line of the plate: a threat, else the classification, else the class colour with the accent edge on (the same decision as
-- the older family look), else the line colour of the family (when it shows); alpha 0 = no line. A family whose elite ornament alone shows
-- the classification (params.classLine = false: signature, the gold cut stays the only gold) keeps the line for threat and class colour.
local function lineColor(frame, view, rail)
    local r, g, b
    -- a threat colours the line at full opacity: it is information, not a decoration
    local threat = frame.zuiThreatStatus
    if type(threat) == "number" and threat >= 1 and threat <= 3 then
        r, g, b = UF.ThreatColor(threat)
        return r, g, b, 1
    end
    if frame.zuiClassKind and view.params.classLine ~= false then
        r, g, b = UF.Class.Colors(frame.zuiClassKind)
    elseif not rail and view.params.classEdge ~= false and ns.Themes.EdgeOn(ns.Theme) and ns.Theme.classColorEdge == true then
        -- (params.classEdge = false, minimal: the line is the thick form of a state alone, the class colour never takes it)
        r, g, b = classColor(frame)
    end
    local rim = D.surfaceAlpha(clamp01(view.settings.borderAlpha))
    if r then
        return r, g, b, rim
    end
    local line = Identity.Of(view, frame.zuiIdArt).line
    if line and line.show then
        local c = line.color
        return c[1], c[2], c[3], (c[4] or 1) * rim
    end
    return 1, 1, 1, 0
end

-- The colour of the rail (a recipe line of the colour "accent", modern): the class colour with the class edge on, else the accent. It is
-- the place of the class colour on such a frame, so the line of the plate is left to a threat.
local function railColor(frame, view)
    local r, g, b
    if ns.Themes.EdgeOn(ns.Theme) and ns.Theme.classColorEdge == true then
        r, g, b = classColor(frame)
    end
    if not r then
        r, g, b = D.color("accent")
    end
    return r, g, b, D.surfaceAlpha(clamp01(view.settings.borderAlpha))
end

function Family.PaintIdentityLine(frame)
    local tex, view = frame.zuiIdLineTex, frame.zuiGeo.design
    if not tex or not view then
        return
    end
    local rail = frame.zuiIdRail
    local r, g, b, a = lineColor(frame, view, rail)
    local sig = r + g * 3 + b * 7 + a * 11
    local rr, rg, rb, ra = 0, 0, 0, 0
    if rail then
        rr, rg, rb, ra = railColor(frame, view)
        sig = sig + rr * 13 + rg * 17 + rb * 19 + ra * 23
    end
    if frame.zuiIdLineSig == sig then
        return
    end
    frame.zuiIdLineSig = sig
    for i = 1, 3 do
        if tex[i] then
            tex[i]:SetVertexColor(r, g, b, a)
        end
    end
    if rail then
        rail:SetVertexColor(rr, rg, rb, ra)
    end
end

-- The masks of both bars on the textures that draw them (fill, background, trail, overlays, heal prediction, low health, the pattern;
-- cost and regeneration on the power bar). Repeated calls cost nothing for textures that have the mask; a restyle of a bar may bring
-- a new fill texture, so the bars call this again (bar.zuiOnStyle).
local function addTextures(list, bar)
    if bar then
        local textures = D.barTextures(bar)
        for i = 1, #textures do
            list[#list + 1] = textures[i]
        end
    end
end

local function fillList(frame)
    local list = frame.zuiIdList
    if not list then
        list = {}
        frame.zuiIdList = list
    end
    for i = #list, 1, -1 do
        list[i] = nil
    end
    return list
end

function Family.ApplyIdentityMasks(frame)
    if not (frame.zuiIdMaskOn and frame.zuiIdArt) then
        return
    end
    local hb, pb = frame.zuiHealth, frame.zuiPower
    local art = frame.zuiIdArt
    -- a slot without a mask file in the recipe gets no mask: a mask texture without a file would hide the whole fill
    local list
    if art.health.mask or art.health.cut then
        list = fillList(frame)
        addTextures(list, hb)
        list[#list + 1] = frame.zuiPred and frame.zuiPred:GetStatusBarTexture() or nil
        list[#list + 1] = frame.zuiLowTex
        list[#list + 1] = hb and hb.zuiIdPattern
        list[#list + 1] = frame.zuiIdCells
        local dots = frame.zuiDotW and ns.Dots.Widget.Textures(frame.zuiDotW)
        for i = 1, dots and #dots or 0 do
            list[#list + 1] = dots[i]
        end
        Identity.ApplyMask(frame, "health", list)
        -- the slanted end of the fill (a frame style): the fill and the forecast that lies on its end
        local fill = hb and hb:GetStatusBarTexture()
        local trail = hb and hb.zuiTrailFrame and hb.zuiTrailFrame:GetStatusBarTexture() or nil
        local ibox = frame.zuiIdBox
        if Identity.SetTip(frame, fill, trail, frame.zuiIdTip, ibox and ibox.health, ibox and ibox.mirror) then
            list = fillList(frame)
            list[1] = fill
            -- (the moving bands of the animated bar style lie on the fill)
            local motion = hb.zuiMotionObj
            list[#list + 1] = motion and motion.flow or nil
            list[#list + 1] = motion and motion.band or nil
            for i = 1, dots and #dots or 0 do
                list[#list + 1] = dots[i]
            end
            Identity.ApplyTip(frame, list, frame.zuiPred and frame.zuiPred:GetStatusBarTexture() or nil, trail)
        end
    end
    if art.power and (art.power.mask or art.power.cut) and frame.zuiIdMaskPower then
        list = fillList(frame)
        addTextures(list, pb)
        list[#list + 1] = frame.zuiPowerCost
        list[#list + 1] = frame.zuiRegenBar and frame.zuiRegenBar:GetStatusBarTexture() or nil
        Identity.ApplyMask(frame, "power", list)
    end
end

-- Takes everything of the identity away (another design, another size, legacy). Creates nothing.
function Family.HideIdentity(frame)
    local p = frame.zuiIdPaintPlate
    if p then
        p:Hide()
    end
    p = frame.zuiIdPaintDeco
    if p then
        p:Hide()
    end
    p = frame.zuiIdPaintTop
    if p then
        p:Hide()
    end
    p = frame.zuiIdPaintRing
    if p then
        p:Hide()
    end
    frame.zuiIdEliteN, frame.zuiIdLineSig, frame.zuiIdMaskOn, frame.zuiIdMaskArt, frame.zuiIdMaskPower = nil, nil, nil, nil, nil
    frame.zuiIdTip = nil
    frame.zuiIdInk = nil
    Identity.ClearMasks(frame)
    if frame.zuiIdCells then
        frame.zuiIdCells:Hide() -- the cell lines of a frame style
    end
    local hb, pb = frame.zuiHealth, frame.zuiPower
    if hb then
        Identity.Pattern(hb, nil)
        if hb.zuiOnStyle == frame.zuiIdHook then
            hb.zuiOnStyle = nil
        end
    end
    if pb and pb.zuiOnStyle == frame.zuiIdHook then
        pb.zuiOnStyle = nil
    end
end

-- Spec 5.4: a frame without a portrait (setting none) draws nothing that is bound to the portrait: its ornaments, elite ornaments,
-- the level ground, the crest. Only the boxes are switched off (no allocation); the layout and the text layout read them.
-- The level text of such a recipe (a coin on the portrait) falls back to plain text at the far end of the name zone, opposite the
-- name, inside the zone without its end pieces (frame.zuiIdLevelFb: the text layout cuts the name 4 px before it, the level takes the ink of a light zone). Without a level
-- in the settings or without a name zone there is no level box.
function Family.DropPortraitBound(frame, art, box)
    if not (art and art.portrait and box) then
        frame.zuiIdLevelFb = nil
        return
    end
    for i = 1, box.nOrn or 0 do
        if art.orn[i].portrait then
            box.orn[i].shown = false
        end
    end
    for i = 1, box.nElite or 0 do
        if art.elite[i].portrait then
            box.elite[i].shown = false
        end
    end
    local fallback = false
    local level = art.level
    if level then
        local sprite = level.sprite
        if level.portrait or (sprite and sprite.portrait) then
            box.levelSprite.shown = false
        end
        -- a level with a place of its own without a portrait (level.bare) keeps the box Identity.Place gave it
        if level.portrait and not level.bare then
            local cfg, nb = frame.zuiCfg, box.name
            local zone = art.name and art.name.zone
            local text = level.text
            if cfg.level == true and cfg.name and cfg.name.enabled == true and zone and text and nb.shown and box.zone.shown then
                local w = math.max(10, math.floor(text[3] * (box.sx or box.sy or 1) + 0.5))
                local lb = box.level
                lb.l = box.mirror and nb.l or nb.l + nb.w - w
                -- inside the label: the zone without its end pieces (candy ends, stars) and a margin of 3 px
                local zb = box.zone
                local inner, outer = zb.l + (zb.cl or 0) + 3, zb.l + zb.w - (zb.cr or 0) - 3
                if lb.l + w > outer then
                    lb.l = outer - w
                end
                if lb.l < inner then
                    lb.l = inner
                end
                -- and clear of an ornament that stands over the end of the zone (the star of suess): moved inward, never past the margin
                for i = 1, box.nOrn or 0 do
                    local ob = box.orn[i]
                    if ob.shown and ob.t < nb.t + nb.h and ob.t + ob.h > nb.t and ob.l < lb.l + w and ob.l + ob.w > lb.l then
                        if box.mirror then
                            lb.l = math.min(ob.l + ob.w + 1, outer - w)
                        else
                            lb.l = math.max(ob.l - w - 1, inner)
                        end
                    end
                end
                lb.t, lb.w, lb.h, lb.shown = nb.t, w, nb.h, true
                fallback = true
            else
                box.level.shown = false
            end
        end
    end
    local crest = art.crest
    if crest and crest.portrait then
        box.crest.shown = false
    end
    if (frame.zuiIdLevelFb == true) ~= fallback then
        frame.zuiLevelRGB = nil -- the level takes another colour (ink on a light zone)
    end
    frame.zuiIdLevelFb = fallback or nil
end

local function eliteLists(frame)
    local elite, replaced = frame.zuiIdEliteTex, frame.zuiIdReplaced
    if not elite then
        elite, replaced = {}, {}
        frame.zuiIdEliteTex, frame.zuiIdReplaced = elite, replaced
        frame.zuiIdEliteGold, frame.zuiIdEliteSilver = {}, {}
    end
    return elite, replaced
end

function Family.LayoutIdentity(frame, view)
    local geo, art, box = frame.zuiGeo, frame.zuiIdArt, frame.zuiIdBox
    local id = Identity.Of(view, art) -- (an art of a frame style: the colours of the family on the forms of the style)
    local mirror = geo.mirror == true
    local perf = ns.Perf.profile == "performance"
    local settings = view.settings
    local rim = D.surfaceAlpha(clamp01(settings.borderAlpha))
    local bodyAlpha = D.surfaceAlpha(clamp01(settings.bgAlpha))
    local compact = frame.zuiIdLetter == "C"
    local cfg = frame.zuiCfg

    -- the shadow of the offset colour (comic): the accent, only when the style allows one
    local shadowOn, sr, sg, sb = false, 1, 1, 1
    if not perf then
        local border = ns.VisualDesigns.Style(view, compact and "borderCompact" or "border", compact and "compact" or "normal")
        if border and border.shadow ~= nil then
            shadowOn = true
            local fixed = id.shadow
            if fixed then
                sr, sg, sb = fixed[1], fixed[2], fixed[3] -- comic: fixed yellow, the accent colours only the line
            else
                sr, sg, sb = D.color("accent")
            end
        end
    end

    -- the plate -------------------------------------------------------------------------------------------------------------------
    local plate = Identity.Painter(frame, "Plate", PLATE_LEVEL)
    frame.zuiIdPaintPlate = plate
    plate:Begin()
    local lineTex = frame.zuiIdLineTex
    if not lineTex then
        lineTex = {}
        frame.zuiIdLineTex = lineTex
    end
    lineTex[1], lineTex[2], lineTex[3] = nil, nil, nil
    local flashTex = frame.zuiIdFlashTex
    if not flashTex then
        flashTex = {}
        frame.zuiIdFlashTex = flashTex
    end
    flashTex[1], flashTex[2], flashTex[3] = nil, nil, nil
    local hoverTex = frame.zuiIdHoverTex
    if not hoverTex then
        hoverTex = {}
        frame.zuiIdHoverTex = hoverTex
    end
    hoverTex[1], hoverTex[2], hoverTex[3] = nil, nil, nil
    local shape, pbox, element
    if box.plate.shown then
        shape, pbox, element = art.plate, box.plate, "Plate"
    elseif box.plateFlat.shown then
        shape, pbox, element = art.plate.flat, box.plateFlat, "PlateFlat"
    end
    if shape then
        local capL, capR = art.plate.capL or 0, art.plate.capR or 0
        local parts, rect, atlas = shape.parts, shape.rect, shape.atlas
        if parts.Shadow and shadowOn then
            plate:Strip("PlateShadow", Identity.File(art, element, "Shadow"), rect, atlas, capL, capR, pbox, mirror, "BACKGROUND", -8,
                sr, sg, sb, 0.9 * rim)
        end
        if parts.Body and id.body then
            local c = id.body
            plate:Strip("PlateBody", Identity.File(art, element, "Body"), rect, atlas, capL, capR, pbox, mirror, "BACKGROUND", -7,
                c[1], c[2], c[3], bodyAlpha)
        end
        if parts.Rim then
            -- the rim of a family is painted in its colours; the grey rim of a style takes the edge colour of the family (id.edge)
            local e = id.edge
            plate:Strip("PlateRim", Identity.File(art, element, "Rim"), rect, atlas, capL, capR, pbox, mirror, "BORDER", 0,
                e and e[1] or 1, e and e[2] or 1, e and e[3] or 1, rim)
        end
        if parts.Accent and id.accent then
            -- the accent of a style (the edge on its cut): above the line of a state, which runs round the body beside it
            local c = id.accent
            plate:Strip("PlateAccent", Identity.File(art, element, "Accent"), rect, atlas, capL, capR, pbox, mirror, "BORDER", 3,
                c[1], c[2], c[3], rim)
        end
        if parts.Line then
            if plate:Strip("PlateLine", Identity.File(art, element, "Line"), rect, atlas, capL, capR, pbox, mirror, "BORDER", 1, 1, 1, 1, 0) then
                for i = 1, 3 do
                    lineTex[i] = plate.tex[LINE_NAMES[i]]
                end
            end
            -- mouse-over and target flash follow the silhouette: the line once more in the accent, invisible until used
            local ar, ag, ab = D.color("accent")
            if plate:Strip("PlateHover", Identity.File(art, element, "Line"), rect, atlas, capL, capR, pbox, mirror, "BORDER", 2,
                ar, ag, ab, 1) then
                for i = 1, 3 do
                    hoverTex[i] = plate.tex[HOVER_NAMES[i]]
                    hoverTex[i]:SetAlpha(0)
                end
            end
            if frame.zuiKey == "target" then
                if plate:Strip("PlateFlash", Identity.File(art, element, "Line"), rect, atlas, capL, capR, pbox, mirror, "BORDER", 2,
                    ar, ag, ab, 1) then
                    for i = 1, 3 do
                        flashTex[i] = plate.tex[FLASH_NAMES[i]]
                        flashTex[i]:SetAlpha(0)
                    end
                end
            end
        end
    end

    -- the bars: pattern and masks ----------------------------------------------------------------------------------------------------
    local hb, pb = frame.zuiHealth, frame.zuiPower
    local hs, ps = art.health, art.power
    Identity.Pattern(hb, (not perf) and hs.pattern or nil, box.health.w, box.health.h)
    local maskOn = (not perf) and Identity.Masks(frame) ~= false
    -- a resource mask that is a gap for the number (ps.gap, minimal) only while the number shows: else the line stays whole
    local powerMask = (ps.mask ~= nil or ps.cut ~= nil) and (not ps.gap or frame.zuiPowerShowText == true)
    if frame.zuiIdMaskArt ~= art or frame.zuiIdMaskOn ~= maskOn or frame.zuiIdMaskPower ~= powerMask then
        Identity.ClearMasks(frame)
        frame.zuiIdMaskArt, frame.zuiIdMaskOn, frame.zuiIdMaskPower = art, maskOn, powerMask
        if UF.RefreshPortraitMask then
            UF.RefreshPortraitMask(frame) -- the portrait lost its mask with the others: it puts it on again
        end
    end
    if maskOn then
        -- a cut (a frame style) is as deep as the height of the bar asks for at the angle of the plate: the caps of the plate scale
        -- with box.sx and its height with box.sy, so the end of the bar stays parallel to the cut at every size and bar height
        local slope = box.sx / box.sy
        frame.zuiIdTip = hs.tip and hs.cut and box.health.h * hs.cut * slope or nil
        if hs.mask then
            Identity.SetMask(frame, "health", mirror and Identity.Mirror(hs.mask.file) or hs.mask.file, box.health)
        elseif hs.cut then
            Identity.SetCut(frame, "health", box.health.h * hs.cut * slope, box.health, mirror, hs.cutEnd, hs.cutBoth)
        end
        if powerMask then
            if ps.mask then
                Identity.SetMask(frame, "power", mirror and Identity.Mirror(ps.mask.file) or ps.mask.file, box.power)
            else
                Identity.SetCut(frame, "power", box.power.h * ps.cut * slope, box.power, mirror, ps.cutEnd, ps.cutBoth)
            end
        end
        if not frame.zuiIdHook then
            frame.zuiIdHook = function()
                Family.ApplyIdentityMasks(frame)
            end
        end
        hb.zuiOnStyle = frame.zuiIdHook
        if pb then
            pb.zuiOnStyle = frame.zuiIdHook
        end
        Family.ApplyIdentityMasks(frame)
    else
        frame.zuiIdTip = nil
        if hb.zuiOnStyle == frame.zuiIdHook then
            hb.zuiOnStyle = nil
        end
        if pb and pb.zuiOnStyle == frame.zuiIdHook then
            pb.zuiOnStyle = nil
        end
    end

    -- the decoration over the bars ----------------------------------------------------------------------------------------------------
    local deco = Identity.Painter(frame, "Deco", DECO_LEVEL)
    frame.zuiIdPaintDeco = deco
    deco:Begin()
    local top = frame.zuiIdPaintTop
    if top then
        top:Hide()
    end
    local name = art.name
    local levelOn = frame.zuiLevelOn == true
    local zone = name and name.zone
    -- the name zone: only while the name is on; the light one under the ink of the family, the dark one under any colour of the user
    if zone and frame.zuiNameOn and box.zone.shown then
        local light = cfg.name.color == "white" or not zone.parts.Dark
        local file = Identity.File(art, "Name", light and "Light" or "Dark")
        -- a zone of fixed width that grows without a portrait (art.bare.zoneCap) keeps its ends and stretches only its middle
        local caps = box.bare and art.bare.zoneCap
        if zone.ax == "S" or caps then
            deco:Strip("Zone", file, zone.rect, zone.atlas, zone.capL or (caps and caps[1]) or 0,
                zone.capR or (caps and caps[2]) or 0, box.zone, mirror, "ARTWORK", 0,
                tintOf(id, zone.tint, rim))
        else
            deco:Single("Zone", file, zone.rect, zone.atlas, box.zone, mirror, "ARTWORK", 0, tintOf(id, zone.tint, rim))
        end
    end

    local eliteTex, replaced = eliteLists(frame)
    local levelTex = false
    local ornTex = frame.zuiIdOrnTex
    if not ornTex then
        ornTex = {}
        frame.zuiIdOrnTex = ornTex
    end
    local nOrn, nElite = (not perf) and box.nOrn or 0, (not perf) and box.nElite or 0
    local needTop = false
    for i = 1, nOrn do
        local it = art.orn[i]
        ornTex[i] = false
        if it.above then
            needTop = true
        elseif box.orn[i].shown
            and deco:Single(numbered("Orn", i), it.file, it.rect, it.atlas, box.orn[i], mirror, "ARTWORK", 1, tintOf(id, it.tint, rim)) then
            ornTex[i] = deco.tex[numbered("Orn", i)]
        end
    end
    -- the closing pieces of the variant without a portrait (art.bare.orn): `flip` draws a piece of the far end mirrored at the near end
    local bare = box.bare and art.bare
    for i = 1, (not perf) and bare and box.nBareOrn or 0 do
        local it = bare.orn[i]
        if box.bareOrn[i].shown then
            deco:Single(numbered("BareOrn", i), it.file, it.rect, it.atlas, box.bareOrn[i], mirror ~= (it.flip == true), "ARTWORK", 1,
                tintOf(id, it.tint, rim))
        end
    end
    -- the level ground (not in the head of a plain frame: only with a level on)
    local level = art.level
    local sprite = level and level.sprite
    if sprite and levelOn and box.levelSprite.shown then
        if deco:Single("LevelSprite", sprite.file, sprite.rect, sprite.atlas, box.levelSprite, mirror, "ARTWORK", 3,
            tintOf(id, sprite.tint, rim)) then
            levelTex = deco.tex.LevelSprite
        end
    end
    -- the elite ornaments: laid out in every case (Show / Hide only on a change of the classification)
    frame.zuiIdEliteN = nElite
    local goldFile, silverFile = frame.zuiIdEliteGold, frame.zuiIdEliteSilver
    for i = 1, nElite do
        local it = art.elite[i]
        eliteTex[i], replaced[i] = false, false
        goldFile[i], silverFile[i] = Identity.Media(it.file), Identity.Media(it.silver or it.file)
        local what = replacedBy(art, i)
        local usable = it.replaces ~= "level" or levelOn
        if it.above then
            needTop = true
        elseif usable and box.elite[i].shown
            and deco:Single(numbered("Elite", i), it.file, it.rect, it.atlas, box.elite[i], mirror, "ARTWORK", it.replaces and 3 or 2, 1, 1, 1, rim) then
            eliteTex[i] = deco.tex[numbered("Elite", i)]
            eliteTex[i].zuiEliteFile = goldFile[i] -- Single loaded the gold file
            replaced[i] = (what == -1 and levelTex) or (what > 0 and ornTex[what]) or false
        end
    end
    -- the readout (tactical): the dark field of the health text
    local value = art.value
    local readout = value and value.readout
    if readout and box.readout.shown then
        deco:Single("Readout", readout.file, readout.rect, readout.atlas, box.readout, mirror, "ARTWORK", 4, 1, 1, 1, rim)
    end
    -- the plain colour strokes; a stroke of the colour "accent" (the rail of modern) takes the user's accent
    -- (the rail is the line the whole look stands on: it stays in the performance profile, one plain texture)
    local rail = false
    for i = 1, box.nLines do
        local line = art.lines[i]
        local c = line.color
        if perf and c ~= "accent" then
            -- (dropped in the performance profile; Begin has hidden it)
        elseif c == "accent" then
            -- coloured by PaintIdentityLine (the accent, or the class colour with the class edge on)
            if deco:Solid(numbered("Line", i), box.lines[i], "ARTWORK", 5, 1, 1, 1, rim) then
                rail = deco.tex[numbered("Line", i)]
            end
        else
            deco:Solid(numbered("Line", i), box.lines[i], "ARTWORK", 5, c[1], c[2], c[3], (c[4] or 1) * rim)
        end
    end
    if not perf then
        -- the segments of the bars
        if hs.seg and id.body then
            Identity.Segments(deco, "HealthSeg", box.health, hs.seg[1], hs.seg[2], id.body[1], id.body[2], id.body[3], 1)
        end
        if ps.seg and id.body and box.power.shown then
            Identity.Segments(deco, "PowerSeg", box.power, ps.seg[1], ps.seg[2], id.body[1], id.body[2], id.body[3], 1)
        end
    end
    -- the cells of a frame style: lines at the slope of the ends of the bar, masked like its fill (not in the performance profile,
    -- which draws no masks)
    local cellsOn = hs.cells and hs.cut and maskOn and id.body
    local cells = Identity.Cells(frame, deco.frame, cellsOn, box.health, cellsOn and box.health.h * hs.cut * box.sx / box.sy,
        mirror, id.body and id.body[1], id.body and id.body[2], id.body and id.body[3])
    if cells then
        Family.ApplyIdentityMasks(frame)
    end
    -- the shadow of the portrait (comic)
    local portrait = art.portrait
    if portrait and portrait.parts.Shadow and shadowOn and geo.portraitW > 0 then
        deco:Single("PortraitShadow", Identity.File(art, "Portrait", "Shadow"), portrait.rect, portrait.atlas, box.portrait, mirror,
            "ARTWORK", 6, sr, sg, sb, 0.9 * rim)
    end

    -- over the portrait: ornaments that lie above its frame, the crest of the client -------------------------------------------------
    local crest = art.crest
    local crestOn = crest and not perf and box.crest.shown and geo.portraitW > 0 and view.params.cap and view.params.cap.crest
    if needTop or crestOn then
        top = Identity.Painter(frame, "Top", TOP_LEVEL)
        frame.zuiIdPaintTop = top
        top:Begin()
        for i = 1, nOrn do
            local it = art.orn[i]
            if it.above and box.orn[i].shown and geo.portraitW > 0 then
                top:Single(numbered("Orn", i), it.file, it.rect, it.atlas, box.orn[i], mirror, "ARTWORK", 0, 1, 1, 1, rim)
            end
        end
        for i = 1, nElite do
            local it = art.elite[i]
            if it.above and box.elite[i].shown then
                if top:Single(numbered("Elite", i), it.file, it.rect, it.atlas, box.elite[i], mirror, "ARTWORK", 1, 1, 1, 1, rim) then
                    eliteTex[i] = top.tex[numbered("Elite", i)]
                    eliteTex[i].zuiEliteFile = goldFile[i]
                end
            end
        end
        if crestOn then
            Identity.Crest(top, "Crest", view.params.cap.crest, box.crest)
        end
    end

    frame.zuiIdRail = rail
    frame.zuiIdLineSig = nil
    applyElite(frame, frame.zuiIdElite)
    Family.PaintIdentityLine(frame)
end
