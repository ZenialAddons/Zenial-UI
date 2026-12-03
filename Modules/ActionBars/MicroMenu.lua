local ADDON, ns = ...

local C, E, AB = ns.C, ns.E, ns.AB

local max = math.max

-- The micro menu: the buttons Blizzard puts into MicroMenu (Blizzard_MicroMenu/Shared/MicroMenuContainer.lua,
-- MicroMenuMixin:AddButton; each has a layoutIndex) hang below an own holder, a layout item, in a row or a column.
-- MicroMenu and MicroMenuContainer stay where they are, empty. Blizzard's layout only places children of MicroMenu, so
-- it leaves the buttons alone; the OnShow and OnHide of a button (they lay out the container) and a new layout of
-- MicroMenu only ask for a new arrangement here. Parents and anchors change out of combat only. Nothing is written
-- on a Blizzard frame; the former parent of each button is kept here.
-- Blizzard's Layout methods are never called from here (MicroMenu:Layout writes oldGridSettings and dirty from tainted
-- code, which a vehicle bar reads later in combat). So switching the own menu off takes effect after /reload: until then
-- the buttons stay on the holder and everything keeps working (the setting carries the "needs a /reload" note). When the
-- buttons have to go back at once (the gamepad interface, a failed self-check, no MicroMenu), only SetParent is used:
-- they stay where the holder had put them, anchored to it, until the next layout of MicroMenu (any button that shows
-- or hides) anchors them again. A button that Blizzard hides while the empty MicroMenu is shown makes the container
-- 1 by 1: the extra action button area may sit lower in the game (to watch there).

local KEY = "actionbars.micromenu"
local DEFAULT_W, DEFAULT_H = 32, 40 -- MainMenuBarMicroButton (MainMenuBarMicroButtons.xml)

local el = AB.RegisterExtra("micromenu", { w = 383, h = 40 }) -- the largest size: 14 buttons, 5 overlapping
local taken = {}                                              -- the buttons in layoutIndex order
local origin = {}                                             -- button -> the frame it hung below before
local shownHooked = setmetatable({}, { __mode = "k" })
local layoutHooked = false

local function menu()
    local frame = _G.MicroMenu
    return type(frame) == "table" and frame or nil
end

local function setParent(button, parent)
    button:SetParent(parent)
    return true
end

local function children(frame)
    return { frame:GetChildren() }
end

-- The skin follows the buttons: its highlight and panel sit on the holder while the own menu is on.
local function skinChanged()
    local skins = ns.Skins
    if skins and skins.MicroPanel then
        C.guard(KEY .. ".skin", skins.MicroPanel)
    end
end

-- Hooks ----------------------------------------------------------------------------------------------------------------------

local relayout

local function flush()
    E.AfterCombat("zui_ab_micro_layout", relayout)
end

-- OnShow and OnHide of a button, a new layout of MicroMenu, a new world: one arrangement per frame, after combat.
local function changed()
    if el.active then
        E.NextFrame("zui_ab_micro", flush)
    end
end

local function hookShown(button)
    if shownHooked[button] or type(button.HookScript) ~= "function" then
        return
    end
    shownHooked[button] = true
    C.guard(KEY .. ".hook", function()
        button:HookScript("OnShow", changed)
        button:HookScript("OnHide", changed)
        return true
    end)
end

local function hookLayout(frame)
    if layoutHooked or type(_G.hooksecurefunc) ~= "function" or type(frame.Layout) ~= "function" then
        return
    end
    layoutHooked = C.guard(KEY .. ".hook.layout", function()
        _G.hooksecurefunc(frame, "Layout", changed)
        return true
    end) == true
end

-- Taking the buttons ----------------------------------------------------------------------------------------------------------

local function insert(button, index)
    local at = #taken + 1
    for i = 1, #taken do
        if taken[i].layoutIndex > index then
            at = i
            break
        end
    end
    table.insert(taken, at, button)
end

-- Every child of MicroMenu that has a layoutIndex goes below the holder. Out of combat only.
local function take()
    local frame = menu()
    if not frame or type(frame.GetChildren) ~= "function" then
        return
    end
    local list = C.guard(KEY .. ".scan", children, frame)
    if not list then
        return
    end
    for i = 1, #list do
        local button = list[i]
        local index = button.layoutIndex
        if not origin[button] and type(index) == "number" and not C.secret(index)
            and C.guard(KEY .. ".parent", setParent, button, el.holder) == true then
            origin[button] = frame
            insert(button, index)
            hookShown(button)
            AB.ExtraHook(el, button)
        end
    end
