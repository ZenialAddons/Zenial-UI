local ADDON, ns = ...

-- Capability probes P-57 to P-64 for the Forever tools (FOREVER-TOOLS-PLAN.md, phase 0, sondes S-01 to S-08): what the client
-- reveals about swings, mana ticks, combo points, threat, casts, group auras, quest objectives and world object tooltips.
-- Counters and the words plain / secret / nil / error / missing only, never a value, a name, an id or a GUID (privacy rule in
-- ProbeChecks.lua); the only values kept are small fixed tokens (the swing hand 0 to 2, true / false of a flag, a time bucket,
-- the number of a tooltip type). Nothing here shows anything or changes what the client does; nothing runs while /zui probe
-- is off. The counters live in the context counters of ProbeContext.lua (Notify.counters), like those of ProbePlates.lua.
--
--   P-57  swing: PLAYER_SWING arguments, UnitAttackSpeed at a swing, C_SwingTimer.IsTargetWithinSwingRange, the range event,
--         and (read when the block is written) Blizzard's three swing frames: missing | hidden | shown, an Edit Mode system or not
--   P-58  mana: time between UNIT_POWER_UPDATE arrivals for mana (all, and those five seconds after the last own mana spell),
--         the cost of an own spell, GetManaRegen, GetPowerRegen (the player's power itself is P-01)
--   P-59  combo points: GetComboPoints("player", "target") on the pass and right after a target change
--   P-60  threat against the target: the five returns of UnitDetailedThreatSituation for the player and for group members,
--         the C_Secrets switches, the lead functions, and whether a text takes the percentage through SetFormattedText
--   P-61  casts: UNIT_SPELLCAST_SENT arrivals, the cast time and the global cooldown at an own cast, PlayerIsSpellTarget for a
--         casting nameplate unit and whether SetAlphaFromBoolean takes its answer
--   P-62  auras of group members: C_Secrets.ShouldAurasBeSecret and the first helpful aura of up to four members
--   P-63  quest objectives of up to three watched quests: the list and numFulfilled / numRequired / finished of the first
--   P-64  world tooltip under the cursor (C_TooltipInfo.GetWorldCursor): per tooltip type whether it carries an id

local C, E = ns.C, ns.E
local Checks = ns.ProbeChecks
local Notify = Checks.notify
local isSecret = Checks.kit.isSecret

local pcall, type, select, pairs, tostring = pcall, type, select, pairs, tostring
local GetTime = GetTime

local Tools = {}
Checks.tools = Tools

local PASS = 5
local TICK_KEY = "probeTools"
local MANA = 0
local GCD_SPELL = 61304
local MAX_MEMBERS, MAX_QUESTS = 4, 3
local IDLE_AFTER = 5 -- seconds after an own mana spell from which arrivals count as regeneration ticks

local allFrame, playerFrame, probeFrame, probeText
local lastMana, lastManaCast
local running = false

-- Keys are built once per base and word, so counting later builds no string.
local KEYS = {}
local function K(base, word)
    local row = KEYS[base]
    if not row then
        row = {}
        KEYS[base] = row
    end
    local key = row[word]
    if not key then
        key = base .. "." .. word
        row[word] = key
    end
    return key
end

local function counters()
    local c = Notify.counters(Notify.keyOf and Notify.keyOf() or nil)
    return c and c.n or nil
end

local function bump(n, base, word)
    Notify.bumpKey(n, K(base, word))
end

-- The word of a value; the value itself is never looked at beyond its secrecy.
local function wordOf(value)
    if isSecret(value) then
        return "secret"
    end
    if value == nil then
        return "nil"
    end
    return "plain"
end

local function wordOfCall(ok, value)
    if not ok then
        return "error"
    end
    return wordOf(value)
end

-- A plain boolean as its own token, anything else as its word.
local function flagWord(ok, value)
    if ok and not isSecret(value) and type(value) == "boolean" then
        return value and "true" or "false"
    end
    return wordOfCall(ok, value)
end

local function fnOf(owner, name)
    if owner ~= nil then
        owner = _G[owner]
        if type(owner) ~= "table" then
            return nil
        end
    else
        owner = _G
    end
    local fn = owner[name]
    return type(fn) == "function" and fn or nil
end

local function field(t, key)
    return t[key]
end

local function plainTrue(fn, ...)
    if type(fn) ~= "function" then
        return false
    end
    local ok, value = pcall(fn, ...)
    return ok and not isSecret(value) and value == true
end

-- P-57 swing -----------------------------------------------------------------------------------------------------------------

local function onSwing(n, duration, hand)
    bump(n, "P-57.swing.duration", wordOf(duration))
    local w = wordOf(hand)
    bump(n, "P-57.swing.type", w)
    if w == "plain" then
        bump(n, "P-57.swing.hand", (hand == 0 or hand == 1 or hand == 2) and tostring(hand) or "other")
    end
    local speed = fnOf(nil, "UnitAttackSpeed")
    if speed then
        local ok, main, off = pcall(speed, "player")
        bump(n, "P-57.attackSpeed.main", wordOfCall(ok, main))
        bump(n, "P-57.attackSpeed.off", wordOfCall(ok, off))
    else
        bump(n, "P-57.attackSpeed.main", "missing")
    end
    local range = fnOf("C_SwingTimer", "IsTargetWithinSwingRange")
    if range then
        bump(n, "P-57.range", flagWord(pcall(range, 0)))
    else
        bump(n, "P-57.range", "missing")
    end
end

local function onSwingRange(n, hand, inRange, checks)
    bump(n, "P-57.rangeEvent.type", wordOf(hand))
    bump(n, "P-57.rangeEvent.inRange", flagWord(true, inRange))
    bump(n, "P-57.rangeEvent.checks", flagWord(true, checks))
end

local SWING_FRAMES = { main = "SwingTimerMainHandFrame", off = "SwingTimerOffHandFrame", ranged = "SwingTimerRangedFrame" }

-- Blizzard's own swing timer as it stands when the block is written.
local function writeFrames(r)
    local loaded = fnOf("C_AddOns", "IsAddOnLoaded")
    if loaded then
        local ok, value = pcall(loaded, "Blizzard_SwingTimer")
        r:put("P-57.addon", flagWord(ok, value))
    else
        r:put("P-57.addon", "missing")
    end
    for key, name in pairs(SWING_FRAMES) do
        local f = _G[name]
        local base = "P-57.frame." .. key
        if type(f) ~= "table" then
            r:put(base, "missing")
        else
            local ok, shown = pcall(f.IsShown, f)
            r:put(base, (ok and not isSecret(shown)) and (shown and "shown" or "hidden") or "unknown")
            r:put(base .. ".system", type(f.SetPointBase) == "function")
            local okF, forbidden = pcall(f.IsForbidden, f)
            r:put(base .. ".forbidden", flagWord(okF, forbidden))
            local okC, children = pcall(function()
                return select("#", f:GetChildren())
            end)
            r:put(base .. ".children", okC and children or "error")
            local okR, regions = pcall(function()
                return select("#", f:GetRegions())
            end)
            r:put(base .. ".regions", okR and regions or "error")
        end
    end
end

-- P-58 mana ------------------------------------------------------------------------------------------------------------------

local function gapBucket(gap)
    if gap < 0.5 then
        return "lt05"
    elseif gap < 1.5 then
        return "05to15"
    elseif gap < 2.5 then
        return "15to25"
    elseif gap < 3.5 then
        return "25to35"
    end
    return "gt35"
end

local function onPower(n, token)
    local w = wordOf(token)
    bump(n, "P-58.token", w)
    if w ~= "plain" or token ~= "MANA" then
        return
    end
    local now = GetTime()
    if lastMana then
        local bucket = gapBucket(now - lastMana)
        bump(n, "P-58.gap", bucket)
        if lastManaCast == nil or now - lastManaCast >= IDLE_AFTER then
            bump(n, "P-58.gapIdle", bucket)
        end
    end
    lastMana = now
end

-- The cost of an own spell that just succeeded; a mana spell (or one whose cost cannot be read) restarts the idle clock.
local function onSucceeded(n, spellID)
    local w = wordOf(spellID)
    bump(n, "P-58.cast.spellID", w)
    if w ~= "plain" then
        lastManaCast = GetTime()
        return
    end
    local cost = fnOf("C_Spell", "GetSpellPowerCost")
    if not cost then
        return bump(n, "P-58.cost.table", "missing")
    end
    local ok, list = pcall(cost, spellID)
    local wl = wordOfCall(ok, list)
    bump(n, "P-58.cost.table", wl)
    if wl ~= "plain" then
        if wl ~= "nil" then
            lastManaCast = GetTime()
        end
        return
    end
    local okE, entry = pcall(field, list, 1)
    if not okE or isSecret(entry) or type(entry) ~= "table" then
        return bump(n, "P-58.cost.entry", okE and wordOf(entry) or "error")
    end
    local okT, kind = pcall(field, entry, "type")
    local okA, amount = pcall(field, entry, "cost")
    bump(n, "P-58.cost.type", wordOfCall(okT, kind))
    bump(n, "P-58.cost.amount", wordOfCall(okA, amount))
    local mana = okT and not isSecret(kind) and kind == MANA
    local paid = okA and (isSecret(amount) or (type(amount) == "number" and amount > 0))
    if mana and paid then
        lastManaCast = GetTime()
    end
end

local function sampleMana(n)
    local regen = fnOf(nil, "GetManaRegen")
    if regen then
        local ok, base, casting = pcall(regen)
        bump(n, "P-58.manaRegen.base", wordOfCall(ok, base))
        bump(n, "P-58.manaRegen.casting", wordOfCall(ok, casting))
    else
        bump(n, "P-58.manaRegen.base", "missing")
    end
    local power = fnOf(nil, "GetPowerRegen")
    if power then
        local ok, base, casting = pcall(power)
        bump(n, "P-58.powerRegen.base", wordOfCall(ok, base))
        bump(n, "P-58.powerRegen.casting", wordOfCall(ok, casting))
    else
        bump(n, "P-58.powerRegen.base", "missing")
    end
end

-- P-59 combo points ----------------------------------------------------------------------------------------------------------

local function sampleCombo(n, base)
    local combo = fnOf(nil, "GetComboPoints")
    if combo then
        bump(n, base, wordOfCall(pcall(combo, "player", "target")))
    else
        bump(n, base, "missing")
    end
end

-- P-60 threat ----------------------------------------------------------------------------------------------------------------

local THREAT_FIELDS = { "isTanking", "status", "scaledPct", "rawPct", "value" }
local THREAT_BASE = {}
for _, kind in pairs({ "self", "member" }) do
    local row = { detailed = "P-60." .. kind .. ".detailed", simple = "P-60." .. kind .. ".simple" }
    for i = 1, #THREAT_FIELDS do
        row[i] = "P-60." .. kind .. "." .. THREAT_FIELDS[i]
    end
    THREAT_BASE[kind] = row
end
local SECRET_SWITCHES = { "ShouldUnitThreatStateBeSecret", "ShouldUnitThreatValuesBeSecret" }
local SECRET_BASE = {}
for i = 1, #SECRET_SWITCHES do
    local base = "P-60.secrets." .. SECRET_SWITCHES[i]
    SECRET_BASE[i] = { base = base, noarg = base .. ".noarg", unit = base .. ".unit" }
end
local THREAT_GAP = 1 -- at most one sample per second from the threat event
local lastThreat = 0
local PARTY, RAID = {}, {}
for i = 1, 4 do
    PARTY[i] = "party" .. i
end
for i = 1, 40 do
    RAID[i] = "raid" .. i
end

local function threatOf(n, kind, unit, detailed, simple)
    local base = THREAT_BASE[kind]
    if detailed then
        local ok, a, b, c, d, e = pcall(detailed, unit, "target")
        if not ok then
            bump(n, base.detailed, "error")
        else
            bump(n, base[1], wordOf(a))
            bump(n, base[2], wordOf(b))
            bump(n, base[3], wordOf(c))
            bump(n, base[4], wordOf(d))
            bump(n, base[5], wordOf(e))
        end
    else
        bump(n, base.detailed, "missing")
    end
    if simple then
        bump(n, base.simple, wordOfCall(pcall(simple, unit, "target")))
    end
end

-- Whether a text takes the percentage without Lua looking at it (the way a threat text would show it).
local function threatText(n, detailed)
    local ok, _, _, scaled = pcall(detailed, "player", "target")
    if not ok or not (isSecret(scaled) or scaled ~= nil) then
        return
    end
    if not probeText then
        return bump(n, "P-60.text", "missing")
    end
    local okText = pcall(probeText.SetFormattedText, probeText, "%.0f%%", scaled)
    bump(n, isSecret(scaled) and "P-60.text.secret" or "P-60.text.plain", okText and "ok" or "error")
end

local function sampleThreat(n)
    if not plainTrue(UnitExists, "target") or not plainTrue(UnitCanAttack, "player", "target") then
        return
    end
    lastThreat = GetTime()
    Notify.bumpKey(n, "P-60.samples")
    local detailed = fnOf(nil, "UnitDetailedThreatSituation")
    local simple = fnOf(nil, "UnitThreatSituation")
    threatOf(n, "self", "player", detailed, simple)
    local list = plainTrue(IsInRaid) and RAID or PARTY
    local seen = 0
    for i = 1, #list do
        local unit = list[i]
        if seen < MAX_MEMBERS and plainTrue(UnitExists, unit) and not plainTrue(UnitIsUnit, unit, "player") then
            seen = seen + 1
            threatOf(n, "member", unit, detailed, simple)
        end
    end
    for i = 1, #SECRET_SWITCHES do
        local fn = fnOf("C_Secrets", SECRET_SWITCHES[i])
        local keys = SECRET_BASE[i]
        if fn then
            bump(n, keys.noarg, flagWord(pcall(fn)))
            bump(n, keys.unit, flagWord(pcall(fn, "target")))
        else
            bump(n, keys.base, "missing")
        end
    end
    local lead = fnOf(nil, "UnitThreatPercentageOfLead")
    bump(n, "P-60.leadPct", lead and wordOfCall(pcall(lead, "player", "target")) or "missing")
    local leadSit = fnOf(nil, "UnitThreatLeadSituation")
    bump(n, "P-60.leadSituation", leadSit and wordOfCall(pcall(leadSit, "player", "target")) or "missing")
    if detailed then
        threatText(n, detailed)
    end
end

-- P-61 casts -----------------------------------------------------------------------------------------------------------------

local function isOtherCaster(unit)
    return unit == "target" or unit == "focus" or string.find(unit, "^nameplate%d+$") ~= nil
end

local function onCastStart(n, unit, spellID)
    if isSecret(unit) or type(unit) ~= "string" then
        return bump(n, "P-61.start.unit", wordOf(unit))
    end
    if unit == "player" then
        local info = fnOf("C_Spell", "GetSpellInfo")
        if info and not isSecret(spellID) and spellID ~= nil then
            local ok, data = pcall(info, spellID)
            local w = wordOfCall(ok, data)
            if w == "plain" and type(data) == "table" then
                local okT, castTime = pcall(field, data, "castTime")
                bump(n, "P-61.castTime", wordOfCall(okT, castTime))
            else
                bump(n, "P-61.castInfo", w)
            end
        else
            bump(n, "P-61.castInfo", info and wordOf(spellID) or "missing")
        end
        local cooldown = fnOf("C_Spell", "GetSpellCooldown")
        if cooldown then
            local ok, data = pcall(cooldown, GCD_SPELL)
            local w = wordOfCall(ok, data)
            if w == "plain" and type(data) == "table" then
                local okS, start = pcall(field, data, "startTime")
                local okD, duration = pcall(field, data, "duration")
                bump(n, "P-61.gcd.start", wordOfCall(okS, start))
                bump(n, "P-61.gcd.duration", wordOfCall(okD, duration))
            else
                bump(n, "P-61.gcd.info", w)
            end
        else
            bump(n, "P-61.gcd.info", "missing")
        end
        return
    end
    if not isOtherCaster(unit) then
        return
    end
    local target = fnOf(nil, "PlayerIsSpellTarget")
    if not target then
        return bump(n, "P-61.spellTarget", "missing")
    end
    local ok, value = pcall(target, unit)
    bump(n, "P-61.spellTarget", flagWord(ok, value))
    if not ok or not (isSecret(value) or type(value) == "boolean") then
        return
    end
    if not probeFrame or type(probeFrame.SetAlphaFromBoolean) ~= "function" then
        return bump(n, "P-61.alpha", "missing")
    end
    bump(n, "P-61.alpha", pcall(probeFrame.SetAlphaFromBoolean, probeFrame, value, 1, 0) and "ok" or "error")
end

-- P-62 auras of group members ------------------------------------------------------------------------------------------------

local function auraOf(n, kind, unit, read)
    local ok, data = pcall(read, unit, 1, "HELPFUL")
    local w = wordOfCall(ok, data)
    bump(n, "P-62." .. kind .. ".aura", w)
    if w == "plain" and type(data) == "table" then
        local okI, id = pcall(field, data, "spellId")
        bump(n, "P-62." .. kind .. ".spellId", wordOfCall(okI, id))
    end
end

local function sampleAuras(n)
    local should = fnOf("C_Secrets", "ShouldAurasBeSecret")
    bump(n, "P-62.aurasSecret", should and flagWord(pcall(should)) or "missing")
    local read = fnOf("C_UnitAuras", "GetAuraDataByIndex")
    if not read then
        return bump(n, "P-62.read", "missing")
    end
    auraOf(n, "self", "player", read)
    local list = plainTrue(IsInRaid) and RAID or PARTY
    local seen = 0
    for i = 1, #list do
        local unit = list[i]
        if seen < MAX_MEMBERS and plainTrue(UnitExists, unit) and not plainTrue(UnitIsUnit, unit, "player") then
            seen = seen + 1
            auraOf(n, "member", unit, read)
        end
    end
end

-- P-63 quest objectives ------------------------------------------------------------------------------------------------------

local function sampleQuests(n)
    local watches = fnOf("C_QuestLog", "GetNumQuestWatches")
    local idOf = fnOf("C_QuestLog", "GetQuestIDForQuestWatchIndex")
    local objectives = fnOf("C_QuestLog", "GetQuestObjectives")
    if not (watches and idOf and objectives) then
        return bump(n, "P-63.objectives", "missing")
    end
    local ok, count = pcall(watches)
    if not ok or isSecret(count) or type(count) ~= "number" then
        return bump(n, "P-63.watches", wordOfCall(ok, count))
    end
    for i = 1, count < MAX_QUESTS and count or MAX_QUESTS do
        local okI, id = pcall(idOf, i)
        if okI and not isSecret(id) and id ~= nil then
            local okO, list = pcall(objectives, id)
            local w = wordOfCall(okO, list)
            bump(n, "P-63.objectives", w)
            if w == "plain" and type(list) == "table" then
                local okE, entry = pcall(field, list, 1)
                if okE and not isSecret(entry) and type(entry) == "table" then
                    bump(n, "P-63.numFulfilled", wordOfCall(pcall(field, entry, "numFulfilled")))
                    bump(n, "P-63.numRequired", wordOfCall(pcall(field, entry, "numRequired")))
                    bump(n, "P-63.finished", wordOfCall(pcall(field, entry, "finished")))
                end
            end
        else
            bump(n, "P-63.questID", wordOfCall(okI, id))
        end
    end
end

-- P-64 world tooltip ---------------------------------------------------------------------------------------------------------

local function sampleCursor(n)
    local read = fnOf("C_TooltipInfo", "GetWorldCursor")
    if not read then
        return bump(n, "P-64.data", "missing")
    end
    local ok, data = pcall(read)
    local w = wordOfCall(ok, data)
    bump(n, "P-64.data", w)
    if w ~= "plain" or type(data) ~= "table" then
        return
    end
    local okT, kind = pcall(field, data, "type")
    local wt = wordOfCall(okT, kind)
    if wt ~= "plain" or type(kind) ~= "number" then
        return bump(n, "P-64.type", wt)
    end
    local base = (kind >= 0 and kind <= 40 and kind % 1 == 0) and ("P-64.t" .. kind) or "P-64.tOther"
    bump(n, base .. ".id", wordOfCall(pcall(field, data, "id")))
end

-- Events and the pass --------------------------------------------------------------------------------------------------------

local function pass()
    local n = counters()
    if not n then
        return
    end
    sampleMana(n)
    sampleCombo(n, "P-59.combo")
    sampleThreat(n)
    sampleAuras(n)
    sampleQuests(n)
    sampleCursor(n)
end

local function onAll(_, event, a, b, c)
    local n = counters()
    if not n then
        return
    end
    if event == "PLAYER_SWING" then
        onSwing(n, a, b)
    elseif event == "PLAYER_SWING_RANGE_UPDATE" then
        onSwingRange(n, a, b, c)
    elseif event == "UNIT_SPELLCAST_START" then
        onCastStart(n, a, c)
    elseif event == "UNIT_THREAT_LIST_UPDATE" then
        if not isSecret(a) and a == "target" and GetTime() - lastThreat >= THREAT_GAP then
            sampleThreat(n)
        end
    elseif event == "PLAYER_TARGET_CHANGED" then
        sampleCombo(n, "P-59.comboOnTarget")
    elseif event == "CURSOR_CHANGED" then
        sampleCursor(n)
    end
end

local function onPlayer(_, event, _, b, c, d)
    local n = counters()
    if not n then
        return
    end
    if event == "UNIT_POWER_UPDATE" then
        onPower(n, b)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        onSucceeded(n, c)
    elseif event == "UNIT_SPELLCAST_SENT" then
        Notify.bumpKey(n, "P-61.sent")
        bump(n, "P-61.sent.spellID", wordOf(d))
    end
end

local ALL_EVENTS = { "PLAYER_SWING", "PLAYER_SWING_RANGE_UPDATE", "UNIT_SPELLCAST_START", "UNIT_THREAT_LIST_UPDATE",
    "PLAYER_TARGET_CHANGED", "CURSOR_CHANGED" }
local PLAYER_EVENTS = { "UNIT_POWER_UPDATE", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_SENT" }

function Tools.Start()
    if not allFrame then
        allFrame = CreateFrame("Frame", "ZenialUIProbeTools")
        allFrame:SetScript("OnEvent", onAll)
        playerFrame = CreateFrame("Frame", "ZenialUIProbeToolsPlayer")
        playerFrame:SetScript("OnEvent", onPlayer)
        -- a hidden frame and text that only receive values (the text and alpha tests of P-60 and P-61)
        local okFrame, made = pcall(CreateFrame, "Frame", "ZenialUIProbeToolsSink")
        if okFrame and type(made) == "table" then
            probeFrame = made
            pcall(made.Hide, made)
            local okText, text = pcall(made.CreateFontString, made, nil, "OVERLAY", "GameFontNormal")
            probeText = okText and type(text) == "table" and text or nil
        end
    end
    for i = 1, #ALL_EVENTS do
        C.event(allFrame, ALL_EVENTS[i])
    end
    for i = 1, #PLAYER_EVENTS do
        C.unitEvent(playerFrame, PLAYER_EVENTS[i], "player")
    end
    lastMana, lastManaCast = nil, nil
    running = true
    E.Every(TICK_KEY, PASS, pass)
end

function Tools.Stop()
    if allFrame then
        allFrame:UnregisterAllEvents()
        playerFrame:UnregisterAllEvents()
    end
    running = false
    E.Cancel(TICK_KEY)
end

-- Result group ---------------------------------------------------------------------------------------------------------------

local function isToolsId(id)
    local number = type(id) == "string" and tonumber(string.match(id, "^P%-(%d%d)%.")) or nil
    return number ~= nil and number >= 57 and number <= 64
end
Tools.IsId = isToolsId

local function writeCounters(r, n)
    r:put("P-57.state", running and "on" or "off")
    for key, value in pairs(n) do
        if isToolsId(key) and value > 0 then
            r:put(key, value)
        end
    end
end

local EMPTY = {}

-- Registered in Checks.NotifyContext (ProbeContext.lua) and written again on logout (Checks.FlushCatalogue).
function Checks.ToolsCatalogue(r)
    local c = Notify.byCtx[r.key]
    r:group("P-57", writeCounters, c and c.n or EMPTY)
    r:group("P-57.frames", writeFrames)
end
