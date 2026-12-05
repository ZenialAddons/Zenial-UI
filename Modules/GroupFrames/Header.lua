local ADDON, ns = ...

local C, L = ns.C, ns.L
local GF = ns.GroupFrames

local pcall, type = pcall, type

-- The secure group headers. A SecureGroupHeaderTemplate frame assigns units to its buttons itself, also in combat
-- (SecureGroupHeaders.lua): it creates a button from `template` when it needs one, runs the header's
-- `initialConfigFunction` snippet on it (CallRestrictedClosure, managed environment of the header, `self` = the
-- button's handle), sets the `unit` attribute, places and shows or hides the buttons. Everything protected the addon
-- does (creating the headers, their attributes, sizes, anchors, drivers) happens out of combat; the snippet gives the
-- new button its size and click attributes and reaches the insecure styling through CallMethod.

-- The raid has two arrangements (Geometry.lua, GF.RaidMode): "flow" is one header in blocks of five
-- (GF.headers.raid, `ZenialUIRaidHeader`); "groups" is eight headers with a `groupFilter` each
-- (GF.groupHeaders[1..8], `ZenialUIRaidHeader<n>`). Only the headers of the current mode are created, and only when
-- it is first needed; the others of the other mode are hidden by their driver.
GF.headers, GF.holders, GF.specs = {}, {}, { party = {}, raid = {} }
GF.groupHeaders = {}

local NAME = { party = "ZenialUIPartyHeader", raid = "ZenialUIRaidHeader" }
local METHOD = "ZenialChild"
local DRIVER = "visibility"

-- Runs for every new button. Restricted code: no `function`, no table constructor. The size and the click attributes
-- are protected, so they are set here, in the secure environment, where they also work in combat; the styling is
-- insecure and goes through the header's method (CallMethod runs it with forceinsecure). The click bindings are
-- the numbered attributes zuiClickCount, zuiClickName<i>, zuiClickValue<i> of the header (Clicks.lua): the snippet
-- copies them onto the new button, after the two defaults, so a binding wins over a default.
local SNIPPET = [[
local header = self:GetParent()
self:SetWidth(header:GetAttribute("zuiWidth") or 100)
self:SetHeight(header:GetAttribute("zuiHeight") or 40)
self:SetAttribute("*type1", "target")
self:SetAttribute("*type2", "togglemenu")
local count = header:GetAttribute("zuiClickCount") or 0
for i = 1, count do
    local name = header:GetAttribute("zuiClickName" .. i)
    if name then
        self:SetAttribute(name, header:GetAttribute("zuiClickValue" .. i))
    end
end
header:CallMethod("ZenialChild", self:GetName())
]]
GF.SNIPPET = SNIPPET

-- The attributes the addon owns, in the order they are written. A nil value clears the attribute.
local KEYS = { "template", "templateType", "initialConfigFunction", "showParty", "showRaid", "showPlayer", "showSolo",
    "groupFilter", "sortMethod", "groupBy", "groupingOrder", "point", "xOffset", "yOffset", "columnAnchorPoint", "columnSpacing",
    "unitsPerColumn", "maxColumns", "zuiWidth", "zuiHeight" }

local values = { party = {}, raid = {} }

local function report(err)
    GF.report(err)
end

-- Settings -> attribute values of one header (a reused table). `group` is the raid group of a group header.
local function attributes(kind, group)
    local db = GF.module.db
    local gs, party = db[kind], db.party
    local spec = GF.Spec(kind, gs, kind == "raid" and GF.bracket or "small", GF.specs[kind])
    local v = values[kind]
    v.template, v.templateType, v.initialConfigFunction = "SecureUnitButtonTemplate", "Button", SNIPPET
    if kind == "raid" then
        v.showRaid, v.showParty = true, party.useRaidStyle == true
        v.showPlayer = party.showPlayer == true
        v.showSolo = party.useRaidStyle == true and party.showSolo == true
        if group then
            -- one raid group: filtered by number (non-strict filtering matches the subgroup alone), in raid order
            v.groupFilter = tostring(group)
            v.groupBy, v.groupingOrder, v.sortMethod = nil, nil, "INDEX"
        else
            v.groupFilter = nil
            v.groupBy, v.groupingOrder, v.sortMethod = GF.SortAttributes(gs.sort)
        end
    else
        v.groupFilter = nil
        v.showRaid, v.showParty = false, true
        v.showPlayer, v.showSolo = gs.showPlayer == true, gs.showSolo == true
        v.groupBy, v.groupingOrder, v.sortMethod = nil, nil, "INDEX"
    end
    v.point, v.xOffset, v.yOffset = spec.point, spec.xOffset, spec.yOffset
    v.columnAnchorPoint, v.columnSpacing = spec.columnAnchorPoint, spec.columnSpacing
    v.unitsPerColumn, v.maxColumns = spec.unitsPerColumn, spec.maxColumns
    if group then
        -- a raid group never has more than five members: one stack, no columns
        v.columnAnchorPoint, v.unitsPerColumn, v.maxColumns = nil, nil, nil
    end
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
        title = kind == "party" and L("Gruppenframes", "Group frames") or L("Raidframes", "Raid frames"),
        group = "units",
        size = size, minSize = { size[1], size[2] }, maxSize = { size[1], size[2] },
        default = { point = place.point, anchor = place.anchor, x = place.x, y = place.y },
        resizable = false, protected = true,
    })
    -- the layout holder carries the choice (alpha only): the range, dead and offline alpha of the frames stay theirs
    ns.Visibility.Attach("groupframes." .. kind, {
        frame = GF.holders[kind],
        preview = function() return GF.previewActive == true end,
        read = function()
            local own = GF.module.db and GF.module.db[kind]
            return own and own.visibility or "always"
        end,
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
    if header.zuiKind == "party" and GF.MemberTarget then
        GF.MemberTarget.ChildAdded()
        GF.MemberCast.ChildAdded()
    end
    if GF.Actions then
        GF.Actions.ChildAdded()
    end
end

-- Calls fn(header) for every header that exists of `kind` (nil: all): the party header, the flowing raid header and
-- the group headers in group order.
function GF.EachHeader(kind, fn)
    for _, k in ipairs(GF.KINDS) do
        if kind == nil or kind == k then
            if GF.headers[k] then
                fn(GF.headers[k])
            end
            if k == "raid" then
                for g = 1, GF.MAX_GROUPS do
                    if GF.groupHeaders[g] then
                        fn(GF.groupHeaders[g])
                    end
                end
            end
        end
    end
end

function GF.HasHeader(kind)
    if GF.headers[kind] then
        return true
    end
    return kind == "raid" and next(GF.groupHeaders) ~= nil
end

-- Any header of this kind (they all carry the same size attributes); nil when there is none.
function GF.AnyHeader(kind)
    if GF.headers[kind] then
        return GF.headers[kind]
    end
    if kind == "raid" then
        for g = 1, GF.MAX_GROUPS do
            if GF.groupHeaders[g] then
                return GF.groupHeaders[g]
            end
        end
    end
end

-- How many buttons a header can ever need: the party header five with the player and four without, one raid group
-- five, the flowing raid header forty.
local function maxChildren(header)
    if header.zuiKind == "party" then
        local gs = GF.settings("party")
        return gs and gs.showPlayer == true and 5 or 4
    end
    return header.zuiGroup and 5 or 40
end

-- The secure header creates its buttons itself, also in combat, and the addon's styling callback would then run in
-- combat, where RegisterForClicks is blocked. So every button is built out of combat: a negative `startingIndex`
-- makes the header lay out (and therefore create) `maxChildren` buttons even without any member
-- (SecureGroupHeaders.lua: numDisplayed = unitCount - (startingIndex - 1), needButtons = max(1, numDisplayed));
-- one column of `need` buttons (unitsPerColumn, maxColumns 1) caps the count whatever the roster is. The created
-- buttons stay (child<n> attributes) and are reused. Then the attributes go back and the header updates once more. The header has to be
-- visible for an update, so a hidden one is shown for the moment. Out of combat only.
function GF.EnsureChildren(header)
    if C.inCombat() then
        return false
    end
    local need = maxChildren(header)
    if header:GetAttribute("child" .. need) then
        return true
    end
    local wasShown = header:IsShown()
    if not wasShown then
        header:Show()
    end
    local perColumn, columns = header:GetAttribute("unitsPerColumn"), header:GetAttribute("maxColumns")
    header:SetAttribute("_ignore", "attributeChanges")
    header:SetAttribute("unitsPerColumn", need)
    header:SetAttribute("maxColumns", 1)
    header:SetAttribute("startingIndex", 1 - need)
    header:SetAttribute("_ignore", nil)
    header.zuiRev = (header.zuiRev or 0) + 1
    header:SetAttribute("zuiRev", header.zuiRev)
    header:SetAttribute("_ignore", "attributeChanges")
    header:SetAttribute("startingIndex", nil)
    header:SetAttribute("unitsPerColumn", perColumn)
    header:SetAttribute("maxColumns", columns)
    header:SetAttribute("_ignore", nil)
    header.zuiRev = header.zuiRev + 1
    header:SetAttribute("zuiRev", header.zuiRev)
    if not wasShown then
        header:Hide()
    end
    return header:GetAttribute("child" .. need) ~= nil
end

local function prefill(header)
    local ok, err = pcall(GF.EnsureChildren, header)
    if not ok then
        C.LogFailure("groupframes.children", err)
        report(err)
    end
end

-- Anchors a header to the holder: the corner the frames grow away from, moved along the groups by its column.
local function place(header, spec, slot)
    -- without a column the header sits at the first one; the action row may move the frames inwards (spec.insetX/Y)
    local ox, oy = GF.GroupOffset(spec, slot or 0)
    if header.zuiCorner ~= spec.corner or header.zuiOx ~= ox or header.zuiOy ~= oy then
        header.zuiCorner, header.zuiOx, header.zuiOy = spec.corner, ox, oy
        header:ClearAllPoints()
        header:SetPoint(spec.corner, GF.holders[header.zuiKind], spec.corner, ox, oy)
    end
end

-- A new header: kind "party" or "raid"; for the raid `group` makes a header of that raid group. Out of combat only.
local function create(kind, group)
    local holder = GF.holders[kind] or GF.RegisterHolder(kind)
    local name = NAME[kind] .. (group or "")
    local header = CreateFrame("Frame", name, holder, "SecureGroupHeaderTemplate")
    header.zuiKind, header.zuiGroup = kind, group
    header[METHOD] = function(self, childName)
        local child = type(childName) == "string" and _G[childName] or nil
        adopt(self, child or findNewChild(self))
    end
    local v, spec = attributes(kind, group)
    writeAttributes(header, v)
    if GF.WriteHeaderClicks then
        GF.WriteHeaderClicks(header)
    end
    if group then
        GF.groupHeaders[group] = header
        place(header, spec, GF.slots and GF.slots[group] or group - 1)
    else
        GF.headers[kind] = header
        place(header, spec, nil)
    end
    prefill(header)
    return header
end

-- Creates the headers the current arrangement needs and does not have yet. A header that cannot be made does not keep
-- the others from being made; the first error is returned for the caller to report. Out of combat only.
function GF.EnsureHeaders(kind)
    assert(not C.inCombat(), "GF.EnsureHeaders: headers are created out of combat")
    local first
    local function make(group)
        local ok, err = pcall(create, kind, group)
        if not ok then
            first = first or err
        end
    end
    if kind == "raid" and GF.RaidMode(GF.module.db.raid) == "groups" then
        if GF.UpdateSlots then
            GF.UpdateSlots()
        end
        for g = 1, GF.MAX_GROUPS do
            if not GF.groupHeaders[g] then
                make(g)
            end
        end
    elseif not GF.headers[kind] then
        make(nil)
    end
    return first
end

-- Out of combat only. Raises the error when not a single header of the kind exists afterwards.
function GF.CreateHeader(kind)
    assert(not C.inCombat(), "GF.CreateHeader: headers are created out of combat")
    local err = GF.EnsureHeaders(kind)
    if err then
        if not GF.HasHeader(kind) then
            error(err, 0)
        end
        C.LogFailure("groupframes." .. kind, err)
        report(err)
    end
    GF.ApplyDriver(kind)
    if kind == "party" and GF.MemberTarget then
        GF.MemberTarget.Sync()
        GF.MemberCast.Sync()
    end
    return GF.AnyHeader(kind)
end

-- The visibility driver of one header (out of combat): which header shows for the current group is decided by the
-- client; a raid header of the arrangement not in use stays hidden.
local function drive(header)
    -- a header the preview put away stays away until the preview ends (its driver would show it at once)
    if header.zuiSuspended then
        return
    end
    local kind = header.zuiKind
    local gs = GF.module.db[kind]
    local wanted = gs.enabled
    if kind == "raid" and (header.zuiGroup ~= nil) ~= (GF.RaidMode(gs) == "groups") then
        wanted = false
    end
    local text = wanted and GF.Driver(kind, GF.module.db.party) or "hide"
    if header.zuiDriver ~= text then
        header.zuiDriver = text
        RegisterStateDriver(header, DRIVER, text)
    end
end

function GF.ApplyDriver(kind)
    GF.EachHeader(kind, drive)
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

-- Anchors the group headers by the columns of their groups (GF.slots). Out of combat only.
function GF.PlaceGroupHeaders()
    local spec = GF.specs.raid
    for g = 1, GF.MAX_GROUPS do
        local header = GF.groupHeaders[g]
        if header and GF.holders.raid then
            place(header, spec, GF.slots[g])
        end
    end
end

-- Applies the settings of one kind: the headers of the current arrangement (created when missing), their
-- attributes, anchors, button size, drivers and the room of the holder. Out of combat only (callers use
-- E.AfterCombat).
function GF.ConfigureHeader(kind)
    if not GF.HasHeader(kind) then
        return
    end
    local err = GF.EnsureHeaders(kind)
    if err then
        C.LogFailure("groupframes." .. kind, err)
        report(err)
    end
    local _, spec = attributes(kind)
    GF.RegisterHolder(kind)
    resizeChildren(kind, spec)
    if kind == "raid" and GF.UpdateSlots then
        GF.UpdateSlots()
    end
    GF.EachHeader(kind, function(header)
        local v = attributes(kind, header.zuiGroup)
        writeAttributes(header, v)
        if header.zuiGroup then
            place(header, spec, GF.slots[header.zuiGroup])
        else
            place(header, spec, nil)
        end
        prefill(header)
    end)
    GF.ApplyDriver(kind)
    if kind == "party" and GF.MemberTarget then
        GF.MemberTarget.Sync()
        GF.MemberCast.Sync()
    end
end

-- Restyles the buttons of one header without touching a protected property: safe in combat.
function GF.RestyleKind(kind)
    local list = GF.children[kind]
    for i = 1, #list do
        GF.Restyle(list[i])
    end
end
