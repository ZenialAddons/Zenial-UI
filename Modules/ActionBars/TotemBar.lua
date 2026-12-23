local ADDON, ns = ...

local C, E, AB = ns.C, ns.E, ns.AB

-- The totem bar: MultiCastActionBarFrame (Blizzard_ActionBar/Shared/MultiCastActionBarFrame.xml) stays Blizzard's own,
-- with its secure buttons and fly-out; the client shows and hides it itself (TotemActionBarMixin:UpdateShownState).
-- ZenialUI only positions and scales it: a layout item (shamans only) and, out of combat, the frame anchored to its
-- holder. The frame is an Edit Mode system: SetPoint, ClearAllPoints and SetScale of it write Edit Mode's state and
-- would taint it when called from addon code, so only the originals Edit Mode keeps (SetPointBase, ClearAllPointsBase,
-- SetScaleBase; Blizzard_EditMode/Shared/EditModeSystemTemplates.lua, EditModeSystemMixin:OnSystemLoad) are used. Edit
-- Mode anchors the frame again in ApplySystemAnchor, and the bottom bars' stack does it in
-- EditModeManagerFrameMixin:UpdateBottomActionBarPositions (the frame is one of EditModeUtil.GetBottomActionBars): a
-- post-hook of each puts it back (and first remembers where Blizzard put it). ApplySystemAnchor is never called from
-- here: it runs Edit Mode's overrides, which write snappedToFrame and editModeSystemAnchorDirty from tainted code. So
-- the points and the scale the frame had before ZenialUI took it, or the latest ones Blizzard gave it while ZenialUI
-- owned it, are put back with the Base methods when the element goes off. Nothing is moved in combat. To watch in the
-- game: a re-stack in combat leaves the bar at Blizzard's place for the rest of the fight.
-- The totem display of the class bar (Modules/ClassBar/Totems.lua) is another thing and stays as it is.

local KEY = "actionbars.totembar"
local DEFAULT_W, DEFAULT_H = 230, 38 -- the size in MultiCastActionBarFrame.xml
local el = AB.RegisterExtra("totembar", { w = DEFAULT_W, h = DEFAULT_H })

local savedScale  -- the scale the frame had before ZenialUI set one
local savedPoints -- its points then, or the latest Blizzard gave it since: { { point, relativeTo, relativePoint, x, y }, ... }
local hooked = {}

local function bar()
    local frame = _G.MultiCastActionBarFrame
    return type(frame) == "table" and frame or nil
end

local function isShaman()
    if type(_G.UnitClass) ~= "function" then
        return false
    end
    local _, class = C.guard(KEY .. ".class", _G.UnitClass, "player")
    return class == "SHAMAN"
end

local function plain(v)
    return type(v) == "number" and not C.secret(v)
end

-- The unscaled size of the bar: the holder reports it to the layout, so the editor shows a placeholder of the right
-- size whether or not Blizzard shows the bar.
local function measure(frame)
    local w, h = frame:GetWidth(), frame:GetHeight()
    if not plain(w) or w <= 1 then
        w = DEFAULT_W
    end
    if not plain(h) or h <= 1 then
        h = DEFAULT_H
    end
    return w, h
end

-- The scale that gives the frame the size of its holder on the screen.
local function targetScale(frame)
    local own, base = el.holder:GetEffectiveScale(), (frame:GetParent() or UIParent):GetEffectiveScale()
    if plain(own) and plain(base) and own > 0 and base > 0 then
        return own / base
    end
    local scale = select(7, ns.Layout.Get("totembar"))
    return plain(scale) and scale or 1
end

-- The frame's points as they are now.
local function readPoints(frame)
    local points = {}
    for i = 1, frame:GetNumPoints() do
        local point, relativeTo, relativePoint, x, y = frame:GetPoint(i)
        points[i] = { point, relativeTo, relativePoint, x, y }
    end
    return points
end

local function ours(points)
    return points[1] ~= nil and points[1][2] == el.holder
end

