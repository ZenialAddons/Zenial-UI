-- Event glue of the card detection: registers the game events while started, feeds Detect and hands finished procs
-- to the owner (Task 7: the card renderer). Everything the game provides goes through deps (the real ones are built
-- from ns and _G on first use), so the glue runs against a fake in the tests.
--
-- Registration is made out of combat only (E.AfterCombat): Start in combat registers afterwards, Stop in combat
-- stops the work at once (the handlers check the wish) and unregisters afterwards.
-- Protected values: COMBAT_LOG_MESSAGE's message goes into Detect untouched; r, g, b, order, hand, spell IDs and
-- GUIDs are read only through plain().
local ADDON, ns = ...
local Ev = {}
ns.ProcFx = ns.ProcFx or {}
ns.ProcFx.Cards = ns.ProcFx.Cards or {}
ns.ProcFx.Cards.Events = Ev

local pcall, type, pairs, ipairs = pcall, type, pairs, ipairs

local AFTER_COMBAT_KEY = "zui_procfx_cards_events"
local UNIT_EVENTS = { "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START",
    "UNIT_SPELLCAST_CHANNEL_STOP" }
local PLAIN_EVENTS = { "SPELL_UPDATE_COOLDOWN", "PLAYER_SWING", "COMBAT_TEXT_UPDATE", "COMBAT_LOG_MESSAGE",
    "PLAYER_TARGET_CHANGED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD" }

-- Real dependencies ------------------------------------------------------------------------------------------------

local function realDeps()
    local C, E = ns.C, ns.E
    local plain = C.plain
    local function public(v) return plain(v) end
    local deps = { plain = plain }

    function deps.now()
        local ok, t = pcall(_G.GetTime)
        t = ok and public(t) or nil
        if type(t) == "number" and t == t and t ~= math.huge and t ~= -math.huge then return t end
    end
    function deps.inCombat() return C.inCombat() end
    function deps.afterCombat(key, fn) E.AfterCombat(key, fn) end
    function deps.on(event, fn) return E.On(event, fn, "procfxCards") end
    function deps.off(event, fn) E.Off(event, fn) end
    function deps.unitEvents(handler)
        deps.unitFrame = deps.unitFrame or _G.CreateFrame("Frame")
        return E.UnitEvents(deps.unitFrame, "procfxCards", "player", UNIT_EVENTS, handler)
    end
    function deps.releaseUnitEvents()
        if deps.unitFrame then E.ReleaseUnitFrame(deps.unitFrame) end
    end
    -- OnUpdate driver for the settle deadlines; fn = nil switches it off.
    function deps.ticker(fn)
        deps.tickFrame = deps.tickFrame or _G.CreateFrame("Frame")
        if fn then
            deps.tickFn = deps.tickFn or function() fn() end -- one closure, created once
            deps.tickFrame:SetScript("OnUpdate", deps.tickFn)
        else
            deps.tickFrame:SetScript("OnUpdate", nil)
        end
    end
    function deps.isOwnCombatText()
        local ct = _G.C_CombatText
        if type(ct) ~= "table" or type(ct.GetActiveUnit) ~= "function" then return false end
        local ok, unit = pcall(ct.GetActiveUnit)
        return ok and public(unit) == "player"
    end
    function deps.cooldown(id)
        local spells = _G.C_Spell
        if type(spells) ~= "table" or type(spells.GetSpellCooldown) ~= "function" then return nil end
        local ok, data = pcall(spells.GetSpellCooldown, id)
        data = ok and public(data) or nil
        if type(data) ~= "table" then return nil end
        if type(_G.canaccesstable) == "function" then
            local checked, allowed = pcall(_G.canaccesstable, data)
            if not checked or public(allowed) ~= true then return nil end
        end
        local read, active, onGCD = pcall(function() return data.isActive, data.isOnGCD end)
        if not read then return nil end
        active, onGCD = public(active), public(onGCD)
        if type(active) ~= "boolean" then active = nil end
        if type(onGCD) ~= "boolean" then onGCD = nil end
        return active, onGCD
    end
    function deps.spellInfo(id)
        local spells = _G.C_Spell
        if type(spells) ~= "table" then return nil, nil end
        local name, icon
        if type(spells.GetSpellName) == "function" then
            local ok, v = pcall(spells.GetSpellName, id)
            v = ok and public(v) or nil
            if type(v) == "string" and v ~= "" then name = v end
        end
        if type(spells.GetSpellTexture) == "function" then
            local ok, v = pcall(spells.GetSpellTexture, id)
            v = ok and public(v) or nil
            if type(v) == "number" or type(v) == "string" then icon = v end
        end
        return name, icon
    end
    -- The hard target as {unit, guid}: its nameplate must exist (the card needs one) and a different soft target
    -- makes the hard target ambiguous (PLAYER_SWING names no victim). The plate itself is found later.
    function deps.captureTarget()
        if type(_G.UnitExists) ~= "function" then return nil end
        local okE, exists = pcall(_G.UnitExists, "target")
        if not okE or public(exists) ~= true then return nil end
        local plates = _G.C_NamePlate
        if type(plates) ~= "table" or type(plates.GetNamePlateForUnit) ~= "function" then return nil end
        local okP, plate = pcall(plates.GetNamePlateForUnit, "target")
        if not okP or not plate then return nil end
        local function guidOf(unit)
            if type(_G.UnitGUID) ~= "function" then return nil end
            local ok, g = pcall(_G.UnitGUID, unit)
            g = ok and public(g) or nil
            if type(g) == "string" and g ~= "" then return g end
        end
        local guid, soft = guidOf("target"), guidOf("softenemy")
        if soft and guid and soft ~= guid then return nil end
        local okS, softPlate = pcall(plates.GetNamePlateForUnit, "softenemy")
        softPlate = okS and softPlate or nil
        if soft and not guid and not softPlate then return nil end
        if softPlate and softPlate ~= plate then
            local ok, shown = pcall(softPlate.IsShown, softPlate)
            if not ok or public(shown) ~= false then return nil end
        end
        return { unit = "target", guid = guid }
    end
    function deps.classify(r, g, b, order)
        local LC = ns.ProcFx.LogColors
        if LC and LC.Classify then return LC.Classify(r, g, b, order) end
    end
    function deps.linesReady()
        local LC = ns.ProcFx.LogColors
        return LC ~= nil and LC.Active() == true and LC.Ready() == true
    end
    function deps.recordDiag(kind, record)
        local Diag = ns.ProcFx.Cards.Diag
        if Diag then Diag.Record(kind, record) end
    end
    function deps.keepLines(on)
        local LC = ns.ProcFx.LogColors
        if LC and LC.KeepLines then LC.KeepLines(on) end
    end
    return deps
