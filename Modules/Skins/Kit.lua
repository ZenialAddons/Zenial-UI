local ADDON, ns = ...

local D, Pixel, C = ns.D, ns.Pixel, ns.C

local type, pairs, max, pcall = type, pairs, math.max, pcall

-- Shared tools of the two modules that restyle Blizzard's frames (chat and skins). Everything here follows the same
-- rules: Blizzard's frames are never replaced, moved, resized, re-parented or hidden; a piece of art disappears through
-- alpha 0; nothing is written onto a Blizzard frame (what has to be remembered lives in the private weak tables below);
-- every own frame is a child of the frame it decorates and follows it through anchors.
local Kit = {}
ns.Kit = Kit

local NO_NOTO = { koKR = true, zhCN = true, zhTW = true }
local FLAGS = { none = "", thin = "OUTLINE", thick = "THICKOUTLINE" }
local FALLBACK_FILE = "Fonts\\FRIZQT__.TTF"

-- region -> { alpha, r, g, b, a } as found; font object or font string -> { file, size, flags } as found
local art = setmetatable({}, { __mode = "k" })
local fonts = setmetatable({}, { __mode = "k" })
local roles = setmetatable({}, { __mode = "k" }) -- object -> { role, size, flags } as Kit.SetFont got them
local hosts = setmetatable({}, { __mode = "k" }) -- own frame -> the Blizzard frame it decorates
local familyHosts = setmetatable({}, { __mode = "k" }) -- own frame -> { panel, alpha } (draws the visual design family)

-- Art -----------------------------------------------------------------------------------------------------------------

local function valid(region)
    return type(region) == "table" and type(region.SetAlpha) == "function"
end

-- Alpha 0 on the region. `strong` also takes the alpha out of the vertex colour: the client fades some art with SetAlpha
-- (the chat windows) and animates other art through alpha (the tracker headers), which would bring it back. The vertex
-- colour is only set again by client functions the caller hooks (FCF_SetWindowColor), which then call this once more.
function Kit.HideArt(region, strong)
    if not valid(region) then
        return false
    end
    local rec = art[region]
    if not rec then
        rec = {}
        if type(region.GetAlpha) == "function" then
            rec.alpha = region:GetAlpha()
        end
        if strong and type(region.GetVertexColor) == "function" then
            rec.r, rec.g, rec.b, rec.a = region:GetVertexColor()
        end
        art[region] = rec
    end
    region:SetAlpha(0)
    if strong and type(region.GetVertexColor) == "function" and type(region.SetVertexColor) == "function" then
        local r, g, b = region:GetVertexColor()
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then
            region:SetVertexColor(r, g, b, 0)
            rec.strong = true
        end
    end
    return true
end

-- Puts a region back as it was found.
function Kit.RestoreArt(region)
    local rec = art[region]
    if not rec then
        return false
    end
    art[region] = nil
    if rec.alpha ~= nil then
        region:SetAlpha(rec.alpha)
    end
    if rec.strong and type(rec.r) == "number" then
        region:SetVertexColor(rec.r, rec.g, rec.b, rec.a or 1)
    end
    return true
end

function Kit.IsHidden(region)
    return art[region] ~= nil
end

-- Fonts ---------------------------------------------------------------------------------------------------------------

function Kit.Flags(outline)
    return FLAGS[outline] or ""
end

-- Korean and Chinese clients keep the client's fonts: the design fonts have no glyphs for them.
function Kit.CanSetFont()
    return not NO_NOTO[GetLocale()]
end

function Kit.StandardFont()
    local font = _G.STANDARD_TEXT_FONT
    if type(font) == "string" and font ~= "" then
        return font
    end
    return FALLBACK_FILE
end

-- Gives a font string, a font object or a frame with a font (edit box, message frame) the design font; the size is the
-- one it has unless `size` is given. The font it had is remembered once. Returns true when the font was set.
function Kit.SetFont(object, role, size, flags)
    if type(object) ~= "table" or type(object.SetFont) ~= "function" or not Kit.CanSetFont() then
        return false
    end
    local file, current, currentFlags
    if type(object.GetFont) == "function" then
        file, current, currentFlags = object:GetFont()
    end
    if not fonts[object] and file then
        fonts[object] = { file = file, size = current, flags = currentFlags }
    end
    -- remembered so a change of the font face (theme.fontFace) restyles the object; the size stays the one it has
    local rec = roles[object]
    if rec then
        rec.role, rec.size, rec.flags = role, size, flags -- the table stays (this runs in hooks, often)
    else
        roles[object] = { role = role, size = size, flags = flags }
    end
    if type(size) ~= "number" or size <= 0 then
        size = type(current) == "number" and current > 0 and current or D.type.body
    end
    flags = flags or currentFlags or ""
    local target = D.fonts[role] or D.fonts.body
    if file == target and current == size and currentFlags == flags then
        return true
    end
    if object:SetFont(target, size, flags) == false then
        object:SetFont(Kit.StandardFont(), size, flags)
        return false
    end
    return true
