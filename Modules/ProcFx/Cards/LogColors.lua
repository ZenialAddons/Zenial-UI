-- Combat log lines as a type signal: own colour palette in Blizzard's "My actions" filter (only with the
-- account consent, per-field backup), status, keeping lines alive in combat, and classifying a
-- COMBAT_LOG_MESSAGE line by its public colour alone. The text of a line (message) is protected and
-- never touched here. Everything goes through env (_G in the game, a fake in tests).
local ADDON, ns = ...
local L = {}
ns.ProcFx = ns.ProcFx or {}
ns.ProcFx.LogColors = L

local STORE_VERSION = 1
local TOLERANCE = 2 / 255 + 1e-9
local EPS = 1e-6

-- Blizzard colours spell misses per reason under "SPELL_MISSED_<REASON>" (the processor always extends the
-- event of SPELL_MISSED by the reason); SWING_/RANGE_MISSED only with fullText, which we leave off.
local MISS_REASONS = { "ABSORB", "BLOCK", "DEFLECT", "DODGE", "EVADE", "IMMUNE", "MISS", "PARRY", "REFLECT", "RESIST" }
L.MISS_REASONS = MISS_REASONS

-- Damage kinds are bright in every channel (>= 170/255): Blizzard's amount highlight (x1.5) turns
-- their amount white, while the card's black base colour hides any other figure of the line.
local RAW = {
    SWING_DAMAGE = { 176, 196, 228 }, SPELL_DAMAGE = { 228, 212, 176 }, RANGE_DAMAGE = { 214, 178, 196 },
    DAMAGE_SHIELD = { 196, 228, 186 }, SWING_MISSED = { 232, 140, 116 }, SPELL_MISSED = { 226, 110, 130 },
    SPELL_EXTRA_ATTACKS = { 120, 190, 240 }, PARTY_KILL = { 230, 156, 72 },
}
local RAW_MISS = {}
for index, reason in ipairs(MISS_REASONS) do
    local i = index - 1
    RAW_MISS[reason] = { 206, 92 + (i % 3) * 18, 112 + math.floor(i / 3) * 18 }
end
L.DAMAGE_KINDS = { SWING_DAMAGE = true, SPELL_DAMAGE = true, RANGE_DAMAGE = true, DAMAGE_SHIELD = true }

local function Rgb(t) return { r = t[1] / 255, g = t[2] / 255, b = t[3] / 255 } end