-- Anchors the bar to the holder with the originals of Edit Mode's overrides. Out of combat only.
local function anchor()
    local frame = bar()
    if not frame or not el.holder then
        return false
    end
    if type(frame.ClearAllPointsBase) ~= "function" or type(frame.SetPointBase) ~= "function"
        or type(frame.SetScaleBase) ~= "function" then
        if not el.noted then
            el.noted = true
            C.LogFailure(KEY .. ".base", "the totem bar has no SetPointBase, ClearAllPointsBase or SetScaleBase")
        end
        return false
    end
    if savedScale == nil then
        savedScale = frame:GetScale()
        savedPoints = readPoints(frame)
    end
    frame:SetScaleBase(targetScale(frame))
    frame:ClearAllPointsBase()
    frame:SetPointBase("BOTTOMLEFT", el.holder, "BOTTOMLEFT", 0, 0)
    return true
end

local function reapply()
    if el.active then
        C.guard(KEY .. ".anchor", anchor)
    end
end

-- The form of the design family over the totem buttons (AB.ShapeOn): textures on an own frame above the bar (a child of the holder,
-- never of a frame of the client), each laid over one button of the client and shown only while that button is; the visibility of a
-- button is followed by its OnShow / OnHide (post-hooks, also in combat: only own textures change). Nothing is written on the client's
-- frames. Off: the frame hides.
local BUTTONS = { "MultiCastSummonSpellButton", "MultiCastRecallSpellButton" }
for i = 1, 12 do
    BUTTONS[#BUTTONS + 1] = "MultiCastActionButton" .. i
end
local shapes, shapeHooked = {}, {}
local shapeHost

local function shapeOne(button)
    local VD = ns.VisualDesigns
    local view = el.active and shapeHost and VD and VD.ViewFor() or nil
    AB.ShapeOn(shapes, button, shapeHost, view)
end

local function refreshShapes()
    local frame = bar()
    local VD = ns.VisualDesigns
    local view = el.active and frame and VD and VD.ViewFor() or nil
    if not shapeHost then
        if not view or not AB.ShapeSpec(view) then
            return
        end
        shapeHost = CreateFrame("Frame", nil, el.holder)
        shapeHost:EnableMouse(false)
        shapeHost:SetAllPoints(el.holder)
    end
    shapeHost:SetShown(view ~= nil)
    if not view then
        return
    end
    if frame.GetFrameStrata then
        shapeHost:SetFrameStrata(frame:GetFrameStrata())
    end
    shapeHost:SetFrameLevel(math.min(9000, frame:GetFrameLevel() + 20)) -- above the buttons of the client
    for i = 1, #BUTTONS do
        local button = _G[BUTTONS[i]]
        if type(button) == "table" then
            if not shapeHooked[button] and type(button.HookScript) == "function" then
                shapeHooked[button] = true
                C.guard(KEY .. ".shape.hook", function()
                    button:HookScript("OnShow", shapeOne)
                    button:HookScript("OnHide", shapeOne)
                    return true
                end)
            end
            shapeOne(button)
        end
    end
end
el.theme = function()
    if el.active or shapeHost then
        E.AfterCombat("zui_ab_totem_shapes", refreshShapes)
    end
end

-- Out of combat only.
local function relayout()
    local frame = bar()
    if not el.active or not frame then
        return
    end
    refreshShapes()
    local w, h = measure(frame)
    if w ~= el.w or h ~= el.h then
        el.w, el.h = w, h
        ns.Layout.Register("totembar", AB.ExtraSpec("totembar", w, h, true))
    end
    reapply()
end
el.relayout = relayout
el.onLayout = relayout

-- Edit Mode put the bar somewhere: back to the holder, after combat when it happens in one. Where Blizzard put it is
-- remembered first (reading is allowed in combat), unless the frame still hangs on the holder.
local function moved()
    if not el.active then
        return
    end
    local frame = bar()
    if frame and savedScale ~= nil then
        local points = C.guard(KEY .. ".read", readPoints, frame)
        if points and #points > 0 and not ours(points) then
            savedPoints = points
        end
    end
    E.AfterCombat("zui_ab_totem", reapply)
end

local function hook(key, target, name)
    if hooked[key] or type(_G.hooksecurefunc) ~= "function" or type(target) ~= "table" or type(target[name]) ~= "function" then
        return
    end
    hooked[key] = C.guard(KEY .. ".hook." .. key, function()
        _G.hooksecurefunc(target, name, moved)
        return true
    end) == true
end

-- Left-out slots ---------------------------------------------------------------------------------------------------------------

-- Seen in the game: the bar showed three of four totem slots although every slot was usable when asked later. The
-- client decides that in MultiCastActionBarFrame_Update (a slot needs GetTotemInfo(slot) and
-- GetMultiCastTotemSpells(slot)) and only runs it on PLAYER_ENTERING_WORLD and UPDATE_MULTI_CAST_ACTIONBAR, so a slot
-- left out once stays out. Nothing here can run that update (it writes fields on secure buttons); a post-hook notes what
-- the client was told at that moment, in the failure log of the saved file, so the cause can be read there. It reads
-- only, at most four different notes per session.
local SLOTS = 4
local slotNotes, lastNote = 0, nil

local function kind(ok, value)
    if not ok then
        return "error"
    elseif C.secret(value) then
        return "secret"
    elseif value == nil then
        return "nil"
    elseif value == true or value == false then
        return tostring(value)
    end
    return "value"
end

local function noteSlots()
    local frame = bar()
    if not frame or slotNotes >= 4 or not isShaman() then
        return
    end
    local active = frame.numActiveSlots
    if C.secret(active) or type(active) ~= "number" or active >= SLOTS then
        lastNote = nil
        return
    end
    local parts = { "active=" .. active, "combat=" .. tostring(C.inCombat()) }
    for slot = 1, SLOTS do
        local okInfo, have = pcall(_G.GetTotemInfo, slot)
        local okSpells, spells = pcall(_G.GetMultiCastTotemSpells, slot)
        parts[#parts + 1] = slot .. ":" .. kind(okInfo, have) .. "/" .. kind(okSpells, spells)
    end
    local note = table.concat(parts, " ")
    if note ~= lastNote then
        lastNote = note
        slotNotes = slotNotes + 1
        C.LogFailure(KEY .. ".slots", note)
    end
end

local function watchSlots()
    if hooked.slots or type(_G.hooksecurefunc) ~= "function" or type(_G.MultiCastActionBarFrame_Update) ~= "function"
        or type(_G.GetTotemInfo) ~= "function" or type(_G.GetMultiCastTotemSpells) ~= "function" then
        return
    end
    hooked.slots = C.guard(KEY .. ".hook.slots", function()
        _G.hooksecurefunc("MultiCastActionBarFrame_Update", noteSlots)
        return true
    end) == true
end

-- Off ----------------------------------------------------------------------------------------------------------------------------

local function restore(frame, points, scale)
    frame:SetScaleBase(scale)
    frame:ClearAllPointsBase()
    for i = 1, #points do
        local p = points[i]
        frame:SetPointBase(p[1], p[2], p[3], p[4], p[5])
    end
    return true
end

-- The points and the scale back, with the Base methods. Out of combat only.
function el.release()
    if not el.active then
        return
    end
    el.active = false
    if shapeHost then
        shapeHost:Hide()
    end
    local frame = bar()
    if frame and savedScale ~= nil and savedPoints and type(frame.SetScaleBase) == "function"
        and type(frame.ClearAllPointsBase) == "function" and type(frame.SetPointBase) == "function" then
        C.guard(KEY .. ".restore", restore, frame, savedPoints, savedScale)
    end
    savedScale, savedPoints = nil, nil
end

-- Applies the settings. Out of combat only (callers go through AB.Defer or E.AfterCombat).
function el.apply()
    local cfg = AB.Cfg("totembar")
    local frame = bar()
    if not (cfg and cfg.enabled == true and not AB.passive and frame and isShaman()) then
        el.release()
        return
    end
    if not el.holder then
        el.w, el.h = measure(frame)
        el.holder = ns.Layout.Register("totembar", AB.ExtraSpec("totembar", el.w, el.h, true))
    end
    el.active = true
    hook("system", frame, "ApplySystemAnchor")
    hook("stack", _G.EditModeManagerFrame, "UpdateBottomActionBarPositions")
    watchSlots()
    relayout()
end