end

function Kit.RestoreFont(object)
    local rec = fonts[object]
    if not rec then
        return false
    end
    fonts[object] = nil
    roles[object] = nil
    object:SetFont(rec.file, rec.size or D.type.body, rec.flags or "")
    return true
end

-- The font face is a theme value: every object Kit.SetFont styled gets the file of the new face. A size that was given
-- is kept; otherwise the object keeps the size it has. Objects the client forbids raise: that concerns one object only.
ns.E.On("ZUI_THEME_CHANGED", function()
    for object, rec in pairs(roles) do
        pcall(Kit.SetFont, object, rec.role, rec.size, rec.flags)
    end
end, "design")

-- Own frames -------------------------------------------------------------------------------------------------------------

-- Own frames take the pixel size of the root whatever scale the frame they hang on has (Edit Mode scales its systems).
function Kit.Scale(frame)
    local root, own = ns.Root:GetEffectiveScale(), frame:GetEffectiveScale()
    if type(root) ~= "number" or type(own) ~= "number" or own <= 0 or root <= 0 then
        return 1
    end
    return root / own
end

-- Length of n physical pixels in the units of `frame`.
function Kit.Px(frame, n)
    return Pixel.px(n or 1) * Kit.Scale(frame)
end

-- Visual design family (Design/VisualDesigns.lua) on an own frame: the plate of the family (Panel:SetFamilyPlate: edge, inner line
-- and body of the family in one 9-slice, the body follows the transparency of the panel) goes on the ZenialUI panel of the frame.
-- No head band, no ornament frame: a surface stays what the style says. One central place for the surfaces that hang on a frame of
-- ours (tooltips, chat windows, data bars, hosts of Blizzard windows). legacy, raid and an unknown id give no view: nothing is
-- drawn and the panel gets its plain edge back. The modern family keeps the existing edge. Nothing here writes a setting. A host
-- lies one level below its parent, so the plate is below the content of the Blizzard window (close button, title, scroll).
--   opts.compact   the compact border role (thin plate)
--   opts.panel     the panel that takes the plate (default owner.zuiPanel)
--   opts.rgb       { r, g, b }: colour chosen elsewhere (item quality): it colours the inner line of the plate
--   opts.preview   the choice of the settings that is not applied yet
--   opts.alpha     transparency of the surface the frame carries: 0 draws nothing (the plate follows the surface)
-- Returns true when the family was drawn.
function Kit.FamilyView(preview)
    return ns.VisualDesigns and ns.VisualDesigns.ViewFor({ preview = preview == true }) or nil
end

local function familyOff(owner, panel)
    if owner.zuiDeco then
        owner.zuiDeco:Hide()
    end
    if panel then
        panel:SetFamilyPlate(nil)
        panel:SetFamilyEdge(nil)
    end
    return false
end

