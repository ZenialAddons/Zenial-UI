local ADDON, ns = ...

local D, L, Schema, UF = ns.D, ns.L, ns.Schema, ns.UF
local GF = ns.GroupFrames

-- The preview strip of the group and raid pages: a party of five or the first two raid groups as plain frames of their own
-- (GF.AdoptPreview, UF.SetPreview), arranged by the same geometry as the real frames (Geometry.lua), in the size and
-- direction of the settings. The real headers and the preview of the layout editor are not touched. No game data.
-- An arrangement that fits the strip readably is drawn whole. One that does not (a column of five is much higher than the
-- strip) shows two pictures side by side, as the action bar pages do (Options/Modules/ActionBars/PagePreview.lua): the whole
-- arrangement, smaller, with the cut-out marked in the accent colour, and that cut-out from member 1 on in full size, named
-- beside it ("Members 1–2 at full size").

local MARGIN = 6
local READABLE = 0.8   -- the whole arrangement is drawn alone down to this scale; below it the cut-out joins it
local SPLIT_GAP = 14   -- between the whole arrangement and the cut-out
local CAPTION_GAP = 10 -- between the cut-out and its caption
local CAPTION_ROOM = 120 -- the room kept for the caption while the cut-out is measured
local MARK = 2         -- the outline of the cut-out on the whole arrangement, in pixels of the strip
local RAID_COUNT = 10 -- two groups
local DISPELS = { "Magic", "Curse", "Disease", "Poison" }
local ICONS = "Interface\\Icons\\"
local DISPEL_ICON = { Magic = "Spell_Shadow_ShadowWordPain", Curse = "Spell_Shadow_CurseOfTounges",
    Disease = "Spell_Shadow_CallofBone", Poison = "Spell_Nature_CorrosiveBreath" }
-- health per member in the state "damage"
local DAMAGE = { 0.62, 0.35, 0.8, 0.5, 0.92, 0.28, 0.7, 0.45, 0.85, 0.58 }

local ceil, floor, min, max = math.ceil, math.floor, math.min, math.max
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

-- The four strips of the outline around the cut-out on the whole arrangement (textures of the canvas, above the members).
local function newMark(canvas)
    local holder = CreateFrame("Frame", nil, canvas)
    holder:SetAllPoints(canvas)
    holder:EnableMouse(false)
    local mark = { holder = holder }
    for k = 1, 4 do
        mark[k] = holder:CreateTexture(nil, "OVERLAY", nil, 5)
        mark[k]:Hide()
    end
    return mark
end

local function showMark(mark, x, y, w, h, t)
    local r, g, b = D.color("accent")
    -- above the members: they are frames on the canvas, so the outline sits on a frame of its own over them
    mark.holder:SetFrameLevel(mark.holder:GetParent():GetFrameLevel() + 20)
    local rects = { { x - t, y - t, w + 2 * t, t }, { x - t, y + h, w + 2 * t, t }, { x - t, y, t, h }, { x + w, y, t, h } }
    for k = 1, 4 do
        local q, tex = rects[k], mark[k]
        tex:ClearAllPoints()
        tex:SetPoint("TOPLEFT", mark.holder, "TOPLEFT", q[1], -q[2])
        tex:SetSize(q[3], q[4])
        tex:SetColorTexture(r, g, b, 1)
        tex:Show()
    end
end

local function hideMark(mark)
    for k = 1, 4 do
        mark[k]:Hide()
    end
end

