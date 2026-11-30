local ADDON, ns = ...

local C, AB, L = ns.C, ns.AB, ns.L

-- Silences Blizzard's main and multi action bars once the replacement stands, through ns.Blizz.Silence (drop the
-- bar's own events, re-parent it to a hidden frame, hide it through HideBase). Protected frames are involved, so out
-- of combat only.
--
-- The pet and stance bars have their own file (Special.lua: AB.HideBlizzardSpecial).
-- Left alone on purpose: totem, possess, extra action, override and vehicle bars, the micro menu, the
-- bags bar, the status tracking bars and everything of Edit Mode. No Blizzard function is called and no field is
-- written on a Blizzard frame. The buttons inside the hidden bars are not touched either: Blizzard's shared event
-- frames keep updating them while the bars are hidden (their range registration ends with OnHide).
--
-- One child of the main bar is kept: the leave-vehicle button (AB.FreeVehicleButton below).

AB.blizzardHidden = false

-- Blizzard's leave-vehicle button (MainMenuBarVehicleLeaveButton, Blizzard_ActionBar/Shared/VehicleLeaveButton.xml) is a
-- child of MainActionBar and would vanish with it. It is the only way out of a vehicle without a bar of its own and the
-- early landing on a flight, so it moves below UIParent before the bars go. Showing, the click and the tooltip stay
-- Blizzard's. The place is a layout item of ZenialUI while modules.actionbars.vehicleleave.enabled is on
-- (VehicleLeave.lua), Blizzard's (Edit Mode) otherwise; SetParent is none of Edit Mode's overrides
-- (EditModeSystemMixin:OnSystemLoad).
-- A button that is shown below an invisible parent would become visible by the move and run its OnShow (Edit Mode's
-- bar stack) from addon code: that case waits until Blizzard has hidden the button (Module.lua asks again).
AB.vehicleButtonFreed = false

local function moveVehicleButton(button)
    button:SetParent(UIParent)
    return true
end

-- Returns true once the button hangs below UIParent. Out of combat only.
function AB.FreeVehicleButton()
    if AB.vehicleButtonFreed or C.inCombat() then
        return AB.vehicleButtonFreed
    end
    local button = _G.MainMenuBarVehicleLeaveButton
    if type(button) ~= "table" or type(button.SetParent) ~= "function" or type(button.IsShown) ~= "function"
        or type(button.IsVisible) ~= "function" then
        return false
    end
    if button:IsShown() and not button:IsVisible() then
        return false
    end
    AB.vehicleButtonFreed = C.guard("actionbars.blizzard.vehicle", moveVehicleButton, button) == true
    if AB.vehicleButtonFreed and AB.vehicleSystem then
        -- the layout item could not find the button before: it picks it up now
        AB.vehicleSystem.Refresh()
    end
    return AB.vehicleButtonFreed
end

-- Does what the bars were promised to be: the expected buttons exist with their slot attributes, and the main bar
-- has its paging driver. Returns true, or false and the reason.
function AB.SelfCheck()
    local enabled = 0
    for n = 1, AB.NUM_BARS do
        local cfg = AB.Cfg(n)
        if cfg and cfg.enabled then
            enabled = enabled + 1
            local bar = AB.bars[n]
            if not bar or not bar.header then
                return false, string.format(L("Leiste %d wurde nicht erzeugt.", "Bar %d was not created."), n)
            end
            local _, _, _, _, _, _, count = AB.Geometry(cfg)
            if #bar.buttons < count then
                return false, string.format(L("Leiste %d hat nur %d von %d Tasten.", "Bar %d has %d of %d buttons."),
                    n, #bar.buttons, count)
            end
            for i = 1, count do
                local b = bar.buttons[i]
                if b:GetName() ~= "ZenialUIBar" .. n .. "Button" .. i or b:GetID() ~= i
                    or b:GetAttribute("type") ~= "action" or type(b:GetAttribute("actionpage")) ~= "number" then
                    return false, string.format(L("Taste %d der Leiste %d hat keine Belegung.",
                        "Button %d of bar %d has no assignment."), i, n)
                end
            end
            if n == 1 and not (bar.header.zuiPageDriver and bar.header:GetAttribute("_onstate-page")) then
                return false, L("Leiste 1 hat keinen Seitenwechsel.",
                    "Bar 1 has no paging.")
            end
        end
    end
    local ok, why = AB.SpecialSelfCheck()
    if not ok then
        return false, why
    end
    return true, nil, enabled
end

local function silence(name)
    local frame = _G[name]
    if type(frame) ~= "table" or type(frame.SetParent) ~= "function" then
        return false
    end
    -- the bars are Edit Mode action bars: they carry HideBase, which ns.Blizz.Silence uses instead of Hide
    return ns.Blizz.Silence(frame, "actionbars.blizzard", { name = name })
end

AB.blizzardBars = {} -- n -> true while Blizzard's bar n is silenced

-- Matches Blizzard's bars to the replacements: a bar is silenced while its own bar stands (enabled, built, passed the
-- self-check, not passive) and is given back when that stops (bar off, gamepad interface). Returns the number of bars
-- silenced now. Never in combat: callers use E.AfterCombat.
function AB.HideBlizzard()
    if C.inCombat() or not AB.barsChecked then
        return 0
    end
    local count = 0
    for n = 1, AB.NUM_BARS do
        local bar = AB.bars[n]
        local frame = _G[AB.BARS[n].blizzard]
        if bar and bar.active and not AB.passive then
            if not AB.blizzardBars[n] then
                if not AB.blizzardHidden then
                    AB.FreeVehicleButton() -- first: while the main bar is still its visible parent
                end
                if silence(AB.BARS[n].blizzard) then
                    AB.blizzardBars[n] = true
                    AB.blizzardHidden = true
                    count = count + 1
                end
            end
        elseif AB.blizzardBars[n] then
            if type(frame) == "table" then
                ns.Blizz.Unsilence(frame)
            end
            AB.blizzardBars[n] = nil
        end
    end
    return count
end
