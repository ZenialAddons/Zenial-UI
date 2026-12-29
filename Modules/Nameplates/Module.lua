local ADDON, ns = ...

local C, E, L, NP = ns.C, ns.E, ns.L, ns.NP

local pairs, type = pairs, type
local UnitCanAttack, UnitIsPlayer = UnitCanAttack, UnitIsPlayer
local secret = C.secret

-- The nameplates module: its own look for the client's plates (ARCHITECTURE section 5, API_CAPABILITIES A6).
-- The plate is only an anchor: a ZenialUI frame is parented to it, anchored to its centre and never measured
-- against it, and the client's own visual (plate.UnitFrame) is made invisible with SetAlpha(0) while the frame is
-- attached. Forbidden plates are never touched. The clickable area is ZenialUI's own (Click.lua); the game
-- settings that are written are the stacking of enemy plates (Click.lua) and the look of friendly players in dungeons and
-- raids (Instance.lua), and only when the player chose it.
local M = ns.Modules.New("nameplates", {
    title = L("Namensplaketten", "Nameplates"),
    desc = L("Eigene Darstellung der Namensplaketten mit Lebensbalken, Zielhervorhebung, Bedrohungsfarben, Castbar und Debuffs.",
        "Own look for the nameplates with health bar, target highlight, threat colours, cast bar and debuffs."),
    wizard = L("Lebensbalken, Zielhervorhebung, Bedrohungsfarben und Castbar.",
        "Health bar, target highlight, threat colours and cast bar."),
    group = "combat",
    default = true,
    conflicts = { "Plater", "Kui_Nameplates", "TidyPlates", "NeatPlates", "ElvUI" },
    hints = { { addon = "ZenialClassFrames",
        text = L("ZENIAL Class Frames wirkt auf den Namensplaketten nicht mehr.",
            "ZENIAL Class Frames no longer applies to the nameplates.") } },
})
ns.Nameplates = M
NP.M = M

local OWNER = NP.OWNER
local KEY_HIDE, KEY_RESTORE, KEY_BIND = "plates.hide", "plates.restore", "plates.bind"
local KEY_GET, KEY_FORBIDDEN, KEY_SCAN = "plates.get", "plates.forbidden", "plates.scan"
local KEY_KEEP, KEY_HOOK, KEY_HITHOOK = "plates.keep", "plates.hook", "plates.hithook"
local LATE_KEY = "zui_plates_late"

local active = {}  -- unit token -> bound frame
local byPlate = {} -- plate frame -> bound frame
local seen = {}    -- unit token -> true for every plate the client currently shows (also unstyled ones)
local pool, nPool = {}, 0
local all = {}     -- every frame ever created
local suspended = false
M.bound, M.all, M.seen, M.byPlate = active, all, seen, byPlate

local attach, detach, suspend, syncHover
local leftWhy -- why the last attach left a plate alone (short code, for the probe)

local REASON_BIND = L("Wegen wiederholter Fehler zeigt ZENIAL UI keine eigenen Namensplaketten.",
    "Because of repeated errors, ZENIAL UI shows no nameplates of its own.")

