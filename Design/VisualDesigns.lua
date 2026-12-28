local ADDON, ns = ...

local E, DB, D, L = ns.E, ns.DB, ns.D, ns.L

-- Global visual designs. One selector per profile (`visualDesign`, a string id); a design is an additional layer of
-- drawing roles on top of the settings that already exist, never a bundle of setting values. Nothing in this file
-- writes a setting except Commit and Reset, and those write nothing but the one key `visualDesign`:
--   * no selector or "legacy": today's renderer with the old style values and every individual value
--   * an unknown id: renders like "legacy", the saved value stays untouched (no repair write)
--   * Resolve builds a short-lived view of the effective settings plus the family roles; callers read it only.
-- Central family API (modules draw only through it; nothing here writes a setting):
--   VisualDesigns.ViewFor(context)       -> the view of the design to draw, or nil (legacy, raid, unknown id, a design
--                                           without artwork): the module then draws as before. context as for Resolve
--                                           ({ preview = true } reads the chosen but not yet applied design). Without a
--                                           preview in force and with legacy selected it answers nil at once, without
--                                           allocating or resolving anything. The view is cached per design and dropped on
--                                           ZUI_THEME_CHANGED, a preview change, a performance change, a profile change and
--                                           a changed style value: callers read it only and do not keep it across those.
--   VisualDesigns.Style(view, role, state) -> flat drawing description of one role, or nil without a view
--       role:  body | joinLeft | joinRight | border | borderCompact | header | iconFrame | barCap
--       state: normal | target | warn | compact (anything else counts as normal)
--       fields (all optional, colours { r, g, b, a } with the transparency of the style already in a):
--         family, role, state, kind, accent (the user accent, never replaced by the family), outline (style value hudOutline)
--         material { texture, band, width, tint, round } (border roles: hand it to Panel:SetFamilyEdge; nil on modern, whose
--         existing panel edge stays), native (the existing panel edge is the border), edge (family colour of lines), edgeWidth,
--         bgAlpha (body: the transparency of the style, which wins; the family never changes a surface)
--         ornament (false on compact frames and in the performance profile), rivets / stars / notch { texture, size, color, inset },
--         segments { fractions }, segmentColor, ticks, shine { height, color }, shadow { dx, dy, color } (nil when the
--         style has no shadow), width (join seam), height (head accent line, at most 2), ring (portrait ring texture),
--         texture/size/pennant/crest/ends/side/flipRight/fallbackWidth (barCap)
--   Drawing helpers for these descriptions: Panel:SetFamilyEdge (Design/Widgets.lua) and D.FamilyDeco (Design/FamilyDeco.lua).
local VisualDesigns = { designs = {}, order = {}, listed = {} }
ns.VisualDesigns = VisualDesigns

local KEY = "visualDesign"
local LEGACY = "legacy"

-- Roles every family fills: the body, the joins to the portrait on the left and right, the border, the compact border,
-- the header, the icon setting and the end piece of a bar strip.
local ROLES = { "body", "joinLeft", "joinRight", "border", "borderCompact", "header", "iconFrame", "barCap" }
VisualDesigns.ROLES = ROLES

-- Drawing of a role without artwork (legacy, raid): a plain, working surface.
local function flatRole()
    return { kind = "flat", alpha = 1, inset = 0 }
end

-- Named parameters of the families (colours r, g, b, a; sizes in root units, the drawing converts them to pixels).
-- The look of a family is material, not tint: the border role carries an atlas (Media/Families/Edge*.tga, made by
-- _dev/tools/make_zui_family_media.py) that the panel draws as its edge (Widgets.lua Panel:SetFamilyEdge), the ornaments
-- are sprites of the same folder, end pieces are sprites too. Nothing here changes a surface colour or a transparency.
--   joinGap: the room between the portrait and the bars (the seam of the join is drawn in it)
--   material: the edge atlas { texture, band (texels of the band), width / compactWidth (pixels on a normal / compact frame),
--             tint (vertex colour: white for atlases with their own colours), round (colour of the round edge of rounded
--             panels and pills, which keep their own shape) }; compactHeight: below it a frame is compact
--   edge: colour of the family for lines (seams, scale marks, plain end piece); join: colour of the join seam
--   rivets / stars / notch: ornament sprites { texture, size (at least 8 px), color, inset }, normal frames in free outer margin only
--   segments / ticks: scale marks as lines; shine: gloss line on the health bar; shadow: offset colour shadow (comic, needs room)
--   header: colour and height (a line of at most 2 px) of the head accent; targetEdge: "accent" = the target state takes the accent
--   cap: end piece of a bar strip: a client texture with a plain-edge fallback, or a pennant sprite with a client crest on it
local MEDIA = "Interface\\AddOns\\ZenialUI\\Media\\Families\\"
local ASSET_DWARF = "Interface\\MainMenuBar\\UI-MainMenuBar-EndCap-Dwarf"

-- The faction crests of the pennants: the big clean logos of the client, in a chain (the first file that loads is used). All of them
-- exist in the Forever build 1.60.1.70205 (file data ids from the public listfile, fetched from the CASC of that build; see
-- _dev/tools/measure_zui_crests.py). `mass` is the centre of mass of the alpha mask in file units (x right, y down): the pennant
-- puts it on the middle of the medallion, so the logo sits there by its pixels and not by the middle of its file. `reach` is the
-- farthest opaque pixel from `mass` in file widths: the pennant scales the file so that this point lies at a fixed part of the
-- medallion radius. The older UI-PVP files (a round token with a lot of empty file) are the last link.
local function crest(chain)
    local first = table.remove(chain, 1)
    first.fallbacks = chain
    return first
end
local CREST_ALLIANCE = crest({
    { texture = "Interface\\Timer\\Alliance-Logo", mass = { 0.4978, 0.4770 }, reach = 0.3778 },
    { texture = "Interface\\FriendsFrame\\PlusManz-Alliance", mass = { 0.4960, 0.4624 }, reach = 0.5159 },
    { texture = "Interface\\TargetingFrame\\UI-PVP-Alliance", mass = { 0.3216, 0.2974 }, reach = 0.2904 },
})
local CREST_HORDE = crest({
    { texture = "Interface\\Timer\\Horde-Logo", mass = { 0.5026, 0.4478 }, reach = 0.4202 },
    { texture = "Interface\\FriendsFrame\\PlusManz-Horde", mass = { 0.5190, 0.4202 }, reach = 0.5594 },
    { texture = "Interface\\TargetingFrame\\UI-PVP-Horde", mass = { 0.3222, 0.3031 }, reach = 0.2757 },
})
local WHITE = { 1, 1, 1, 1 }

