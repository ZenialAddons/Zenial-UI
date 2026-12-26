local ADDON, ns = ...

-- /zui probe: runs the diagnostics checks (ProbeChecks.lua, ProbeContext.lua) and keeps the results in
-- ZenialUIDB.probe for the developer to read from disk. No personal data is stored.

local C, E, L, Print = ns.C, ns.E, ns.L, ns.Print
local Checks = ns.ProbeChecks
local Startup = ns.ProbeStartup
local counters = Checks.counters

local Probe = {}
ns.Probe = Probe

local VERSION = 1
local MAX_CONTEXTS = 16
local COMBAT_DELAY = 2
local REST_DELAY = 1
local STARTUP_DELAY = 2
local OWNER = "probe"

local type, pairs, pcall = type, pairs, pcall
local lower, match, format, sub = string.lower, string.match, string.format, string.sub

local doneKeys = {} -- contexts already probed automatically in this session
local pendingCombat, pendingRest = false, false
local startupRun
local frame, notifyFrame, castFrame
local keyDirty, cachedKey = true, nil

local function now()
    if GetServerTime then
        return GetServerTime()
    end
    return GetTime()
end

-- True while the probe listeners run in this session (the saved flag is used up at the login, see below).
local sessionOn = false

local function autoOn()
    local db = ZenialUIDB
    return sessionOn or (type(db) == "table" and type(db.global) == "table" and db.global.probeAuto == true)
end

local function flagOn()
    local db = ZenialUIDB
    return type(db) == "table" and type(db.global) == "table" and db.global.probeAuto == true
end

local function textOf(v)
    if type(v) == "string" then
        return string.sub(v, 1, 20)
    end
    if type(v) == "number" then
        return v
    end
    return nil
end

-- The stored table, created or reset when missing or of another version.
local function store()
    local db = ZenialUIDB
    if type(db) ~= "table" then
        return nil
    end
    local p = db.probe
    if type(p) ~= "table" then
        p = {}
        db.probe = p
    end
    if p.v ~= VERSION or type(p.contexts) ~= "table" then
        for key in pairs(p) do
            if key ~= "ui" and key ~= "failures" and key ~= "broken" and key ~= "dotTexts" and key ~= "frames" and key ~= "weaponProc" then
                -- kept: the window dump (ProbeFrames.lua), measurements of the settings window (Config/WindowScroll.lua) and the saved failure log
                p[key] = nil
            end
        end
        p.v, p.contexts = VERSION, {}
    end
    local version, build, _, interface = GetBuildInfo()
    p.build = { version = textOf(version), build = textOf(build), interface = textOf(interface) }
    local okClass, _, class = pcall(UnitClass, "player")
    class = okClass and C.plain(class) or nil
    p.class = type(class) == "string" and match(class, "^%u+$") and class or nil
    return p
end

-- For ProbeMeter.lua, which stores its samples beside the contexts.
Probe.Store = store

local function contextKey()
    local situation = ns.Situation and ns.Situation.current or "solo"
    local _, kind = C.guard("probe.instance", IsInInstance)
    if type(kind) ~= "string" or not match(kind, "^%a+$") then
        kind = "none"
    end
    return situation .. "/" .. kind .. "/" .. (C.inCombat() and "combat" or "rest")
end

local function startupSample()
    local ok, sample = pcall(Startup.Sample)
    sample = ok and sample or { error = true }
    sample.time = now()
    return sample
end

local function startupStore(p)
    if type(p.startup) ~= "table" then
        p.startup = {}
    end
    return p.startup
end

-- Returns the number of checks run and failed.
function Probe.RunStatic()
    local p = store()
    if not p then
        return 0, 0
    end
    local run = Checks.NewRun()
    Checks.Static(run)
    p.static = { time = now(), results = run.results }
    return run.n, run.failed
end

local function trim(contexts)
    local count = 0
    for _ in pairs(contexts) do
        count = count + 1
    end
    while count > MAX_CONTEXTS do
        local oldest, oldestSeq
        for key, entry in pairs(contexts) do
            if oldestSeq == nil or entry.seq < oldestSeq then
                oldest, oldestSeq = key, entry.seq
            end
        end
        contexts[oldest] = nil
        count = count - 1
    end
end

function Probe.RunContext(key)
    local p = store()
    if not p then
        return 0, 0
    end
    if not key then
        startupStore(p).manual = startupSample()
        key = contextKey()
    end
    local run = Checks.NewRun()
    run.key = key
    Checks.Context(run)
    local seq = 0
    for _, entry in pairs(p.contexts) do
        if type(entry.seq) == "number" and entry.seq > seq then
            seq = entry.seq
        end
    end
    p.contexts[key] = { time = now(), seq = seq + 1, results = run.results }
    Checks.catalogue.Stored(key)
    trim(p.contexts)
    return run.n, run.failed