-- Reading surfaces (issue #62): the big quiet areas that lie beside the combat HUD the whole time (the chat windows, the quest tracker)
-- wear the family by its edge, not by their area: the compact plate of the family (the thin edge, no ornament) and a body that keeps
-- only QUIET_TINT of the colour of the family over the neutral ground of the surface. The frames of the combat HUD keep the full
-- material, so they come first in the picture; the text on the surface reads on an almost neutral ground in every family.
-- `surface` is the colour key of that ground (default "bg"). Returns the border spec (nil without a view, native for modern).
local QUIET_TINT = 0.25

function Kit.ReadingSpec(view, surface)
    local VD = ns.VisualDesigns
    local spec = view and VD and VD.Style(view, "borderCompact", "compact")
    if not spec or spec.native then
        return spec
    end
    local body = spec.body
    local c = body and body.color
    if type(c) == "table" then
        local r, g, b = D.color(surface or "bg")
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then
            local t = QUIET_TINT
            spec.body = { color = { r + (c[1] - r) * t, g + (c[2] - g) * t, b + (c[3] - b) * t, 1 }, cut = body.cut }
        end
    end
    return spec
end

function Kit.Family(owner, opts)
    opts = opts or {}
    local panel = opts.panel or owner.zuiPanel
    if opts.alpha ~= nil and opts.alpha <= 0 then
        return familyOff(owner, panel)
    end
    local view = Kit.FamilyView(opts.preview)
    local VD = ns.VisualDesigns
    local spec
    if opts.quiet then
        spec = Kit.ReadingSpec(view, opts.surface)
    else
        spec = view and VD.Style(view, opts.compact and "borderCompact" or "border", opts.compact and "compact" or "normal")
    end
    if not spec or spec.native then
        return familyOff(owner, panel)
    end
    if owner.zuiDeco then
        owner.zuiDeco:Hide()
    end
    if panel then
        panel:SetFamilyEdge(nil)
        panel:SetFamilyPlate(spec, {})
        if opts.rgb then
            panel:SetFamilyLineColor(opts.rgb[1], opts.rgb[2], opts.rgb[3], 1)
        else
            panel:SetFamilyLineColor(nil)
        end
    end
    return true
end

-- An own frame with a panel of ours (a window, a card, a bar background) that wears the family and follows the design: drawn now and
-- again on every theme and design change. `opts` stays in use (made once, at layout): { panel, alpha, compact, rgb }. Layout only,
-- never the update path.
function Kit.FamilyTrack(owner, opts)
    opts = opts or {}
    familyHosts[owner] = opts
    return Kit.Family(owner, opts)
end

-- A host takes a new transparency of its surface: the plate follows it (nothing at 0).
function Kit.FamilyAlpha(host, alpha)
    local rec = familyHosts[host]
    if rec then
        rec.alpha = alpha
        Kit.Family(host, rec)
    end
end

ns.E.On("ZUI_THEME_CHANGED", function()
    for host, rec in pairs(familyHosts) do
        Kit.Family(host, rec)
    end
end, "kitfamily")

-- Head of a window ----------------------------------------------------------------------------------------------------
-- The head material of a visual design family on a header frame (the tracker's module headers, the title row of a bag window or a
-- Blizzard window). One drawing for all of them. Textures of Media/Families, drawn on the header frame itself below its text.
local famHeaders = setmetatable({}, { __mode = "k" }) -- header -> { band, parts, ribbon, fold }

-- Head material per family (Media/Families, 128 x 32 texels, 1 texel = 1 px: caps of 32 texels, stretching middle, art in rows
-- 0 to `rows` - 1). The band is cut in nine cells: the four top and four bottom rows and the caps stay 1:1, only the middle row
-- cells stretch, so the band grows with the title (the title of the player can be big). `inset` is the border of the material
-- (rows at the top and at the bottom) that does not carry text: the title lies between them, with HEAD_PAD px above and below it.
-- `ground` is the colour the title lies on (the mean of the art between the insets, read from the texture), `ink` the dark text
-- colour of the family. The text colour follows the brightness of the ground: dark ink on a light band, a light title on a dark
-- one (the title's own colour where it reads, else a light grey); the one with the higher contrast wins (WCAG, at least 4.5:1).
-- `fold` the fixed gutter of an open book in the middle (two pages), `ribbon` the reading band that hangs from the top edge beside
-- the fold, below the head; both only where the title is not (a title that cannot be measured counts as reaching the middle).
-- `ornament`: a mark in the right cap; the band then ends opts.clearRight units before the right edge of the header, so that a close
-- symbol does not lie on the mark, and the mark gives way to the plain end of the band when the title reaches into the cap.
local HEAD_MEDIA = "Interface\\AddOns\\ZenialUI\\Media\\Families\\"
local HEADS = {
    classic = { texture = HEAD_MEDIA .. "HeadParchment.tga", rows = 20, inset = { 4, 4 }, ink = { 0.165, 0.118, 0.063 },
        ground = { 0.85, 0.779, 0.61 } },
    suess = { texture = HEAD_MEDIA .. "HeadBook.tga", rows = 18, inset = { 2, 3 }, ink = { 0.227, 0.145, 0.208 },
        ground = { 0.937, 0.883, 0.914 }, ribbon = HEAD_MEDIA .. "HeadBookRibbon.tga", fold = HEAD_MEDIA .. "HeadBookFold.tga" },
    comic = { texture = HEAD_MEDIA .. "HeadCaption.tga", rows = 20, inset = { 2, 4 }, ink = { 0.043, 0.039, 0.071 },
        ground = { 0.953, 0.765, 0.189 } },
    tactical = { texture = HEAD_MEDIA .. "HeadTactical.tga", rows = 20, inset = { 2, 2 }, ink = { 0.043, 0.075, 0.063 },
        ground = { 0.059, 0.149, 0.125 }, ornament = true, plainCap = 4 },
}
local LIGHT_INK = { 0.93, 0.95, 0.94 }
-- In the performance profile ("Schnell") a head carries no ornament, as the plates of the family (VisualDesigns.Style: spec.reduced): the
-- open book drops its fold and ribbon, and a material with a mark in its right cap ends in the last `plainCap` texels of the art (the
-- edge without the mark), so the band reaches the right edge of the header (no room for the mark is kept).
local HEAD_CAP, HEAD_SLICE, HEAD_PAD, TEXT_CONTRAST = 32, 4, 3, 4.5

local function hideHead(rec)
    rec.band:Hide()
    for _, t in pairs(rec.parts) do
        t:Hide()
    end
    rec.ribbon:Hide()
    if rec.fold then
        rec.fold:Hide()
    end
end

-- One cell of the band: texture rectangle (u0..u1, v0..v1), corners as offsets from the left or right edge of the header (x1, x2
-- with their side p1, p2) and from the vertical centre of the header (y1 top, y2 bottom).
local function headCell(header, rec, i, texture, u0, u1, v0, v1, p1, x1, p2, x2, y1, y2)
    local t = rec.parts[i]
    if not t then
        t = header:CreateTexture(nil, "BACKGROUND", nil, 1)
        rec.parts[i] = t
    end
    t:SetTexture(texture)
    t:SetTexCoord(u0, u1, v0, v1)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", header, p1, x1, y1)
    t:SetPoint("BOTTOMRIGHT", header, p2, x2, y2)
    t:Show()
    return t
end

-- The title and the header may have different scales (the title of a Blizzard window is in the units of the window, the bar of the
-- engine in the units of the root): every measure of the title is taken in the units of the header. `ratio` turns a length of the
-- title into one of the header.
local function effective(frame)
    local s = type(frame) == "table" and type(frame.GetEffectiveScale) == "function" and frame:GetEffectiveScale() or nil
    return type(s) == "number" and s > 0 and s or 1
end
local function ratio(header, text)
    -- a font string: the scale of the frame it lies on, times its own
    local own = type(text.GetScale) == "function" and text:GetScale() or nil
    own = type(own) == "number" and own > 0 and own or 1
    local parent = type(text.GetParent) == "function" and text:GetParent() or nil
    return effective(parent) * own / effective(header)
end

-- A measure of the title or the header as a plain number, nil when it is missing or secret (the inspect window carries the name of the
-- other player, which can be secret in instances: its width and height are then secret as well and cannot be compared).
local function measure(v)
    v = C.plain(v)
    return type(v) == "number" and v or nil
end

-- Height of the title in units of the header: opts.size (the caller knows it), else the font size of the title (the font object of the
-- module headers without an own font) or the height of its line, whichever is larger.
local function titleSize(header, text, opts)
    if type(opts.size) == "number" and opts.size > 0 then
        return opts.size
    end
    local size
    if type(text) == "table" and type(text.GetFont) == "function" then
        local _, s = text:GetFont()
        size = measure(s)
    end
    local fontObject = opts.fontObject
    if (type(size) ~= "number" or size <= 0) and type(fontObject) == "table" and type(fontObject.GetFont) == "function" then
        local _, s = fontObject:GetFont()
        size = measure(s)
    end
    size = type(size) == "number" and size > 0 and size or 14
    if type(text) == "table" and type(text.GetStringHeight) == "function" then
        local line = measure(text:GetStringHeight())
        if type(line) == "number" and line > size and line < 2 * size then -- one line, not a wrapped text
            size = line
        end
    end
    return type(text) == "table" and size * ratio(header, text) or size
end

-- The anchor of a title on the header itself: LEFT on its left, centre or right edge (the offset is in the units of the title).
local function seatOf(header, text)
    if type(text.GetNumPoints) ~= "function" or text:GetNumPoints() ~= 1 then
        return nil
    end
    local point, rel, relPoint, x, y = text:GetPoint(1)
    if point == "LEFT" and rel == header and (relPoint == "LEFT" or relPoint == "CENTER" or relPoint == "RIGHT")
        and type(x) == "number" and type(y) == "number" then
        return relPoint, x, y
    end
    return nil
end

-- Width of the header: its edges on screen, else its width.
local function widthOf(header)
    local l = type(header.GetLeft) == "function" and measure(header:GetLeft()) or nil
    local r = type(header.GetRight) == "function" and measure(header:GetRight()) or nil
    if l and r and r > l then
        return r - l
    end
    return type(header.GetWidth) == "function" and measure(header:GetWidth()) or nil
end

-- The point of the title's single anchor (TOP, BOTTOM, LEFT ...), nil with none or two.
local function pointOf(text)
    if type(text.GetNumPoints) == "function" and text:GetNumPoints() == 1 then
        return (text:GetPoint(1))
    end
end

-- Height of the vertical centre of the title above (positive) or below (negative) the vertical centre of the header: the offset of
-- its anchor on the header, otherwise measured on screen. A title whose box is lower than its line (a font string that has not been
-- laid out yet) counts its line from the edge it is anchored by. The band follows the title, not the header.
local function titleLift(header, text, size)
    if type(text) ~= "table" then
        return 0
    end
    local k = ratio(header, text)
    local seat, _, y = seatOf(header, text)
    if seat then
        return y * k
    end
    local t = type(text.GetTop) == "function" and measure(text:GetTop()) or nil
    local b = type(text.GetBottom) == "function" and measure(text:GetBottom()) or nil
    local ht = type(header.GetTop) == "function" and measure(header:GetTop()) or nil
    local hb = type(header.GetBottom) == "function" and measure(header:GetBottom()) or nil
    if t and b and ht and hb then
        t, b = t * k, b * k
        local mid = (ht + hb) / 2
        if t - b >= size / 2 then
            return (t + b) / 2 - mid
        end
        local point = pointOf(text) or ""
        if point:find("TOP", 1, true) then
            return t - size / 2 - mid
        elseif point:find("BOTTOM", 1, true) then
            return b + size / 2 - mid
        end
        return (t + b) / 2 - mid
    end
    if type(text.GetCenter) == "function" and type(header.GetCenter) == "function" then
        local _, ty = text:GetCenter()
        local _, hy = header:GetCenter()
        ty, hy = measure(ty), measure(hy)
        if ty and hy then
            return ty * k - hy
        end
    end
    return 0
end

-- Left and right edge of the title in units of the header, from the left edge of the header: from its anchor on the header and the
-- width of the string, otherwise measured on screen (a box narrower than the string counts the string from the edge it is anchored
-- by). nil when neither can be told.
local function titleSpan(header, text)
    if type(text) ~= "table" then
        return nil
    end
    local k = ratio(header, text)
    local seat, x = seatOf(header, text)
    local sw = type(text.GetStringWidth) == "function" and measure(text:GetStringWidth()) or nil
    sw = sw and sw * k or nil
    local hw = widthOf(header)
    if seat and sw and hw then
        local left = (seat == "LEFT" and 0 or seat == "CENTER" and hw / 2 or hw) + x * k
        return left, left + sw
    end
    if type(text.GetLeft) == "function" and type(text.GetRight) == "function" and type(header.GetLeft) == "function" then
        local l, r, hl = measure(text:GetLeft()), measure(text:GetRight()), measure(header:GetLeft())
        if l and r and hl then
            l, r = l * k - hl, r * k - hl
            if sw and r - l < sw / 2 then
                local point = pointOf(text) or ""
                if point:find("LEFT", 1, true) then
                    r = l + sw
                elseif point:find("RIGHT", 1, true) then
                    l = r - sw
                else
                    l, r = (l + r - sw) / 2, (l + r + sw) / 2
                end
            end
            return l, r
        end
    end
    return nil
end

-- Contrast of two colours (WCAG): (lighter + 0.05) / (darker + 0.05).
local function channel(v)
    return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
end
local function relative(r, g, b)
    return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
end
local function contrast(a, b)
    local x, y = relative(a[1], a[2], a[3]), relative(b[1], b[2], b[3])
    if x < y then
        x, y = y, x
    end
    return (x + 0.05) / (y + 0.05)
end

-- The head of the family on a header: the material or, for the families without one, the line of at most 2 px over the hairline the
-- tracker already has under its header. `hidden`: the header is out of sight.
function Kit.FamilyHead(header, view, opts)
    opts = opts or {}
    local hidden, text = opts.hidden, opts.text
    local rec = famHeaders[header]
    local VD = ns.VisualDesigns
    local spec = view and view.family ~= "modern" and VD.Style(view, "header", "normal")
    local material = spec and HEADS[view.family]
    local line = spec and not material and view.family ~= "minimal" and spec.fill
    if hidden or not (material or line) then
        if rec then
            hideHead(rec)
            if rec.inked and opts.reset then
                opts.reset(text)
            end
            rec.inked = nil
        end
        return
    end
    if not rec then
        if opts.noCreate then
            return "defer"
        end
        rec = { band = header:CreateTexture(nil, "ARTWORK", nil, 1), parts = {}, ribbon = header:CreateTexture(nil, "BACKGROUND", nil, 2) }
        famHeaders[header] = rec
    end
    hideHead(rec)
    if rec.inked then
        -- the title is dyed again below where the material wants it
        if opts.reset then
            opts.reset(text)
        end
        rec.inked = nil
    end
    if material then
        local u = Kit.Px(header, 1)
        local rows, texture = material.rows, material.texture
        local inset = material.inset
        local size = titleSize(header, text, opts)
        -- the title with HEAD_PAD px above and below it between the insets of the art, never lower than the art; the interior is
        -- centred on the title
        local height = math.max(rows * u, size + (2 * HEAD_PAD + inset[1] + inset[2]) * u)
        local mid = titleLift(header, text, size)
        local lift = (opts.lift or mid) - (inset[2] - inset[1]) * u / 2
        local top, bottom = lift + height / 2, lift - height / 2
        local slice = HEAD_SLICE * u
        local cap = HEAD_CAP * u
        local plain = spec.reduced == true
        local left, right = titleSpan(header, text)
        local width = widthOf(header)
        local gap = material.ornament and not plain and type(opts.clearRight) == "number" and opts.clearRight or 0
        -- the mark of the right cap only beside the title: a title that reaches into the cap ends the band plainly
        if material.ornament and not plain and right and type(width) == "number" and right > width - gap - cap then
            plain = true
        end
        local rightCap, rightU = cap, 0.75
        if material.ornament and plain then
            rightCap, rightU = (material.plainCap or HEAD_CAP) * u, 1 - (material.plainCap or HEAD_CAP) / 128
        end
        local y = { top, top - slice, bottom + slice, bottom }
        local v = { 0, HEAD_SLICE / 32, (rows - HEAD_SLICE) / 32, rows / 32 }
        local cols = {
            { 0, 0.25, "LEFT", 0, "LEFT", cap },
            { 0.25, 0.75, "LEFT", cap, "RIGHT", -rightCap - gap },
            { rightU, 1, "RIGHT", -rightCap - gap, "RIGHT", -gap },
        }
        for c = 1, 3 do
            local col = cols[c]
            for r = 1, 3 do
                headCell(header, rec, (c - 1) * 3 + r, texture, col[1], col[2], v[r], v[r + 1], col[3], col[4], col[5], col[6], y[r], y[r + 1])
            end
        end
        -- the open book (fold in the middle, ribbon beside it) never runs through the title: a title centred in the band (the game menu, a
        -- Blizzard window), one that reaches the middle and one that cannot be measured drop both
        local overText = opts.seated == true or spec.reduced == true -- (the book is ornament: not in "Schnell")
        if not overText and material.fold then
            if left and type(width) == "number" then
                local cx = width / 2
                overText = left < cx + 24 * u and right > cx - 24 * u
            else
                overText = true
            end
        end
        if overText then
            rec.ribbon:Hide()
            if rec.fold then
                rec.fold:Hide()
            end
        end
        if material.fold and not overText then
            local fold = rec.fold
            if not fold then
                fold = header:CreateTexture(nil, "BACKGROUND", nil, 2)
                rec.fold = fold
            end
            fold:SetTexture(material.fold)
            fold:SetTexCoord(0, 1, 0, rows / 32)
            fold:SetDrawLayer("BACKGROUND", 2)
            fold:ClearAllPoints()
            fold:SetPoint("CENTER", header, "CENTER", 0, lift) -- as the page parts: centred on the band
            fold:SetSize(16 * u, height)
            fold:Show()
        end
        if material.ribbon and not overText then
            local ribbon = rec.ribbon
            ribbon:SetTexture(material.ribbon)
            ribbon:ClearAllPoints()
            ribbon:SetPoint("TOP", rec.fold or header, "TOP", 17 * u, 0) -- from the top edge of the page
            ribbon:SetSize(14 * u, 28 * u)
            ribbon:SetDrawLayer("BACKGROUND", 3)
            ribbon:Show()
        end
        local dark = contrast(material.ink, material.ground) >= contrast(LIGHT_INK, material.ground)
        local used
        if type(text) == "table" and type(text.SetTextColor) == "function" then
            -- the ink only where the title lies on the band: a title measured outside of it (a plaque of the client above the window)
            -- keeps its colour; `opts.seated` says the caller put it in the band itself
            local lying = opts.seated == true or (mid <= top - inset[1] * u + u and mid >= bottom + inset[2] * u - u)
            local r, g, b
            if type(text.GetTextColor) == "function" then
                r, g, b = text:GetTextColor()
            end
            if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
                r, g, b = D.color("text")
            end
            if lying and dark then
                text:SetTextColor(material.ink[1], material.ink[2], material.ink[3])
                rec.inked, used = true, material.ink
            elseif dark then
                -- off a light band: the light text colour of the surface
                local tr, tg, tb = D.color("text")
                if type(tr) == "number" and type(tg) == "number" and type(tb) == "number" then
                    text:SetTextColor(tr, tg, tb)
                    rec.inked = true
                end
            elseif lying and type(r) == "number" and contrast({ r, g, b }, material.ground) < TEXT_CONTRAST then
                -- a light title on the dark band: its own colour where it reads, else a light grey
                text:SetTextColor(LIGHT_INK[1], LIGHT_INK[2], LIGHT_INK[3])
                rec.inked = true
            end
        elseif dark then
            used = material.ink
        end
        return "material", used
    end
    local band = rec.band
    band:SetColorTexture(line[1], line[2], line[3], line[4])
    band:ClearAllPoints()
    band:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 2)
    band:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 2)
    band:SetHeight(Kit.Px(header, math.min(spec.height or 1, 2)))
    band:Show()
    return "line"
