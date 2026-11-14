local ADDON, ns = ...

local C, AB = ns.C, ns.AB

-- Cooldown display with secret values. Three stages, each behind its own guard:
--   1. SetCooldownFromDurationObject(C_ActionBar.GetActionCooldownDuration(slot, ignoreGCD), true), driven by
--      the never-secret isActive flag of C_ActionBar.GetActionCooldown(slot)   (marker c: unverified in game)
--   2. C_ActionBar.RegisterActionUIButton(button, slot, cooldown): the client drives the swipe itself  (marker c)
--   3. no swipe at all, and no error
-- Field names and signatures: Blizzard_APIDocumentationGenerated/ActionBarFrameDocumentation.lua and
-- SpellSharedDocumentation.lua (SpellCooldownInfo.isActive is NeverSecret).

local KEY_PRIMARY = "actionbars.cooldown"
local KEY_FALLBACK = "actionbars.cooldown.register"
local KEY_UNREGISTER = "actionbars.cooldown.unregister"

local PRIMARY, FALLBACK, NONE = 1, 2, 3
AB.cdMode = PRIMARY
AB.ignoreGcd = false -- set from showGcd

local function primary(b, slot)
    local info = C_ActionBar.GetActionCooldown(slot)
    if info and info.isActive then
        b.zuiCdOn = true
        b.zuiCd:SetCooldownFromDurationObject(C_ActionBar.GetActionCooldownDuration(slot, AB.ignoreGcd), true)
    elseif b.zuiCdOn then
        b.zuiCdOn = false
        b.zuiCd:Clear()
    end
    return true
end

local function register(b, slot)
    C_ActionBar.RegisterActionUIButton(b, slot, b.zuiCd)
    b.zuiCdRegistered = slot
    return true
end

local function unregister(b)
    C_ActionBar.UnregisterActionUIButton(b)
    b.zuiCdRegistered = nil
    return true
end

function AB.RegisterCooldownUI(b)
    if AB.cdMode ~= FALLBACK or not b.slot then
        return
    end
    if C.broken[KEY_FALLBACK] then
        return
    end
    C.guard(KEY_FALLBACK, register, b, b.slot)
end

function AB.UnregisterCooldownUI(b)
    if b.zuiCdRegistered then
        C.guard(KEY_UNREGISTER, unregister, b)
        b.zuiCdRegistered = nil
    end
end

local function enterFallback()
    local list = AB.list
    for i = 1, #list do
        list[i].zuiCdOn = false
        list[i].zuiCd:Clear()
    end
    AB.cdMode = FALLBACK
    for i = 1, #list do
        local b = list[i]
        if b.zuiLinked then
            AB.RegisterCooldownUI(b)
        end
    end
    if C.broken[KEY_FALLBACK] then
        AB.cdMode = NONE
    end
end

-- Hot path: called for every visible button with an action on ACTIONBAR_UPDATE_COOLDOWN (once per frame).
function AB.UpdateCooldown(b)
    local mode = AB.cdMode
    if mode == PRIMARY then
        local slot = b.slot
        if not slot then
            return
        end
        if not C.broken[KEY_PRIMARY] then
            C.guard(KEY_PRIMARY, primary, b, slot)
        end
        if C.broken[KEY_PRIMARY] then
            enterFallback()
        end
    elseif mode == FALLBACK and C.broken[KEY_FALLBACK] then
        AB.cdMode = NONE
    end
end

-- A button that failed once (below the breaker limit) simply shows no swipe this time; nothing to do here.
-- The swipe look follows the settings: the global cooldown swipe is switched through the duration object.
function AB.SetShowGcd(show)
    AB.ignoreGcd = show ~= true
end