end

-- Glue object -------------------------------------------------------------------------------------------------------

function Ev.New(deps, Detect)
    Detect = Detect or ns.ProcFx.Cards.Detect
    local g = { detector = Detect.New() }
    local det = g.detector
    local plain = deps.plain
    local wanted, registered, owner = false, false, nil
    local handlers = {}

    -- The ticker is switched only when its state changes, not on every event.
    local ticking = false
    local function arm()
        local want = wanted and det:Deadline() ~= nil
        if want == ticking then return end
        ticking = want
        deps.ticker(want and g.Tick or nil)
    end

    function g.Tick()
        local now = deps.now()
        local at = det:Deadline()
        if now and at and now >= at then det:Expire(now) end
        arm()
    end

    local function finish(proc)
        if proc.source == "cooldown" and proc.spellID then
            proc.name, proc.icon = deps.spellInfo(proc.spellID)
        elseif proc.source == "spell" then
            proc.captionKey = "proc"
        elseif proc.source == "extra" then
            proc.captionKey = "extra"
        end
        if owner then owner(proc) end
    end
    det:SetOnProc(finish)
    det:SetOnDiag(function(kind, record) if deps.recordDiag then deps.recordDiag(kind, record) end end)

    local function plainNumber(v)
        v = plain(v)
        if type(v) == "number" and v == v then return v end
    end

    handlers.SPELL_UPDATE_COOLDOWN = function(_, spellID)
        if not wanted then return end
        spellID = plainNumber(spellID)
        if not spellID or not Detect.Family[spellID] then return end
        local now = deps.now()
        if not now then return end
        local active, onGCD = deps.cooldown(spellID)
        det:OnCooldown(now, spellID, active, onGCD, deps.captureTarget())
        arm()
    end

    handlers.PLAYER_SWING = function(_, duration, hand)
        if not wanted then return end
        hand = plainNumber(hand)
        if not hand then return end
        local now = deps.now()
        if not now then return end
        -- The client writes lines only while its filtered events are on; a swing starts the fight.
        if g.linesReady then deps.keepLines(true) end
        det:OnSwing(now, hand, deps.captureTarget(), plainNumber(duration))
        arm()
    end

    handlers.COMBAT_TEXT_UPDATE = function(_, kind)
        if not wanted or plain(kind) ~= "EXTRA_ATTACKS" or not deps.isOwnCombatText() then return end
        local now = deps.now()
        if not now then return end
        det:OnExtraAttack(now, deps.captureTarget())
        arm()
    end

    -- The message is protected: it is passed on untouched, only the public colour types the line.
    handlers.COMBAT_LOG_MESSAGE = function(_, message, r, gg, b, order)
        if not wanted or not g.linesReady then return end
        local kind, reason = deps.classify(r, gg, b, order)
        if not kind then return end
        local now = deps.now()
        if not now then return end
        det:OnLogLine(now, kind, message, reason)
        arm()
    end

    handlers.PLAYER_TARGET_CHANGED = function()
        if wanted then det:OnTargetChanged() end
    end

    handlers.PLAYER_REGEN_DISABLED = function()
        if not wanted then return end
        g.SyncLines()
        if g.linesReady then deps.keepLines(true) end
    end

    handlers.PLAYER_REGEN_ENABLED = function()
        if not wanted then return end
        deps.keepLines(false)
        det:OnChannelStop() -- a channel cannot outlive combat in the bookkeeping
        local now = deps.now()
        if now then det:Expire(now) end
        arm()
    end

    handlers.PLAYER_ENTERING_WORLD = function()
        if not wanted then return end
        det:Reset()
        g.SampleBaselines()
        arm()
    end

    local function unitHandler(_, event, unit, _, spellID)
        if not wanted or plain(unit) ~= "player" then return end
        local now = deps.now()
        if not now then return end
        if event == "UNIT_SPELLCAST_SUCCEEDED" then
            spellID = plainNumber(spellID)
            -- An unreadable ID still counts as a cast (the spell source only needs the time).
            det:OnCast(now, spellID, spellID == Detect.STORMSTRIKE and deps.captureTarget() or nil)
        elseif event == "UNIT_SPELLCAST_START" then
            det:OnCastStart(now, false)
        elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
            det:OnCastStart(now, true)
        elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
            det:OnChannelStop()
        end
        arm()
    end

    function g.SampleBaselines()
        for id in pairs(Detect.Family) do
            local active = deps.cooldown(id)
            if type(active) == "boolean" then det:ObserveCooldownBaseline(id, active) end
        end
    end

    -- Whether combat log lines (and with them the spell source and the amounts) are usable now.
    function g.SyncLines()
        local ready = deps.linesReady() == true
        g.linesReady = ready
        det:SetLines(ready)
        if not ready then deps.keepLines(false) end
    end

    -- Registers or releases the events to match the wish; in combat it waits for the end of combat.
    local function apply()
        if registered == wanted then return end
        if deps.inCombat() then
            deps.afterCombat(AFTER_COMBAT_KEY, apply)
            return
        end
        if wanted then
            for _, event in ipairs(PLAIN_EVENTS) do deps.on(event, handlers[event]) end
            deps.unitEvents(unitHandler)
            registered = true
        else
            for _, event in ipairs(PLAIN_EVENTS) do deps.off(event, handlers[event]) end
            deps.releaseUnitEvents()
            registered = false
        end
    end

    function g.Running() return wanted end
    function g.Registered() return registered end

    -- config = {extra, cooldown, spell}; onProc(proc) gets every finished proc.
    function g.Start(config, onProc)
        owner = onProc
        det:SetConfig(config)
        local was = wanted
        wanted = true
        g.SyncLines()
        if not was then
            det:Reset()
            g.SampleBaselines()
        end
        apply()
        arm()
    end

    function g.SetConfig(config)
        det:SetConfig(config)
        g.SyncLines()
        arm()
    end

    function g.Stop()
        if not wanted then return end
        wanted = false
        ticking = false
        deps.ticker(nil)
        det:Reset()
        deps.keepLines(false)
        apply()
    end

    return g
end

-- The shared instance over the game ---------------------------------------------------------------------------------

local shared
local function instance()
    if not shared then shared = Ev.New(realDeps()) end
    return shared
end

function Ev.Shared() return instance() end
function Ev.Start(config, onProc) return instance().Start(config, onProc) end
function Ev.Stop() if shared then shared.Stop() end end
function Ev.SetConfig(config) return instance().SetConfig(config) end
function Ev.SyncLines() return instance().SyncLines() end
function Ev.Running() return shared ~= nil and shared.Running() end

return Ev