end

-- Hides the head of one header (nothing of it stays) or of all.
-- A head that follows the design: drawn now and again on every theme and design change. `opts` as Kit.FamilyHead; opts.after
-- (optional) is called with the result ("material", "line" or nil) and the dark ink of a light material so the caller can set what depends on it (title colour). Layout only.
local trackedHeads = setmetatable({}, { __mode = "k" })

function Kit.FamilyHeadTrack(header, opts)
    trackedHeads[header] = opts
    local kind, ink = Kit.FamilyHead(header, Kit.FamilyView(), opts)
    if opts.after then
        opts.after(kind, ink)
    end
    return kind
end

-- One head that raises (a window of the client in an unexpected state) is logged and does not hold up the others. No breaker: one
-- broken head must not stop the heads of every other window from following the design.
local function redrawHead(header, opts)
    local kind, ink = Kit.FamilyHead(header, Kit.FamilyView(), opts)
    if opts.after then
        opts.after(kind, ink)
    end
end

ns.E.On("ZUI_THEME_CHANGED", function()
    for header, opts in pairs(trackedHeads) do
        local ok, err = pcall(redrawHead, header, opts)
        if not ok then
            C.LogFailure("skins.familyhead", err)
        end
    end
end, "kitfamilyhead")

-- `release`: the header is given back (a window that is restored): the title gets the colour of the client again and the head no longer
-- follows the design.
function Kit.FamilyHeadOff(header, release)
    local rec = header and famHeaders[header]
    if rec then
        hideHead(rec)
        if release then
            local opts = trackedHeads[header]
            if rec.inked and opts and opts.reset then
                opts.reset(opts.text)
            end
            rec.inked = nil
            trackedHeads[header] = nil
        end
    end
