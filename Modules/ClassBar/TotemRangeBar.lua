local ADDON, ns = ...

local C, E, TR = ns.C, ns.E, ns.TotemRange

local guard, secret = C.guard, C.secret

-- The out-of-range outline on Blizzard's totem bar (MultiCastActionBarFrame, positioned by ActionBars/TotemBar.lua).
-- Per slot an own frame without mouse input, parented to UIParent and anchored over MultiCastSlotButtonN (the buttons
-- are protected: nothing is ever written on them). Slot button i shows the totem slot SHAMAN_TOTEM_PRIORITIES[i]
-- (MultiCastActionBarFrame.lua, TotemActionBarMixin:Update). The frames are created and anchored out of combat; in
-- combat only their alpha changes: it is the client's own secret boolean of the totem slot (SetAlphaFromBoolean), so a
-- slot without a totem shows nothing, and 0 while the bar or the button is hidden. Show and Hide of the frames are
-- never used.
local OWNER = "classbar.totemrange.bar"
local Bar = {}
TR.Bar = Bar

local overlays, hooked, on = {}, false, false

local function slotCount()
    local n = _G.MAX_TOTEMS
    if type(n) ~= "number" or n < 1 then
        return 4
    end
    return n > 6 and 6 or n
end

local function totemSlot(i)
    local priorities = _G.SHAMAN_TOTEM_PRIORITIES
    local slot = type(priorities) == "table" and priorities[i]
    return type(slot) == "number" and slot or i
end

local function barFrame()
    local frame = _G.MultiCastActionBarFrame
    return type(frame) == "table" and frame or nil
end

local function refreshOne(o)
    local frame, button = barFrame(), o.button
    local visible = on and frame ~= nil and frame:IsShown() and button:IsShown()
    if not visible then
        o.frame:SetAlpha(0)
        return
    end
    local have = guard("classbar.totemrange.bar.info", _G.GetTotemInfo, o.slot)
    if secret(have) then
        o.frame:SetAlphaFromBoolean(have, C.ALPHA_ON, C.ALPHA_OFF)
    else
        o.frame:SetAlpha(have and C.ALPHA_ON or C.ALPHA_OFF)
    end
end

function Bar.Refresh()
    for i = 1, #overlays do
        refreshOne(overlays[i])
    end
end

local function hookBar(frame)
    if hooked or type(frame.HookScript) ~= "function" then
        return
    end
    hooked = true
    guard("classbar.totemrange.bar.hook", function()
        frame:HookScript("OnShow", Bar.Refresh)
        frame:HookScript("OnHide", Bar.Refresh)
    end)
end

-- Creates the missing frames. Out of combat only (anchoring to a protected button); a call in combat waits.
function Bar.Ensure()
    if not on then
        return
    end
    if C.inCombat() then
        E.AfterCombat("zui_totemrange_bar", Bar.Ensure)
        return
    end
    local frame = barFrame()
    if not frame then
        return
    end
    hookBar(frame)
    local known = {}
    for i = 1, #overlays do
        known[overlays[i].index] = true
    end
    for i = 1, slotCount() do
        local button = _G["MultiCastSlotButton" .. i]
        if not known[i] and type(button) == "table" then
            local f = CreateFrame("Frame", nil, UIParent)
            f:EnableMouse(false)
            f:SetFrameStrata(button:GetFrameStrata())
            f:SetFrameLevel(button:GetFrameLevel() + 5)
            f:SetAllPoints(button)
            f:SetAlpha(0)
            local slot = totemSlot(i)
            overlays[#overlays + 1] = { index = i, slot = slot, frame = f, button = button, mark = TR.NewMark(f, slot) }
        end
    end
    Bar.Refresh()
end

function Bar.Start()
    on = true
    E.On("PLAYER_TOTEM_UPDATE", Bar.Refresh, OWNER)
    E.On("PLAYER_REGEN_ENABLED", Bar.Ensure, OWNER)
    E.On("PLAYER_ENTERING_WORLD", Bar.Ensure, OWNER)
    Bar.Ensure()
end

function Bar.Stop()
    on = false
    E.Off("PLAYER_TOTEM_UPDATE", Bar.Refresh)
    E.Off("PLAYER_REGEN_ENABLED", Bar.Ensure)
    E.Off("PLAYER_ENTERING_WORLD", Bar.Ensure)
    Bar.Refresh()
end

function Bar.Overlays()
    return overlays
end