-- Frame plate art of a family (Media/Families: Plate* / Line* / Socket*, made by _dev/tools/make_zui_family_media.py): 9-slice
-- plates of 64 x 64 texels (margin 16) and compact ones of 32 x 32 (margin 8), 1 texel = 1 screen pixel. `round` is the variant
-- for round portraits, `endTexture` the slanted far end of the comic 3-slice (16 texels wide). The inner line is white art that is
-- tinted: `color` is the colour of the family, `show` whether it shows without a colour of the caller, `start` / `width` its depth
-- from the outer edge and its width in px (a caller asking for another width gets straight strips).
local function plateArt(name, opts)
    local big, small = { texture = MEDIA .. "Plate" .. name .. ".tga", size = 64, margin = 16 },
        { texture = MEDIA .. "Plate" .. name .. "Compact.tga", size = 32, margin = 8 }
    local lineBig = { texture = MEDIA .. "Line" .. name .. ".tga", size = 64, margin = 16, color = opts.line, show = opts.show ~= false,
        start = opts.start, width = opts.lineWidth }
    local lineSmall = { texture = MEDIA .. "LineCompact" .. name .. ".tga", size = 32, margin = 8, color = opts.compactLine or opts.line,
        show = opts.compactShow ~= false, start = opts.compactStart or opts.start, width = opts.compactLineWidth or opts.lineWidth }
    if opts.round then
        big.round, lineBig.round = MEDIA .. "Plate" .. name .. "Round.tga", MEDIA .. "Line" .. name .. "Round.tga"
    end
    if opts.comic then
        big.endTexture, big.endWidth = MEDIA .. "PlateComicEnd.tga", 16
        lineBig.endTexture, lineBig.endWidth = MEDIA .. "LineComicEnd.tga", 16
        small.endTexture, small.endWidth = nil, nil
    end
    return { plate = big, plateCompact = small, line = lineBig, lineCompact = lineSmall }
end

local function merge(into, from)
    for key, value in pairs(from) do
        into[key] = value
    end
    return into
end

