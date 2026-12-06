local ADDON, ns = ...

local D, UF = ns.D, ns.UF

-- The visual design families (Design/VisualDesigns.lua) on player, target and target of target. A family is a drawing layer
-- on top of the existing frame: UF.Geometry asks for the view (UF.Family.View) and keeps it in geo.design, UF.LayoutBars
-- calls Layout. The descriptions come from VisualDesigns.Style, the drawing from D.FamilyDeco (Design/FamilyDeco.lua).
-- Nothing here writes a setting; the decoration is one child frame of the unit frame without a click area of its own, drawn
-- from strips that lie inside the frame (the offset shadow of comic reaches a few units beyond it, as a texture only), and
-- symmetric (a mirrored frame only changes sides, text and image stay as they are).
--   modern:   portrait and bars end in one seam (one join edge in the accent colour)
--   classic:  one metal piece: edge, rivets in the corners, gloss line on the health bar, metal seam; a medallion carries the edge
--             from its apex into the frame top
--   suess / comic / minimal / tactical / alliance / horde: edge material, ornaments and body tint of their family
-- Compact frames (target of target, or a low one) get the slim edge and no ornaments. The pill look (rounded frame) keeps its own
-- rim: the family adds nothing there. Body tint and transparency go through the panel of the frame and are taken back with it.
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

-- Body tint of the family on the panel of the frame (alliance, horde) and the thinner surface of minimal; restored when it goes.
local function tint(frame, body)
    local panel = frame.zuiPanel
    local old = frame.zuiFamilyTint
    if old and old ~= panel then
        old:SetColor(nil)
        old:SetBackgroundAlpha(nil)
        frame.zuiFamilyTint, frame.zuiFamilyTintKey = nil, nil
    end
    if not panel then
        return
    end
    local fill, scale = body and body.fill, body and body.fillScale
    if not fill and not scale then
        if frame.zuiFamilyTint == panel then
            panel:SetColor(nil)
            panel:SetBackgroundAlpha(nil)
            frame.zuiFamilyTint, frame.zuiFamilyTintKey = nil, nil
        end
        return
    end
    local key = (fill and (fill[1] + fill[2] * 3 + fill[3] * 7) or 0) .. ":" .. (scale and body.bgAlpha * scale or 0)
    if frame.zuiFamilyTint == panel and frame.zuiFamilyTintKey == key then
        return
    end
    frame.zuiFamilyTint, frame.zuiFamilyTintKey = panel, key
    if fill then
        panel:SetColor(fill[1], fill[2], fill[3])
    else
        panel:SetColor(nil)
    end
    if scale then
        panel:SetBackgroundAlpha(body.bgAlpha * scale)
    else
        panel:SetBackgroundAlpha(nil)
    end
end

function Family.Layout(frame)
    local geo = frame.zuiGeo
    local view = geo and geo.design
    local deco = frame.zuiFamily
    if not view then
        if deco then
            deco:Hide()
        end
        tint(frame, nil)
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
    tint(frame, VD.Style(view, "body", state))

    -- the seam between a square portrait and the bars: one inner edge
    if geo.portraitW > 0 and not geo.medal and not geo.round then
        deco:Seam(VD.Style(view, mirror and "joinRight" or "joinLeft", state), geo.portraitInset + geo.portraitW,
            geo.top, geo.bottom, mirror)
    end
    if geo.round then
        return
    end
    -- the contour starts at the apex of the medallion
    local lead = geo.medal and (geo.portraitInset + geo.portraitW / 2) or 0
    deco:Frame(border, { mirror = mirror, lead = lead, medal = geo.medal ~= nil, width = frame.zuiW })
    -- the gloss line on the health bar and the segment marks: decorative, the first to go on a compact frame
    deco:Shine(border, geo.barLeft, geo.barRight, geo.top)
    deco:Segments(frame.zuiHealth, border and border.segments, border, geo.barWidth)
end
