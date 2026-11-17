local ADDON, ns = ...

local C, UF = ns.C, ns.UF

local UnitExists = UnitExists

-- Editor and preview for the unit frames (ARCHITECTURE "Editor and preview"). Frames of units that do not
-- exist are shown and filled with plain fake data through the elements' Preview functions; the real update
-- path never sees fake data. Everything here runs out of combat, except the way back, which also runs
-- synchronously in the PLAYER_REGEN_DISABLED handler (protected calls still work there).
local PM = { editorOpen = false, shown = 0 }
UF.PreviewMode = PM

local KIND = { target = "target", targettarget = "target", focus = "focus", focustarget = "focus", pet = "pet" }

local function kindOf(frame)
    if frame.zuiBoss then
        return "boss"
    end
    return KIND[frame.zuiKey]
end

-- Used when ns.Preview is not available: just enough to see the frame.
local fallback = {}
local function fakeFor(key)
    local fake = ns.Preview and ns.Preview.Unit and ns.Preview.Unit(key)
    if fake then
        -- the preview shows every kind of mob once: target elite, focus rare, bosses boss (Layout/Preview.lua), and the
        -- target of the target a rare elite
        if key == "targettarget" and (fake.classification == nil or fake.classification == "normal") then
            fake.classification = "rareelite"
        end
        return fake
    end
    fake = fallback[key]
    if not fake then
        fake = { name = key, class = "MAGE", level = 60, role = "NONE", health = 0.7, power = 0.5, powerType = "MANA",
            dead = false, offline = false, threat = 0, incomingHeal = 0.1, classification = "normal",
            hostile = key ~= "pet" }
        fallback[key] = fake
    end
    return fake
end

local function recount(frames)
    local n = 0
    for i = 1, #frames do
        if frames[i].zuiPreview then
            n = n + 1
        end
    end
    PM.shown = n
    ns.Visibility.RefreshAll() -- a frame with a preview is fully visible
end

-- Brings every frame in line with the preview state: preview when wanted, real data otherwise.
function PM.Sync(frames)
    local active = ns.Preview and ns.Preview.active
    local on = active ~= nil or PM.editorOpen
    local combat = C.inCombat()
    for i = 1, #frames do
        local frame = frames[i]
        local kind = kindOf(frame)
        local want = on and kind ~= nil and not combat and not frame.zuiSuspended
            and (active == nil or active[kind] == true) and not UnitExists(frame.unit)
        if want then
            UF.SetPreview(frame, fakeFor(frame.zuiKey))
        elseif frame.zuiPreview then
            UF.SetPreview(frame, nil)
        end
    end
    recount(frames)
end

-- Combat starts: real data and the unit watch come back at once.
function PM.Stop(frames)
    for i = 1, #frames do
        if frames[i].zuiPreview then
            UF.SetPreview(frames[i], nil)
        end
    end
    PM.shown = 0
    ns.Visibility.RefreshAll()
end
