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

-- The family of the active design (Design/VisualDesigns.lua) on group and raid frames. Like the unit frame families
-- (Modules/UnitFrames/Family.lua) it is a drawing layer: one child frame of the button without a click area, drawn
-- from strips inside the frame, restyled together with the other elements (the groupbody element calls Layout), so it
-- touches child regions only and runs in combat through the usual restyle. Nothing here writes a setting, and
-- headers, attributes, grouping, clicks, range and dispel display stay as they are. Legacy and the raid
-- compatibility design give no view: the frame is drawn as before.
--   party        a normal frame (edge, ornaments); below the compact height the slim edge
--   raid         up to 10: as the party; up to 25: the slim edge; more: only the edge (no ornaments, notches or shadow)
-- The target (target highlight) and a threat outline put the state edge of the family (accent / warning colour) on the
-- edge; the outlines of the module itself stay.
local Family = {}
GF.Family = Family

local STAGE = "zui_gf_stage_"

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

-- Body tint of the family on the panel of the frame, taken back with it.
local function tint(frame, body)
    local panel = frame.zuiPanel
    local old = frame.zuiGFTint
    if old and old ~= panel then
        old:SetColor(nil)
        old:SetBackgroundAlpha(nil)
        frame.zuiGFTint, frame.zuiGFTintKey = nil, nil
    end
    if not panel then
        return
    end
    local fill, scale = body and body.fill, body and body.fillScale
    if not fill and not scale then
        if frame.zuiGFTint == panel then
            panel:SetColor(nil)
            panel:SetBackgroundAlpha(nil)
            frame.zuiGFTint, frame.zuiGFTintKey = nil, nil
        end
        return
    end
    local key = (fill and (fill[1] + fill[2] * 3 + fill[3] * 7) or 0) .. ":" .. (scale and body.bgAlpha * scale or 0)
    if frame.zuiGFTint == panel and frame.zuiGFTintKey == key then
        return
    end
    frame.zuiGFTint, frame.zuiGFTintKey = panel, key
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

-- Draws (or takes back) the decoration of one frame. `view` is optional: a state change reuses the one of the last layout.
function Family.Layout(frame, view)
    local geo = frame.zuiGeo
    local deco = frame.zuiGroupFamily
    view = view or (geo and Family.View(frame)) or nil
    frame.zuiFamView = view
    if not view then
        if deco then
            deco:Hide()
        end
        tint(frame, nil)
        return
    end
    local VD = ns.VisualDesigns
    deco = D.FamilyDeco(frame)
    frame.zuiGroupFamily = deco
    deco:Begin()
    local mode = Family.Mode(frame, view)
    local state = frame.zuiFamWarn and "warn" or (frame.zuiFamTarget and "target") or (mode == "normal" and "normal" or "compact")
    tint(frame, VD.Style(view, "body", mode == "normal" and "normal" or "compact"))
    if geo.round then
        return
    end
    local border = VD.Style(view, mode == "normal" and "border" or "borderCompact", state)
    if not border then
        return
    end
    if mode == "simple" then
        border.notch, border.cut, border.rivets, border.stars = nil, nil, nil, nil
    end
    -- the offset shadow of a family reaches beyond the frame: only where the gap to the neighbour holds it
    local shadow = border.shadow
    if shadow then
        local gs = frame.zuiGS
        local gap = gs and gs.spacing
        if frame.zuiKind ~= "party" or type(gap) ~= "number" or gap < math.max(shadow.dx, shadow.dy) then
            border.shadow = nil
        end
    end
    deco:Frame(border, { mirror = geo.mirror == true, width = frame.zuiW })
    if mode == "normal" then
        deco:Shine(border, geo.barLeft, geo.barRight, geo.top)
        deco:Segments(frame.zuiHealth, border.segments, border, geo.barWidth)
    end
end

-- `which`: "target" | "warn". Only the family edge changes with it; a frame without a view just remembers it.
function Family.State(frame, which, on)
    on = on == true
    local key = which == "warn" and "zuiFamWarn" or "zuiFamTarget"
    if (frame[key] == true) == on then
        return
    end
    frame[key] = on or nil
    if frame.zuiFamView then
        Family.Layout(frame, frame.zuiFamView)
    end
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
