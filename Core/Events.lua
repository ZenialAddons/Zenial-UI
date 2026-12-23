local ADDON, ns = ...

local C = ns.C
local E = { stats = {}, unitFrames = setmetatable({}, { __mode = "k" }) }
ns.E = E

local pcall, pairs = pcall, pairs
local geterrorhandler = geterrorhandler
local debugprofilestop = debugprofilestop

-- Isolated call: an error in one handler is reported through the normal error
-- handler and does not stop the others.
local function callPlain(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        local handler = geterrorhandler and geterrorhandler()
        if handler then
            handler(err)
        end
    end
end
local call = securecallfunction or callPlain

local handlers = {}
local bus = CreateFrame("Frame", "ZenialUIEventBus")
bus:Hide()

local function isMessage(event)
    return event:sub(1, 4) == "ZUI_"
end

local function compact(list)
    local fns, owners = list.fns, list.owners
    local n, out = list.n, 0
    for i = 1, n do
        local fn = fns[i]
        if fn then
            out = out + 1
            fns[out], owners[out] = fn, owners[i]
        end
    end
    for i = out + 1, n do
        fns[i], owners[i] = nil, nil
    end
    list.n, list.dirty = out, false
end

-- Handlers added during a dispatch run from the next dispatch on; removed
-- handlers are blanked and swept once the outermost dispatch is done.
local function plainDispatch(event, ...)
    local list = handlers[event]
    if not list then
        return
    end
    local fns = list.fns
    list.depth = list.depth + 1
    for i = 1, list.n do
        local fn = fns[i]
        if fn then
            call(fn, event, ...)
        end
    end
    list.depth = list.depth - 1
    if list.dirty and list.depth == 0 then
        compact(list)
    end
end

local stats = E.stats
local NONE = "(none)"

local function record(key, ms)
    local s = stats[key]
    if not s then
        s = { calls = 0, total = 0, peak = 0 }
        stats[key] = s
    end
    s.calls = s.calls + 1
    s.total = s.total + ms
    if ms > s.peak then
        s.peak = ms
    end
end

local function profiledDispatch(event, ...)
    local list = handlers[event]
    if not list then
        return
    end
    local fns, owners = list.fns, list.owners
    list.depth = list.depth + 1
    for i = 1, list.n do
        local fn = fns[i]
        if fn then
            local t0 = debugprofilestop()
            call(fn, event, ...)
            record(owners[i] or NONE, debugprofilestop() - t0)
        end
    end
    list.depth = list.depth - 1
    if list.dirty and list.depth == 0 then
        compact(list)
    end
end

-- Swapped by SetProfiling; the hot path itself carries no profiling test.
local dispatch = plainDispatch

local function onBusEvent(_, event, ...)
    return dispatch(event, ...)
end
bus:SetScript("OnEvent", onBusEvent)

function E.Fire(message, ...)
    return dispatch(message, ...)
end

function E.On(event, fn, owner)
    local list = handlers[event]
    if not list then
        list = { n = 0, live = 0, depth = 0, dirty = false, fns = {}, owners = {} }
        handlers[event] = list
    end
    for i = 1, list.n do
        if list.fns[i] == fn then
            return true
        end
    end
    if list.live == 0 and not isMessage(event) and not C.event(bus, event) then
        if list.n == 0 then
            handlers[event] = nil
        end
        return false
    end
    local n = list.n + 1
    list.n, list.live = n, list.live + 1
    list.fns[n], list.owners[n] = fn, owner or false
    return true
end

local function removeAt(event, list, i)
    list.fns[i], list.owners[i] = false, false
    list.live = list.live - 1
    list.dirty = true
    if list.live == 0 and not isMessage(event) then
        bus:UnregisterEvent(event)
    end
end

local function finish(list)
    if list.dirty and list.depth == 0 then
        compact(list)
    end
end

function E.Off(event, fn)
    local list = handlers[event]
    if not list then
        return
    end
    for i = 1, list.n do
        if list.fns[i] == fn then
            removeAt(event, list, i)
        end
    end
    finish(list)
end

function E.ReleaseUnitFrame(frame)
    local rec = E.unitFrames[frame]
    if not rec then
        return
    end
    for i = 1, #rec.events do
        frame:UnregisterEvent(rec.events[i])
    end
    frame:SetScript("OnEvent", nil)
    E.unitFrames[frame] = nil
end

function E.OffAll(owner)
    for event, list in pairs(handlers) do
        for i = 1, list.n do
            if list.fns[i] and list.owners[i] == owner then
                removeAt(event, list, i)
            end
        end
        finish(list)
    end
    for frame, rec in pairs(E.unitFrames) do
        if rec.owner == owner then
            E.ReleaseUnitFrame(frame)
        end
    end
end

-- Combat flag -----------------------------------------------------------------------------------------------------
-- Registered before anything else in this file and before every module: the first handler of both regen events.
E.On("PLAYER_REGEN_DISABLED", function()
    C.SetFighting(true)
end, "events")
E.On("PLAYER_REGEN_ENABLED", function()
    C.SetFighting(false)
end, "events")
E.On("PLAYER_ENTERING_WORLD", C.SyncFighting, "events")

-- Deferred work ---------------------------------------------------------------

local pending, pendingKeys = {}, {}

-- Whether a frame that listens to the keyboard lets the key go on to the game. The client refuses this call for addons in combat
-- (every key press would be a blocked action), so nothing is called there; a frame that keeps keys to itself when a fight starts
-- lets them through first, else it would swallow movement and bindings until the end of the fight.
-- A new frame keeps every key until it is told otherwise: one that was never told before the fight gives the keyboard back until
-- the fight is over.
local keeping = setmetatable({}, { __mode = "k" }) -- frame -> true while it keeps the key, false while it lets keys through

function E.PropagateKeys(frame, on)
    if type(frame.SetPropagateKeyboardInput) ~= "function" then
        return
    end
    if not C.inCombat() then
        keeping[frame] = not on
        C.call(frame.SetPropagateKeyboardInput, frame, on)
    elseif keeping[frame] ~= false then
        frame:EnableKeyboard(false)
        E.AfterCombat("zui_keys_" .. tostring(frame), function()
            E.PropagateKeys(frame, true)
            frame:EnableKeyboard(true)
        end)
    end
end

E.On("PLAYER_REGEN_DISABLED", function()
    for frame, keeps in pairs(keeping) do
        if keeps then
            E.PropagateKeys(frame, true)
        end
    end
end, "keys")

function E.AfterCombat(key, fn)
    if not C.inCombat() then
        fn()
        return
    end
    if pending[key] == nil then
        pendingKeys[#pendingKeys + 1] = key
    end
    pending[key] = fn
end

local function runAfterCombat()
    local keys, n = pendingKeys, #pendingKeys
    if n == 0 then
        return
    end
    local fns = {}
    pendingKeys = {}
    for i = 1, n do
        fns[i] = pending[keys[i]]
        pending[keys[i]] = nil
    end
    for i = 1, n do
        call(fns[i])
    end
end
E.On("PLAYER_REGEN_ENABLED", runAfterCombat, "events")

-- Two buffers: callbacks that call NextFrame again land in the following frame.
local current = { keys = {}, fns = {}, n = 0 }
local spare = { keys = {}, fns = {}, n = 0 }
local driver = CreateFrame("Frame", "ZenialUIEventDriver")
driver:Hide()

driver:SetScript("OnUpdate", function(self)
    self:Hide()
    local run = current
    current, spare = spare, run
    local keys, fns = run.keys, run.fns
    for i = 1, run.n do
        local key = keys[i]
        local fn = fns[key]
        keys[i], fns[key] = nil, nil
        call(fn, key)
    end
    run.n = 0
end)

function E.NextFrame(key, fn)
    if current.fns[key] == nil then
        local n = current.n + 1
        current.n = n
        current.keys[n] = key
    end
    current.fns[key] = fn
    if not driver:IsShown() then
        driver:Show()
    end
end

-- Shared tickers ----------------------------------------------------------------

local tickers = {}
local tickerFrame = CreateFrame("Frame", "ZenialUIEventTicker")
tickerFrame:Hide()
local tickerBusy, tickerDirty = false, false

local function sweepTickers()
    local out = 0
    for i = 1, #tickers do
        local t = tickers[i]
        if not t.dead then
            out = out + 1
            tickers[out] = t
        end
    end
    for i = #tickers, out + 1, -1 do
        tickers[i] = nil
    end
    tickerDirty = false
    if out == 0 then
        tickerFrame:Hide()
    end
end

tickerFrame:SetScript("OnUpdate", function(_, elapsed)
    tickerBusy = true
    for i = 1, #tickers do
        local t = tickers[i]
        if not t.dead then
            t.left = t.left - elapsed
            if t.left <= 0 then
                t.left = t.left + t.interval
                if t.left <= 0 then
                    t.left = t.interval
                end
                call(t.fn, t.key)
            end
        end
    end
    tickerBusy = false
    if tickerDirty then
        sweepTickers()
    end
end)

function E.Cancel(key)
    for i = 1, #tickers do
        local t = tickers[i]
        if t.key == key and not t.dead then
            t.dead = true
            tickerDirty = true
        end
    end
    if not tickerBusy and tickerDirty then
        sweepTickers()
    end
end

function E.Every(key, seconds, fn)
    E.Cancel(key)
    tickers[#tickers + 1] = { key = key, interval = seconds, left = seconds, fn = fn }
    tickerFrame:Show()
end

-- Unit events -------------------------------------------------------------------

local profilingOn = false

local function wrapProfiled(rec)
    local handler, owner = rec.handler, rec.owner or NONE
    return function(frame, event, ...)
        local t0 = debugprofilestop()
        handler(frame, event, ...)
        record(owner, debugprofilestop() - t0)
    end
end

local function installScript(frame, rec)
    if profilingOn then
        frame:SetScript("OnEvent", wrapProfiled(rec))
    else
        frame:SetScript("OnEvent", rec.handler)
    end
end

-- Calling it again on the same frame re-points it (new unit, events or handler).
function E.UnitEvents(frame, owner, unit, events, handler)
    local old = E.unitFrames[frame]
    if old then
        for i = 1, #old.events do
            frame:UnregisterEvent(old.events[i])
        end
    end
    local rec = { owner = owner, unit = unit, events = events, handler = handler }
    E.unitFrames[frame] = rec
    installScript(frame, rec)
    local all = true
    for i = 1, #events do
        if not C.unitEvent(frame, events[i], unit) then
            all = false
        end
    end
    return all
end

function E.SetProfiling(on)
    on = on and true or false
    if on == profilingOn then
        return
    end
    profilingOn = on
    dispatch = on and profiledDispatch or plainDispatch
    for frame, rec in pairs(E.unitFrames) do
        installScript(frame, rec)
    end
end

function E.ResetStats()
    for key in pairs(stats) do
        stats[key] = nil
    end
end
