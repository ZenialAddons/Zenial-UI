local ADDON, ns = ...

ns.addonName = ADDON

local GetLocale = GetLocale

-- Picks the German or the English text; every user-facing string goes through here.
function ns.L(de, en)
    if GetLocale() == "deDE" then
        return de
    end
    return en
end

local function readVersion()
    local fn = C_AddOns and C_AddOns.GetAddOnMetadata
    if fn then
        local ok, value = pcall(fn, ADDON, "Version")
        if ok and type(value) == "string" and value ~= "" then
            return value
        end
    end
    return "dev"
end

ns.version = readVersion()

function ns.Print(text)
    local frame = DEFAULT_CHAT_FRAME
    if frame and frame.AddMessage then
        frame:AddMessage("|cffffd000ZENIAL UI|r  " .. text)
    end
end

-- Slash subcommand registry: /zui <name>. Other files register without touching Boot.
local Slash = { commands = {}, order = {} }
ns.Slash = Slash

function Slash.Register(name, fn, helpDe, helpEn)
    name = string.lower(name)
    if not Slash.commands[name] then
        Slash.order[#Slash.order + 1] = name
    end
    Slash.commands[name] = { fn = fn, de = helpDe, en = helpEn }
end

function Slash.Run(name, rest)
    local entry = Slash.commands[string.lower(name)]
    if not entry then
        return false
    end
    entry.fn(rest or "")
    return true
end

-- Calls fn(name, helpText) for every registered subcommand.
function Slash.EachHelp(fn)
    for i = 1, #Slash.order do
        local name = Slash.order[i]
        local entry = Slash.commands[name]
        fn(name, ns.L(entry.de or "", entry.en or entry.de or ""))
    end
end

local api = { version = ns.version }
ZenialUI = api
api._ns = ns

function api.ModuleEnabled(id)
    return ns.Modules ~= nil and ns.Modules.IsActive(id)
end

-- Runs fn through the options addon. Without Core/Options.lua (an update that was only reloaded: the client reads the
-- file lists at start) it prints one line and returns nil.
function ns.OptionsCall(fn)
    if not ns.Options then
        ns.Print(ns.L("ZENIAL UI wurde aktualisiert. Bitte das Spiel komplett neu starten.",
            "ZENIAL UI was updated. Please restart the game."))
        return nil
    end
    return ns.Options.Call(fn)
end

function api.Open(pageId)
    return ns.OptionsCall(function()
        if ns.Config and ns.Config.Open then
            return ns.Config.Open(pageId)
        end
        ns.Print(ns.L("Das Einstellungsfenster ist noch nicht verfügbar.", "The settings window is not available yet."))
    end)
end

function api.Toggle()
    return ns.OptionsCall(function()
        if ns.Config and ns.Config.Toggle then
            return ns.Config.Toggle()
        end
        ns.Print(ns.L("Das Einstellungsfenster ist noch nicht verfügbar.", "The settings window is not available yet."))
    end)
end
