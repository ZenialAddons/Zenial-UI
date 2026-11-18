local ADDON, ns = ...

local AB = ns.AB

-- The leave-vehicle button: MainMenuBarVehicleLeaveButton (Blizzard_ActionBar/Shared/VehicleLeaveButton.xml, 32x32)
-- stays Blizzard's own (showing, click, tooltip); ZenialUI only positions and scales it, as a layout item. The button is an
-- Edit Mode system, so the generic helper ns.Systems (Layout/Systems.lua) does the work with the originals Edit Mode keeps
-- (SetPointBase, ClearAllPointsBase, SetScaleBase) and gives Blizzard's points back when the setting goes off.
-- In this client the button is one of EditModeUtil.GetBottomActionBars() (Blizzard_EditMode/Camelot/EditModeUtil.lua), and
-- EditModeManagerFrameMixin:UpdateBottomActionBarPositions (Blizzard_EditMode/Shared/EditModeManager.lua) anchors it again
-- on every show and hide of the button (EditModeVehicleLeaveButtonSystem_OnShow and _OnHide call UpdateActionBarLayout);
-- ApplySystemAnchor of Edit Mode does it as well. A post-hook of each puts the own anchor back, at once when the button is
-- not protected, else after combat.

AB.vehicleSystem = ns.Systems.New({
    id = "vehicleleave",
    key = "actionbars.vehicleleave",
    group = "actionbars",
    title = AB.VehicleTitle(),
    place = AB.VEHICLE_PLACE,
    size = { 32, 32 },
    scalable = true,
    corner = "CENTER",
    path = "modules.actionbars.vehicleleave.enabled",
    -- ZenialUI owns the button's place exactly when it took the button from Blizzard's main bar (Blizzard.lua:
    -- AB.FreeVehicleButton). With the gamepad interface (the module is passive) or when bar 1 is never hidden, the button
    -- stays where Blizzard has it, so there is nothing to find.
    find = function()
        local button = _G.MainMenuBarVehicleLeaveButton
        if type(button) == "table" and AB.vehicleButtonFreed == true then
            return button
        end
        return nil
    end,
    hooks = {
        { target = function() return _G.MainMenuBarVehicleLeaveButton end, name = "ApplySystemAnchor" },
        { target = function() return _G.EditModeManagerFrame end, name = "UpdateBottomActionBarPositions" },
    },
})
