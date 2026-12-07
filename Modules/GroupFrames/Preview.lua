local ADDON, ns = ...

local C = ns.C
local GF = ns.GroupFrames

local pairs, ipairs, type = pairs, ipairs, type

-- Preview of simulated groups for the editor and the settings pages (ARCHITECTURE "Editor and preview"). The real
-- headers are hidden (their visibility driver is taken away, otherwise the client shows them again within 0.2 s)
-- and a second set of plain, non-secure frames shows the fake units of ns.Preview, arranged by the same geometry
-- (Geometry.lua) and styled by the same function (Style.lua) as the real buttons. Everything here runs out of combat;
-- the way back also runs synchronously in the PLAYER_REGEN_DISABLED handler, where protected calls still work.

local EDITOR_RAID = 25 -- the raid the editor shows when no preview is running
local DRIVER = "visibility"

-- what the preview shows on some frames, so the small icons can be seen (raid previews only)
local EXTRA = { [6] = "ready", [7] = "notready", [8] = "waiting", [9] = "resurrect", [10] = "summon" }

GF.previewGroup = nil
GF.previewActive = false
GF.editorOpen = false

local pspec = { party = {}, raid = {} }

-- The group size the frames are arranged for: the preview's while one runs, the real one otherwise.
function GF.CurrentGroupSize()
    if GF.previewGroup then
        return GF.previewGroup
    end
    return GetNumGroupMembers and GetNumGroupMembers() or 0
end

-- Recomputes the bracket; true when it changed.
function GF.UpdateBracket()
    local bracket = GF.Bracket(GF.CurrentGroupSize())
    if bracket ~= GF.bracket then
        GF.bracket = bracket
        return true
    end
    return false
end