local PARAMS = {
    -- issue #55: player, target and target of target wear the recipe of modern (Design/IdentityRecipes.lua, its own arts for the round
    -- portrait): matte graphite, name and level on a head row of their own, the value in the bar, the resource as its own strip, a rail of
    -- the accent at the foot. The cast bar stands on the same rail (castRule); the classification shows by the spine beyond the far end
    -- (classLine = false: the line of the plate is a threat alone).
    modern = { joinGap = 1, seamAlpha = 0.9, compactHeight = 36, native = true,
        header = { color = { 0.07, 0.08, 0.1, 1 }, height = 2 },
        socket = { texture = MEDIA .. "SocketModern.tga" }, divider = { width = 2, accent = true },
        classLine = false, castRule = { height = 2 },
        -- the recipe is complete without a portrait: the setup does not switch one on for it (Presets.PortraitMissing)
        portraitOptional = true },
    classic = {
        joinGap = 2, compactHeight = 36, shineHeight = 1,
        metal = { 0.62, 0.54, 0.36, 1 }, shine = { 1, 0.949, 0.8, 0.35 }, join = { 0.62, 0.54, 0.36, 1 },
        material = { texture = MEDIA .. "EdgeClassic.tga", band = 7, width = 3, compactWidth = 2, tint = WHITE,
            round = { 0.62, 0.54, 0.36, 1 } },
        rivets = { texture = MEDIA .. "Rivet.tga", size = 8, color = WHITE, inset = 1 },
        header = { color = { 0.78, 0.7, 0.52, 1 }, height = 2 },
        cap = { texture = ASSET_DWARF, size = { 64, 64 }, ends = 2, flipRight = true, fallbackWidth = 3 },
        -- issue #55: a darker, quieter leather for the panels (tracker, cast bar plate) and no gloss lift: the warmth sits in the brass edges
        body = { color = { 0.2, 0.161, 0.118, 1 }, cut = 2 },
        socket = { texture = MEDIA .. "SocketClassic.tga", line = MEDIA .. "SocketLineClassic.tga", lineColor = { 0.42, 0.322, 0.192, 1 } },
        mapRing = { texture = MEDIA .. "MapRingClassic.tga", band = 3.6 }, -- minimap ring: texels of its band in 256
        divider = { width = 2, color = { 0.706, 0.58, 0.361, 1 }, color2 = { 0.165, 0.118, 0.063, 1 } },
        headerRow = { height = 14, compactHeight = 12 },
    },
    suess = {
        joinGap = 2, compactHeight = 36, edge = { 0.74, 0.66, 0.94, 1 }, join = { 0.74, 0.66, 0.94, 1 },
        material = { texture = MEDIA .. "EdgeSuess.tga", band = 7, width = 3, compactWidth = 2, tint = { 0.86, 0.74, 0.96, 1 } },
        stars = { texture = MEDIA .. "Star.tga", size = 10, color = { 1, 0.86, 0.96, 1 }, inset = 1 },
        star = { texture = MEDIA .. "StarSuess.tga", size = 7, color = WHITE, out = 3 },
        body = { color = { 0.278, 0.216, 0.31, 1 }, cut = 4 },
        socket = { texture = MEDIA .. "SocketSuess.tga", line = MEDIA .. "SocketLineSuess.tga", lineColor = { 0.949, 0.847, 0.918, 1 } },
        mapRing = { texture = MEDIA .. "MapRingSuess.tga", band = 3 }, -- minimap ring: texels of its band in 256
        divider = { width = 1, color = { 0.949, 0.847, 0.918, 0.6 } },
        headerRow = { height = 14, compactHeight = 12 },
        header = { color = { 0.86, 0.62, 0.84, 0.9 }, height = 2 },
        cap = { ends = 2, fallbackWidth = 3 },
        -- issue #55: one soft pill, the heart as its far end (Design/IdentityRecipes.lua). The heart ends the cast bar too, the class bar
        -- segments are round pills ("pill", Modules/ClassBar/ComboStyle.lua) and a small heart marks the active action slot. The line of
        -- the plate is a threat alone (the classification shows as the gold heart with its crown, rare as the hollow one).
        classLine = false,
        castEnd = { texture = MEDIA .. "CastEndSuess.tga", ratio = 1 },
        classBar = "pill",
        activeNotch = { texture = MEDIA .. "ActiveSuess.tga", area = "right" },
    },
    comic = {
        -- the ink never meets a dark ground bare: the atlas, plates, ends and socket carry a pale hairline outside the ink, the plain
        -- edge colour (pill, end pieces, lines at the screen) is that hairline colour
        joinGap = 2, compactHeight = 36, edge = { 0.9, 0.85, 0.69, 1 }, join = { 0.02, 0.02, 0.03, 1 },
        material = { texture = MEDIA .. "EdgeComic.tga", band = 7, width = 3, compactWidth = 2, tint = WHITE, round = { 0.9, 0.85, 0.69, 1 } },
        shadow = { dx = 3, dy = 3, compactDx = 2, compactDy = 2, alpha = 0.9 },
        body = { color = { 0.098, 0.094, 0.133, 1 }, cut = 0 }, -- neutral ink, no violet cast (owner 2026-12-07)
        socket = { texture = MEDIA .. "SocketComic.tga", line = MEDIA .. "SocketLineComic.tga", lineColor = { 0.949, 0.761, 0.188, 1 } },
        mapRing = { texture = MEDIA .. "MapRingComic.tga", band = 3.2 }, -- minimap ring: texels of its band in 256
        divider = { width = 2, color = { 0.949, 0.761, 0.188, 1 } },
        headerRow = { height = 14, compactHeight = 12 },
        header = { color = { 1, 0.85, 0.2, 1 }, height = 2 }, cap = { ends = 2, fallbackWidth = 3 },
        -- issue #55: one panel cut at the slope 0.2 (Design/IdentityRecipes.lua). The same cut ends the cast bar (Modules/Castbars/Cast.lua),
        -- slants the class bar segments ("panel", Modules/ClassBar/ComboStyle.lua) and marks the active action slot. The line of the
        -- plate is a threat alone (the classification shows as the burst on the corner), so a threat is the strongest mark.
        classLine = false,
        castEnd = { texture = MEDIA .. "CastEndComic.tga", ratio = 0.38 },
        classBar = "panel",
        activeNotch = { texture = MEDIA .. "ActiveComic.tga", area = "right" },
    },
    minimal = {
        joinGap = 1, compactHeight = 36, edge = { 0.82, 0.84, 0.88, 0.55 }, join = { 0.82, 0.84, 0.88, 0.4 },
        material = { texture = MEDIA .. "EdgeMinimal.tga", band = 4, width = 1, compactWidth = 1, tint = { 0.82, 0.84, 0.88, 0.55 } },
        targetEdge = "accent", header = { color = { 0.82, 0.84, 0.88, 0.55 }, height = 1 }, cap = { ends = 0 },
        socket = { texture = MEDIA .. "SocketMinimal.tga", line = MEDIA .. "SocketLineMinimal.tga", lineColor = { 0.788, 0.812, 0.839, 0.8 } },
        mapRing = { texture = MEDIA .. "MapRingMinimal.tga", band = 1.2 }, -- minimap ring: texels of its band in 256
        divider = { width = 1, color = { 0.361, 0.396, 0.431, 1 } },
        headerRow = { height = 14, compactHeight = 12 },
        -- issue #55: the baseline under the name thickens for a threat alone (elite and rare have the diamond, the class colour stays off it)
        classLine = false, classEdge = false,
    },
    tactical = {
        joinGap = 2, compactHeight = 36, edge = { 0.66, 0.72, 0.78, 1 }, join = { 0.66, 0.72, 0.78, 1 },
        material = { texture = MEDIA .. "EdgeTactical.tga", band = 7, width = 2, compactWidth = 1, tint = { 0.62, 0.82, 0.74, 1 } },
        notch = { texture = MEDIA .. "Notch.tga", size = 8, color = { 0.8, 0.85, 0.9, 0.9 }, inset = 0 },
        segments = { 0.25, 0.5, 0.75 }, segmentColor = { 0.624, 0.722, 0.682, 0.5 }, ticks = 8, targetEdge = "accent",
        compactShine = { height = 1, color = { 0.624, 0.816, 0.737, 1 }, fraction = 0.25 },
        body = { color = { 0.059, 0.149, 0.125, 1 }, cut = 3 },
        socket = { texture = MEDIA .. "SocketTactical.tga", line = MEDIA .. "SocketLineTactical.tga", lineColor = { 0.431, 0.576, 0.518, 1 } },
        mapRing = { texture = MEDIA .. "MapRingTactical.tga", band = 3.2 }, -- minimap ring: texels of its band in 256
        divider = { width = 1, color = { 0.431, 0.576, 0.518, 1 } },
        headerRow = { height = 14, compactHeight = 12 },
        header = { color = { 0.2, 0.24, 0.28, 1 }, height = 2 }, cap = { ends = 2, fallbackWidth = 3 },
    },
    alliance = {
        joinGap = 2, compactHeight = 36, edge = { 0.58, 0.64, 0.72, 1 }, join = { 0.58, 0.64, 0.72, 1 },
        material = { texture = MEDIA .. "EdgeAlliance.tga", band = 7, width = 3, compactWidth = 2, tint = WHITE,
            round = { 0.38, 0.5, 0.74, 1 } },
        header = { color = { 0.16, 0.24, 0.4, 1 }, height = 2 },
        body = { color = { 0.102, 0.133, 0.188, 1 }, cut = 1 },
        socket = { texture = MEDIA .. "SocketAlliance.tga", line = MEDIA .. "SocketLineAlliance.tga", lineColor = { 0.357, 0.502, 0.667, 1 } },
        mapRing = { texture = MEDIA .. "MapRingAlliance.tga", band = 3.2 }, -- minimap ring: texels of its band in 256
        divider = { width = 1, color = { 0.416, 0.455, 0.502, 1 } },
        headerRow = { height = 14, compactHeight = 12 },
        cap = { pennant = { texture = MEDIA .. "PennantAlliance.tga", size = { 96, 48 } },
            crest = CREST_ALLIANCE, ends = 2, fallbackWidth = 3 }, -- one banner at each end: the bar is framed, never a stray key
        -- issue #49: the point of a shield ends every bar: unit frames, group and raid cells (Design/IdentityRecipes.lua), the cast bar
        -- (Modules/Castbars/Cast.lua), the class bar segments (Modules/ClassBar/ComboStyle.lua) and the mark of the active action slot
        -- (Modules/ActionBars/Display.lua). The line of the plate shows only a threat (the classification shows as the second point
        -- beyond the far end), so a threat reads by a whole contour.
        classLine = false,
        castEnd = { texture = MEDIA .. "CastEndAlliance.tga", ratio = 0.45 },
        classBar = "point",
        activeNotch = { texture = MEDIA .. "ActiveAlliance.tga", area = "right" },
    },
    horde = {
        joinGap = 2, compactHeight = 36, edge = { 0.72, 0.46, 0.26, 1 }, join = { 0.5, 0.22, 0.16, 1 }, rust = { 0.5, 0.22, 0.16, 1 },
        material = { texture = MEDIA .. "EdgeHorde.tga", band = 7, width = 3, compactWidth = 2, tint = WHITE,
            round = { 0.72, 0.46, 0.26, 1 } },
        header = { color = { 0.5, 0.22, 0.16, 1 }, height = 2 },
        body = { color = { 0.176, 0.137, 0.133, 1 }, cut = 1 },
        socket = { texture = MEDIA .. "SocketHorde.tga", line = MEDIA .. "SocketLineHorde.tga", lineColor = { 0.576, 0.345, 0.31, 1 } },
        mapRing = { texture = MEDIA .. "MapRingHorde.tga", band = 3.2 }, -- minimap ring: texels of its band in 256
        divider = { width = 1, color = { 0.42, 0.396, 0.396, 1 } },
        headerRow = { height = 14, compactHeight = 12 },
        cap = { pennant = { texture = MEDIA .. "PennantHorde.tga", size = { 96, 48 } },
            crest = CREST_HORDE, ends = 2, fallbackWidth = 3 },
        -- issue #49: a notch ends every bar (the same places as the point of the alliance). The line of the plate shows only a threat
        -- (the classification shows as the gold tooth in the notch), so a threat reads by a whole contour.
        classLine = false,
        castEnd = { texture = MEDIA .. "CastEndHorde.tga", ratio = 0.45 },
        classBar = "notch",
        activeNotch = { texture = MEDIA .. "ActiveHorde.tga", area = "right" },
    },
}
-- ZENIAL Signature (issue #48): matte blue-grey metal; the far end of player and target is cut at the angle of the ZENIAL mark, the cut
-- face of lighter metal carries a short orange-gold edge. The same cut ends the cast bar, slants the class bar segments and marks the
-- active action slot; small frames keep only a short slanted end cap.
PARAMS.signature = {
    joinGap = 2, compactHeight = 36, edge = { 0.36, 0.4, 0.46, 1 }, join = { 0.36, 0.4, 0.46, 1 },
    material = { texture = MEDIA .. "EdgeSignature.tga", band = 4, width = 2, compactWidth = 1, tint = WHITE, round = { 0.3, 0.34, 0.4, 1 } },
    header = { color = { 0.95, 0.64, 0.23, 1 }, height = 2 },
    body = { color = { 0.102, 0.122, 0.153, 1 }, cut = 2 },
    divider = { width = 2, color = { 0.29, 0.33, 0.38, 1 }, color2 = { 0.03, 0.035, 0.05, 1 } },
    headerRow = { height = 14, compactHeight = 12 },
    cap = { ends = 2, fallbackWidth = 3 },
    -- the cut end of the cast bar (Modules/Castbars/Cast.lua); `shape` (Design/BarShape.lua): the bar itself reaches into the end
    -- piece and ends on its slope, as the bars of the unit frames do
    castEnd = { texture = MEDIA .. "CastEndSignature.tga", ratio = 0.5, shape = { profile = "cut", depth = 0.5, max = 0.5 } },
    classLine = false, -- the classification shows only as the double cut (elite gold, rare silver), never as a gold line round the plate
    classBar = "slant", -- the segment bar of the class bar as parallelograms at the same angle (Modules/ClassBar/Combo.lua)
    activeNotch = MEDIA .. "NotchSignature.tga", -- the gold corner notch of the active / pressed action slot (Modules/ActionBars/Display.lua)
}
-- the frame plates, lines and the compact variants per family (see plateArt)
merge(PARAMS.classic, plateArt("Classic", { line = { 0.42, 0.322, 0.192, 1 }, start = 3, lineWidth = 2, compactLine = { 0.227, 0.165, 0.086, 1 },
    compactStart = 2, compactLineWidth = 1 }))
merge(PARAMS.suess, plateArt("Suess", { line = { 0.663, 0.506, 0.624, 1 }, start = 1, lineWidth = 1, compactShow = false, compactStart = 2,
    compactLineWidth = 1 }))
merge(PARAMS.comic, plateArt("Comic", { line = { 0.949, 0.761, 0.188, 1 }, show = false, start = 3, lineWidth = 2, compactShow = false,
    comic = true }))
merge(PARAMS.minimal, plateArt("Minimal", { line = { 0.361, 0.396, 0.431, 0.8 }, show = false, start = 1, lineWidth = 2, compactShow = false,
    compactStart = 0, compactLineWidth = 1, round = true }))
merge(PARAMS.tactical, plateArt("Tactical", { line = { 0.055, 0.165, 0.133, 1 }, start = 1, lineWidth = 1, round = true }))
merge(PARAMS.alliance, plateArt("Alliance", { line = { 0.357, 0.502, 0.667, 1 }, show = false, start = 2, lineWidth = 1, compactShow = false }))
merge(PARAMS.horde, plateArt("Horde", { line = { 0.576, 0.345, 0.31, 1 }, show = false, start = 2, lineWidth = 2, compactShow = false }))
merge(PARAMS.signature, plateArt("Signature", { line = { 0.95, 0.64, 0.23, 1 }, show = false, start = 2, lineWidth = 1, compactShow = false }))
-- the identity recipes of the families (Design/IdentityRecipes.lua, read by Design/Identity.lua)
for _, family in ipairs({ "classic", "suess", "comic", "tactical", "alliance", "horde", "minimal", "signature", "modern" }) do
    PARAMS[family].identity = ns.IdentityRecipes and ns.IdentityRecipes[family] or nil
end
-- Variants of the plate art for one use (comic and sweet only; Media made by _dev/tools/make_zui_family_media.py). A module that finds
-- `params.variants[name]` puts its `plate` (and the geometry fields of its `line`) in the place of the plain compact or big plate:
--   group  the member of a group or raid frame      bar  the frame round the visible span of the main bar      tile  a button
-- comic: pale hairline outside the ink (the ink shows on a dark ground), slanted far end on group and bar; sweet: enamel with a
-- double line on a soft round plate (group: `sideInset` px the bars keep from the round ends), a pill (bar: `pad` px between the
-- buttons and the plate) and a tile (button).
local function art(texture, size, margin, endName, endWidth)
    return { texture = MEDIA .. texture .. ".tga", size = size, margin = margin, endTexture = endName and (MEDIA .. endName .. ".tga") or nil,
        endWidth = endWidth }
end
PARAMS.comic.variants = {
    group = { plate = art("PlateComicInkCompact", 32, 8, "PlateComicInkCompactEnd", 8),
        line = art("LineCompactComic", 32, 8, "LineComicCompactEnd", 8) },
    tile = { plate = art("PlateComicInkCompact", 32, 8) },
}
PARAMS.signature.variants = { tile = { plate = art("PlateSignatureTile", 32, 8) } }
PARAMS.suess.variants = {
    group = { plate = art("PlateSuessPillCompact", 32, 12), line = merge(art("LineSuessPillCompact", 32, 12), { start = 3, width = 1 }),
        sideInset = 5 },
    tile = { plate = art("PlateSuessTile", 32, 8) },
}
-- Design review 2 (findings 1 and 18): the form of the family on the action buttons and on the nameplates.
--   button    { texture, grow } one frame image over the icon of every action button (Modules/ActionBars/Button.lua AB.ButtonShape; pet,
--             stance, totem and bag buttons too): the corner cut of Signature, the notch of the Horde, the shield of the Alliance, the ink
--             and offset shadow of Comic, the round corners of UwU, the brass fittings of Classic, the cut corners of Tactical, the
--             hairline of Minimal (Media/Families/Button<Family>.tga). `grow` { right, bottom } in parts of the key: how far the image
--             reaches beyond it (the comic shadow). Modern and the previous look have none. No mask in any profile.
--   plateEnd  { texture, ratio } one end piece outside the far end of the plain standard nameplate (Modules/Nameplates/Frame.lua), width
--             = ratio x height: the same piece as the end of the cast bar where the family has one. Comic keeps the slanted end of its
--             plate, Minimal and Modern stay plain.
local function shape(name, grow)
    return { texture = MEDIA .. "Button" .. name .. ".tga", grow = grow }
end
PARAMS.signature.button = shape("Signature")
PARAMS.horde.button = shape("Horde")
PARAMS.alliance.button = shape("Alliance")
PARAMS.comic.button = shape("Comic", { right = 5 / 59, bottom = 5 / 59 })
PARAMS.suess.button = shape("Suess")
PARAMS.classic.button = shape("Classic")
PARAMS.tactical.button = shape("Tactical")
PARAMS.minimal.button = shape("Minimal")
-- Signature has none: the bar itself is cut (barShape)
PARAMS.horde.plateEnd = { texture = MEDIA .. "CastEndHorde.tga", ratio = 0.45 }
PARAMS.alliance.plateEnd = { texture = MEDIA .. "CastEndAlliance.tga", ratio = 0.45 }
PARAMS.suess.plateEnd = { texture = MEDIA .. "PlateEndSuess.tga", ratio = 0.5 }
PARAMS.classic.plateEnd = { texture = MEDIA .. "PlateEndClassic.tga", ratio = 0.5 }
PARAMS.tactical.plateEnd = { texture = MEDIA .. "PlateEndTactical.tga", ratio = 0.5 }
-- barShape: the end of the health bar of a nameplate is not straight. Fill, background, contour and highlights take the form
-- (Design/BarShape.lua says what the fields mean); a family without it keeps the rectangle.
PARAMS.signature.barShape = { profile = "cut", depth = 0.5, max = 0.16, edge = { 0.36, 0.40, 0.46 }, accent = { 0.95, 0.64, 0.23 } }
-- plateColors: the colours a nameplate style (Modules/Nameplates/PlateStyle.lua) takes from the family: the edge of its forms, the accent of
-- their slanted end and the body behind name and level. What a family leaves out comes from the theme.
PARAMS.signature.plateColors = { edge = { 0.36, 0.40, 0.46 }, accent = { 0.95, 0.64, 0.23 }, body = { 0.075, 0.09, 0.115 } }
PARAMS.modern.plateColors = { body = { 0.07, 0.08, 0.1 } }
PARAMS.classic.plateColors = { edge = { 0.62, 0.54, 0.36 }, accent = { 1, 0.86, 0.5 }, body = { 0.2, 0.161, 0.118 } }
PARAMS.suess.plateColors = { edge = { 0.74, 0.66, 0.94 }, accent = { 1, 0.62, 0.84 }, body = { 0.278, 0.216, 0.31 } }
PARAMS.comic.plateColors = { edge = { 0.9, 0.85, 0.69 }, accent = { 0.949, 0.761, 0.188 }, body = { 0.098, 0.094, 0.133 } }
PARAMS.minimal.plateColors = { edge = { 0.82, 0.84, 0.88 }, body = { 0.05, 0.055, 0.065 } }
PARAMS.tactical.plateColors = { edge = { 0.66, 0.72, 0.78 }, accent = { 0.62, 0.82, 0.74 }, body = { 0.059, 0.149, 0.125 } }
PARAMS.alliance.plateColors = { edge = { 0.58, 0.64, 0.72 }, accent = { 0.93, 0.76, 0.36 }, body = { 0.102, 0.133, 0.188 } }
PARAMS.horde.plateColors = { edge = { 0.72, 0.46, 0.26 }, accent = { 0.86, 0.24, 0.18 }, body = { 0.176, 0.137, 0.133 } }
VisualDesigns.PARAMS = PARAMS
VisualDesigns.MEDIA = MEDIA

-- Registers one design. `roles` names the intended drawing per role; `art` is true once the family has finished
-- artwork (until then Resolve hands out the plain surface). Order of registration is the order of the list.
local function register(id, title, family, roles, art, unlisted)
    local design = { id = id, title = title, family = family, roles = roles, art = art == true, params = PARAMS[family],
        unlisted = unlisted == true }
    VisualDesigns.designs[id] = design
    VisualDesigns.order[#VisualDesigns.order + 1] = design
    if not design.unlisted then
        VisualDesigns.listed[#VisualDesigns.listed + 1] = design
    end
end

local function family(kind)
    local roles = {}
    for i = 1, #ROLES do
        roles[ROLES[i]] = kind
    end
    return roles
end

-- legacy has no roles: the renderer keeps today's drawing.
register(LEGACY, L("Bisherige Darstellung", "Previous look"), LEGACY, {}, false)
-- ZENIAL Signature: the own look of ZENIAL, offered right after the previous look
register("v1.signature", L("ZENIAL Signature", "ZENIAL Signature"), "signature", family("cut"), true)
-- Modern keeps the existing obsidian surfaces and ends portrait and bar in one seam; classic sets portrait and bars in one metal piece.
register("v1.modern", L("Modern", "Modern"), "modern", {
    body = "obsidian", joinLeft = "seam", joinRight = "seam", border = "accentEdge", borderCompact = "accentEdge",
    header = "obsidian", iconFrame = "obsidian", barCap = "obsidian",
}, true)
register("v1.classic", L("Classic", "Classic"), "classic", {
    body = "metal", joinLeft = "socket", joinRight = "socket", border = "metalRim", borderCompact = "metalRimThin",
    header = "metal", iconFrame = "metalRing", barCap = "shine",
}, true)
register("v1.suess", L("UwU", "UwU"), "suess", family("enamel"), true)
register("v1.comic", L("Comic", "Comic"), "comic", family("ink"), true)
register("v1.minimal", L("Minimal", "Minimal"), "minimal", family("line"), true)
register("v1.tactical", L("Tactical", "Tactical"), "tactical", family("notch"), true)
register("v1.alliance", L("Allianz", "Alliance"), "alliance", family("slate"), true)
register("v1.horde", L("Horde", "Horde"), "horde", family("iron"), true)
-- Compatibility with the old "raid" style: reads that style as a suggestion for every setting the player has not set.
-- It is no longer offered in the chooser (unlisted); a saved or imported value still resolves and renders like legacy.
register("v1.raid", L("Raid", "Raid"), "raid", family("flat"), false, true)

DB.RegisterDefaults(KEY, LEGACY)
-- A role or situation adjustment never overlays the selector: it belongs to the profile.
if DB.Adjust and DB.Adjust.Deny then
    DB.Adjust.Deny(KEY)
end

-- Catalogue --------------------------------------------------------------------------------------------------------------

-- Designs the chooser offers, in display order (without the unlisted compatibility design). Shared; do not modify it.
function VisualDesigns.List()
    return VisualDesigns.listed
end

-- True for a design that exists but is not offered (v1.raid): saved or imported values of it stay valid.
function VisualDesigns.IsUnlisted(id)
    local design = VisualDesigns.Get(id)
    return design ~= nil and design.unlisted
end

-- The design of the character's faction, as a value of the selector: `visualDesign = "faction"` is resolved when it is read
-- (UnitFactionGroup token: Alliance -> v1.alliance, Horde -> v1.horde, anything else -> v1.modern). The token is never
-- replaced in the profile; every reader (Get, Selected, Effective, Resolve, ViewFor) draws the resolved design.
local FACTION = "faction"
VisualDesigns.FACTION = FACTION

local function factionDesign()
    local group = UnitFactionGroup and UnitFactionGroup("player")
    if group == "Alliance" then
        return "v1.alliance"
    elseif group == "Horde" then
        return "v1.horde"
    end
    return "v1.modern"
end

-- The id a selector value stands for: the faction token resolves, every other value stays as it is.
function VisualDesigns.Resolved(id)
    if id == FACTION then
        return factionDesign()
    end
    return id
end

function VisualDesigns.Get(id)
    if id == FACTION then
        id = factionDesign()
    end
    return type(id) == "string" and VisualDesigns.designs[id] or nil
end

function VisualDesigns.IsKnown(id)
    return VisualDesigns.Get(id) ~= nil
end

-- The saved selection as written, "legacy" when none is saved. May be an unknown id (an imported or newer profile).
function VisualDesigns.Saved()
    local profile = DB.profile
    if not profile then
        return LEGACY
    end
    local value = profile[KEY] -- the selector is a top-level key and no adjustment overlays it: a plain read, no allocation
    return type(value) == "string" and value or LEGACY
end

-- The id that is rendered: the saved one when known, else "legacy". Reads only.
function VisualDesigns.Selected()
    local id = VisualDesigns.Saved()
    if id == FACTION then
        return factionDesign()
    end
    return VisualDesigns.IsKnown(id) and id or LEGACY
end

-- The design both settings pages name for a profile (the active one by default): its id and display name. A saved value
-- that is unknown or not offered (v1.raid, a newer or imported id) renders like legacy and is named so. Reads only.
function VisualDesigns.Effective(profile)
    profile = profile or DB.profile
    local value = profile and profile[KEY]
    local design = VisualDesigns.Get(value)
    if not design or design.unlisted then
        design = VisualDesigns.designs[LEGACY]
    end
    return design.id, design.title
end

-- Resolve ------------------------------------------------------------------------------------------------------------------

local function same(a, b)
    if type(a) == "table" and type(b) == "table" then
        for i = 1, math.max(#a, #b) do
            if a[i] ~= b[i] then
                return false
            end
        end
        return true
    end
    return a == b
end

local function copy(value)
    if type(value) == "table" then
        local out = {}
        for i = 1, #value do
            out[i] = value[i]
        end
        return out
    end
    return value
end

-- True when the player has a value of their own for a style key: saved in the profile, or an adjustment in force.
local function individual(key)
    local path = "theme." .. key
    if not DB.profile then
        return false
    end
    return not DB.IsDefault(path) or not same(DB.Get(path), DB.Base(path))
end

-- context: { design = id (explicit, else the saved one), preview = true (use the pending choice), module = effective
-- options of the module that draws (passed through, not changed) }.
-- Returns a fresh table: id, requested, known, family, legacy, artReady, roles, settings, suggested, module.
-- `settings` holds the effective style values (false, 0 and defaults included) of the active profile; for the raid
-- compatibility design the old raid style fills only the keys without an individual value. Writes nothing.
function VisualDesigns.Resolve(context)
    context = context or {}
    local requested = context.design
    if requested == nil and context.preview and VisualDesigns.pending ~= nil then
        requested = VisualDesigns.pending
    end
    if requested == nil then
        requested = VisualDesigns.Saved()
    end
    local design = VisualDesigns.Get(requested)
    local known = design ~= nil
    design = design or VisualDesigns.designs[LEGACY]

    local theme = ns.Theme or {}
    local settings = {}
    local keys = ns.Themes and ns.Themes.keys or {}
    for i = 1, #keys do
        settings[keys[i]] = copy(theme[keys[i]])
    end
    settings.fontFace = theme.fontFace
    local suggested = {}
    if design.id == "v1.raid" then
        local raid = ns.Themes and ns.Themes.presets and ns.Themes.presets.raid
        if raid then
            for i = 1, #keys do
                local key = keys[i]
                if not individual(key) then
                    settings[key] = copy(raid.style[key])
                    suggested[key] = true
                end
            end
        end
    end

    local roles = {}
    for i = 1, #ROLES do
        local role = ROLES[i]
        if design.art and design.roles[role] then
            roles[role] = { kind = design.roles[role] }
        else
            roles[role] = flatRole()
        end
    end
    return {
        id = design.id, requested = requested, known = known, family = design.family,
        legacy = design.id == LEGACY, artReady = design.art == true,
        roles = roles, settings = settings, suggested = suggested, module = context.module,
        params = design.art and design.params or {},
    }
end

-- Style ---------------------------------------------------------------------------------------------------------------------

local STATES = { normal = true, target = true, warn = true, compact = true }
local ROLE_SET = {}
for i = 1, #ROLES do
    ROLE_SET[ROLES[i]] = true
end

local function clamp01(v)
    v = type(v) == "number" and v or 1
    return v < 0 and 0 or (v > 1 and 1 or v)
end

-- A colour of the parameters with the transparency of the style in its alpha.
local function tone(c, alpha)
    if not c then
        return nil
    end
    return { c[1], c[2], c[3], (c[4] or 1) * alpha }
end

-- The inner line of a plate with the transparency of the edges in its colour.
local function lineOf(def, alpha)
    if not def then
        return nil
    end
    return { texture = def.texture, size = def.size, margin = def.margin, round = def.round, endTexture = def.endTexture,
        endWidth = def.endWidth, color = tone(def.color, alpha), show = def.show, start = def.start, width = def.width }
end

local cache = {} -- id -> view, for contexts without a module

local function dropCache()
    for id in pairs(cache) do
        cache[id] = nil
    end
end
VisualDesigns.DropCache = dropCache

function VisualDesigns.ViewFor(context)
    local id
    if context == nil then
        id = VisualDesigns.Saved()
    elseif context.design ~= nil then
        id = context.design
    elseif context.preview and VisualDesigns.pending ~= nil then
        id = VisualDesigns.pending
    else
        id = VisualDesigns.Saved()
    end
    local design = VisualDesigns.Get(id)
    if design == nil or not design.art or design.family == "raid" then
        return nil -- legacy, unknown id, raid, a design without artwork: no allocation, no Resolve
    end
    if context and context.module ~= nil then
        return VisualDesigns.Resolve(context)
    end
    local view = cache[id]
    if view == nil then
        view = VisualDesigns.Resolve({ design = id })
        cache[id] = view
    end
    return view
end

function VisualDesigns.Style(view, role, state)
    if not view or view.legacy or not view.artReady or not ROLE_SET[role] then
        return nil
    end
    local p = view.params
    local kind = view.roles[role] and view.roles[role].kind
    if not p or not kind then
        return nil
    end
    state = STATES[state] and state or "normal"
    local settings = view.settings
    local alpha = D.surfaceAlpha(clamp01(settings.borderAlpha)) -- the existing transparency of edges stays in force
    local reduced = ns.Perf and ns.Perf.profile == "performance"
    local compact = state == "compact" or role == "borderCompact"
    local ar, ag, ab = D.color("accent") -- the user accent: a family only colours the material roles
    local spec = { family = view.family, role = role, state = state, kind = kind, accent = { ar, ag, ab, 1 },
        outline = settings.hudOutline, ornament = not compact and not reduced, compact = compact, reduced = reduced }
    local edge = p.metal or p.edge
    if role == "body" then
        spec.bgAlpha = D.surfaceAlpha(clamp01(settings.bgAlpha)) -- the transparency of the style, which wins
    elseif role == "joinLeft" or role == "joinRight" then
        spec.width = p.joinGap
        if p.native then
            spec.color = { ar, ag, ab, (p.seamAlpha or 1) * alpha }
        else
            spec.color = tone(p.join or edge, alpha)
        end
    elseif role == "border" or role == "borderCompact" or role == "iconFrame" then
        spec.native = p.native == true
        local m = p.material
        spec.edge = tone(edge, alpha)
        if m then
            spec.edgeWidth = compact and m.compactWidth or m.width
            local tint, round = tone(m.tint, alpha), tone(m.round or m.tint, alpha)
            if state == "target" and p.targetEdge == "accent" then
                tint = { ar, ag, ab, alpha }
                round = tint
                spec.edge = tint
            elseif state == "warn" then
                local wr, wg, wb = D.color("warning")
                tint = { wr, wg, wb, alpha }
                round = tint
                spec.edge = tint
            end
            spec.material = { texture = m.texture, band = m.band, width = spec.edgeWidth, tint = tint, round = round }
        elseif state == "target" and p.targetEdge == "accent" then
            spec.edge = { ar, ag, ab, alpha }
        elseif state == "warn" then
            local wr, wg, wb = D.color("warning")
            spec.edge = { wr, wg, wb, alpha }
        end
        if role ~= "iconFrame" then
            -- frame plate: 9-slice plate, inner line, body of the family, socket of the round portrait, divider of the square one,
            -- head row. All of it is art of the family; the user's transparency of the body (bgAlpha) is read by the panel.
            spec.plate = compact and p.plateCompact or p.plate
            spec.plateCompact = p.plateCompact
            spec.line = lineOf(compact and p.lineCompact or p.line, alpha)
            spec.lineCompact = lineOf(p.lineCompact, alpha)
            spec.body = p.body and { color = { p.body.color[1], p.body.color[2], p.body.color[3], 1 }, gradient = p.body.gradient,
                cut = p.body.cut } or nil
            spec.socket, spec.divider, spec.mapRing = p.socket, p.divider, p.mapRing
            spec.header = p.headerRow and { height = compact and p.headerRow.compactHeight or p.headerRow.height } or nil
            if compact and p.compactShine and not reduced then
                spec.topShine = { height = p.compactShine.height, color = tone(p.compactShine.color, alpha), fraction = p.compactShine.fraction }
            end
            if spec.ornament then
                spec.rivets = p.rivets and { texture = p.rivets.texture, size = p.rivets.size, color = tone(p.rivets.color, alpha),
                    inset = p.rivets.inset } or nil
                spec.stars = p.stars and { texture = p.stars.texture, size = p.stars.size, color = tone(p.stars.color, alpha),
                    inset = p.stars.inset } or nil
                spec.notch = p.notch and { texture = p.notch.texture, size = p.notch.size, color = tone(p.notch.color, alpha),
                    inset = p.notch.inset } or nil
                spec.star = p.star and { texture = p.star.texture, size = p.star.size, color = tone(p.star.color, alpha), out = p.star.out } or nil
                spec.segments, spec.segmentColor = p.segments, tone(p.segmentColor, alpha)
                spec.scale = p.segments and { fractions = p.segments, color = tone(p.segmentColor, alpha), width = 1 } or nil
                spec.ticks = p.ticks
                spec.shine = p.shine and { height = p.shineHeight, color = tone(p.shine, alpha) } or nil
            end
            -- the offset colour shadow follows the style's own shadow wish and the performance budget; the caller says
            -- whether there is room for it (FamilyDeco opts.room)
            if p.shadow and settings.shadow ~= false and not reduced and (not ns.Perf or ns.Perf.k.shadows ~= false) then
                local s = p.shadow
                spec.shadow = { dx = compact and s.compactDx or s.dx, dy = compact and s.compactDy or s.dy,
                    color = { ar, ag, ab, s.alpha * alpha } }
            end
        end
    elseif role == "header" then
        spec.fill = tone(p.header and p.header.color, alpha)
        spec.height = p.header and math.min(p.header.height or 2, 2) -- a line, never a band
        spec.edge = tone(edge, alpha)
    elseif role == "barCap" then
        local cap = p.cap or {}
        spec.texture, spec.size, spec.ends, spec.side = cap.texture, cap.size, cap.ends or 0, cap.side
        spec.flipRight, spec.fallbackWidth = cap.flipRight, cap.fallbackWidth
        spec.pennant, spec.crest = cap.pennant, cap.crest
        spec.edge = tone(edge or p.rust, alpha)
        if reduced then
            spec.ends = 0 -- no end pieces in the performance profile
        end
    end
    return spec
end

-- Chooser ------------------------------------------------------------------------------------------------------------------

-- The choice made in the settings window but not yet applied; nil when none. Held in memory only.
VisualDesigns.pending = nil

function VisualDesigns.Pending()
    return VisualDesigns.pending
end

-- What the chooser shows: the pending choice, else the selected design.
function VisualDesigns.Chosen()
    return VisualDesigns.pending or VisualDesigns.Selected()
end

-- Picks a design for the preview. Writes nothing. Returns false for an unknown id.
function VisualDesigns.Preview(id)
    if not VisualDesigns.IsKnown(id) then
        return false
    end
    -- a saved faction token is replaced by a design picked on purpose, even by the one it resolves to
    local current = VisualDesigns.Saved() == FACTION and FACTION or VisualDesigns.Selected()
    VisualDesigns.pending = id ~= current and id or nil
    E.Fire("ZUI_DESIGN_PREVIEW", VisualDesigns.pending)
    return true
end

function VisualDesigns.Cancel()
    local had = VisualDesigns.pending ~= nil
    VisualDesigns.pending = nil
    if had then
        E.Fire("ZUI_DESIGN_PREVIEW", nil)
    end
end

function VisualDesigns.CanCommit()
    return VisualDesigns.pending ~= nil
end

-- The only way to write the choice, and it writes the key `visualDesign` and nothing else; "legacy" removes the key.
function VisualDesigns.Commit()
    local id = VisualDesigns.pending
    VisualDesigns.pending = nil
    if id == nil or not VisualDesigns.IsKnown(id) then
        return false
    end
    if id == LEGACY then
        return DB.Reset(KEY) == true
    end
    return DB.Set(KEY, id) == true
end

-- Removes the selection (back to "legacy") and drops a pending choice.
function VisualDesigns.Reset()
    local had = VisualDesigns.pending ~= nil
    VisualDesigns.pending = nil
    local result = DB.Reset(KEY)
    if had then
        E.Fire("ZUI_DESIGN_PREVIEW", nil)
    end
    return result
end

-- Part of the signature of ZUI_THEME_CHANGED (Design/Themes.lua).
function VisualDesigns.Signature()
    return VisualDesigns.Selected()
end

-- The selector changes through the same coalesced announcement as the style values.
E.On("ZUI_SETTING_CHANGED", function(_, path)
    if path == KEY then
        D.NotifyTheme()
    end
end, "design")
E.On("ZUI_PROFILE_CHANGED", function()
    local had = VisualDesigns.pending ~= nil
    VisualDesigns.pending = nil
    if had then
        E.Fire("ZUI_DESIGN_PREVIEW", nil) -- an open preview follows the design of the new profile
    end
    D.NotifyTheme()
end, "design")

-- The cached views end with everything they were made from.
for _, message in ipairs({ "ZUI_THEME_CHANGED", "ZUI_DESIGN_PREVIEW", "ZUI_PERF_CHANGED", "ZUI_PROFILE_CHANGED" }) do
    E.On(message, dropCache, "designCache")
end
E.On("ZUI_SETTING_CHANGED", function(_, path)
    if path == KEY or (type(path) == "string" and string.sub(path, 1, 6) == "theme.") then
        dropCache()
    end
end, "designCache")
