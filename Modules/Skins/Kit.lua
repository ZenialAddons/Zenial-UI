local ADDON, ns = ...

local D, Pixel = ns.D, ns.Pixel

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

-- Visual design family (Design/VisualDesigns.lua) on an own frame: the family edge goes on the ZenialUI panel of the frame (the panel
-- draws it in place of its plain line, Panel:SetFamilyEdge) and ornament sprites on a deco frame. No head band, no fill: a
-- surface stays what the style says. One central place for the surfaces that hang on a frame of ours (tooltips, chat windows,
-- data bars, hosts of Blizzard windows). legacy, raid and an unknown id give no view: nothing is drawn and the panel edge is
-- given back. The modern family keeps the existing edge. Nothing here writes a setting. The deco frame has no click area; on
-- a host it lies at the level of the host, so below the content of the Blizzard window (close button, title, scroll).
--   opts.compact   the compact border role (thin edge, no ornaments)
--   opts.panel     the panel that takes the edge (default owner.zuiPanel); opts.edgeOnly: no ornament frame at all
--   opts.rgb       { r, g, b }: colour of the edge chosen elsewhere (item quality) wins over the colour of the family
--   opts.preview   the choice of the settings that is not applied yet
--   opts.width     width of the owner in units (scale marks only)
--   opts.alpha     transparency of the surface the frame carries: 0 draws nothing (the edge follows the surface)
-- Returns true when the family was drawn.
function Kit.FamilyView(preview)
    return ns.VisualDesigns and ns.VisualDesigns.ViewFor({ preview = preview == true }) or nil
end

local function familyOff(owner, panel)
    if owner.zuiDeco then
        owner.zuiDeco:Hide()
    end
    if panel then
        panel:SetFamilyEdge(nil)
    end
    return false
end

function Kit.Family(owner, opts)
    opts = opts or {}
    local panel = opts.panel or owner.zuiPanel
    if opts.alpha ~= nil and opts.alpha <= 0 then
        return familyOff(owner, panel)
    end
    local view = Kit.FamilyView(opts.preview)
    local VD = ns.VisualDesigns
    local spec = view and VD.Style(view, opts.compact and "borderCompact" or "border", opts.compact and "compact" or "normal")
    if not spec or spec.native then
        return familyOff(owner, panel)
    end
    if panel then
        panel:SetFamilyEdge(spec.material)
    end
    if opts.edgeOnly then
        return true
    end
    if opts.rgb and spec.edge then
        spec.edge = { opts.rgb[1], opts.rgb[2], opts.rgb[3], spec.edge[4] }
    end
    local deco = D.FamilyDeco(owner, hosts[owner] and { level = 0 } or nil)
    deco:Begin()
    deco:Frame(spec, { width = opts.width, free = true })
    return true
end

-- A host takes a new transparency of its surface: the family edge follows it (nothing at 0).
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
-- The anchors are on the own frame only; nothing is anchored on the Blizzard frame.
function Kit.Host(parent, opts)
    opts = opts or {}
    local host = CreateFrame("Frame", nil, parent)
    local relative, pad = opts.relative or parent, opts.pad or 0
    host:EnableMouse(false)
    host:SetPoint("TOPLEFT", relative, "TOPLEFT", -pad, pad)
    host:SetPoint("BOTTOMRIGHT", relative, "BOTTOMRIGHT", pad, -pad)
    host:SetFrameLevel(max(parent:GetFrameLevel() + (opts.level or -1), 0))
    local panel = D.panel(host, { surface = opts.surface or "panel", alpha = opts.alpha, shadow = false, edge = opts.edge })
    hosts[host] = parent
    host:SetScale(Kit.Scale(parent))
    if opts.family then
        familyHosts[host] = { panel = panel, alpha = opts.familyAlpha }
        Kit.Family(host, familyHosts[host])
    end
    return host, panel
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
