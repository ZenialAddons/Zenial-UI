-- Entry points for the shared ZENIAL launcher (Options -> AddOns entry and minimap hub icon).
-- ZenialUI does not depend on this file or on Launcher.lua; without them it behaves the same.
local _, ns = ...
ns.LauncherSpec = {
    openSettings = function()
        -- The settings window of /zui; never closes a window that is already open.
        local api = _G.ZenialUI
        if type(api) == "table" and type(api.Open) == "function" then api.Open() end
    end,
    openWizard = function()
        ns.Options.Call(function()
            local setup = ns.Setup
            if type(setup) == "table" and type(setup.Begin) == "function" then setup.Begin() end
        end)
    end,
}