-- Client access (guarded: the plate API is only known from Blizzard's source) ------------------------------------------

local function getPlate(unit)
    return C_NamePlate.GetNamePlateForUnit(unit)
end

local function isForbidden(plate)
    if type(plate.IsForbidden) ~= "function" then
        return false
    end
    return plate:IsForbidden()
end

-- The plate of a unit, or nil: not there, forbidden, or not decidable. A secret answer counts as forbidden.
local function plateFor(unit)
    local plate = C.guard(KEY_GET, getPlate, unit)
    if plate == nil then
        return nil
    end
    local forbidden = C.guard(KEY_FORBIDDEN, isForbidden, plate)
    if secret(forbidden) or forbidden ~= false then
        return nil
    end
    return plate
end

local function plateUnit(plate)
    return plate:GetUnit()
end

local function setAlpha(frame, alpha)
    frame:SetAlpha(alpha)
    return true
end

local function isHostile(unit)
    local value = UnitCanAttack("player", unit)
    return not secret(value) and value == true
end

-- The shape of a plate: hostile units get the bar; friendly ones follow friendly.style (nil = leave the client's).
local function modeFor(hostile)
    if hostile then
        return "bar"
    end
    local style = M.db.friendly.style
    if style == "bar" then
        return "bar"
    elseif style == "off" then
        return nil
    end
    return "name"
end

-- Pool ------------------------------------------------------------------------------------------------------------------

-- The aura groups of a frame follow the kind of its unit (enemy: debuffs, buffs, crowd control; friend: dispellable
-- debuffs). While auras are secret the container cannot be reconfigured (Container.lua: it waits for the end of the
-- restriction), so a frame whose last unit was of the other kind would keep the wrong groups for the whole fight. The
-- pool therefore hands out a frame of the same kind first. Without one: out of the restriction any frame is
-- reconfigured at once; in it a new frame is made (its container is built complete in the callback) as long as there are
-- fewer than NP.POOL_CAP frames. At the cap the mismatched frame is taken and shows its old groups until the
-- restriction ends. Cost of a frame: about 51 buttons / 150 frames with the enemy groups (own, ownx, purge, steal,
-- important: 5 x 10 buttons and the crowd control slot), 10 buttons with the friendly group.
NP.POOL_CAP = 60

local function sameKind(P, hostile)
    -- a frame that was never styled has no display yet: it takes any kind
    return P.styledHostile == nil or P.styledHostile == hostile
end

local function take(index)
    local P = pool[index]
    table.remove(pool, index)
    nPool = nPool - 1
    return P
end

local function acquire(hostile)
    for i = nPool, 1, -1 do
        if sameKind(pool[i], hostile) then
            return take(i)
        end
    end
    if nPool > 0 and (#all >= NP.POOL_CAP or not ns.Auras.Restricted()) then
        return take(nPool)
    end
    local P = NP.NewPlate()
    all[#all + 1] = P
    return P
end

-- The client's visual ------------------------------------------------------------------------------------------------

-- The client sets the alpha of its unit frame again on its own (UNIT_FLAGS on combat entry, UNIT_PHASE, ...). A post
-- hook, installed once per unit frame, puts it back to 0 while a bound plate of ours owns the frame. The client pools
-- these frames, so the ownership follows bind and unbind: owned[unit frame] = our frame.
local owned = setmetatable({}, { __mode = "k" })
local hooked = setmetatable({}, { __mode = "k" })
local keeping = false

local function keepHidden(uf)
    if keeping or not owned[uf] then
        return
    end
    keeping = true
    C.guard(KEY_KEEP, setAlpha, uf, 0)
    keeping = false
end

-- Blizzard's unit frame sets the plate's hit-test points again on setup and on option changes
-- (NamePlateUnitFrameMixin:UpdateHitTestArea): ours go back on top, right after.
local function keepHitArea(uf)
    local P = owned[uf]
    if P and P.bound then
        NP.OnBlizzardHit(P)
    end
end

local function installHook(uf)
    if hooked[uf] then
        return
    end
    hooked[uf] = true
    C.guard(KEY_HOOK, hooksecurefunc, uf, "SetAlpha", keepHidden)
    if type(uf.UpdateHitTestArea) == "function" then
        C.guard(KEY_HITHOOK, hooksecurefunc, uf, "UpdateHitTestArea", keepHitArea)
    end
end

local function restoreBlizzard(P)
    local uf = P.hidden
    P.lateHide = nil
    if uf then
        P.hidden = nil
        if owned[uf] == P then
            owned[uf] = nil
        end
        C.guard(KEY_RESTORE, setAlpha, uf, 1)
    end
end

-- Binding and unbinding ----------------------------------------------------------------------------------------------------

function detach(P)
    if not P.bound then
        return
    end
    P.bound = false
    P.gen = P.gen + 1
    E.ReleaseUnitFrame(P)
    P.registered = nil
    P.ctxKey, P.designId = nil, nil
    restoreBlizzard(P)
    if active[P.unit] == P then
        active[P.unit] = nil
    end
    if byPlate[P.plate] == P then
        byPlate[P.plate] = nil
    end
    if P.hoverPlan then
        P.hoverPlan = nil
        if M.running then
            syncHover() -- (the pass listens only while a bound plate still asks for it)
        end
    end
    NP.UnbindExtras(P)
    NP.ReleaseHit(P)
    P:Hide()
    P:ClearAllPoints()
    P:SetParent(ns.Root)
    -- the pair that ended, while it is still known and before the frame can serve another unit (AnchorAPI.lua)
    if NP.AnchorNotify then
        NP.AnchorNotify(P.unit, P.plate)
    end
    P.unit, P.plate = nil, nil
    nPool = nPool + 1
    pool[nPool] = P
end

-- A frame that failed halfway goes back to the pool in a clean state.
local function release(P)
    if P.bound then
        detach(P)
    else
        nPool = nPool + 1
        pool[nPool] = P
    end
end

-- Stops attaching: both visuals on top of each other would be worse than the client's alone. The frames that exist
-- are detached and the reason shows on the dashboard. Only a reload (or a fixed client) starts again.
function suspend(reason)
    if suspended then
        return
    end
    suspended = true
    M.reason = reason or L("Blizzards Namensplakette lässt sich nicht ausblenden, deshalb bleiben die eigenen aus.",
        "Blizzard's nameplate cannot be hidden, so the own ones stay off.")
    for _, P in pairs(active) do
        detach(P)
    end
end

local lateN, lateFrames, lateGens = 0, {}, {}
local runLate

local function queueLate(P)
    lateN = lateN + 1
    lateFrames[lateN], lateGens[lateN] = P, P.gen
    E.NextFrame(LATE_KEY, runLate)
end

-- Hides the client's visual (a frame that is not there yet gets one more frame), then shows ours.
local function reveal(P, final)
    local uf = P.plate.UnitFrame
    if uf == nil then
        if not final then
            queueLate(P)
            return
        end
        -- shown without hiding the client's visual; the first unit event after its frame exists takes it
        P.lateHide = true
    elseif P.hidden ~= uf then
        restoreBlizzard(P)
        installHook(uf)
        if C.guard(KEY_HIDE, setAlpha, uf, 0) ~= true then
            detach(P)
            if C.broken[KEY_HIDE] then
                suspend()
            end
            return
        end
        P.hidden = uf
        owned[uf] = P
        P.lateHide = nil
    end
    P:Show()
    -- shown now: the place for the anchor is final, the answer of the anchor provider changed
    if NP.AnchorNotify then
        NP.AnchorPlace(P)
        NP.AnchorNotify(P.unit, P.plate)
    end
end

function runLate()
    local n = lateN
    lateN = 0
    for i = 1, n do
        local P, gen = lateFrames[i], lateGens[i]
        lateFrames[i] = nil
        if P.bound and P.gen == gen then
            reveal(P, true)
        end
    end
end

local onPlateEvent

local function bind(P, unit, plate, hostile, mode)
    P.unit, P.plate, P.hostile, P.mode = unit, plate, hostile, mode
    local isPlayer = UnitIsPlayer(unit)
    P.isPlayer = not secret(isPlayer) and isPlayer == true
    P.playerKnown = not secret(isPlayer) and type(isPlayer) == "boolean" -- (the context: a secret answer is unknown, not "npc")
    P.gen = P.gen + 1
    P.bound = true
    active[unit], byPlate[plate] = P, P
    P:SetParent(plate)
    P:ClearAllPoints()
    P:SetPoint("CENTER", plate, "CENTER", 0, 0)
    -- the design the rules give this unit (nothing of the frame's last unit survives; without an enabled rule: nil)
    NP.Context.Rebuild(P)
    NP.HoldName(P, true) -- (a name that needs another row lays the plate out again once, after everything is bound)
    if P.styleVer ~= NP.version or P.styledMode ~= mode or P.styledHostile ~= hostile or P.styledDesign ~= P.designId then
        NP.Style(P)
    else
        NP.ApplyScale(P)
    end
    NP.NoteHoverPlan(P) -- (also for a pooled frame that keeps its look: detach cleared the note)
    -- the tick the unit is assigned: the one moment tainted code may always change the hit-test points
    NP.ApplyHit(P, true)
    E.UnitEvents(P, OWNER, unit, P.eventNames, onPlateEvent)
    P.registered = P.eventNames
    NP.BindExtras(P)
    NP.UpdateAll(P)
    NP.BindWidgets(P)
    NP.HoldName(P, false)
    reveal(P, false)
    return true
end

-- For the anchor provider (AnchorAPI.lua). A plate that is left alone on its arrival goes from "pending" to "native": the
-- subscribers hear of it with the plate this attach already holds (nil when it holds none: a forbidden plate, no plate;
-- the plate is never asked for again, and a forbidden one never at all).
local function left(unit, plate)
    if NP.AnchorNotify then
        NP.AnchorNotify(unit, plate)
    end
end

-- A pair that ended while attach rebound the token or the plate: the notification at its detach saw nothing bound yet, but
-- the pair is "pending" now that another binding stands. Told once more, unless the pair is the binding itself.
local function ended(unit, plate)
    if unit == nil or not NP.AnchorNotify then
        return
    end
    local P, Q = active[unit], byPlate[plate]
    if (P or Q) and P ~= Q then
        NP.AnchorNotify(unit, plate)
    end
end

-- Takes a frame for the unit's plate. Called again for a unit that is already bound (the client re-added it for
-- another unit, or a setting changed): the old binding goes first. `arrival`: the plate is new to the module (not a
-- re-attach after a setting), so a plate that stays unstyled is news for the anchor provider.
function attach(unit, arrival)
    leftWhy = nil
    if suspended then
        leftWhy = "suspended"
        return -- nothing changed for the anchor provider: it said "native" all along
    end
    if C.broken[KEY_HIDE] then
        leftWhy = "broken"
        suspend()
        if arrival then
            left(unit)
        end
        return
    elseif C.broken[KEY_BIND] then
        leftWhy = "broken"
        suspend(REASON_BIND)
        if arrival then
            left(unit)
        end
        return
    end
    local plate = plateFor(unit)
    local stale = active[unit]
    local u1, p1
    if stale then
        u1, p1 = unit, stale.plate
        detach(stale)
    end
    if not plate then
        leftWhy = "no_plate"
        if arrival or p1 ~= nil then
            left(unit)
        end
        ended(u1, p1)
        return
    end
    -- the client moved a pooled unit frame to this plate while another plate of ours still held it
    local uf = plate.UnitFrame
    local holder = uf and owned[uf]
    if holder and holder.plate ~= plate then
        restoreBlizzard(holder)
    end
    stale = byPlate[plate]
    local u2, p2
    if stale then
        u2, p2 = stale.unit, plate
        detach(stale)
    end
    -- the answer for the new pair changed when the plate is new to the module or this attach ended a binding of the token
    -- (on another plate) or of the plate (of another unit): the pair was "pending" before and may not be after
    local changed = arrival or (p1 ~= nil and p1 ~= plate) or u2 ~= nil
    local hostile = isHostile(unit)
    local mode = modeFor(hostile)
    if not mode then
        leftWhy = "style_off"
        if changed then
            left(unit, plate)
        end
        ended(u1, p1)
        ended(u2, p2)
        return
    end
    local P = acquire(hostile)
    if C.guard(KEY_BIND, bind, P, unit, plate, hostile, mode) ~= true then
        leftWhy = "bind_failed"
        local wasBound = P.bound
        release(P)
        if changed and not wasBound then
            left(unit, plate) -- a bound frame told its subscribers when it was detached
        end
        if C.broken[KEY_BIND] then
            suspend(REASON_BIND)
        end
    end
    ended(u1, p1)
    ended(u2, p2)
end

-- Events -----------------------------------------------------------------------------------------------------------------------

local HANDLER = NP.HANDLER

-- A faction change can turn a plate hostile or friendly: the shape changes, otherwise only the colour.
HANDLER.UNIT_FACTION = function(P)
    local hostile = isHostile(P.unit)
    if hostile ~= P.hostile or modeFor(hostile) ~= P.mode then
        attach(P.unit)
    else
        NP.UpdateColor(P)
        if P.nameColorMode == "reaction" then
            NP.UpdateNameColor(P)
        end
    end
end

function onPlateEvent(P, event)
    if P.lateHide and P.plate.UnitFrame ~= nil then
        reveal(P, true)
    end
    local fn = HANDLER[event]
    local gen = P.gen
    if fn then
        fn(P)
    end
    -- the kinds of the plan that listen to the event (nil for every plan without such a kind); a handler may have detached the
    -- plate (UNIT_FACTION): then nothing is sent to the kinds, the plate is no longer bound to the unit of the event
    local dispatch = P.dispatch
    if dispatch and P.bound and P.gen == gen then
        local list = dispatch[event]
        if list then
            NP.RunKinds(P, list, event)
        end
    end
end

-- Global events and messages of the kinds: listened to only while a cached plan needs them. The handler is the same for all of them
-- and walks the bound plates, so an event reaches every plate whose plan holds a listening kind.
local listening, needed = {}, {}
M.listening = listening

-- The hover pass (below) also serves the mouse-pointer effect kind: its event is not registered through the global events but by
-- syncHover, which listens while the setting is on or a cached plan of this version holds a kind that asks for the pointer.
local HOVER_KEY, HOVER_EVENT = "zui_plates_hover", "UPDATE_MOUSEOVER_UNIT"
-- The global events the hover pass owns: a kind that declares one of them gets it through the pass (syncHover, NP.HoverEffects) and
-- not through the normal global dispatch (syncGlobals). `hoverWanted` says whether a cached plan holds such a kind.
local HOVER_OWNED = { [HOVER_EVENT] = true }
local hoverWanted = false

local function dispatchGlobal(event)
    for _, P in pairs(active) do
        local dispatch = P.dispatch
        local list = dispatch and dispatch[event]
        if list then
            NP.RunKinds(P, list, event)
        end
    end
end

local function onGlobal(event)
    if event == "PLAYER_TARGET_CHANGED" then
        NP.TargetPass(dispatchGlobal, event) -- (the parts that ask for the target plate share one answer)
    else
        dispatchGlobal(event)
    end
end

local function syncGlobals()
    NP.Context.Sync() -- (the global events the rules of the book ask for; none without an enabled rule)
    NP.PlanEvents(needed)
    for event in pairs(needed) do
        if not HOVER_OWNED[event] and not listening[event] and E.On(event, onGlobal, M.id) then
            listening[event] = true
        end
    end
    for event in pairs(listening) do
        if not needed[event] then
            E.Off(event, onGlobal)
            listening[event] = nil
        end
    end
    local wanted = NP.Context.WantsHover()
    for event in pairs(HOVER_OWNED) do
        if needed[event] == true then
            wanted = true
        end
    end
    if wanted ~= hoverWanted then
        hoverWanted = wanted
        if M.running then
            syncHover()
        end
    end
end
NP.OnPlanEvents = syncGlobals

-- Only the tokens of the client's plates; the personal resource display (unit "player") is not styled.
local function isPlateUnit(unit)
    return type(unit) == "string" and unit:find("^nameplate%d") ~= nil
end

-- Diagnostics (/zui probe, P-08): what became of a plate the client added. Counts only, no names.
local function notePlate(unit)
    local Checks = ns.ProbeChecks
    if not (Checks and Checks.NotePlate) then
        return
    end
    local plate = plateFor(unit)
    local hostile = isHostile(unit)
    local kind = "hostile"
    if not hostile then
        local isPlayer = UnitIsPlayer(unit)
        kind = (not secret(isPlayer) and isPlayer == true) and "friendlyPlayer" or "friendlyNpc"
    end
    local P = active[unit]
    local hadFrame = plate ~= nil and plate.UnitFrame ~= nil
    Checks.NotePlate(kind, P and P.mode or "left", leftWhy, hadFrame)
    return true
end

local function onAdded(_, unit)
    if isPlateUnit(unit) then
        local fresh = not seen[unit]
        seen[unit] = true
        -- Blizzard has just set fresh hit-test points: whatever was saved for this plate is stale (Click.lua)
        local plate = plateFor(unit)
        if plate then
            NP.ForgetHit(plate)
        end
        attach(unit, fresh)
        C.guard("plates.probe", notePlate, unit)
    end
end

local function onRemoved(_, unit)
    if type(unit) ~= "string" then
        return
    end
    local wasSeen = seen[unit]
    seen[unit] = nil
    local P = active[unit]
    if P then
        detach(P)
    elseif wasSeen and not suspended and NP.AnchorNotify then
        NP.AnchorNotify(unit) -- a plate left alone is gone: "native" became "pending"
    end
end

local function updateTargets()
    for _, P in pairs(active) do
        NP.UpdateTarget(P)
    end
end

local function onTarget()
    NP.TargetPass(updateTargets)
end

-- Hover highlight: the plate under the mouse pointer gets a light outline (the section "mouse" of the bar). The event comes when
-- the pointer moves to another unit; nothing tells when it leaves for the open world, so a check runs every 0.2 s, only while a
-- plate is highlighted.
local hoverRunning = false

local function hoverPass()
    local any = false
    -- the mouse-pointer sections of the plans (Widgets/Effects.lua)
    if NP.HoverEffects and NP.HoverEffects() then
        any = true
    end
    -- and the rules that ask whether the pointer is on the plate (Context.lua; nil while no rule does)
    local ctxHover = NP.Context.hover
    if ctxHover and ctxHover() then
        any = true
    end
    if any and not hoverRunning then
        hoverRunning = true
        E.Every(HOVER_KEY, 0.2, hoverPass)
    elseif not any and hoverRunning then
        hoverRunning = false
        E.Cancel(HOVER_KEY)
    end
end

local function onMouseover()
    hoverPass()
end

-- Whether the plan a bound bar plate shows has a bar with the mouse-pointer section switched on (the plans are immutable: the answer
-- is worked out once per plan).
local hoverKinds = setmetatable({}, { __mode = "k" })

local function planHovers(plan)
    local known = hoverKinds[plan]
    if known == nil then
        known = false
        for _, inst in ipairs(plan.widgets) do
            if inst.enabled and inst.visible and inst.kind == "health" and inst.options.mouse == true then
                known = true
                break
            end
        end
        hoverKinds[plan] = known
    end
    return known
end

-- Called after a plate was styled: the pass is wanted while a bound plate shows a plan that holds such a kind.
function NP.NoteHoverPlan(P)
    local on = P.mode == "bar" and P.plan ~= nil and planHovers(P.plan)
    if (P.hoverPlan or false) ~= on then
        P.hoverPlan = on or nil
        if M.running then
            syncHover()
        end
    end
end

local function hoverByPlan()
    for _, P in pairs(active) do
        if P.hoverPlan then
            return true
        end
    end
    return false
end

-- The event is only listened to while a cached plan holds a section that follows the pointer or a bound plate shows a plan with it.
function syncHover()
    if hoverWanted or hoverByPlan() then
        E.On(HOVER_EVENT, onMouseover, M.id)
    else
        E.Off(HOVER_EVENT, onMouseover)
        hoverRunning = false
        E.Cancel(HOVER_KEY)
    end
end

local function onRaidTarget()
    for _, P in pairs(active) do
        NP.UpdateRaid(P)
    end
end

-- The quest log changed: the marks follow, one pass per frame however many events come.
local function runQuest()
    for _, P in pairs(active) do
        NP.UpdateQuest(P)
    end
    -- the rules that ask about the quest relation follow in the same pass (Context.lua; nil while no rule does)
    local ctxQuest = NP.Context.quest
    if ctxQuest then
        ctxQuest()
    end
end

local function onQuest()
    if next(active) ~= nil then
        E.NextFrame("zui_plates_quest", runQuest)
    end
end

local function onRole()
    for _, P in pairs(active) do
        if P.threatOn then
            NP.UpdateColor(P)
        end
    end
end

-- Restyles a bound frame in place and brings events, cast bar, auras and content up to date.
local function refresh(P)
    -- the settings changed: the book, its rules and the dimensions they need may be others, the pick is made afresh
    if P.styleVer ~= NP.version then
        NP.Context.Rebuild(P)
    end
    -- a restyle (the settings or the detail changed: NP.version moved, or the rules gave the plate another design) lets the kinds go
    -- with the old plan and handles first and binds the new ones afterwards; without one the kinds only get their full Update
    local restyle = P.styleVer ~= NP.version or P.styledDesign ~= P.designId
    if restyle then
        NP.UnbindWidgets(P)
    end
    NP.Style(P)
    NP.NoteHoverPlan(P)
    NP.ApplyHit(P, true)
    if NP.AnchorRestyled then
        NP.AnchorRestyled(P)
    end
    if P.eventNames ~= P.registered then
        E.UnitEvents(P, OWNER, P.unit, P.eventNames, onPlateEvent)
        P.registered = P.eventNames
    end
    NP.BindExtras(P)
    NP.UpdateAll(P)
    if restyle then
        NP.BindWidgets(P)
    else
        NP.UpdateWidgets(P)
    end
end
M.refresh = refresh -- (the tests restyle a plate without a change of the version)

-- The scale changed: every bound plate restyles through the sequence of every restyle.
local function onScale()
    NP.version = NP.version + 1
    NP.Context.Update() -- (the context follows the new version before the plates are styled)
    for _, P in pairs(active) do
        refresh(P)
    end
end

-- The rules gave one bound plate another design (Context.lua): that plate alone is restyled, by the sequence of every restyle.
function NP.RestylePlate(P)
    if P.bound then
        refresh(P)
    end
end

-- After a setting or the performance detail changed: every plate the client shows is restyled, attached or
-- detached as the settings say. Pooled frames restyle when they are next used.
local function reconcile()
    NP.Context.Update() -- (the version moved: the context follows before any plate is styled)
    for unit in pairs(seen) do
        local P = active[unit]
        local hostile = isHostile(unit)
        local mode = (not suspended) and modeFor(hostile) or nil
        if P and mode and P.mode == mode and P.hostile == hostile then
            refresh(P)
        else
            if P then
                detach(P)
            end
            if mode then
                attach(unit)
            end
        end
    end
    syncGlobals()
end

-- A kind's breaker tripped: the plates restyle once on the next frame (the kind is not acquired any more and its elements go).
local function restyleAll()
    if M.running then
        NP.version = NP.version + 1
        reconcile()
    end
end

function NP.KindTripped()
    -- a plate that is detached and reused within this frame must not acquire the kind again: the new version drops it at once
    NP.version = NP.version + 1
    E.NextFrame("zui_plates_kind", restyleAll)
end

-- Plates that exist when the module starts (a reload, or /zui start in the world).
local function getPlates()
    return C_NamePlate.GetNamePlates()
end

local function scan()
    local plates = C.guard(KEY_SCAN, getPlates)
    if type(plates) ~= "table" then
        return
    end
    for i = 1, #plates do
        local unit = C.guard(KEY_SCAN, plateUnit, plates[i])
        if isPlateUnit(unit) then
            local fresh = not seen[unit]
            seen[unit] = true
            attach(unit, fresh)
        end
    end
end

-- Settings of other modules that the plates read (Widgets/Core.lua): the emphasis of enemy casts and the switch of the castbars
-- module that holds it. The plates restyle at once, as on a setting of their own.
local FOREIGN = { ["modules.castbars.emphasizeEnemy"] = true, ["modules.castbars.enabled"] = true }

local function onForeignSetting(_, path)
    if FOREIGN[path] then
        restyleAll()
    end
end

-- Module ---------------------------------------------------------------------------------------------------------------------

function M:OnEnable()
    if type(C_NamePlate) ~= "table" or type(C_NamePlate.GetNamePlateForUnit) ~= "function" then
        error("C_NamePlate.GetNamePlateForUnit is not available")
    end
    if not (self:On("NAME_PLATE_UNIT_ADDED", onAdded) and self:On("NAME_PLATE_UNIT_REMOVED", onRemoved)) then
        error("the client has no NAME_PLATE_UNIT_ADDED / NAME_PLATE_UNIT_REMOVED events")
    end
    -- the module is not "active" in the registry before this function returns, but the scan below already binds and
    -- tells the anchor provider's subscribers: its answers follow this flag
    M.running = true
    for event in pairs(listening) do
        listening[event] = nil -- (the module's own handlers went with the last disable)
    end
    self:On("PLAYER_TARGET_CHANGED", onTarget)
    self:On("RAID_TARGET_UPDATE", onRaidTarget)
    self:On("ZUI_SCALE_CHANGED", onScale)
    self:On("ZUI_ROLE_CHANGED", onRole)
    self:On("QUEST_LOG_UPDATE", onQuest)
    self:On("ZUI_SETTING_CHANGED", onForeignSetting)
    -- the DoT forecast (Dots.lua) is optional: without the service nothing here does anything
    local Dots = ns.Dots
    if Dots and Dots.Widget and NP.DotResolve then
        Dots.ResolvePlate = NP.DotResolve
        self:On("ZUI_DOTS", NP.DotAll)
        Dots.Widget.OnRestyle(NP.DotRestyle)
    end
    NP.Context.Reset() -- (the event owner lost what the context had registered)
    syncHover()
    scan()
    syncGlobals() -- (the cached plans of an unchanged version still need their events)
    NP.ApplyStacking()
    NP.SyncInstance()
end

function M:OnSettings()
    NP.version = NP.version + 1
    reconcile()
    syncHover()
    NP.ApplyStacking()
    NP.SyncInstance()
end

function M:OnTheme()
    for i = 1, #all do
        NP.ResetColors(all[i])
    end
    NP.version = NP.version + 1
    NP.Context.Update()
    for _, P in pairs(active) do
        refresh(P)
    end
    syncGlobals()
end

function M:OnPerf()
    NP.version = NP.version + 1
    reconcile()
end

-- For tests and the diagnostics page.
function M.IsSuspended()
    return suspended
end

function M.PoolSize()
    return nPool
end
