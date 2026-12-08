local ADDON, ns = ...

-- Loader for the LoadOnDemand addon ZenialUI_Options (settings window, wizard, layout editor).
-- Load() reports (true) or (false, reason); Hint() prints exactly one chat line for the last failure.
local Options = {}
ns.Options = Options

local OPTIONS_ADDON = "ZenialUI_Options"
local lastReason

-- ns.C is looked up at call time: Compat.lua loads after this file.

function Options.IsLoaded()
    return ns.optionsLoaded == true
end

local function metadataVersion()
    local api = C_AddOns
    if not (api and api.GetAddOnMetadata) then
        return nil
    end
    return ns.C.guard("options.meta", api.GetAddOnMetadata, OPTIONS_ADDON, "Version")
end

local function isDisabled()
    local api = C_AddOns
    if not (api and api.GetAddOnEnableState) then
        return false
    end
    local state = ns.C.guard("options.state", api.GetAddOnEnableState, OPTIONS_ADDON, UnitName("player"))
    return state == 0
end

function Options.Load()
    if Options.IsLoaded() then
        return true
    end
    local version = metadataVersion()
    if type(version) ~= "string" or version == "" then
        lastReason = "MISSING"
        return false, lastReason
    end
    if isDisabled() then
        lastReason = "DISABLED"
        return false, lastReason
    end
    if version ~= ns.version then
        lastReason = "VERSION"
        return false, lastReason
    end
    local api = C_AddOns
    local loaded, reason = false, nil
    if api and api.LoadAddOn then
        loaded, reason = ns.C.guard("options.load", api.LoadAddOn, OPTIONS_ADDON)
    end
    if not loaded then
        lastReason = type(reason) == "string" and reason or "MISSING"
        return false, lastReason
    end
    lastReason = nil
    return true
end

-- Prints the chat line for `reason` (default: the reason of the last failed Load); nothing without a reason.
function Options.Hint(reason)
    reason = reason or lastReason
    if not reason then
        return
    end
    if reason == "VERSION" then
        ns.Print(ns.L("Die Einstellungen von ZENIAL UI passen nicht zur installierten Version. Bitte ZENIAL UI neu installieren.",
            "The ZENIAL UI settings do not match the installed version. Please reinstall ZENIAL UI."))
        return
    end
    ns.Print(ns.L("Die Einstellungen von ZENIAL UI sind nicht installiert oder deaktiviert (Addon „ZENIAL UI – Einstellungen“).",
        "The ZENIAL UI settings are missing or disabled (addon \"ZENIAL UI – Settings\")."))
end
