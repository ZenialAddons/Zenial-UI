local ADDON, ns = ...

local C, E, L = ns.C, ns.E, ns.L
local GF = ns.GroupFrames

local pcall, type = pcall, type

-- The secure group headers. A SecureGroupHeaderTemplate frame assigns units to its buttons itself, also in combat
-- (SecureGroupHeaders.lua): it creates a button from `template` when it needs one, runs the header's
-- `initialConfigFunction` snippet on it (CallRestrictedClosure, managed environment of the header, `self` = the
-- button's handle), sets the `unit` attribute, places and shows or hides the buttons. Everything protected the addon
-- does (creating the headers, their attributes, sizes, anchors, drivers) happens out of combat; the snippet gives the
-- new button its size and click attributes and reaches the insecure styling through CallMethod.

GF.headers, GF.holders, GF.specs = {}, {}, { party = {}, raid = {} }

local NAME = { party = "ZenialUIPartyHeader", raid = "ZenialUIRaidHeader" }
local METHOD = "ZenialChild"
local DRIVER = "visibility"

-- Runs for every new button. Restricted code: no `function`, no table constructor. The size and the click attributes
-- are protected, so they are set here, in the secure environment, where they also work in combat; the styling is
-- insecure and goes through the header's method (CallMethod runs it with forceinsecure).
local SNIPPET = [[
local header = self:GetParent()
self:SetWidth(header:GetAttribute("zuiWidth") or 100)
self:SetHeight(header:GetAttribute("zuiHeight") or 40)
self:SetAttribute("*type1", "target")
self:SetAttribute("*type2", "togglemenu")
header:CallMethod("ZenialChild", self:GetName())
]]
GF.SNIPPET = SNIPPET

-- The attributes the addon owns, in the order they are written. A nil value clears the attribute.
local KEYS = { "template", "templateType", "initialConfigFunction", "showParty", "showRaid", "showPlayer", "showSolo",
    "sortMethod", "groupBy", "groupingOrder", "point", "xOffset", "yOffset", "columnAnchorPoint", "columnSpacing",
    "unitsPerColumn", "maxColumns", "zuiWidth", "zuiHeight" }

local values = { party = {}, raid = {} }

local function report(err)
    GF.report(err)
end

-- Settings -> attribute values of one header (a reused table).
local function attributes(kind)
    local db = GF.module.db
    local gs, party = db[kind], db.party
    local spec = GF.Spec(kind, gs, kind == "raid" and GF.bracket or "small", GF.specs[kind])
    local v = values[kind]
    v.template, v.templateType, v.initialConfigFunction = "SecureUnitButtonTemplate", "Button", SNIPPET
    if kind == "raid" then
        v.showRaid, v.showParty = true, party.useRaidStyle == true
        v.showPlayer = party.showPlayer == true
        v.showSolo = party.useRaidStyle == true and party.showSolo == true
        v.groupBy, v.groupingOrder, v.sortMethod = GF.SortAttributes(gs.sort)
    else
        v.showRaid, v.showParty = false, true
        v.showPlayer, v.showSolo = gs.showPlayer == true, gs.showSolo == true
        v.groupBy, v.groupingOrder, v.sortMethod = nil, nil, "INDEX"
    end
    v.point, v.xOffset, v.yOffset = spec.point, spec.xOffset, spec.yOffset
    v.columnAnchorPoint, v.columnSpacing = spec.columnAnchorPoint, spec.columnSpacing
    v.unitsPerColumn, v.maxColumns = spec.unitsPerColumn, spec.maxColumns
    v.zuiWidth, v.zuiHeight = spec.w, spec.h
    return v, spec
end

-- Writes the attributes that differ. `_ignore` keeps the header from rebuilding after every single write
-- (SecureGroupHeader_OnAttributeChanged); one counter change then asks for exactly one update.
local function writeAttributes(header, v)
    local changed = false
    header:SetAttribute("_ignore", "attributeChanges")
    for i = 1, #KEYS do
        local key = KEYS[i]
        if header:GetAttribute(key) ~= v[key] then
            header:SetAttribute(key, v[key])
            changed = true
        end
    end
    header:SetAttribute("_ignore", nil)
    if changed then
        header.zuiRev = (header.zuiRev or 0) + 1
        header:SetAttribute("zuiRev", header.zuiRev)
    end
end

-- The holder: a layout item whose size is every frame of the bracket (the editor draws it), not resizable.
function GF.RegisterHolder(kind)
    local spec = GF.specs[kind]
    local gs = GF.module.db[kind]
    GF.Spec(kind, gs, kind == "raid" and GF.bracket or "small", spec)
    local place = GF.place[kind]
    local size = { spec.holderW, spec.holderH }
    GF.holders[kind] = ns.Layout.Register(kind, {
        title = kind == "party" and L("Gruppenframes", "Party frames") or L("Raidframes", "Raid frames"),
        group = "units",
        size = size, minSize = { size[1], size[2] }, maxSize = { size[1], size[2] },
        default = { point = place.point, anchor = place.anchor, x = place.x, y = place.y },
        resizable = false, protected = true,
    })
    return GF.holders[kind]
end

-- A button the client created that the addon has not styled yet (the fallback when the name does not resolve).
local function findNewChild(header)
    for i = 1, 40 do
        local child = header[i]
        if child == nil then
            break
        end
        if not child.zuiIsGroup then
            return child
        end
    end
end

local function adopt(header, child)
    if child == nil or child.zuiIsGroup then
        return
    end
    local ok, err = pcall(GF.AdoptChild, child, header.zuiKind)
    if not ok then
        C.LogFailure("groupframes.child", err)
        report(err)
        return
    end
    local list = GF.children[header.zuiKind]
    list[#list + 1] = child
end

-- Out of combat only.
function GF.CreateHeader(kind)
    assert(not C.inCombat(), "GF.CreateHeader: headers are created out of combat")
    local holder = GF.holders[kind] or GF.RegisterHolder(kind)
    local header = CreateFrame("Frame", NAME[kind], holder, "SecureGroupHeaderTemplate")
    header.zuiKind = kind
    header[METHOD] = function(self, childName)
        local child = type(childName) == "string" and _G[childName] or nil
        adopt(self, child or findNewChild(self))
    end
    local v, spec = attributes(kind)
    writeAttributes(header, v)
    header:ClearAllPoints()
    header:SetPoint(spec.corner, holder, spec.corner, 0, 0)
    header.zuiCorner = spec.corner
    GF.headers[kind] = header
    GF.ApplyDriver(kind)
    return header
end

-- The visibility driver (out of combat): which header shows for the current group is decided by the client.
function GF.ApplyDriver(kind)
    local header = GF.headers[kind]
    -- a header the preview put away stays away until the preview ends (its driver would show it at once)
    if not header or header.zuiSuspended then
        return
    end
    local gs = GF.module.db[kind]
    local text = gs.enabled and GF.Driver(kind, GF.module.db.party) or "hide"
    if header.zuiDriver ~= text then
        header.zuiDriver = text
        RegisterStateDriver(header, DRIVER, text)
    end
end

-- Sizes of the buttons that exist, and the frames' own restyle. Out of combat.
local function resizeChildren(kind, spec)
    local list = GF.children[kind]
    for i = 1, #list do
        local child = list[i]
        if child.zuiW ~= spec.w or child.zuiH ~= spec.h then
            child:SetSize(spec.w, spec.h)
            GF.SetFrameSize(child, spec.w, spec.h)
        end
        GF.Restyle(child)
    end
end

-- Applies the settings of one header: attributes, anchor, button size, driver and the room of the holder. Out of
-- combat only (callers use E.AfterCombat).
function GF.ConfigureHeader(kind)
    local header = GF.headers[kind]
    if not header then
        return
    end
    local v, spec = attributes(kind)
    GF.RegisterHolder(kind)
    resizeChildren(kind, spec)
    writeAttributes(header, v)
    if header.zuiCorner ~= spec.corner then
        header.zuiCorner = spec.corner
        header:ClearAllPoints()
        header:SetPoint(spec.corner, GF.holders[kind], spec.corner, 0, 0)
    end
    GF.ApplyDriver(kind)
end

-- Restyles the buttons of one header without touching a protected property: safe in combat.
function GF.RestyleKind(kind)
    local list = GF.children[kind]
    for i = 1, #list do
        GF.Restyle(list[i])
    end
end
