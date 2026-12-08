local ADDON, ns = ...

local L, Schema, UF = ns.L, ns.Schema, ns.UF
local GF = ns.GroupFrames

-- The preview strip of the group and raid pages: a party of five or the first two raid groups as plain frames of their own
-- (GF.AdoptPreview, UF.SetPreview), arranged by the same geometry as the real frames (Geometry.lua), in the size and
-- direction of the settings. The real headers and the preview of the layout editor are not touched. No game data.

local MARGIN = 6
local RAID_COUNT = 10 -- two groups
local DISPELS = { "Magic", "Curse", "Disease", "Poison" }
local ICONS = "Interface\\Icons\\"
local DISPEL_ICON = { Magic = "Spell_Shadow_ShadowWordPain", Curse = "Spell_Shadow_CurseOfTounges",
    Disease = "Spell_Shadow_CallofBone", Poison = "Spell_Nature_CorrosiveBreath" }
-- health per member in the state "damage"
local DAMAGE = { 0.62, 0.35, 0.8, 0.5, 0.92, 0.28, 0.7, 0.45, 0.85, 0.58 }

local ceil, min, max = math.ceil, math.min, math.max
local find = string.find

local function copy(source)
    local out = {}
    for k, v in pairs(source) do
        out[k] = v
    end
    return out
end

-- The fake member of a unit key in one state: the plain group (full health, nothing to dispel), damage, or dispellable debuffs.
-- `fakes` is a table of the caller that holds the members already made (one per state and key).
function GF.PreviewMember(fakes, key, index, state)
    local cache = fakes[state or "-"]
    if not cache then
        cache = {}
        fakes[state or "-"] = cache
    end
    local fake = cache[key]
    if fake then
        return fake
    end
    fake = copy(ns.Preview.Unit(key))
    fake.health, fake.incomingHeal, fake.dispel, fake.threat = 1, 0, nil, 0
    fake.dead, fake.offline, fake.inRange = false, false, true
    local auras = {}
    for _, a in ipairs(fake.auras or {}) do
        if not a.harmful then
            auras[#auras + 1] = a
        end
    end
    fake.auras = auras
    if state == "damage" then
        fake.health = DAMAGE[(index - 1) % #DAMAGE + 1]
        fake.incomingHeal = index % 3 == 2 and 0.2 or 0
    elseif state == "dispel" and index > 1 then
        local kind = DISPELS[(index - 2) % #DISPELS + 1]
        fake.dispel = kind
        auras[#auras + 1] = { icon = ICONS .. DISPEL_ICON[kind], duration = 18, count = 1, dispel = kind, harmful = true,
            own = false }
    end
    cache[key] = fake
    return fake
end

local function keys(kind, gs)
    local out = {}
    if kind == "party" then
        if gs.showPlayer then
            out[1] = "player"
        end
        for i = 1, 4 do
            out[#out + 1] = "party" .. i
        end
    else
        for i = 1, RAID_COUNT do
            out[i] = "raid" .. i
        end
    end
    return out
end

local function spec(kind)
    return {
        height = 150,
        states = { { "damage", L("Schaden", "Damage") }, { "dispel", L("Bannbar", "Dispellable") } },
        build = function(stage)
            stage.frames, stage.fakes, stage.geometry = {}, {}, {}
        end,
        update = function(stage, state)
            local gs = GF.settings(kind)
            local frames = stage.frames
            if not gs then
                for i = 1, #frames do
                    frames[i]:Hide()
                end
                return
            end
            local list = keys(kind, gs)
            local g = GF.Spec(kind, gs, "small", stage.geometry)
            local grouped = kind == "raid" and g.mode == "groups"
            local right, bottom = string.find(g.corner, "RIGHT") ~= nil, string.find(g.corner, "BOTTOM") ~= nil
            local places, minLeft, maxRight, maxTop, minBottom = {}, nil, nil, nil, nil
            for i = 1, #list do
                local x, y
                if grouped then
                    x, y = GF.SlotOffset(g, ceil(i / 5) - 1, (i - 1) % 5)
                else
                    x, y = GF.Offset(g, i)
                end
                local left = right and x - g.w or x
                local top = bottom and y + g.h or y
                places[i] = { left = left, top = top }
                minLeft = minLeft and min(minLeft, left) or left
                maxRight = maxRight and max(maxRight, left + g.w) or left + g.w
                maxTop = maxTop and max(maxTop, top) or top
                minBottom = minBottom and min(minBottom, top - g.h) or top - g.h
                -- the action row beside the member belongs to the picture (it lies outside of the member)
                local s = g.strip
                if s and s.total > 0 then
                    local ax = left + (find(s.relPoint, "RIGHT", 1, true) and g.w or 0)
                    local ay = top - (find(s.relPoint, "BOTTOM", 1, true) and g.h or 0)
                    local sLeft = ax + (find(s.point, "LEFT", 1, true) and s.x or s.x - s.w)
                    local sBottom = ay + s.y - (find(s.point, "TOP", 1, true) and s.h or 0)
                    minLeft, maxRight = min(minLeft, sLeft), max(maxRight, sLeft + s.w)
                    maxTop, minBottom = max(maxTop, sBottom + s.h), min(minBottom, sBottom)
                end
            end
            local canvas = stage:Fit(maxRight - minLeft + 2 * MARGIN, maxTop - minBottom + 2 * MARGIN)
            for i = 1, #list do
                local frame = frames[i]
                if not frame then
                    frame = CreateFrame("Button", nil, canvas)
                    frame:Hide()
                    GF.AdoptPreview(frame, kind, "zui_gf_stage_" .. kind .. i)
                    frames[i] = frame
                end
                frame:SetSize(g.w, g.h)
                GF.SetFrameSize(frame, g.w, g.h)
                frame:ClearAllPoints()
                frame:SetPoint("TOPLEFT", canvas, "TOPLEFT", MARGIN + places[i].left - minLeft,
                    -(MARGIN + maxTop - places[i].top))
                frame.zuiPrevTarget, frame.zuiPrevLeader = i == 2, i == 1
                GF.Restyle(frame)
                UF.SetPreview(frame, GF.PreviewMember(stage.fakes, list[i], i, state))
                GF.Actions.ShowPreview(frame, g)
            end
            for i = #list + 1, #frames do
                GF.EndPreviewFrame(frames[i])
            end
        end,
        release = function(stage)
            for i = 1, #stage.frames do
                GF.EndPreviewFrame(stage.frames[i])
            end
        end,
    }
end

for _, kind in ipairs({ "party", "raid" }) do
    if Schema.GetPage("groupframes." .. kind) then
        Schema.Preview("groupframes." .. kind, spec(kind))
    end
end
