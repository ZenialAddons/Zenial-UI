local ADDON, ns = ...

local C, E, DB = ns.C, ns.E, ns.DB

-- A Blizzard Edit Mode system as a layout item of ZenialUI (the minimap, the quest tracker, the damage meter). The
-- frame stays Blizzard's own; ZenialUI only positions it, and scales it where the system allows it: a layout item with
-- a holder, and the frame anchored to that holder, out of combat. The totem bar (Modules/ActionBars/TotemBar.lua) is the
-- pattern. The rules, all of them mandatory:
--  - A system frame has SetPoint, ClearAllPoints and SetScale as Edit Mode's overrides (they write Edit Mode's state and
--    would taint it from addon code). Only the originals it keeps are used: SetPointBase, ClearAllPointsBase and
--    SetScaleBase (Blizzard_EditMode/Shared/EditModeSystemTemplates.lua, EditModeSystemMixin:OnSystemLoad). A frame that
--    lacks one of them is left alone, and the reason is logged once.
--  - ApplySystemAnchor and every Layout method of Blizzard are NEVER called from here, and nothing is written on a
--    Blizzard frame (no field, no parent, no show or hide).
--  - Blizzard anchors the frame again in its own functions (ApplySystemAnchor of Edit Mode, and for a managed frame the
--    functions of its container). A post-hook of each (`spec.hooks`) only puts the own anchor back, after combat when it
--    happens in one, and first remembers the points Blizzard gave the frame.
--  - The points (and the scale) the frame had before ZenialUI took it, or the latest ones Blizzard gave it since, are
--    put back with the Base methods when the element goes off.
--  - Everything is guarded with its own breaker key per system.
-- A system may also size its frame: `fit(frame, holder)` runs after every anchor and after every call of a hook with
-- `resize = true`, while the frame hangs on the holder (the quest tracker's height). `layout = { resizable, minSize =
-- function(w, h), maxSize = function(w, h) }` makes the layout item resizable within limits. A side that fit changed and
-- that `measure` follows becomes the size of the holder (the damage meter's width in the smart column).
-- A system is described by
--   id        the layout item id and the name of the system
--   key       the prefix of the breaker keys (default "systems.<id>")
--   title     the name in the layout editor
--   group     the group of the layout item (default "interface")
--   place     the default place { point, anchor, x, y }
--   size      the placeholder size { w, h } while the frame is hidden, missing or has no size
--   measure   { w = true, h = true }: which sides of the placeholder follow the frame (the others stay as in `size`)
--   box       function(frame) -> left, right, top, bottom: the margins of the visible box inside the frame, in units of the
--             frame (a negative one: the box reaches over the frame). The holder then has the size of the box and the frame
--             hangs offset by the margins, so that the box lies on the holder. Four plain numbers, else the margins are 0.
--             The frame then reaches over the holder, and over the screen edge when the box sits at it. The client keeps an Edit
--             Mode system on the screen with its whole rectangle (EditModeSystemTemplate clampedToScreen="true"), which pushes
--             the box off its holder by the margins: such a frame is not clamped while it hangs on the holder, and clamped again
--             when it is given back (SetClampedToScreen, the only other write on the frame; Blizzard never sets it at run time).
--   scalable  the item can be scaled (the frame then gets SetScaleBase)
--   corner    the point of the frame that hangs on the same point of the holder (default "TOPLEFT")
--   find      function() -> the frame (the frame may appear later: a load on demand addon, the first show)
--   path      the setting that switches the system on (modules.<module>.<option>, a boolean)
--   blocked   function() -> true while something else holds the layout id (the own damage meter): the system is not wanted then
--   hooks     { { target = function() -> table, name = "Function" }, ... }: post-hooks that put the anchor back
--   after     function(frame, owned): after the frame was anchored or given back (optional)
--   extent    function(frame, holder) -> w, h, present: what the frame occupies, in units of the holder (nil = the size of
--             the holder; the height is cut to the holder's), and whether anything is to be seen. Reported to
--             ns.Layout.SetExtent after every anchor, after fit from a `resize` hook and on every watch script; reading
--             only, a report never changes the frame (no loop with the hooks). A deviation below 0.05 is not reported
--             again. When the system is given back it reports present = false, so that the smart column closes up. So does a
--             system whose frame does not exist (yet); the real report comes with the first anchor.
--   watch     { { target = function() -> frame, script = "OnSizeChanged" }, ... }: HookScript hooks, one per entry, that
--             report the extent (they only read, so they may run in combat). A target that does not exist yet is hooked
--             by a later refresh.
-- The module that owns the setting calls system.Enable() from its OnEnable; the system follows the setting after that.

local Systems = { list = {}, byId = {} }
ns.Systems = Systems

local function plain(v)
    return type(v) == "number" and not C.secret(v)
end

local function readPoints(frame)
    local points = {}
    for i = 1, frame:GetNumPoints() do
        local point, relativeTo, relativePoint, x, y = frame:GetPoint(i)
        points[i] = { point, relativeTo, relativePoint, x, y }
    end
    return points
end

local function restore(frame, points, scale, scalable)
    if scalable and scale then
        frame:SetScaleBase(scale)
    end
    frame:ClearAllPointsBase()
    for i = 1, #points do
        local p = points[i]
        frame:SetPointBase(p[1], p[2], p[3], p[4], p[5])
    end
    return true
end

function Systems.New(spec)
    assert(type(spec) == "table" and type(spec.id) == "string" and spec.id ~= "", "invalid system")
    assert(Systems.byId[spec.id] == nil, "system registered twice: " .. spec.id)
    local id = spec.id
    local key = spec.key or ("systems." .. id)
    local corner = spec.corner or "TOPLEFT"
    local scalable = spec.scalable == true
    local measureSides = spec.measure or {}
    local defaultW, defaultH = spec.size[1], spec.size[2]
    local taskKey = "zui_sys_" .. id

    local s = { id = id, spec = spec, on = false, active = false, complete = false }
    local hooked, watched = {}, {}
    local lastW, lastH, lastPresent, reported = nil, nil, nil, false -- what was reported to the layout last
    local savedScale  -- the scale the frame had before ZenialUI set one (only for a scalable system)
    local savedPoints -- its points then, or the latest Blizzard gave it since
    local savedClamp  -- true when ZenialUI took the screen clamp off the frame (only for a system with a box)
    local noted = false
    local w, h = defaultW, defaultH

    local function frame()
        local f = C.guard(key .. ".find", spec.find)
        return type(f) == "table" and f or nil
    end

    local function wanted()
        if not s.on or not DB.profile then
            return false
        end
        if spec.blocked and spec.blocked() then
            return false
        end
        return DB.Get(spec.path) == true
    end

    local function hasBase(f)
        return type(f.ClearAllPointsBase) == "function" and type(f.SetPointBase) == "function"
            and (not scalable or type(f.SetScaleBase) == "function")
    end

    -- The size the holder reports to the layout: the frame's own where it follows the frame, else the placeholder size.
    -- The margins of the visible box (spec.box); all 0 without one, or when it does not give four plain numbers.
    local function boxOf(f)
        if not spec.box then
            return 0, 0, 0, 0
        end
        local l, r, t, b = C.guard(key .. ".box", spec.box, f)
        if plain(l) and plain(r) and plain(t) and plain(b) then
            return l, r, t, b
        end
        return 0, 0, 0, 0
    end

    local function measure(f, l, r, t, b)
        local mw, mh = defaultW, defaultH
        if f then
            if l == nil then
                l, r, t, b = boxOf(f)
            end
            if measureSides.w then
                local v = f:GetWidth()
                v = plain(v) and v - l - r
                if v and v > 1 then
                    mw = v
                end
            end
            if measureSides.h then
                local v = f:GetHeight()
                v = plain(v) and v - t - b
                if v and v > 1 then
                    mh = v
                end
            end
        end
        return mw, mh
    end

    -- Rounding noise of rectangle values must not count as a new size (Register -> Relayout -> Register).
    local function differs(mw, mh)
        return math.abs(mw - w) >= 0.05 or math.abs(mh - h) >= 0.05
    end

    local function sameValue(a, b)
        if a == nil or b == nil then
            return a == b
        end
        return math.abs(a - b) < 0.05
    end

    -- Tells the layout what the frame occupies (spec.extent); the tolerance of `differs` keeps rounding noise quiet.
    local function report(f)
        if not spec.extent or not s.holder then
            return
        end
        local ew, eh, present = C.guard(key .. ".extent", spec.extent, f, s.holder)
        ew = plain(ew) and ew or nil
        if plain(eh) then
            local cap = s.holder:GetHeight()
            eh = (plain(cap) and eh > cap) and cap or eh
        else
            eh = nil
        end
        present = present ~= false
        if reported and lastPresent == present and sameValue(lastW, ew) and sameValue(lastH, eh) then
            return
        end
        reported, lastW, lastH, lastPresent = true, ew, eh, present
        ns.Layout.SetExtent(id, ew, eh, present)
    end

    -- Where the corner of the frame hangs on the same corner of the holder so that the box lies on the holder.
    local function offsets(l, r, t, b)
        local dx, dy
        if corner:find("LEFT", 1, true) then
            dx = -l
        elseif corner:find("RIGHT", 1, true) then
            dx = r
        else
            dx = (r - l) / 2
        end
        if corner:find("TOP", 1, true) then
            dy = t
        elseif corner:find("BOTTOM", 1, true) then
            dy = -b
        else
            dy = (t - b) / 2
        end
        return dx, dy
    end

    local function layoutSpec(lw, lh)
        local place = spec.place
        return {
            title = spec.title, group = spec.group or "interface", size = { lw, lh },
            default = { point = place.point, anchor = place.anchor, x = place.x, y = place.y },
            scalable = scalable, protected = true,
            -- the holder got another scale (the smart column sets it): the frame takes it
            onScale = scalable and function() s.Relayout() end or nil,
            -- the holder got another size (the smart column makes the tracker lower): fit puts it on the frame
            onSize = spec.fit and function() s.Relayout() end or nil,
            resizable = spec.layout and spec.layout.resizable, minSize = spec.layout and spec.layout.minSize(lw, lh),
            maxSize = spec.layout and spec.layout.maxSize(lw, lh),
        }
    end

    -- fit may have sized the frame: the holder follows a measured side, as in relayout
    local function remeasure(f)
        local mw, mh = measure(f)
        if differs(mw, mh) then
            w, h = mw, mh
            ns.Layout.Register(id, layoutSpec(w, h))
        end
    end

    -- The scale that gives the frame the size of its holder on the screen.
    local function targetScale(f)
        local own, base = s.holder:GetEffectiveScale(), (f:GetParent() or UIParent):GetEffectiveScale()
        if plain(own) and plain(base) and own > 0 and base > 0 then
            return own / base
        end
        local scale = select(7, ns.Layout.Get(id))
        return plain(scale) and scale or 1
    end

    -- The box may reach the screen edge only when the frame's empty margin may reach over it (see `box` above).
    local function unclamp(f)
        if type(f.IsClampedToScreen) == "function" and type(f.SetClampedToScreen) == "function"
            and f:IsClampedToScreen() == true then
            f:SetClampedToScreen(false)
            savedClamp = true
        end
        return true
    end

    local function reclamp(f)
        savedClamp = nil
        f:SetClampedToScreen(true)
        return true
    end

    local function ours(points)
        return points[1] ~= nil and points[1][2] == s.holder
    end

    local function done(f, owned)
        if spec.after then
            C.guard(key .. ".after", spec.after, f, owned)
        end
    end

    -- Anchors the frame to the holder with the originals of Edit Mode's overrides. Out of combat only.
    local function anchor()
        local f = frame()
        if not f or not s.holder then
            return false
        end
        if not hasBase(f) then
            if not noted then
                noted = true
                C.LogFailure(key .. ".base", id .. " has no SetPointBase, ClearAllPointsBase or SetScaleBase")
            end
            return false
        end
        if savedPoints == nil then
            savedPoints = readPoints(f)
            savedScale = scalable and f:GetScale() or false
            if spec.box then
                C.guard(key .. ".clamp", unclamp, f)
            end
        end
        if scalable then
            f:SetScaleBase(targetScale(f))
        end
        local dx, dy = 0, 0
        if spec.box then
            local l, r, t, b = boxOf(f)
            local mw, mh = measure(f, l, r, t, b)
            if differs(mw, mh) then
                w, h = mw, mh
                ns.Layout.Register(id, layoutSpec(w, h))
            end
            dx, dy = offsets(l, r, t, b)
        end
        f:ClearAllPointsBase()
        f:SetPointBase(corner, s.holder, corner, dx, dy)
        if spec.fit then
            C.guard(key .. ".fit", spec.fit, f, s.holder)
            remeasure(f)
        end
        done(f, true)
        report(f)
        return true
    end

    -- Anchors may be changed at once when the frame is not protected (read at run time); a protected frame (or one that
    -- cannot be asked) waits for the end of combat.
    local function movable(f)
        if not C.inCombat() then
            return true
        end
        local ok, protected = pcall(f.IsProtected, f)
        return ok and protected == false
    end

    local function reapply()
        if s.active then
            C.guard(key .. ".anchor", anchor)
        end
    end

    -- Blizzard put the frame somewhere: back to the holder, after combat when it happens in one. Where Blizzard put it is
    -- remembered first (reading is allowed in combat). A frame that still hangs on the holder is left as it is.
    local function moved()
        if not s.active then
            return
        end
        if savedPoints == nil then
            -- not taken yet (the frame was missing, or Blizzard acted before the first anchor): try again
            if not s.complete then
                s.Refresh()
            end
            return
        end
        local f = frame()
        if f then
            local points = C.guard(key .. ".read", readPoints, f)
            if points and #points > 0 then
                if ours(points) then
                    return
                end
                savedPoints = points
            end
        end
        if f and movable(f) then
            reapply()
        else
            E.AfterCombat(taskKey .. "_moved", reapply)
        end
    end

    -- Blizzard set the size of the frame (a post-hook of its height function): while the frame hangs on the holder, the
    -- size the layout item gives it is put back (spec.fit).
    local function resized()
        if not s.active or savedPoints == nil or not spec.fit then
            return
        end
        local f = frame()
        if not f then
            return
        end
        local points = C.guard(key .. ".read", readPoints, f)
        if not points or not ours(points) then
            return
        end
        local function run()
            C.guard(key .. ".fit", spec.fit, f, s.holder)
            remeasure(f)
            report(f)
        end
        if movable(f) then
            run()
        else
            E.AfterCombat(taskKey .. "_fit", run)
        end
    end

    -- A watched script ran: report what the frame occupies now (reading only, so also in combat).
    local function onWatch()
        if not s.active or savedPoints == nil then
            return
        end
        local f = frame()
        if f then
            C.guard(key .. ".watch", report, f)
        end
    end

    local function installWatch()
        local all = true
        for i, entry in ipairs(spec.watch or {}) do
            if not watched[i] then
                local target = C.guard(key .. ".watch.target." .. i, entry.target)
                if type(target) == "table" and type(target.HookScript) == "function" then
                    watched[i] = C.guard(key .. ".watch.hook." .. i, function()
                        target:HookScript(entry.script, onWatch)
                        return true
                    end) == true
                end
            end
            if not watched[i] then
                all = false
            end
        end
        return all
    end

    local function install()
        local all = installWatch()
        if type(_G.hooksecurefunc) ~= "function" then
            return false
        end
        for i, entry in ipairs(spec.hooks or {}) do
            if not hooked[i] then
                local target = C.guard(key .. ".target." .. i, entry.target)
                if type(target) == "table" and type(target[entry.name]) == "function" then
                    hooked[i] = C.guard(key .. ".hook." .. i, function()
                        _G.hooksecurefunc(target, entry.name, entry.resize and resized or moved)
                        return true
                    end) == true
                end
            end
            if not hooked[i] then
                all = false
            end
        end
        return all
    end

    local givenBack = false -- a system without an extent told the layout it is gone (release)

    -- Takes the frame back to Blizzard's points (and scale). Out of combat only.
    local function release()
        if not s.active then
            return
        end
        s.active, s.complete = false, false
        local f = frame()
        if f and savedPoints ~= nil and type(f.ClearAllPointsBase) == "function" and type(f.SetPointBase) == "function"
            and (not scalable or type(f.SetScaleBase) == "function") then
            C.guard(key .. ".restore", restore, f, savedPoints, savedScale, scalable)
            done(f, false)
        end
        if f and savedClamp then
            C.guard(key .. ".clamp", reclamp, f)
        end
        savedScale, savedPoints = nil, nil
        if spec.extent and s.holder then
            -- given back: not there for the column (the next report after taking it again is a real one)
            reported, lastW, lastH, lastPresent = true, nil, nil, false
            ns.Layout.SetExtent(id, nil, nil, false)
        elseif s.holder then
            -- a system without an extent (the minimap) is also no member of the column any more once given back
            givenBack = true
            ns.Layout.SetExtent(id, nil, nil, false)
        end
    end

    -- Brings the frame in line with the setting. Out of combat only.
    local function refresh()
        if not wanted() then
            release()
            return
        end
        local f = frame()
        if not s.holder or not s.active then -- also when taken back from another owner of the id: its spec is replaced
            w, h = measure(f)
            s.holder = ns.Layout.Register(id, layoutSpec(w, h))
        end
        s.active = true
        if givenBack then
            -- taken again: present for the column (no report follows for a system without an extent)
            givenBack = false
            ns.Layout.SetExtent(id, nil, nil, true)
        end
        if f == nil and spec.extent and not (reported and lastPresent == false and lastW == nil and lastH == nil) then
            -- no frame (yet): not there for the column (the real report comes with the first anchor)
            reported, lastW, lastH, lastPresent = true, nil, nil, false
            ns.Layout.SetExtent(id, nil, nil, false)
        end
        local hooksOk = install()
        local placed = f ~= nil and C.guard(key .. ".anchor", anchor) == true
        s.complete = placed and hooksOk
    end

    -- Out of combat only: the holder or the frame changed its size or its place.
    local function relayout()
        if not s.active then
            return
        end
        local f = frame()
        if not f then
            return
        end
        local mw, mh = measure(f)
        if differs(mw, mh) then
            w, h = mw, mh
            ns.Layout.Register(id, layoutSpec(w, h))
        end
        if s.complete then
            reapply()
        else
            C.guard(key .. ".refresh", refresh)
        end
    end

    function s.Refresh()
        E.AfterCombat(taskKey, function()
            C.guard(key .. ".refresh", refresh)
        end)
    end

    function s.Relayout()
        if s.active then
            E.AfterCombat(taskKey .. "_layout", function()
                C.guard(key .. ".relayout", relayout)
            end)
        end
    end

    -- The owning module runs: the system follows its setting from now on.
    function s.Enable()
        s.on = true
        s.Refresh()
    end

    s.wanted = wanted

    Systems.list[#Systems.list + 1] = s
    Systems.byId[id] = s
    return s
end

function Systems.Get(id)
    return Systems.byId[id]
end

-- Events ---------------------------------------------------------------------------------------------------------------------------

local function refreshAll()
    for i = 1, #Systems.list do
        if Systems.list[i].on then
            Systems.list[i].Refresh()
        end
    end
end

-- Blizzard's Edit Mode closes: after a saved drag Blizzard treats the moved systems as placed by the player (the tracker
-- takes its Edit Mode height, the right action bars stop following the minimap), so every owned system is brought in line
-- once (after combat when needed). Registered once; EventRegistry runs its callbacks isolated (securecallfunction).
local exitRegistered = false
local function registerExit()
    if exitRegistered or type(_G.EventRegistry) ~= "table" or type(_G.EventRegistry.RegisterCallback) ~= "function" then
        return
    end
    exitRegistered = C.guard("systems.exit", function()
        _G.EventRegistry:RegisterCallback("EditMode.Exit", refreshAll, Systems)
        return true
    end) == true
end
registerExit()

-- A frame that loads on demand or shows up late: every system that has not finished tries again.
local function retry()
    registerExit()
    for i = 1, #Systems.list do
        local s = Systems.list[i]
        if s.on and not s.complete then
            s.Refresh()
        end
    end
end

local function relayoutAll()
    for i = 1, #Systems.list do
        Systems.list[i].Relayout()
    end
end

E.On("ADDON_LOADED", retry, "systems")
E.On("PLAYER_ENTERING_WORLD", retry, "systems")
E.On("PLAYER_ENTERING_WORLD", relayoutAll, "systems")
E.On("ZUI_PROFILE_CHANGED", refreshAll, "systems")
E.On("ZUI_LAYOUT_CHANGED", relayoutAll, "systems")
E.On("ZUI_SCALE_CHANGED", relayoutAll, "systems")
E.On("UI_SCALE_CHANGED", relayoutAll, "systems")
E.On("ZUI_SETTING_CHANGED", function(_, path)
    for i = 1, #Systems.list do
        local s = Systems.list[i]
        if s.on and s.spec.path == path then
            s.Refresh()
        end
    end
end, "systems")
