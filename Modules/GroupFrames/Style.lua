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
local Family = {}
GF.Family = Family

local STAGE = "zui_gf_stage_"
Family.MIN_HEALTH = 4 -- px the health bar keeps at least
Family.MIN_HEAD = 8 -- px a head row needs at least (less: it is gone)
local px = ns.Pixel.px

-- The view of the active design for this frame, or nil. The preview of the settings page reads the chosen but not yet
-- applied design.
function Family.View(frame)
    local VD = ns.VisualDesigns
    if not VD or frame.zuiOwner ~= "groupframes" then
        return nil
    end
    local key = frame.zuiKey
    local stage = type(key) == "string" and key:sub(1, #STAGE) == STAGE
    return VD.ViewFor({ preview = stage })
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
        local bracket = GF.bracket or "small"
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
local function paintLine(frame)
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
    return m == "name" or m == "name-deficit" or m == "name-percent"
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
    local headAllowed = mode ~= "simple" and not (frame.zuiKind == "raid" and (GF.bracket or "small") ~= "small")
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

-- Draws (or takes back) the family of one frame. No tint, no fill of the surfaces. `view` is optional: a state change reuses the
-- one of the last layout.
function Family.Layout(frame, view)
    local geo = frame.zuiGeo
    local deco = frame.zuiGroupFamily
    view = view or (geo and Family.View(frame)) or nil
    frame.zuiFamView = view
    local VD = ns.VisualDesigns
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
        local was = frame.zuiFamPlated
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

-- A plain, non-secure frame for the preview.
function GF.AdoptPreview(frame, kind, key)
    local gs = GF.settings(kind)
    frame.zuiKind, frame.zuiGS = kind, gs
    frame.zuiW, frame.zuiH = GF.CurrentSize(kind)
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
