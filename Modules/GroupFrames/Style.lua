local ADDON, ns = ...

local UF = ns.UF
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