-- Entries: key = Blizzard's eventColoring key, kind = type, reason = miss reason or nil
local ENTRIES = {}
local PALETTE = {}
do
    for kind, t in pairs(RAW) do
        PALETTE[kind] = Rgb(t)
        ENTRIES[#ENTRIES + 1] = { key = kind, kind = kind, color = PALETTE[kind] }
    end
    for _, reason in ipairs(MISS_REASONS) do
        local key = "SPELL_MISSED_" .. reason
        PALETTE[key] = Rgb(RAW_MISS[reason])
        ENTRIES[#ENTRIES + 1] = { key = key, kind = "SPELL_MISSED", reason = reason, color = PALETTE[key] }
    end
end
L.Palette = PALETTE
L.Entries = ENTRIES

local TARGET_SETTINGS = {
    lineColoring = true, lineColorPriority = 3, fullText = false, timestamp = false,
    unitColoring = false, amountColoring = false, amountHighlighting = true,
}
local SETTING_KEYS = { "lineColoring", "lineColorPriority", "fullText", "timestamp", "unitColoring", "amountColoring", "amountHighlighting" }
local EVENT_ADDITIONS = { "SWING_MISSED", "SPELL_MISSED", "SPELL_EXTRA_ATTACKS", "DAMAGE_SHIELD" }

-- ---------------------------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------------------------

local function NewStore() return { version = STORE_VERSION, settings = {}, colors = {}, events = {} } end

local function SanitizeStore(store)
    if type(store) ~= "table" then return NewStore() end
    if store.version ~= STORE_VERSION then
        for k in pairs(store) do store[k] = nil end
        for k, v in pairs(NewStore()) do store[k] = v end
        return store
    end
    for _, part in ipairs({ "settings", "colors", "events" }) do
        local t = store[part]
        if type(t) ~= "table" then
            store[part] = {}
        else
            for key, item in pairs(t) do
                if type(key) ~= "string" or type(item) ~= "table" or item.applied == nil then t[key] = nil end
            end
        end
    end
    return store
end

local function Copy(v, depth)
    if type(v) ~= "table" then return v end
    depth = depth or 0
    if depth > 6 then return nil end
    local out = {}
    for k, x in pairs(v) do out[k] = Copy(x, depth + 1) end
    return out
end

local function Same(a, b, depth)
    depth = depth or 0
    if type(a) ~= type(b) or depth > 6 then return false end
    if type(a) == "number" then return math.abs(a - b) <= EPS end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not Same(v, b[k], depth + 1) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

-- A colour table (r, g, b, maybe a) equals the wanted {r, g, b}; a is not compared.
local function SameColor(c, want)
    return type(c) == "table" and type(c.r) == "number" and type(c.g) == "number" and type(c.b) == "number"
        and math.abs(c.r - want.r) <= EPS and math.abs(c.g - want.g) <= EPS and math.abs(c.b - want.b) <= EPS
end

-- opts (optional): adoptFrom() -> a foreign backup store (ZENIAL Crit's) to take over before the first write,
-- onAdopt() after it was taken over. handBack(store) -> true: the store was handed back to its owner, so it is
-- emptied without restoring. onEmpty() whenever the store became empty.
function L.New(env, store, opts)
    opts = type(opts) == "table" and opts or {}
    local self = { Palette = PALETTE }
    store = SanitizeStore(store)
    self.store = store
    local enabled = false
    local lastStatus, lastAt
    local Adopt
    local forced = false -- we have set SetFilteredEventsEnabled(true)

    -- A value is usable when it is not protected; an error of the check counts as protected.
    local function Plain(v)
        local f = env.issecretvalue
        if f == nil then return true end
        local ok, secret = pcall(f, v)
        return ok and secret == false
    end

    local function PlainTable(t) return type(t) == "table" and Plain(t) end

    local function Loaded(name)
        local a = env.C_AddOns
        if type(a) ~= "table" or type(a.IsAddOnLoaded) ~= "function" then return false end
        local ok, v = pcall(a.IsAddOnLoaded, name)
        return ok and v == true
    end

    -- Only the saved first filter "My actions" whose sources are exclusively the own person.
    local function MyActions()
        local saved, mine, name = env.Blizzard_CombatLog_Filters, env.COMBATLOG_FILTER_MINE, env.QUICKBUTTON_NAME_MY_ACTIONS
        if not (PlainTable(saved) and PlainTable(saved.filters)) then return nil end
        if not (Plain(name) and type(name) == "string" and Plain(mine) and type(mine) == "number") then return nil end
        local f = saved.filters[1]
        if not PlainTable(f) then return nil end
        if not (Plain(f.name) and f.name == name and Plain(f.quickButtonName) and f.quickButtonName == name) then return nil end
        if not (PlainTable(f.filters) and PlainTable(f.settings) and PlainTable(f.colors)
            and PlainTable(f.colors.eventColoring)) then return nil end
        local found = false
        for key, sub in pairs(f.filters) do
            if not (Plain(key) and type(key) == "number" and PlainTable(sub)) then return nil end
            local src, dst = sub.sourceFlags, sub.destFlags
            if (src ~= nil and not PlainTable(src)) or (dst ~= nil and not PlainTable(dst)) then return nil end
            local srcOn, dstOn, foreign, hasMine = false, false, false, false
            for _, pair in ipairs({ { src, true }, { dst, false } }) do
                local flags = pair[1]
                if flags then
                    for flag, on in pairs(flags) do
                        if not (Plain(flag) and Plain(on) and type(flag) == "number") then return nil end
                        if on then
                            if pair[2] then
                                srcOn = true
                                if flag == mine then hasMine = true else foreign = true end
                            else
                                dstOn = true
                            end
                        end
                    end
                end
            end
            local disabled = (src ~= nil and not srcOn) or (dst ~= nil and not dstOn)
            if not disabled then
                if not srcOn or foreign then return nil end
                found = found or hasMine
            end
        end
        if not found then return nil end
        local events = f.filters[1] and f.filters[1].eventList
        if not PlainTable(events) then return nil end
        return f, events
    end

    -- Fields we write: { part, t = table, key, want }
    local function Fields(f, events)
        local out = {}
        for _, key in ipairs(SETTING_KEYS) do out[#out + 1] = { part = "settings", t = f.settings, key = key, want = TARGET_SETTINGS[key] } end
        for _, e in ipairs(ENTRIES) do out[#out + 1] = { part = "colors", t = f.colors.eventColoring, key = e.key, want = e.color, color = true } end
        for _, ev in ipairs(EVENT_ADDITIONS) do out[#out + 1] = { part = "events", t = events, key = ev, want = true } end
        return out
    end

    local function Matches(fld, value)
        if fld.color then return SameColor(value, fld.want) end
        return value == fld.want
    end

    local function Restore()
        local f, events = MyActions()
        if not f then return end
        local lookup = {}
        for _, fld in ipairs(Fields(f, events)) do lookup[fld.part .. "\0" .. fld.key] = fld end
        for part, items in pairs(store) do
            if type(items) == "table" and part ~= "version" then
                for key, item in pairs(items) do
                    local fld = lookup[part .. "\0" .. key]
                    if fld then
                        local cur = fld.t[key]
                        local same = Plain(cur) and (fld.color and SameColor(cur, item.applied) or (not fld.color and Same(cur, item.applied)))
                        if same then
                            if item.absent then fld.t[key] = nil else fld.t[key] = Copy(item.value) end
                        end
                    end
                end
            end
        end
        store.settings, store.colors, store.events = {}, {}, {}
    end

    local function Empty()
        return next(store.settings) == nil and next(store.colors) == nil and next(store.events) == nil
    end

    -- Takes over the backup of another addon (the player's values from before it wrote the same palette) when
    -- we have none of our own. Only at the first write; the foreign store goes through the same sanitising.
    function Adopt()
        if type(opts.adoptFrom) ~= "function" or not Empty() then return end
        local ok, foreign = pcall(opts.adoptFrom)
        if not ok or type(foreign) ~= "table" then return end
        local clean = SanitizeStore(Copy(foreign))
        if next(clean.settings) == nil and next(clean.colors) == nil and next(clean.events) == nil then return end
        store.settings, store.colors, store.events = clean.settings, clean.colors, clean.events
        if type(opts.onAdopt) == "function" then pcall(opts.onAdopt) end
    end

    local function Write()
        local f, events = MyActions()
        if not f then return end
        for _, fld in ipairs(Fields(f, events)) do
            local cur = fld.t[fld.key]
            if not Plain(cur) then return end -- unreadable field: touch nothing
        end
        for _, fld in ipairs(Fields(f, events)) do
            local cur = fld.t[fld.key]
            if not Matches(fld, cur) then
                local applied = fld.color and Copy({ r = fld.want.r, g = fld.want.g, b = fld.want.b, a = 1 }) or fld.want
                store[fld.part][fld.key] = { value = Copy(cur), absent = cur == nil or nil, applied = Copy(applied) }
                fld.t[fld.key] = applied
            end
        end
    end

    -- PLAYER_LOGOUT: set up or take back. No ApplyFilterSettings (lines would stop until the next reload).
    function self:Prepare(on)
        enabled = on == true
        local ok = pcall(function()
            if on == true then
                if Loaded("HIVECombat") or not Loaded("Blizzard_CombatLog") then return end
                if MyActions() then Adopt() end
                Write()
            else
                -- A backup taken over from Crit goes back to Crit when Crit still wants the palette: the filter stays.
                if not Empty() and type(opts.handBack) == "function" then
                    local okH, done = pcall(opts.handBack, store)
                    if okH and done == true then
                        store.settings, store.colors, store.events = {}, {}, {}
                        if type(opts.onEmpty) == "function" then pcall(opts.onEmpty) end
                        return
                    end
                end
                Restore()
                if Empty() and type(opts.onEmpty) == "function" then pcall(opts.onEmpty) end
            end
        end)
        lastStatus = nil
        return ok
    end

    function self:SetEnabled(on)
        enabled = on == true
        lastStatus = nil
    end

    local function ComputeStatus()
        if not enabled then return "off" end
        if Loaded("HIVECombat") then return "foreign" end
        if not Loaded("Blizzard_CombatLog") then return "noaddon" end
        local filters = env.Blizzard_CombatLog_Filters
        local cur = env.Blizzard_CombatLog_CurrentSettings
        if not (PlainTable(filters) and PlainTable(filters.filters) and PlainTable(cur)) then return "noaddon" end
        local f, events = MyActions()
        if not f or cur ~= f then return "filter" end
        -- Timestamps in the combat log put figures before every line (settings.timestamp of the filter).
        local timestamp = f.settings.timestamp
        if Plain(timestamp) and timestamp == true then return "timestamps" end
        -- Do the live (loaded) values carry the palette and the settings?
        for _, fld in ipairs(Fields(f, events)) do
            if not (Plain(fld.t[fld.key]) and Matches(fld, fld.t[fld.key])) then return "reload" end
        end
        return "ok"
    end

    function self:Status()
        local ok, s = pcall(ComputeStatus)
        lastStatus = ok and s or "filter"
        lastAt = type(env.GetTime) == "function" and select(2, pcall(env.GetTime)) or nil
        return lastStatus
    end

    local function CachedStatus()
        if lastStatus and lastAt and type(env.GetTime) == "function" then
            local ok, now = pcall(env.GetTime)
            if ok and type(now) == "number" and now - lastAt < 1 and now >= lastAt then return lastStatus end
        end
        return self:Status()
    end

    function self:KeepLines(inCombat)
        local C = env.C_CombatLog
        if type(C) ~= "table" then return end
        if inCombat then
            if forced or self:Status() ~= "ok" then return end
            local okA, was = pcall(C.AreFilteredEventsEnabled)
            if okA and was == true then return end
            if pcall(C.SetFilteredEventsEnabled, true) then forced = true end
        elseif forced then
            forced = false
            local w = env.COMBATLOG
            local shown = false
            if w ~= nil then
                local ok, v = pcall(function() return w:IsShown() end)
                shown = ok and v == true
            end
            pcall(C.SetFilteredEventsEnabled, shown)
        end
    end

    local function NewestOrder()
        local e = env.Enum
        local o = type(e) == "table" and type(e.CombatLogMessageOrder) == "table" and e.CombatLogMessageOrder.Newest
        if type(o) == "number" then return o end
        return 0 -- documented: Newest = 0, Oldest = 1
    end

    local function Near(v, c, highlight)
        if highlight then c = math.min(1, c * 1.5) end
        return math.abs(v - c) <= TOLERANCE
    end

    -- Type of the line by its colour. Second value: miss reason for SPELL_MISSED.
    function self:Classify(r, g, b, order)
        if not (Plain(r) and Plain(g) and Plain(b) and Plain(order)) then return nil end
        if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" or type(order) ~= "number" then return nil end
        if order ~= NewestOrder() then return nil end
        if CachedStatus() ~= "ok" then return nil end
        for _, e in ipairs(ENTRIES) do
            local c = e.color
            -- Blizzard may highlight PARTY_KILL by 1.5
            if (Near(r, c.r) and Near(g, c.g) and Near(b, c.b))
                or (e.kind == "PARTY_KILL" and Near(r, c.r, true) and Near(g, c.g, true) and Near(b, c.b, true)) then
                return e.kind, e.reason
            end
        end
        return nil
    end

    return self
end

-- ---------------------------------------------------------------------------------------------
-- ZENIAL UI side: account consent, wanted state, logout hook, ownership answer.
-- Storage (ZenialUIDB.global, account-wide):
--   logColorsConsent    boolean   the player agreed to the palette in the combat log filter
--   logBackup           table     per-field backup (version 1: settings / colors / events)
--   adoptedCritBackup   boolean   the backup of ZENIAL Crit was taken over; Crit clears its own then
-- ---------------------------------------------------------------------------------------------
local wanted = false
local instance

local function Global()
    local g = ns.DB and ns.DB.global
    return type(g) == "table" and g or nil
end

-- The shared line classifier / writer, created on first use once the database is loaded.
function L.Instance()
    if instance then return instance end
    local g = Global()
    if not g then return nil end
    instance = L.New(_G, type(g.logBackup) == "table" and g.logBackup or nil, {
        adoptFrom = function()
            local crit = _G.ZenialCritDB
            return type(crit) == "table" and crit.logBackup or nil
        end,
        onAdopt = function() g.adoptedCritBackup = true end,
        -- Crit's account opt-in still wants the palette: leave it in the filter (Crit holds the backup) instead of restoring.
        handBack = function(held)
            local crit = _G.ZenialCritDB
            local a = _G.C_AddOns
            if type(crit) ~= "table" or crit.logAmounts ~= true then return false end
            if not (type(a) == "table" and type(a.IsAddOnLoaded) == "function" and a.IsAddOnLoaded("ZenialCrit") == true) then
                return false
            end
            local theirs = crit.logBackup
            if type(theirs) ~= "table" or (next(theirs.settings or {}) == nil and next(theirs.colors or {}) == nil
                and next(theirs.events or {}) == nil) then
                crit.logBackup = Copy(held)
            end
            return true
        end,
        onEmpty = function() g.adoptedCritBackup = nil end,
    })
    g.logBackup = instance.store
    return instance
end

-- Given unless refused (false): the damage numbers are on by default.
function L.Consent()
    local g = Global()
    return g ~= nil and g.logColorsConsent ~= false
end

-- Whether the module runs and consent and the wish of the cards (amounts on) all hold.
function L.Active()
    return L.Consent() and wanted == true and ns.Modules ~= nil and ns.Modules.IsActive("procfx") == true
end

function L.Wanted() return wanted end

-- Brings the instance in line with the state; nothing is written to the filter here (that is PLAYER_LOGOUT's job).
function L.Sync()
    local lines = L.Instance()
    if not lines then return end
    lines:SetEnabled(L.Active())
    if lines:Status() ~= "ok" then lines:KeepLines(false) end
end

local function changed()
    pcall(L.Sync)
    if ns.Owns and ns.Owns.Changed then ns.Owns.Changed() end
end

-- The cards feature with amounts is switched on or off (Task 7 binds the card switches to this).
function L.SetWanted(on)
    on = on == true
    if wanted == on then return end
    wanted = on
    changed()
end

function L.SetConsent(on)
    local g = Global()
    if not g then return false end
    on = on == true
    if L.Consent() == on then return true end
    g.logColorsConsent = on
    changed()
    return true
end

-- Status for the settings line: off, ok, reload, filter, timestamps, foreign, noaddon, locale.
-- "locale": the amount fonts do not know this game language (the cards then show no amount).
function L.Status(px)
    if not L.Active() then return "off" end
    local lines = L.Instance()
    if not lines then return "off" end
    local status = lines:Status()
    if status == "ok" then
        local amounts = ns.ProcFx.LineAmount and ns.ProcFx.LineAmount.Shared and ns.ProcFx.LineAmount.Shared()
        if amounts then
            local ok, reason = amounts:SelfTest(px or 24)
            if not ok and reason == "locale" then return "locale" end
        end
    end
    return status
end

-- The palette is live and the amounts are usable.
function L.Ready(px) return L.Status(px) == "ok" end

-- Kind of an own combat log line by its public colour (nil if not ready or not a known colour).
function L.Classify(r, g, b, order)
    local lines = instance
    if not lines or not L.Active() then return nil end
    return lines:Classify(r, g, b, order)
end

-- Keeps the lines coming in combat (call with true at the start of combat, false afterwards).
function L.KeepLines(inCombat)
    local lines = instance
    if lines and L.Active() then lines:KeepLines(inCombat) end
    if lines and not inCombat then lines:KeepLines(false) end
end

if ns.E and ns.E.On then
    ns.E.On("PLAYER_LOGOUT", function()
        -- Written (or taken back) only now: changed from an addon during play, the filter stops the lines.
        local lines = L.Instance()
        if lines then pcall(lines.Prepare, lines, L.Active()) end
    end, "logColorsLogout")
end

if ns.Owns and ns.Owns.Register then
    ns.Owns.Register("logColors", function() return L.Active() end)
end

return L
