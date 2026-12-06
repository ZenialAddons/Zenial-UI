local ADDON, ns = ...

local D, UF = ns.D, ns.UF

-- The visual design families (Design/VisualDesigns.lua) on player, target and target of target. A family is the edge material
-- of the frame, not a second outline: UF.Geometry asks for the view (UF.Family.View) and keeps it in geo.design, UF.LayoutBars
-- calls Layout. The contour is the material edge of the chrome panel (Panel:SetFamilyEdge); the panel already starts at the
-- real surface (beside the medallion, not under it), keeps the accent and classification edge above the material and takes
-- the near edge with it. D.FamilyDeco (Design/FamilyDeco.lua) adds only what is not an edge: the join seam, sprite ornaments in
-- a free outer margin, the gloss line, scale marks. The round portrait takes the ring of the family (Elements/Portrait.lua).
-- Nothing here writes a setting, fills a surface or tints one; the decoration is one child frame without a click area.
--   modern:   portrait and bars end in one seam (one join edge in the accent colour), the existing panel edge
--   classic / suess / comic / minimal / tactical / alliance / horde: edge material, ornaments of the family
-- Compact frames (target of target, or a low one) get the slim edge and no ornaments. The pill look (rounded frame) keeps its
-- own round rim, which takes the colour of the family; no ornament there.
local Family = {}
UF.Family = Family

local UNITS = { player = true, target = true, targettarget = true }
local PREVIEW_OWNER = "unitframes.preview"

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

-- The family edge on the panel that is shown and none on the others (the chrome of the other side, the pill).
local function setEdge(frame, material)
    local active = frame.zuiPanel
    for _, chrome in pairs(frame.zuiChromes) do
        local panel = chrome.zuiPanel
        if panel and panel ~= active then
            panel:SetFamilyEdge(nil)
        end
    end
    local pill = frame.zuiPill and frame.zuiPill.zuiPanel
    if pill and pill ~= active then
        pill:SetFamilyEdge(nil)
    end
    if active then
        active:SetFamilyEdge(material)
    end
end

function Family.Layout(frame)
    local geo = frame.zuiGeo
    local view = geo and geo.design
    local deco = frame.zuiFamily
    if UF.RefreshPortraitRing then
        UF.RefreshPortraitRing(frame) -- the ring of the family, or the standard ring again
    end
    if frame.zuiOwner == "groupframes" then
        return -- group and raid frames wear their own family (Modules/GroupFrames/Style.lua) and its edge on the same panel
    end
    if not view then
        if deco then
            deco:Hide()
        end
        setEdge(frame, nil)
        return
    end
    local VD = ns.VisualDesigns
    deco = D.FamilyDeco(frame)
    frame.zuiFamily = deco
    deco:Begin()
    local params = view.params
    local mirror = geo.mirror == true
    local compact = frame.zuiKey == "targettarget" or frame.zuiH < params.compactHeight
    local state = compact and "compact" or "normal"
    local border = VD.Style(view, compact and "borderCompact" or "border", state)
    setEdge(frame, border and border.material or nil)

    -- the seam between a square portrait and the bars: one inner edge, never on the accent edge of the panel
    if geo.portraitW > 0 and not geo.medal and not geo.round then
        local at = geo.portraitInset + geo.portraitW
        local accent = ns.Theme.edge == true and ns.Pixel.px(math.max(1, math.min(ns.Theme.edgeWidth or 2, 4))) or 0
        if at > accent then
            deco:Seam(VD.Style(view, mirror and "joinRight" or "joinLeft", state), at, geo.top, geo.bottom, mirror)
        end
    end
    if geo.round then
        return
    end
    -- sprite ornaments sit in the free outer margin only: the margin between the frame edge and the bars (the corner of the
    -- far end); the offset shadow of comic needs room next to the frame that nothing here can prove, so none is named
    local free = math.min(geo.top, mirror and geo.barLeft or geo.barRight)
    deco:Frame(border, { mirror = mirror, medal = geo.medal ~= nil, width = frame.zuiW, free = free })
    -- the gloss line on the health bar and the segment marks: decorative, the first to go on a compact frame
    deco:Shine(border, geo.barLeft, geo.barRight, geo.top)
    deco:Segments(frame.zuiHealth, border and border.segments, border, geo.barWidth)
end
