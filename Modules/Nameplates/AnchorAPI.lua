local ADDON, ns = ...

local C, NP = ns.C, ns.NP

local type, pcall = type, pcall
local CreateFrame = CreateFrame

-- The optional public provider ZenialUI.NameplateAnchor (contract v1): tells another addon where the right visual edge of
-- a ZENIAL UI nameplate is, so that it can put its own card there, and when that answer changes. Read-only; ZENIAL UI
-- does not depend on any consumer and works the same without one.
--
-- Get answers from ZENIAL UI's own state only (NP.M and the plate frames). It never asks the client's plate anything and
-- never measures it: the plate frame is only an anchor, and so is the 1 x 1 frame below, a child of our plate frame at
-- its right edge plus the extent the layout drew there (P.extR). Being a child it follows the plate's scale, the enlarged
-- target and every restyle without any code of its own.
--
-- The answer of Get for a pair (unit token, client plate) is one of
--   "zenial", frame, generation  ZENIAL UI shows its plate for exactly this pair
--   "native", nil, 0             ZENIAL UI draws nothing of its own for it
--   "pending", nil, generation   in transition: the arrival is not handled yet, the frame is bound but not shown yet, or
--                                the pair is not the current binding; the consumer waits for the callback and asks again
-- The generation is the plate frame's binding counter (P.gen); it only means something together with the pair.
--
-- Callbacks: callback(unitToken, nativePlate) comes after every change of the answer for that pair and after the right
-- edge or the scale of a shown plate changed. nativePlate is nil when ZENIAL UI holds no reference to the plate (a plate it
-- never asked for: a forbidden one, or one that is already gone); the consumer then asks again by its unit token. ZENIAL UI
-- never requests a forbidden plate, and a plate that arrives only through a FORBIDDEN_NAME_PLATE_* event is never seen by
-- the module: it stays "pending" and no callback comes for it, so a consumer cannot hold such a pair.

local MAX_LOGGED = 3
local KEY = "plates.anchor"

local subs = {}      -- handles, in subscription order; a handle is { fn = callback }
local depth = 0      -- > 0 while callbacks run: removals wait until the loop is done
local dirty = false  -- a handle was removed while callbacks ran
local logged = 0

local Anchor = { version = 1 }

-- The anchor frame of a plate frame. Created with the plate so that no bind depends on it.
function NP.AnchorCreate(P)
    local a = CreateFrame("Frame", nil, P)
    a:SetSize(1, 1)
    a:SetPoint("RIGHT", P, "RIGHT", 0, 0)
    P.anchor = a
end

-- Puts the anchor at the right edge of what the plate draws. True when that edge moved relative to the native plate: the
-- extent changed, or the scale the plate was given did (the offset is in the plate's own units).
function NP.AnchorPlace(P)
    local a = P.anchor
    if not a then
        return false
    end
    local extent, scale = P.extR or 0, P.appliedScale -- what NP.ApplyScale gave the plate; the frame is not read
    if P.anchorExt == extent and P.anchorScale == scale then
        return false
    end
    -- a new scale needs no new point: the offset is in the plate's own units and scales with it
    if P.anchorExt ~= extent then
        a:SetPoint("RIGHT", P, "RIGHT", extent, 0)
    end
    P.anchorExt, P.anchorScale = extent, scale
    return true
end

local function compact()
    local n = 0
    for i = 1, #subs do
        local h = subs[i]
        if h.fn then
            n = n + 1
            subs[n] = h
        end
    end
    for i = #subs, n + 1, -1 do
        subs[i] = nil
    end
    dirty = false
end

-- Tells the subscribers that the answer of Get for (unitToken, nativePlate) may have changed. An invalidation only: they
-- call Get again. Each callback runs isolated; nothing is allocated while nobody listens.
function NP.AnchorNotify(unitToken, nativePlate)
    local n = #subs
    if n == 0 then
        return
    end
    depth = depth + 1
    for i = 1, n do
        local fn = subs[i].fn
        if fn then
            local ok, err = pcall(fn, unitToken, nativePlate)
            if not ok and logged < MAX_LOGGED then
                logged = logged + 1
                pcall(C.LogFailure, KEY, err) -- the log itself must not break the loop (tostring of a foreign error)
            end
        end
    end
    depth = depth - 1
    if depth == 0 and dirty then
        compact()
    end
end

-- After a restyle or a scale change of a bound plate that is shown: the subscribers hear of it only when the anchor really
-- moved, so a setting that leaves the right edge and the scale alone costs them nothing.
function NP.AnchorRestyled(P)
    if P.bound and P:IsShown() and NP.AnchorPlace(P) then
        NP.AnchorNotify(P.unit, P.plate)
    end
end

local function status(unitToken, nativePlate)
    if type(unitToken) ~= "string" or unitToken:find("^nameplate%d") == nil then
        return "native", nil, 0
    end
    local kind = type(nativePlate)
    if kind ~= "table" and kind ~= "userdata" then
        return "native", nil, 0
    end
    local M = NP.M
    -- a module that was switched off but needs a reload still shows its plates: what is really shown counts
    -- M.running, not the registry's "active": the registry sets that only after OnEnable, whose scan already binds plates
    if not M or not M.running or M.IsSuspended() then
        return "native", nil, 0
    end
    local P, Q = M.bound[unitToken], M.byPlate[nativePlate]
    if P or Q then
        if P == Q and P.bound then
            if P:IsShown() and P.anchor then
                return "zenial", P.anchor, P.gen
            end
            return "pending", nil, P.gen
        end
        return "pending", nil, 0
    end
    if M.seen[unitToken] then
        return "native", nil, 0
    end
    return "pending", nil, 0
end

function Anchor.Get(unitToken, nativePlate)
    local ok, a, b, c = pcall(status, unitToken, nativePlate)
    if ok then
        return a, b, c
    end
    return "native", nil, 0
end

function Anchor.Subscribe(callback)
    if type(callback) ~= "function" then
        return nil
    end
    local handle = { fn = callback }
    subs[#subs + 1] = handle
    return handle
end

function Anchor.Unsubscribe(handle)
    if type(handle) ~= "table" or handle.fn == nil then
        return
    end
    for i = 1, #subs do
        if subs[i] == handle then
            handle.fn = nil
            if depth > 0 then
                dirty = true
            else
                table.remove(subs, i)
            end
            return
        end
    end
end

NP.Anchor = Anchor
if type(ZenialUI) == "table" then
    ZenialUI.NameplateAnchor = Anchor
end
