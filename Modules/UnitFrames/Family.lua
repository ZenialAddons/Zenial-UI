local ADDON, ns = ...

local D, UF, Pixel = ns.D, ns.UF, ns.Pixel

local px = Pixel.px

-- The visual design families "modern" and "classic" (Design/VisualDesigns.lua) on player, target and target of target.
-- A family is a drawing layer on top of the existing frame: UF.Geometry asks for the view (UF.Family.View) and keeps it
-- in geo.design, UF.LayoutBars calls Layout. Nothing here writes a setting; the decoration is one child frame of the unit
-- frame without a click area of its own, drawn from lines that lie inside the frame (they cannot enlarge the click area
-- or cover a neighbour), and symmetric (a mirrored frame only changes sides, text and image stay as they are).
--   modern:  portrait and bars end in one seam (one join edge in the accent colour)
--   classic: portrait and bars as one metal piece: a metal edge around the frame, a slim gloss line on the health bar,
--            a metal seam in the join. The medallion (round portrait) carries the edge from its apex into the frame top.
-- On a compact frame (target of target, or a low one) the edge gets slimmer and the gloss line goes first.
-- The pill look (rounded frame) keeps its own rim: the family adds nothing there except the shape-independent seam rules.
local Family = {}
UF.Family = Family

local UNITS = { player = true, target = true, targettarget = true }
local PREVIEW_OWNER = "unitframes.preview"
local DECO_LEVEL = 9 -- above the bars (up to +5) and the square portrait (+2), below the medallion (+10) and the texts (+20)

-- The view of the active design for this frame, or nil: another unit, a legacy or unknown selection, a family without
-- artwork. The preview frames of the settings read the chosen but not yet applied design (Resolve with preview = true).
function Family.View(frame)
    if not UNITS[frame.zuiKey] or not ns.VisualDesigns then
        return nil
    end
    local preview = frame.zuiOwner == PREVIEW_OWNER
    if frame.zuiAdopted and not preview then
        return nil
    end
    local view = ns.VisualDesigns.Resolve({ preview = preview })
    if view.legacy or not view.artReady or (view.family ~= "modern" and view.family ~= "classic") then
        return nil
    end
    return view
end

local function line(deco)
    local tex = deco:CreateTexture(nil, "OVERLAY")
    tex:SetTexture(D.tex.white)
    tex:Hide()
    return tex
end

local function decoOf(frame)
    local deco = frame.zuiFamily
    if not deco then
        deco = CreateFrame("Frame", nil, frame)
        deco:SetAllPoints(frame)
        deco:SetFrameLevel(frame:GetFrameLevel() + DECO_LEVEL)
        deco:EnableMouse(false)
        deco.lines = { top = line(deco), bottom = line(deco), far = line(deco), near = line(deco), shine = line(deco), seam = line(deco) }
        frame.zuiFamily = deco
    end
    return deco
end

local function place(frame, tex, p1, x1, y1, p2, x2, y2, width, height, r, g, b, a)
    tex:ClearAllPoints()
    tex:SetPoint(p1, frame, p1, x1, y1)
    tex:SetPoint(p2, frame, p2, x2, y2)
    if width then
        tex:SetWidth(width)
    end
    if height then
        tex:SetHeight(height)
    end
    tex:SetVertexColor(r, g, b, a)
    tex:Show()
end

local function hideAll(deco)
    for _, tex in pairs(deco.lines) do
        tex:Hide()
    end
end

local function clamp01(v)
    v = type(v) == "number" and v or 1
    return v < 0 and 0 or (v > 1 and 1 or v)
end

function Family.Layout(frame)
    local geo = frame.zuiGeo
    local view = geo and geo.design
    local deco = frame.zuiFamily
    if not view then
        if deco then
            deco:Hide()
        end
        return
    end
    deco = decoOf(frame)
    deco:Show()
    hideAll(deco)
    local lines, params = deco.lines, view.params
    local mirror = geo.mirror == true
    local alpha = D.surfaceAlpha(clamp01(view.settings.borderAlpha)) -- the existing transparency of edges stays in force

    -- the seam between a square portrait and the bars: one inner edge
    local seamed = geo.portraitW > 0 and not geo.medal and not geo.round
    if seamed then
        local at = geo.portraitInset + geo.portraitW
        local r, g, b, a
        if view.family == "classic" then
            r, g, b, a = params.metal[1], params.metal[2], params.metal[3], alpha
        else
            r, g, b = D.color("accent")
            a = params.seamAlpha * alpha
        end
        local gap = px(params.joinGap)
        if mirror then
            place(frame, lines.seam, "TOPRIGHT", -at, -geo.top, "BOTTOMRIGHT", -at, geo.bottom, gap, nil, r, g, b, a)
        else
            place(frame, lines.seam, "TOPLEFT", at, -geo.top, "BOTTOMLEFT", at, geo.bottom, gap, nil, r, g, b, a)
        end
    end

    if view.family ~= "classic" or geo.round then
        return
    end
    local compact = frame.zuiKey == "targettarget" or frame.zuiH < params.compactHeight
    local rim = px(compact and params.rimCompact or params.rim)
    local m = params.metal
    local lead = geo.medal and (geo.portraitInset + geo.portraitW / 2) or 0 -- the contour starts at the apex of the medallion
    if mirror then
        place(frame, lines.top, "TOPLEFT", 0, 0, "TOPRIGHT", -lead, 0, nil, rim, m[1], m[2], m[3], alpha)
        place(frame, lines.bottom, "BOTTOMLEFT", 0, 0, "BOTTOMRIGHT", -lead, 0, nil, rim, m[1], m[2], m[3], alpha)
        place(frame, lines.far, "TOPLEFT", 0, 0, "BOTTOMLEFT", 0, 0, rim, nil, m[1], m[2], m[3], alpha)
        if not geo.medal then
            place(frame, lines.near, "TOPRIGHT", 0, 0, "BOTTOMRIGHT", 0, 0, rim, nil, m[1], m[2], m[3], alpha)
        end
    else
        place(frame, lines.top, "TOPLEFT", lead, 0, "TOPRIGHT", 0, 0, nil, rim, m[1], m[2], m[3], alpha)
        place(frame, lines.bottom, "BOTTOMLEFT", lead, 0, "BOTTOMRIGHT", 0, 0, nil, rim, m[1], m[2], m[3], alpha)
        place(frame, lines.far, "TOPRIGHT", 0, 0, "BOTTOMRIGHT", 0, 0, rim, nil, m[1], m[2], m[3], alpha)
        if not geo.medal then
            place(frame, lines.near, "TOPLEFT", 0, 0, "BOTTOMLEFT", 0, 0, rim, nil, m[1], m[2], m[3], alpha)
        end
    end
    -- the gloss line on the health bar: a decorative detail, the first to go on a compact frame
    if not compact then
        local s = params.shine
        place(frame, lines.shine, "TOPLEFT", geo.barLeft, -geo.top, "TOPRIGHT", -geo.barRight, -geo.top, nil, px(params.shineHeight),
            s[1], s[2], s[3], s[4] * alpha)
    end
end