-- "1–2" / "1–3, 6–8" from the sorted member numbers of the cut-out.
local function ranges(list)
    local parts, a, b = {}, nil, nil
    for _, n in ipairs(list) do
        if a and n == b + 1 then
            b = n
        else
            if a then parts[#parts + 1] = a == b and tostring(a) or (a .. "–" .. b) end
            a, b = n, n
        end
    end
    if a then parts[#parts + 1] = a == b and tostring(a) or (a .. "–" .. b) end
    return table.concat(parts, ", ")
end

-- The caption of the cut-out: which members it holds and whether it is at full size.
local function caption(list, full)
    local range = ranges(list)
    if #list == 1 then
        return full and L("Mitglied " .. range .. " in Originalgröße", "Member " .. range .. " at full size")
            or L("Mitglied " .. range .. " vergrößert", "Member " .. range .. " enlarged")
    end
    return full and L("Mitglieder " .. range .. " in Originalgröße", "Members " .. range .. " at full size")
        or L("Mitglieder " .. range .. " vergrößert", "Members " .. range .. " enlarged")
end

-- One member frame of a list (the whole arrangement or the cut-out), made once.
local function member(frames, parent, kind, id, i)
    local frame = frames[i]
    if not frame then
        frame = CreateFrame("Button", nil, parent)
        frame:Hide()
        GF.AdoptPreview(frame, kind, id .. kind .. i)
        frames[i] = frame
    end
    return frame
end

local function place(frame, parent, g, x, y, i, fake)
    frame:SetSize(g.w, g.h)
    GF.SetFrameSize(frame, g.w, g.h)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
    frame.zuiPrevTarget, frame.zuiPrevLeader = i == 2, i == 1
    GF.Restyle(frame)
    UF.SetPreview(frame, fake)
    if g.kind == "party" then
        GF.MemberTarget.ShowPreview(frame, g)
        GF.MemberCast.ShowPreview(frame, g)
    end
    GF.Actions.ShowPreview(frame, g)
end

local function endFrames(frames, from)
    for i = from, #frames do
        GF.EndPreviewFrame(frames[i])
    end
end

-- The cut-out: the members from 1 on whose union (member and what stands beside it) fits `w` x `h`; then every member inside that union,
-- so the cut-out has no gaps. Returns the sorted numbers and the union { left, top, right, bottom } (y grows downward).
local function cutOut(boxes, w, h)
    local u
    for i = 1, #boxes do
        local b = boxes[i]
        local t = u and { min(u[1], b[1]), min(u[2], b[2]), max(u[3], b[3]), max(u[4], b[4]) } or { b[1], b[2], b[3], b[4] }
        if t[3] - t[1] <= w + 0.01 and t[4] - t[2] <= h + 0.01 then
            u = t
        elseif not u then
            u = t -- member 1 alone, even when it is larger than the room
        end
    end
    local list = {}
    for i = 1, #boxes do
        local b = boxes[i]
        if b[1] >= u[1] - 0.01 and b[2] >= u[2] - 0.01 and b[3] <= u[3] + 0.01 and b[4] <= u[4] + 0.01 then
            list[#list + 1] = i
        end
    end
    return list, u
end

local function spec(kind)
    return {
        height = 150,
        states = { { "damage", L("Schaden", "Damage") }, { "dispel", L("Bannbar", "Dispellable") } },
        build = function(stage)
            stage.frames, stage.fakes, stage.geometry = {}, {}, {}
            stage.mark = newMark(stage.canvas)
            stage.detail = CreateFrame("Frame", nil, stage.frame)
            stage.detail:SetSize(1, 1)
            stage.detail:Hide()
            stage.detailFrames = {}
            stage.caption = D.text(stage.frame, "body", "small")
            stage.caption:Hide()
        end,
        update = function(stage, state)
            local gs = GF.settings(kind)
            local frames = stage.frames
            if not gs then
                for i = 1, #frames do
                    frames[i]:Hide()
                end
                endFrames(stage.detailFrames, 1)
                stage.detail:Hide()
                stage.caption:Hide()
                hideMark(stage.mark)
                return
            end
            local list = keys(kind, gs)
            local g = GF.Spec(kind, gs, "small", stage.geometry)
            local grouped = kind == "raid" and g.mode == "groups"
            local right, bottom = string.find(g.corner, "RIGHT") ~= nil, string.find(g.corner, "BOTTOM") ~= nil
            -- every member's box in the coordinates of the arrangement (x right, y up), with everything beside it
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
                local p = { left = left, top = top, l = left, r = left + g.w, t = top, b = top - g.h }
                -- the cast bar, the target frame and the action row belong to the picture (they lie outside of the member)
                if g.castExtra then
                    if g.mdy > 0 then p.t = p.t + g.castExtra else p.b = p.b - g.castExtra end
                end
                if g.targetW then
                    if g.orientation == "vertical" then
                        p.r = p.r + g.targetGap + g.targetW
                    else
                        p.b = p.b - g.targetGap - g.targetH
                    end
                end
                local s = g.strip
                if s and s.total > 0 then
                    local ax = left + (find(s.relPoint, "RIGHT", 1, true) and g.w or 0)
                    local ay = top - (find(s.relPoint, "BOTTOM", 1, true) and g.h or 0)
                    local sLeft = ax + (find(s.point, "LEFT", 1, true) and s.x or s.x - s.w)
                    local sBottom = ay + s.y - (find(s.point, "TOP", 1, true) and s.h or 0)
                    p.l, p.r = min(p.l, sLeft), max(p.r, sLeft + s.w)
                    p.t, p.b = max(p.t, sBottom + s.h), min(p.b, sBottom)
                end
                places[i] = p
                minLeft = minLeft and min(minLeft, p.l) or p.l
                maxRight = maxRight and max(maxRight, p.r) or p.r
                maxTop = maxTop and max(maxTop, p.t) or p.t
                minBottom = minBottom and min(minBottom, p.b) or p.b
            end
            local bw, bh = maxRight - minLeft, maxTop - minBottom
            local whole = min(1, (stage.width - 2 * MARGIN) / max(1, bw), (stage.height - 2 * MARGIN) / max(1, bh))
            if whole >= READABLE then
                local canvas = stage:Fit(bw + 2 * MARGIN, bh + 2 * MARGIN)
                for i = 1, #list do
                    local frame = member(frames, canvas, kind, "zui_gf_stage_", i)
                    place(frame, canvas, g, MARGIN + places[i].left - minLeft, MARGIN + maxTop - places[i].top, i,
                        GF.PreviewMember(stage.fakes, list[i], i, state))
                end
                endFrames(frames, #list + 1)
                endFrames(stage.detailFrames, 1)
                hideMark(stage.mark)
                stage.detail:Hide()
                stage.caption:Hide()
                stage.split = nil
                return
            end

            -- the cut-out: from member 1 on, as much of the arrangement as fits the height and the width at full size (smaller
            -- only when a single member is higher than the strip); the boxes from the top left of the arrangement, y down
            local room = max(1, stage.height - 2 * MARGIN)
            local p1 = places[1]
            local ds = min(1, room / max(1, p1.t - p1.b))
            local os = min(1, room / max(1, bh))
            local ow = bw * os
            local avail = (stage.width - 2 * MARGIN - ow - SPLIT_GAP - CAPTION_GAP - CAPTION_ROOM) / ds
            local boxes = {}
            for i = 1, #list do
                local p = places[i]
                boxes[i] = { p.l - minLeft, maxTop - p.t, p.r - minLeft, maxTop - p.b }
            end
            local shown, u = cutOut(boxes, max(1, avail), room / ds)
            local text = stage.caption
            text:SetText(caption(shown, ds >= 0.999))
            local capW = text:GetStringWidth()
            if type(capW) ~= "number" or capW <= 0 then
                capW = #text:GetText() * 6
            end
            local dw, dh = (u[3] - u[1]) * ds, (u[4] - u[2]) * ds
            local total = ow + SPLIT_GAP + dw + CAPTION_GAP + capW
            local x0 = max(MARGIN, (stage.width - total) / 2)

            -- the whole arrangement, scaled to the height, the cut-out outlined on it
            local canvas = stage.canvas
            canvas:SetSize(bw, bh)
            canvas:SetScale(os)
            canvas:ClearAllPoints()
            canvas:SetPoint("LEFT", stage.frame, "LEFT", x0 / os, 0)
            stage.scale = os
            for i = 1, #list do
                local frame = member(frames, canvas, kind, "zui_gf_stage_", i)
                place(frame, canvas, g, places[i].left - minLeft, maxTop - places[i].top, i,
                    GF.PreviewMember(stage.fakes, list[i], i, state))
            end
            endFrames(frames, #list + 1)
            showMark(stage.mark, u[1], u[2], u[3] - u[1], u[4] - u[2], MARK / os)

            -- the cut-out in full size
            local detail = stage.detail
            detail:SetSize(dw / ds, dh / ds)
            detail:SetScale(ds)
            detail:ClearAllPoints()
            detail:SetPoint("LEFT", stage.frame, "LEFT", (x0 + ow + SPLIT_GAP) / ds, 0)
            local dframes = stage.detailFrames
            for k = 1, #shown do
                local i = shown[k]
                local frame = member(dframes, detail, kind, "zui_gf_stage_detail_", k)
                place(frame, detail, g, places[i].left - minLeft - u[1], maxTop - places[i].top - u[2], i,
                    GF.PreviewMember(stage.fakes, list[i], i, state))
            end
            endFrames(dframes, #shown + 1)
            detail:Show()
            text:ClearAllPoints()
            text:SetPoint("LEFT", stage.frame, "LEFT", x0 + ow + SPLIT_GAP + dw + CAPTION_GAP, 0)
            text:SetTextColor(D.color("muted"))
            text:SetShown(x0 + total <= stage.width) -- no caption rather than a cut one
            stage.split = { members = shown, scale = ds, whole = os }
        end,
        release = function(stage)
            endFrames(stage.frames, 1)
            endFrames(stage.detailFrames or {}, 1)
        end,
    }
end

for _, kind in ipairs({ "party", "raid" }) do
    if Schema.GetPage("groupframes." .. kind) then
        Schema.Preview("groupframes." .. kind, spec(kind))
    end
end