end

function Probe.Clear()
    local p = store()
    if p then
        p.static = nil
        p.startup = nil
        p.meter = nil
        p.contexts = {}
    end
    startupRun = nil
    if ns.ProbeMeter then
        ns.ProbeMeter.Clear()
    end
    for key in pairs(doneKeys) do
        doneKeys[key] = nil
    end
    Checks.notify.Reset()
    Checks.catalogue.Reset()
end

-- Failure log -------------------------------------------------------------------------------------------------

local MAX_SAVED_FAILURES = 40
local MAX_ERR = 200

-- The session's failure log (C.failures) and the keys the guard switched off, written into the saved data on logout
-- and /reload so they can be sent. Deduplicated by key and message, newest last.
local function saveFailures()
    local p = store()
    if not p then
        return
    end
    local counts, last = {}, {}
    local list = C.failures
    for i = 1, #list do
        local f = list[i]
        local id = tostring(f.key) .. "|" .. sub(tostring(f.err), 1, MAX_ERR)
        counts[id] = (counts[id] or 0) + 1
        last[id] = i
    end
    local out = {}
    for i = 1, #list do
        local f = list[i]
        local err = sub(tostring(f.err), 1, MAX_ERR)
        local id = tostring(f.key) .. "|" .. err
        if last[id] == i then
            out[#out + 1] = { key = tostring(f.key), err = err, n = counts[id] }
        end
    end
    while #out > MAX_SAVED_FAILURES do
        table.remove(out, 1)
    end
    local broken = {}
    for key, off in pairs(C.broken) do
        if off == true then
            broken[#broken + 1] = tostring(key)
        end
    end
    table.sort(broken)
    p.failures, p.broken = out, broken
end

-- The counters of P-39 to P-49 keep growing after a context was probed: the stored blocks get their final numbers now.
local function flushCatalogue()
    local p = store()
    if p then
        Checks.FlushCatalogue(p.contexts)
    end
end

E.On("PLAYER_LOGOUT", function()
    pcall(saveFailures)
    pcall(flushCatalogue)
end, "probeLogout")

-- Automatic probing: events exist only while it is on --------------------------------------------------------

local function autoContext(wantCombat)
    if not autoOn() or C.inCombat() ~= wantCombat then
        return
    end
    local key = contextKey()
    if doneKeys[key] then
        return
    end
    doneKeys[key] = true
    Probe.RunContext(key)
end

local function afterCombatStart()
    pendingCombat = false
    autoContext(true)
end

local function afterRest()
    pendingRest = false
    autoContext(false)
end

local function delay(seconds, fn)
    if C_Timer and C_Timer.After then
        C_Timer.After(seconds, fn)
    end
end

local function onStartupWorld(_, initial, reload)
    E.Off("PLAYER_ENTERING_WORLD", onStartupWorld)
    local run = startupRun
    local p = run and store()
    if not p then
        return
    end
    local kind = C.plain(reload) == true and "reload" or C.plain(initial) == true and "login" or "world"
    startupStore(p)[kind] = run
    run.entering = startupSample()
    -- The probe registers before the modules, which enqueue their own refresh for the next frame.
    E.NextFrame("probeStartupWorld", function()
        E.NextFrame("probeStartupWorld", function()
            if startupRun == run then
                run.world = startupSample()
                delay(STARTUP_DELAY, function()
                    if startupRun == run then
                        run.settled = startupSample()
                    end
                end)
            end
        end)
    end)
end

local function onCombatStart()
    if not pendingCombat then
        pendingCombat = true
        delay(COMBAT_DELAY, afterCombatStart)
    end
end

local function onWorldOrGroup()
    if not pendingRest then
        pendingRest = true
        delay(REST_DELAY, afterRest)
    end
end

local function rememberPlate(unit, kind)
    unit = C.plain(unit)
    if type(unit) == "string" and match(unit, "^nameplate%d+$") then
        counters.lastPlate, counters.lastPlateKind = unit, kind
    end
end

local function onPlateAdded(_, unit)
    counters.plateAdded = counters.plateAdded + 1
    rememberPlate(unit, "normal")
    Checks.catalogue.Added(unit)
end

local function onPlateRemoved(_, unit)
    Checks.catalogue.Removed(unit)
end

local function onForbiddenPlate(_, unit)
    counters.forbiddenAdded = counters.forbiddenAdded + 1
    rememberPlate(unit, "forbidden")
end

-- The context key for the notification counters: recomputed only after something that can change it happened, so the
-- cooldown events cost no string work.
local function currentKey()
    if keyDirty or cachedKey == nil then
        cachedKey, keyDirty = contextKey(), false
    end
    return cachedKey
end
Checks.notify.keyOf = currentKey

local function markKey()
    keyDirty = true
end

local function onNotifyEvent(_, event, a, b, c)
    local key = currentKey()
    Checks.notify.NoteEvent(key, event, a, b, c)
    if event == "SPELL_UPDATE_COOLDOWN" then
        Checks.notify.TryArm(key)
        Checks.notify.ObserveEvent(key)
    end
end

local function onCastEvent(_, _, _, _, spell)
    Checks.notify.NoteCast(currentKey(), spell)
end

local NOTIFY_EVENTS = { "SPELL_UPDATE_COOLDOWN", "SPELL_UPDATE_CHARGES", "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW",
    "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", "SPELL_RANGE_CHECK_UPDATE", "SPELL_UPDATE_USABLE", "ACTION_RANGE_CHECK_UPDATE" }

local function addedClass(info)
    local ok, added = pcall(Checks.kit.index, info, "addedAuras")
    if not ok then
        return "error"
    end
    if Checks.kit.tableSecret(added) then
        return "secret"
    end
    return Checks.kit.sec(added)
end

local function onUnitAura(_, _, _, info)
    counters.unitAura = counters.unitAura + 1
    Checks.notify.NoteAura(currentKey(), info)
    if info == nil then
        counters.lastAdded = "none"
        return
    end
    local ok, class = pcall(addedClass, info)
    counters.lastAdded = ok and class or "error"
end

-- Unread DoT descriptions (opt-in, only while the automatic probe is on). EXCEPTION to the privacy rule above: the game text of a
-- spell description that the DoT forecast could not read (it names a time and a damage), colour codes removed, cut to 300
-- characters, at most 12 distinct texts, newest kept, stored without spell id or name. Game text, not personal data.
local DOT_TEXTS, DOT_TEXT_LENGTH = 12, 300

local function recordDotText(text)
    if type(text) ~= "string" then
        return
    end
    -- Language independent: the hook only reports texts that could not be read; a description of a damage over time
    -- always carries numbers, so a text without any digit is skipped.
    if not string.find(text, "%d") then
        return
    end
    text = string.gsub(text, "|c%x%x%x%x%x%x%x%x", "")
    text = string.gsub(text, "|r", "")
    text = string.sub(text, 1, DOT_TEXT_LENGTH)
    local db = ZenialUIDB
    local p = type(db) == "table" and store() or nil
    if not p then
        return
    end
    local list = p.dotTexts
    if type(list) ~= "table" then
        list = {}
        p.dotTexts = list
    end
    for i = #list, 1, -1 do
        if list[i] == text then
            table.remove(list, i)
        end
    end
    list[#list + 1] = text
    while #list > DOT_TEXTS do
        table.remove(list, 1)
    end
end

-- The forecast service calls the hook it finds in Dots.Spells.reject; it does not know the probe.
local function dotHook(on)
    local Dots = ns.Dots
    if type(Dots) == "table" and type(Dots.Spells) == "table" then
        Dots.Spells.reject = on and recordDotText or nil
    end
end

local function start()
    sessionOn = true
    dotHook(true)
    E.On("PLAYER_REGEN_DISABLED", onCombatStart, OWNER)
    E.On("PLAYER_ENTERING_WORLD", onWorldOrGroup, OWNER)
    E.On("GROUP_ROSTER_UPDATE", onWorldOrGroup, OWNER)
    E.On("NAME_PLATE_UNIT_ADDED", onPlateAdded, OWNER)
    E.On("NAME_PLATE_UNIT_REMOVED", onPlateRemoved, OWNER)
    E.On("FORBIDDEN_NAME_PLATE_UNIT_ADDED", onForbiddenPlate, OWNER)
    E.On("PLAYER_REGEN_DISABLED", markKey, OWNER)
    E.On("PLAYER_REGEN_ENABLED", markKey, OWNER)
    E.On("PLAYER_ENTERING_WORLD", markKey, OWNER)
    E.On("GROUP_ROSTER_UPDATE", markKey, OWNER)
    E.On("ZUI_SITUATION_CHANGED", markKey, OWNER)
    keyDirty = true
    if not notifyFrame then
        notifyFrame = CreateFrame("Frame", "ZenialUIProbeNotify")
        notifyFrame:SetScript("OnEvent", onNotifyEvent)
    end
    for i = 1, #NOTIFY_EVENTS do
        C.event(notifyFrame, NOTIFY_EVENTS[i])
    end
    if not castFrame then
        castFrame = CreateFrame("Frame", "ZenialUIProbeCasts")
        castFrame:SetScript("OnEvent", onCastEvent)
    end
    C.unitEvent(castFrame, "UNIT_SPELLCAST_SUCCEEDED", "player")
    Checks.notify.Start()
    if not frame then
        frame = CreateFrame("Frame", "ZenialUIProbeEvents")
        frame:SetScript("OnEvent", onUnitAura)
    end
    C.unitEvent(frame, "UNIT_AURA", "player")
    Checks.catalogue.Start()
    if Checks.tools then -- ProbeTools.lua: a file added while the client runs is only loaded after a restart
        Checks.tools.Start()
    end
    if Checks.actions then -- ProbeActions.lua: the fixed action buttons of the group frames
        Checks.actions.Start()
    end
    if ns.ProbeMeter then -- ProbeMeter.lua (P-70)
        ns.ProbeMeter.Start()
    end
end

local function stop()
    sessionOn = false
    dotHook(false)
    E.OffAll(OWNER)
    if ns.ProbeMeter then
        ns.ProbeMeter.Stop()
    end
    startupRun = nil
    if frame then
        frame:UnregisterAllEvents()
    end
    if notifyFrame then
        notifyFrame:UnregisterAllEvents()
    end
    if castFrame then
        castFrame:UnregisterAllEvents()
    end
    Checks.notify.Stop()
    Checks.catalogue.Stop()
    if Checks.tools then
        Checks.tools.Stop()
    end
    if Checks.actions then
        Checks.actions.Stop()
    end
    pendingCombat, pendingRest = false, false
end

function Probe.SetAuto(on)
    local db = ZenialUIDB
    if type(db) ~= "table" then
        return
    end
    if type(db.global) ~= "table" then
        db.global = {}
    end
    db.global.probeAuto = on and true or false
    if on then
        start()
    else
        stop()
    end
end

-- The automatic probe lasts for one login (UI-A-09): the saved flag is used up here. This session probes (it captures
-- the login, which needs the flag from the session before), the next one starts without the probe listeners.
E.On("PLAYER_LOGIN", function()
    if flagOn() then
        ZenialUIDB.global.probeAuto = false
        startupRun = { login = startupSample() }
        E.On("PLAYER_ENTERING_WORLD", onStartupWorld, OWNER)
        start()
        Print(L("Die automatische Probe läuft nur in dieser Sitzung. Mit /zui probe on schaltest du sie wieder ein.",
            "Automatic probing runs in this session only. Switch it on again with /zui probe on."))
    end
end, "probeBoot")

-- Slash command -----------------------------------------------------------------------------------------------

local function run()
    local n, failed = Probe.RunStatic()
    local n2, failed2 = Probe.RunContext()
    n, failed = n + n2, failed + failed2
    Print(format(L("Probe: %d Prüfungen ausgeführt, %d fehlgeschlagen. Die Ergebnisse werden beim Abmelden oder mit /reload gespeichert.",
        "Probe: %d checks run, %d failed. The results are saved on logout or /reload."), n, failed))
    if not C.inCombat() then
        Print(L("Für Kampfwerte: /zui probe on einschalten oder /zui probe im Kampf eingeben.",
            "For combat values: switch on /zui probe on or type /zui probe during combat."))
    end
end

local function handle(arg)
    arg = lower(arg or "")
    if arg == "" then
        run()
    elseif arg == "on" then
        Probe.SetAuto(true)
        Probe.RunStatic()
        Print(L("Automatische Probe eingeschaltet.",
            "Automatic probing is on."))
    elseif arg == "off" then
        Probe.SetAuto(false)
        Print(L("Automatische Probe ausgeschaltet.", "Automatic probing is off."))
    elseif match(arg, "^frames") and ns.ProbeFrames then
        ns.ProbeFrames.Handle(match(arg, "^frames%s*(.-)%s*$"))
    elseif arg == "clear" then
        Probe.Clear()
        Print(L("Die gespeicherten Probe-Ergebnisse wurden gelöscht.", "The stored probe results were cleared."))
    else
        Print(L("Verwendung: /zui probe [on|off|clear|frames [clear|window|<label>]]", "Usage: /zui probe [on|off|clear|frames [clear|window|<label>]]"))
    end
end

ns.Slash.Register("probe", handle, "Diagnoseprobe im Spiel: probe [on|off|clear|frames]",
    "In-game diagnostics probe: probe [on|off|clear|frames]")