end

-- Arrangement -----------------------------------------------------------------------------------------------------------------

local function measure(button)
    local w, h = button:GetWidth(), button:GetHeight()
    if type(w) ~= "number" or C.secret(w) or w <= 0 then
        w = DEFAULT_W
    end
    if type(h) ~= "number" or C.secret(h) or h <= 0 then
        h = DEFAULT_H
    end
    return w, h
end

-- The shown buttons in a row or a column from the top left of the holder. Returns the size they take. In the menu block
-- (AB.MenuBlock) the row keeps room above it for the line of the bag bar and spreads its gaps to the width of the block.
local function place()
    local cfg = AB.Cfg("micromenu")
    local horizontal = cfg.orientation ~= "vertical"
    local gap = ns.Pixel.snap(cfg.spacing)
    local holder = el.holder
    local block = AB.MenuBlock
    local count, natural, rowH = 0, 0, 0
    if horizontal then
        for i = 1, #taken do
            if taken[i]:IsShown() then
                count = count + 1
                local w, h = measure(taken[i])
                natural = natural + w + (count > 1 and gap or 0)
                rowH = max(rowH, h)
            end
        end
        if block and count > 0 then
            natural = block.Report("micromenu", natural, rowH)
        end
    end
    local extra = (horizontal and block) and block.Spread(count, natural) or 0
    local top = (horizontal and block) and block.LineTop() or 0
    local prev, along, across, k = nil, 0, 0, 0
    for i = 1, #taken do
        local button = taken[i]
        if button:IsShown() then
            local w, h = measure(button)
            local step = prev and (horizontal and block and block.Gap(gap, extra, k) or gap) or 0
            button:ClearAllPoints()
            if not prev then
                button:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, -top)
            elseif horizontal then
                button:SetPoint("TOPLEFT", prev, "TOPRIGHT", step, 0)
            else
                button:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -gap)
            end
            if horizontal then
                along, across = along + w + step, max(across, h)
            else
                along, across = along + h + (prev and gap or 0), max(across, w)
            end
            prev, k = button, k + 1
        end
    end
    if not prev then
        return DEFAULT_W, DEFAULT_H
    end
    if horizontal then
        return along, across + top
    end
    return across, along
end

-- Out of combat only.
function relayout()
    if not el.active then
        return
    end
    take()
    local w, h = C.guard(KEY .. ".layout", place)
    if type(w) ~= "number" then
        return
    end
    w, h = max(ns.Pixel.snap(w), 1), max(ns.Pixel.snap(h), 1)
    if w ~= el.w or h ~= el.h then
        el.w, el.h = w, h
        ns.Layout.Register("micromenu", AB.ExtraSpec("micromenu", w, h))
    end
end
el.relayout = relayout

-- Off ---------------------------------------------------------------------------------------------------------------------------

-- The buttons back below MicroMenu (SetParent only; see the top). Out of combat only.
function el.release()
    if not el.active then
        return
    end
    el.active, el.hovered = false, false
    for i = #taken, 1, -1 do
        local button = taken[i]
        C.guard(KEY .. ".parent", setParent, button, origin[button])
        origin[button] = nil
        taken[i] = nil
    end
    AB.ExtraAlpha(el)
    skinChanged()
end

-- Applies the settings. Out of combat only (callers go through AB.Defer or E.AfterCombat).
function el.apply()
    local cfg = AB.Cfg("micromenu")
    local frame = menu()
    if not (cfg and not AB.passive and frame) then
        el.release()
        return
    end
    if cfg.enabled ~= true and not el.active then
        return -- off: nothing was taken; switched off while on, it stays as it is until the next /reload
    end
    if not el.holder then
        el.holder = ns.Layout.Register("micromenu", AB.ExtraSpec("micromenu", el.w, el.h))
    end
    local fresh = not el.active
    el.active = true
    hookLayout(frame)
    relayout()
    AB.ExtraAlpha(el)
    if fresh then
        skinChanged()
    end
end

function el.events(module)
    module:On("PLAYER_ENTERING_WORLD", changed)
end

-- The holder while the own menu is on; the skin of the micro menu asks for it.
function AB.MicroHolder()
    if el.active then
        return el.holder
    end
end