end

function Kit.FamilyHeadAllOff()
    for _, rec in pairs(famHeaders) do
        hideHead(rec)
    end
end

function Kit.HasFamilyHead(header)
    return famHeaders[header] ~= nil
end

-- Window heads (issue #62) -----------------------------------------------------------------------------------------------------
-- One measure for the head of every window: the title bar the window engine puts on a Blizzard window (SK.Window.Shell) and the
-- head of an own window (Kit.WindowHead: bags, bank, the damage meter's detail window) have the same height, the same title font
-- and the same close symbol at the same place. height: the head band from the top edge of the window; title: the size of the
-- title (strong font); plate: the square of the close symbol (its hover plate), inset: its gap to the top and the right edge,
-- symbol: the glyph in it; clear: the room the close symbol takes at the right end of the head (an ornament of a material keeps
-- out of it). A Blizzard window whose controls reach lower than the head keeps a taller bar (the client's title row).
Kit.HEAD = { height = 28, title = D.type.label, plate = 20, inset = 4, symbol = 14 }
Kit.HEAD.clear = 2 * Kit.HEAD.inset + Kit.HEAD.plate

-- Puts a close button (Config.IconButton "close", any size of at least the plate) with its centre on the corner square of the head.
function Kit.PlaceClose(button, frame)
    local K = Kit.HEAD
    local half = K.inset + K.plate / 2
    button:ClearAllPoints()
    button:SetPoint("CENTER", frame, "TOPRIGHT", -half, -half)
end

-- The head of an own window (out of combat, once per window): a band over the full width at the top of `frame` with the raised
-- surface of the title bars (it gives way to the head material of the visual design family, as on SK.Window.Shell), the title in
-- the strong font, and the close button on the corner square above the band. The title and the close button take the dark ink of
-- a light material. opts: title (text), pad (left inset of the title, default 10), close (a Config.IconButton of `frame`),
-- reset(text) (the title's colour without a material), after(kind, ink), track = false (the caller starts following the design
-- with head.Track() once the rest of its head exists). Returns the head frame (head.Text is the title).
function Kit.WindowHead(frame, opts)
    opts = opts or {}
    local K = Kit.HEAD
    local head = CreateFrame("Frame", nil, frame)
    head:EnableMouse(false)
    head:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    head:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    head:SetHeight(K.height)
    head.panel = D.panel(head, { surface = "raised", border = false, shadow = false })
    local title = D.text(head, "strong", "label")
    title:SetWordWrap(false)
    title:SetPoint("LEFT", head, "LEFT", opts.pad or 10, 0)
    if opts.title then
        title:SetText(opts.title)
    end
    head.Text = title
    local close = opts.close
    if close then
        Kit.PlaceClose(close, frame)
        close:SetFrameLevel(head:GetFrameLevel() + 2)
    end
    local spec = { text = title, lift = 0, clearRight = K.clear,
        reset = opts.reset or function(text)
            text:SetTextColor(D.color("text"))
        end,
        after = function(kind, ink)
            head.panel:SetBodyShown(kind ~= "material")
            if close then
                close.ink = ink
                close.paint(false)
            end
            if opts.after then
                opts.after(kind, ink)
            end
        end }
    function head.Track()
        Kit.FamilyHeadTrack(head, spec)
    end
    if opts.track ~= false then
        head.Track()
    end
    return head
end


-- A child of `parent` without a mouse that lies over it (`opts.level` frame levels above, default 1) and takes the pixel size of the
-- root whatever scale the parent has. For decoration on a frame whose text sits on the frame itself (a tooltip).
function Kit.Overlay(parent, opts)
    opts = opts or {}
    local frame = CreateFrame("Frame", nil, parent)
    frame:EnableMouse(false)
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
    frame:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    frame:SetFrameLevel(parent:GetFrameLevel() + (opts.level or 1))
    hosts[frame] = parent
    frame:SetScale(Kit.Scale(parent))
    return frame
end

-- A child of `parent` anchored to the corners of `opts.relative` (the parent by default), `opts.pad` units outside,
-- drawn below the parent's own regions (`opts.level`, default one below), with a ZenialUI panel on it.
-- opts.border = false: a surface without the 1 px edge; opts.shadow = true: the drop shadow of the panel (none by default).
-- The anchors are on the own frame only; nothing is anchored on the Blizzard frame.
function Kit.Host(parent, opts)
    opts = opts or {}
    local host = CreateFrame("Frame", nil, parent)
    local relative, pad = opts.relative or parent, opts.pad or 0
    host:EnableMouse(false)
    host:SetPoint("TOPLEFT", relative, "TOPLEFT", -pad, pad)
    host:SetPoint("BOTTOMRIGHT", relative, "BOTTOMRIGHT", pad, -pad)
    host:SetFrameLevel(max(parent:GetFrameLevel() + (opts.level or -1), 0))
    local panel = D.panel(host, { surface = opts.surface or "panel", alpha = opts.alpha, shadow = opts.shadow == true, edge = opts.edge,
        border = opts.border })
    hosts[host] = parent
    host:SetScale(Kit.Scale(parent))
    if opts.family then
        familyHosts[host] = { panel = panel, alpha = opts.familyAlpha, quiet = opts.quiet, surface = opts.quiet and (opts.surface or "panel") or nil }
        Kit.Family(host, familyHosts[host])
    end
    return host, panel
end

-- An own frame on `parent` that keeps the pixel size of the root (as Kit.Host and Kit.Overlay; Kit.Rescale follows it).
function Kit.Follow(frame, parent)
    hosts[frame] = parent
    frame:SetScale(Kit.Scale(parent))
end

-- Scale of every own frame again (the root scale changed, or an Edit Mode scale).
function Kit.Rescale()
    for host, parent in pairs(hosts) do
        host:SetScale(Kit.Scale(parent))
    end
end

-- A one-pixel line (or `n` pixels) of the line colour on a Blizzard frame, kept at the right width by the design
-- system's restyle on theme and scale changes. `place(texture, px)` anchors it and sets its other dimension.
function Kit.Line(frame, layer, n, place, colorKey)
    local line = frame:CreateTexture(nil, layer or "ARTWORK")
    local function restyle(texture)
        local r, g, b = D.color(colorKey or "line")
        texture:SetColorTexture(r, g, b, 1)
        place(texture, Kit.Px(frame, n or 1))
    end
    D.register(line, restyle)
    restyle(line)
    return line
end
