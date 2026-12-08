local ADDON, ns = ...

local E, DB, Modules, Perf, Situation, Slash = ns.E, ns.DB, ns.Modules, ns.Perf, ns.Situation, ns.Slash
local L, Print = ns.L, ns.Print

E.On("ADDON_LOADED", function(_, name)
    if name == ADDON then
        DB.Validate()
    end
end, "boot")

E.On("PLAYER_LOGIN", function()
    DB.Resolve()
    Perf.Init()
    Situation.Start()
    DB.Adjust.Start() -- the first role and situation: their adjustments apply without a message
    if DB.Char().setupDone then
        Modules.EnableAll()
    elseif not ns.Options then
        Print(L("ZENIAL UI wurde aktualisiert. Bitte das Spiel komplett neu starten.",
            "ZENIAL UI was updated. Please restart the game."))
    else
        local loaded, reason = ns.Options.Load()
        if loaded and ns.Setup and ns.Setup.Begin then
            ns.Setup.Begin()
        elseif reason == "VERSION" then
            ns.Options.Hint("VERSION")
        else
            Print(L("ZENIAL UI ist noch nicht aktiv. Mit /zui start wird die Oberfläche aktiviert.",
                "ZENIAL UI is not active yet. Type /zui start to activate the interface."))
        end
    end
end, "boot")

local function start()
    DB.Char().setupDone = true
    Modules.EnableAll()
    E.Fire("ZUI_SETUP_DONE") -- an open setup wizard closes itself
    Print(L("Die Oberfläche ist aktiviert.", "The interface is now active."))
end

local function safe()
    DB.Char().setupDone = false
    Print(L("Sicherer Start: Beim nächsten Laden bleibt die Blizzard-Oberfläche unverändert. Gib /reload ein.",
        "Safe start: the Blizzard interface is left alone on the next load. Type /reload."))
end

local function profile()
    Print(string.format(L("Aktives Profil: %s", "Active profile: %s"), DB.profileName))
end

local function perf()
    if Perf.recording then
        -- a running measurement owns the profiler; switching it off here would spoil the saved run
        Print(L("Eine Leistungsmessung läuft noch.", "A performance recording is still running."))
        return
    end
    if not Perf.IsProfiling() then
        Perf.SetProfiling(true)
        Print(L("Profiler eingeschaltet. Mit /zui perf erneut aufrufen für die Auswertung.",
            "Profiler on. Run /zui perf again to see the results."))
        return
    end
    local rows = Perf.Stats()
    Print(string.format(L("Profiler: %d Bereiche, %.0f FPS", "Profiler: %d areas, %.0f FPS"), #rows, Perf.Fps() or 0))
    for i = 1, math.min(#rows, 8) do
        local row = rows[i]
        Print(string.format(L("%s: %d Aufrufe, %.3f ms/s, Spitze %.3f ms", "%s: %d calls, %.3f ms/s, peak %.3f ms"),
            row.owner, row.calls, row.msps, row.peak))
    end
    Perf.SetProfiling(false)
end

local function help()
    Print(L("Befehle: /zui (Einstellungen), start, safe, profile, perf, help",
        "Commands: /zui (settings), start, safe, profile, perf, help"))
    Slash.EachHelp(function(name, text)
        Print("/zui " .. name .. "  " .. text)
    end)
end

local BUILTIN = { start = start, safe = safe, profile = profile, perf = perf, help = help }

local function handle(message)
    local command, rest = string.match(message or "", "^%s*(%S*)%s*(.-)%s*$")
    command = string.lower(command)
    if command == "" then
        return ZenialUI.Toggle()
    end
    if BUILTIN[command] then
        return BUILTIN[command](rest)
    end
    if command == "edit" or command == "setup" or (ns.Options and ns.Options.Owns(command)) then
        return ns.OptionsCall(function()
            Slash.Run(command, rest)
        end)
    end
    if not Slash.Run(command, rest) then
        help()
    end
end

SLASH_ZENIALUI1 = "/zui"
SLASH_ZENIALUI2 = "/zenialui"
SlashCmdList["ZENIALUI"] = handle