-- Which kinds show which fake units: returns the unit keys for "party" and for "raid" (nil: none) and the group
-- size the arrangement follows. A party with the raid style takes the arrangement of the raid.
local function wanted()
    local db = GF.module.db
    local P = ns.Preview
    local active = P and P.active
    local group = active and active.group or 0
    local members, raid, size
    if group == 5 then
        members, size = P.Units("party"), 5
    elseif group > 0 then
        raid, size = P.Units("raid"), group
    elseif GF.editorOpen and P then
        members, raid, size = { "party1", "party2", "party3", "party4" }, {}, EDITOR_RAID
        for i = 1, EDITOR_RAID do
            raid[i] = "raid" .. i
        end
    else
        return nil, nil, nil
    end
    local party
    if members then
        party = {}
        if db.party.showPlayer then
            party[1] = "player"
        end
        for i = 1, #members do
            party[#party + 1] = members[i]
        end
        if db.party.useRaidStyle then
            raid, party = party, nil
        end
    end
    return party, raid, size
end

local function ensureFrame(kind, i)
    local list = GF.previews[kind]
    local frame = list[i]
    if not frame then
        frame = CreateFrame("Button", nil, GF.holders[kind])
        frame:Hide()
        GF.AdoptPreview(frame, kind, "zui_gf_prev_" .. kind .. i)
        list[i] = frame
    end
    return frame
end

function GF.EndPreviewFrame(frame)
    GF.MemberTarget.HidePreview(frame)
    GF.MemberCast.HidePreview(frame)
    GF.Actions.HidePreview(frame)
    if frame.zuiPreview then
        GF.EndAuraPreview(frame)
        frame.zuiPreview = nil
    end
    frame.zuiBracket = nil
    frame:Hide()
end

local function suspend(header)
    if not header.zuiSuspended then
        header.zuiSuspended = true
        header.zuiDriver = nil
        C.guard("gf.driver", _G.UnregisterStateDriver, header, DRIVER)
        header:Hide()
    end
end

local function suspendHeaders()
    GF.EachHeader(nil, suspend)
end

local function resumeHeaders()
    for _, kind in ipairs(GF.KINDS) do
        local any = false
        GF.EachHeader(kind, function(header)
            if header.zuiSuspended then
                header.zuiSuspended = nil
                any = true
            end
        end)
        if any then
            GF.ApplyDriver(kind)
        end
    end
end

-- The fake raid group of a preview unit: five per group by the index of the raid unit (a party shown with the raid
-- frames is group 1).
local function groupOf(key)
    local n = tonumber(string.match(key, "^raid(%d+)$"))
    if not n then
        return 1
    end
    local g = math.ceil(n / 5)
    return g > GF.MAX_GROUPS and GF.MAX_GROUPS or g
end
GF.PreviewGroupOf = groupOf

local groups, rows, slots = {}, {}, {}

-- Offsets of every preview frame of the raid arranged by groups: one column per group (GF.GroupSlots), the members
-- of a group one below the other.
local function groupedOffsets(spec, keys, hide)
    local populated = {}
    for g = 1, GF.MAX_GROUPS do
        populated[g], rows[g] = false, 0
    end
    for i = 1, #keys do
        groups[i] = groupOf(keys[i])
        populated[groups[i]] = true
    end
    GF.GroupSlots(populated, hide, slots)
end

local function show(kind, keys)
    local gs = GF.module.db[kind]
    local spec = GF.Spec(kind, gs, GF.bracket, pspec[kind])
    local holder = GF.holders[kind]
    local frames = GF.previews[kind]
    local grouped = kind == "raid" and spec.mode == "groups"
    if grouped then
        groupedOffsets(spec, keys, gs.hideEmptyGroups ~= false)
    end
    for i = 1, #keys do
        local frame = ensureFrame(kind, i)
        local x, y
        if grouped then
            local g = groups[i]
            x, y = GF.SlotOffset(spec, slots[g], rows[g])
            rows[g] = rows[g] + 1
        else
            x, y = GF.Offset(spec, i)
        end
        frame:ClearAllPoints()
        frame:SetPoint(spec.corner, holder, spec.corner, x, y)
        frame:SetSize(spec.w, spec.h)
        GF.SetFrameSize(frame, spec.w, spec.h)
        frame.zuiPrevTarget, frame.zuiPrevLeader = i == 2, i == 1
        frame.zuiPrevExtra = kind == "raid" and EXTRA[i] or nil
        GF.Restyle(frame)
        ns.UF.SetPreview(frame, ns.Preview.Unit(keys[i]))
        if kind == "party" then
            GF.MemberTarget.ShowPreview(frame, spec)
            GF.MemberCast.ShowPreview(frame, spec)
        end
        GF.Actions.ShowPreview(frame, spec)
    end
    for i = #keys + 1, #frames do
        GF.EndPreviewFrame(frames[i])
    end
end

-- Brings the preview frames and the real headers in line with ns.Preview (and the editor). Out of combat.
function GF.SyncPreview()
    if not GF.module or not GF.module.db then
        return
    end
    local party, raid, size = wanted()
    party = party and GF.holders.party and GF.db_enabled("party") and party or nil
    raid = raid and GF.holders.raid and GF.db_enabled("raid") and raid or nil
    if not party and not raid then
        GF.StopPreview()
        return
    end
    GF.previewActive = true
    suspendHeaders()
    GF.previewGroup = size
    GF.UpdateBracket()
    for _, kind in ipairs(GF.KINDS) do
        if GF.holders[kind] then
            GF.RegisterHolder(kind)
        end
    end
    local lists = { party = party, raid = raid }
    for _, kind in ipairs(GF.KINDS) do
        if lists[kind] then
            show(kind, lists[kind])
        else
            for i = 1, #GF.previews[kind] do
                GF.EndPreviewFrame(GF.previews[kind][i])
            end
        end
    end
end

-- The preview ends (or combat starts): the real headers come back and the holders get their real size.
function GF.StopPreview()
    local was = GF.previewActive
    GF.previewActive, GF.previewGroup = false, nil
    ns.Visibility.RefreshAll() -- the holders follow the choice again
    for _, kind in ipairs(GF.KINDS) do
        local frames = GF.previews[kind]
        for i = 1, #frames do
            GF.EndPreviewFrame(frames[i])
        end
    end
    if not was then
        return
    end
    GF.UpdateBracket()
    resumeHeaders()
    for _, kind in ipairs(GF.KINDS) do
        if GF.HasHeader(kind) then
            GF.ConfigureHeader(kind)
        end
    end
end

function GF.db_enabled(kind)
    local gs = GF.module.db[kind]
    return gs ~= nil and gs.enabled == true
end

-- Pages: the action of the "Preview" button.
local RAID_STEPS = { 10, 25, 40 }

function GF.StartPartyPreview()
    if C.inCombat() or not ns.Preview then
        return false
    end
    if ns.Preview.active then
        return ns.Preview.Set("group", 5)
    end
    return ns.Preview.Start({ group = 5 })
end

-- Raid pages: every press goes on to the next size, 10 -> 25 -> 40.
function GF.StartRaidPreview()
    if C.inCombat() or not ns.Preview then
        return false
    end
    local active = ns.Preview.active
    local current = active and active.group or 0
    local nextSize = RAID_STEPS[1]
    for i = 1, #RAID_STEPS do
        if RAID_STEPS[i] == current then
            nextSize = RAID_STEPS[i % #RAID_STEPS + 1]
        end
    end
    if active then
        return ns.Preview.Set("group", nextSize)
    end
    return ns.Preview.Start({ group = nextSize })
end

function GF.EndPreview()
    if ns.Preview and ns.Preview.active then
        ns.Preview.Stop()
    end
end

