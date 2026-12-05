local ADDON, ns = ...

-- Context checks of /zui probe: what the client reports in the current situation (combat, group, instance).
-- Only secrecy classes and listed plain values are recorded; see ProbeChecks.lua for the privacy rule.

local Checks = ns.ProbeChecks
local kit = Checks.kit

local pcall, type, select, pairs = pcall, type, select, pairs
local sort = table.sort
local isSecret, tableSecret, sec, errValue, index = kit.isSecret, kit.tableSecret, kit.sec, kit.errValue, kit.index
local resolve, exists, typeName, pickSec = kit.resolve, kit.exists, kit.typeName, kit.pickSec
local getScratch, getCurves = kit.getScratch, kit.getCurves


local UNITS = { "player", "target", "pet", "party1", "raid1", "focus", "targettarget", "boss1", "nameplate1" }
local POWERS = { "Mana", "Rage", "Energy", "Focus", "ComboPoints" }
local VITALS = { "UnitHealth", "UnitHealthMax", "UnitHealthPercent", "UnitHealthMissing", "UnitPower", "UnitPowerMax" }

-- { API, return position, id suffix }
local IDENTITY = { { "UnitName", 1, "UnitName" }, { "UnitClass", 2, "UnitClass" }, { "UnitGUID", 1, "UnitGUID" },
    { "UnitGroupRolesAssigned", 1, "UnitGroupRolesAssigned" }, { "UnitIsDeadOrGhost", 1, "UnitIsDeadOrGhost" },
    { "UnitIsConnected", 1, "UnitIsConnected" }, { "UnitInRange", 1, "UnitInRange" },
    { "UnitInRange", 2, "UnitInRange.2" }, { "GetRaidTargetIndex", 1, "GetRaidTargetIndex" },
    { "UnitGetIncomingHeals", 1, "UnitGetIncomingHeals" } }

local AURA_FIELDS = { "auraInstanceID", "spellId", "name", "icon", "duration", "expirationTime", "applications",
    "dispelName", "sourceUnit", "isHelpful", "isFromPlayerOrPlayerPet" }
local AURA_FILTERS = { "HELPFUL", "HARMFUL" }
local AURA_UNITS = { "player", "target", "party1" }

local function ctxResources(r)
    local powerEnum = resolve("Enum.PowerType")
    for i = 1, #POWERS do
        local name = POWERS[i]
        local pt = type(powerEnum) == "table" and powerEnum[name] or nil
        if pt == nil then
            r:put("P-01.secrecy." .. name, "missing")
            r:put("P-01.power." .. name, "missing")
            r:put("P-01.powerMax." .. name, "missing")
        else
            r:val("P-01.secrecy." .. name, 1, resolve("C_Secrets.GetPowerTypeSecrecy"), pt)
            r:secOf("P-01.power." .. name, 1, UnitPower, "player", pt)
            r:secOf("P-01.powerMax." .. name, 1, UnitPowerMax, "player", pt)
        end
    end
    r:val("P-01.hasRestrictions", 1, resolve("C_Secrets.HasSecretRestrictions"))
    local active = resolve("C_RestrictedActions.IsAddOnRestrictionActive")
    local kinds = resolve("Enum.AddOnRestrictionType")
    if type(kinds) ~= "table" then
        r:put("P-01.restriction", "missing")
    else
        local keys = {}
        for key in pairs(kinds) do
            keys[#keys + 1] = key
        end
        sort(keys)
        for i = 1, #keys do
            r:val("P-01.restriction." .. keys[i], 1, active, kinds[keys[i]])
        end
    end
end

local function ctxVitals(r)
    for i = 1, #UNITS do
        local unit = UNITS[i]
        local here = exists(unit)
        for j = 1, #VITALS do
            local id = "P-01." .. unit .. "." .. VITALS[j]
            if here then
                r:secOf(id, 1, _G[VITALS[j]], unit)
            else
                r:put(id, "nounit")
            end
        end
    end
end

local function packRoster(r, ok, ...)
    if not ok then
        return r:put("P-02.raidRoster", errValue((...)))
    end
    for i = 1, 12 do
        r:put("P-02.raidRoster." .. i, sec((select(i, ...))))
    end
end

local function ctxIdentity(r)
    for i = 1, #UNITS do
        local unit = UNITS[i]
        local here = exists(unit)
        for j = 1, #IDENTITY do
            local row = IDENTITY[j]
            local id = "P-02." .. unit .. "." .. row[3]
            if here then
                r:secOf(id, row[2], _G[row[1]], unit)
            else
                r:put(id, "nounit")
            end
        end
        local id = "P-02." .. unit .. ".UnitThreatSituation"
        if here then
            r:secOf(id, 1, UnitThreatSituation, "player", unit)
        else
            r:put(id, "nounit")
        end
    end
    local roster = resolve("GetRaidRosterInfo")
    if type(roster) ~= "function" then
        r:put("P-02.raidRoster", "missing")
    else
        packRoster(r, pcall(roster, 1))
    end
end

local function auraData(r, unit, filter)
    local base = "P-03." .. unit .. "." .. filter
    local fn = resolve("C_UnitAuras.GetAuraDataByIndex")
    if not exists(unit) then
        r:put(base .. ".data", "nounit")
        return nil
    end
    if type(fn) ~= "function" then
        r:put(base .. ".data", "missing")
        return nil
    end
    local ok, data = pcall(fn, unit, 1, filter)
    if not ok then
        r:put(base .. ".data", errValue(data))
        return nil
    end
    if tableSecret(data) then
        r:put(base .. ".data", "secret")
        return nil
    end
    if data == nil then
        r:put(base .. ".data", "nil")
        return nil
    end
    if type(data) ~= "table" then
        r:put(base .. ".data", "type:" .. type(data))
        return nil
    end
    r:put(base .. ".data", "plain")
    local instance
    for i = 1, #AURA_FIELDS do
        local okF, value = pcall(index, data, AURA_FIELDS[i])
        if okF then
            r:put(base .. ".field." .. AURA_FIELDS[i], sec(value))
            if AURA_FIELDS[i] == "auraInstanceID" then
                instance = value
            end
        else
            r:put(base .. ".field." .. AURA_FIELDS[i], errValue(value))
        end
    end
    return instance
end

local function auraCount(r, unit)
    local id = "P-03." .. unit .. ".count"
    local fn = resolve("C_UnitAuras.GetUnitAuras")
    if not exists(unit) then
        return r:put(id, "nounit")
    end
    if type(fn) ~= "function" then
        return r:put(id, "missing")
    end
    local ok, list = pcall(fn, unit, "HELPFUL")
    if not ok then
        r:put(id, errValue(list))
    elseif tableSecret(list) then
        r:put(id, "secret")
    elseif type(list) == "table" then
        r:put(id, #list)
    else
        r:put(id, sec(list))
    end
end

local function auraDuration(r, unit, instance)
    local id = "P-03." .. unit .. ".duration"
    local fn = resolve("C_UnitAuras.GetAuraDuration")
    if instance == nil then
        r:put(id .. ".type", "noaura")
        return r:put(id .. ".cooldown", "noaura")
    end
    if type(fn) ~= "function" then
        r:put(id .. ".type", "missing")
        return r:put(id .. ".cooldown", "missing")
    end
    local ok, dur = pcall(fn, unit, instance)
    if not ok then
        r:put(id .. ".type", errValue(dur))
        return r:put(id .. ".cooldown", "noduration")
    end
    r:put(id .. ".type", dur == nil and "nil" or typeName(dur))
    if isSecret(dur) or dur ~= nil then
        r:accepts(id .. ".cooldown", getScratch().cd, "SetCooldownFromDurationObject", dur)
    else
        r:put(id .. ".cooldown", "noduration")
    end
end

local function ctxAuras(r)
    for i = 1, #AURA_UNITS do
        local unit = AURA_UNITS[i]
        local helpful
        for j = 1, #AURA_FILTERS do
            local instance = auraData(r, unit, AURA_FILTERS[j])
            if AURA_FILTERS[j] == "HELPFUL" then
                helpful = instance
            end
        end
        auraCount(r, unit)
        auraDuration(r, unit, helpful)
    end
    local secrets = _G.C_Secrets
    if type(secrets) ~= "table" or type(secrets.ShouldAurasBeSecret) ~= "function" then
        r:put("P-03.shouldAurasBeSecret", "missing")
    else
        local ok, value = pcall(secrets.ShouldAurasBeSecret)
        if ok and isSecret(value) then
            r:put("P-03.shouldAurasBeSecret", value)
        elseif ok then
            r:put("P-03.shouldAurasBeSecret", value == true)
        else
            r:put("P-03.shouldAurasBeSecret", errValue(value))
        end
    end
    local c = Checks.counters
    r:put("P-03.unitAuraCount", c.unitAura)
    r:put("P-03.lastAddedAurasSecret", c.lastAdded)
end

local function castChecks(r, bar, unit)
    local id = "P-05." .. unit
    if not exists(unit) then
        return r:put(id .. ".castDuration", "nounit")
    end
    local fn = UnitCastingDuration
    if type(fn) ~= "function" then
        return r:put(id .. ".castDuration", "missing")
    end
    local ok, dur = pcall(fn, unit)
    if not ok then
        return r:put(id .. ".castDuration", errValue(dur))
    end
    if dur == nil and not isSecret(dur) then
        return r:put(id .. ".castDuration", "nil")
    end
    r:put(id .. ".castDuration", typeName(dur))
    r:accepts(id .. ".setTimerDuration", bar, "SetTimerDuration", dur)
end

local function ctxBar(r)
    local bar = getScratch().bar
    if not bar then
        return r:put("P-05.bar", "missing")
    end
    local okMax, errMax = pcall(function()
        bar:SetMinMaxValues(0, UnitHealthMax("player"))
    end)
    r:put("P-05.setMinMax", okMax and true or errValue(errMax))
    local okVal, errVal = pcall(function()
        bar:SetValue(UnitHealth("player"), Enum.StatusBarInterpolation.ExponentialEaseOut)
    end)
    r:put("P-05.setValueInterpolated", okVal and true or errValue(errVal))
    r:ret("P-09.ctx.anchoringSecret", bar, "IsAnchoringSecret")
    castChecks(r, bar, "target")
    castChecks(r, bar, "player")
end

local function colorChecks(r, s, c)
    local percent = UnitHealthPercent
    if c.color == nil then
        return r:put("P-06.color.type", c.colorErr or "missing")
    end
    local ok, res = pcall(percent, "player", true, c.color)
    if not ok then
        return r:put("P-06.color.type", errValue(res))
    end
    r:put("P-06.color.type", typeName(res))
    if isSecret(res) then
        -- an opaque secret cannot be indexed; nothing more to learn here
        r:put("P-06.color.hasGetRGB", "secret")
        return
    end
    local has = type(res) == "table" and type(res.GetRGB) == "function"
    r:put("P-06.color.hasGetRGB", has)
    if has then
        local okBar, errBar = pcall(function()
            s.bar:SetStatusBarColor(res:GetRGB())
        end)
        r:put("P-06.color.statusBar", okBar and true or errValue(errBar))
        local okTex, errTex = pcall(function()
            s.tex:SetVertexColor(res:GetRGB())
        end)
        r:put("P-06.color.texture", okTex and true or errValue(errTex))
    end
end

local function ctxCurves(r)
    local s = getScratch()
    local c = getCurves()
    if type(UnitHealthPercent) ~= "function" then
        return r:put("P-06.percentScaled", "missing")
    end
    r:put("P-06.percentScaled", pickSec(1, pcall(UnitHealthPercent, "player", true, resolve("CurveConstants.ScaleTo100"))))
    colorChecks(r, s, c)
    if c.numeric == nil then
        return r:put("P-06.numericToAlpha", c.numericErr or "missing")
    end
    local ok, res = pcall(UnitHealthPercent, "player", true, c.numeric)
    if not ok then
        return r:put("P-06.numericToAlpha", errValue(res))
    end
    r:accepts("P-06.numericToAlpha", s.tex, "SetAlpha", res)
end

local function ctxCooldowns(r)
    r:val("P-12.cooldownsSecret", 1, resolve("C_Secrets.ShouldCooldownsBeSecret"))
    local get = resolve("C_ActionBar.GetActionCooldown")
    if type(get) ~= "function" then
        r:put("P-12.slot1.info", "missing")
    else
        local ok, info = pcall(get, 1)
        if not ok then
            r:put("P-12.slot1.info", errValue(info))
        elseif tableSecret(info) then
            r:put("P-12.slot1.info", "secret")
        elseif type(info) ~= "table" then
            r:put("P-12.slot1.info", sec(info))
        else
            r:put("P-12.slot1.info", "plain")
            local fields = { "startTime", "duration", "isEnabled", "isActive" }
            for i = 1, #fields do
                local okF, value = pcall(index, info, fields[i])
                r:put("P-12.slot1." .. fields[i], okF and sec(value) or errValue(value))
            end
        end
    end
    local usable = resolve("C_ActionBar.IsUsableAction")
    r:secOf("P-12.slot1.isUsable", 1, usable, 1)
    r:secOf("P-12.slot1.isLackingResources", 2, usable, 1)
    r:secOf("P-12.slot1.texture", 1, resolve("C_ActionBar.GetActionTexture"), 1)
    local duration = resolve("C_ActionBar.GetActionCooldownDuration")
    if type(duration) ~= "function" then
        r:put("P-13.durationType", "missing")
        return r:put("P-13.cooldownAccepts", "missing")
    end
    local ok, dur = pcall(duration, 1)
    if not ok then
        r:put("P-13.durationType", errValue(dur))
        return r:put("P-13.cooldownAccepts", "noduration")
    end
    r:put("P-13.durationType", dur == nil and "nil" or typeName(dur))
    if isSecret(dur) or dur ~= nil then
        r:accepts("P-13.cooldownAccepts", getScratch().cd, "SetCooldownFromDurationObject", dur)
    else
        r:put("P-13.cooldownAccepts", "noduration")
    end
end

local PLATE_FUNCTIONS = { { "UnitIsPlayer", "UnitIsPlayer", nil }, { "UnitIsFriend", "UnitIsFriend", "player" },
    { "UnitHealth", "UnitHealth", nil }, { "UnitName", "UnitName", nil } }

-- The game options that decide which plates the client creates and how friendly ones look: the plain value as the client
-- keeps it ("0", "1", ...) or "missing".
local PLATE_CVARS = { "nameplateShowFriendlyPlayers", "nameplateShowFriendlyNpcs", "nameplateShowFriendlyPlayerMinions",
    "nameplateShowOnlyNameForFriendlyPlayerUnits", "nameplateShowAll", "nameplateShowEnemies", "nameplateStyle",
    "nameplateSimplifiedTypes" }

local function cvarText(name)
    local get = (type(C_CVar) == "table" and C_CVar.GetCVar) or GetCVar
    if type(get) ~= "function" then
        return "missing"
    end
    local ok, value = pcall(get, name)
    if not ok or value == nil or isSecret(value) or type(value) ~= "string" then
        return "missing"
    end
    return string.sub(value, 1, 16)
end

local function ctxPlateTreatment(r)
    for i = 1, #PLATE_CVARS do
        r:put("P-08.cvar." .. PLATE_CVARS[i], cvarText(PLATE_CVARS[i]))
    end
    local p = Checks.plates
    for _, group in ipairs({ "seen", "treated", "left", "friendlyFrame" }) do
        local names = {}
        for name in pairs(p[group]) do
            names[#names + 1] = name
        end
        table.sort(names)
        for i = 1, #names do
            r:put("P-08." .. group .. "." .. names[i], p[group][names[i]])
        end
    end
end

-- The aura display of one bound plate on the client's container (no aura is read): per group the frames the client owns and
-- how many of them are shown; shown frames cannot be asked while auras are secret (access denied: "denied"). Fixed group
-- keys only. Context decides: the same probe in the open world and in a dungeon shows whether a group stays empty.
local PLATE_GROUPS = { "own", "ownx", "purge", "steal", "important", "dispel" }

local function ctxPlateAuras(r)
    local NPM = ns.Nameplates
    local bound = NPM and NPM.bound
    if type(bound) ~= "table" then
        return r:put("P-08.plateAura.state", "nomodule")
    end
    local display
    for _, P in pairs(bound) do
        if P.auras and P.auras.engine == "container" and P.aurasOn then
            display = P.auras
            break
        end
    end
    if not display or not display.container then
        return r:put("P-08.plateAura.state", "noplate")
    end
    r:put("P-08.plateAura.state", "container")
    local frame = display.container
    for i = 1, #PLATE_GROUPS do
        local key = PLATE_GROUPS[i]
        if display.spec and display.spec.groups then
            local ok, count = pcall(frame.GetAuraGroupFrameCount, frame, key)
            if ok and type(count) == "number" and count > 0 then
                r:put("P-08.plateAura." .. key .. ".frames", count)
                local shown, denied = 0, false
                for n = 1, count do
                    local okFrame, button = pcall(frame.GetAuraGroupFrame, frame, key, n)
                    if okFrame and button then
                        local okShown, value = pcall(button.IsShown, button)
                        if not okShown then
                            denied = true
                            break
                        elseif value == true then
                            shown = shown + 1
                        end
                    end
                end
                r:put("P-08.plateAura." .. key .. ".shown", denied and "denied" or shown)
            end
        end
    end
end

local function ctxPlates(r)
    local c = Checks.counters
    ctxPlateAuras(r)
    r:put("P-08.plateAdded", c.plateAdded)
    r:put("P-08.forbiddenAdded", c.forbiddenAdded)
    ctxPlateTreatment(r)
    local unit = c.lastPlate
    if unit == nil then
        for i = 1, #PLATE_FUNCTIONS do
            r:put("P-08.lastPlate." .. PLATE_FUNCTIONS[i][1], "noplate")
        end
        return
    end
    r:put("P-08.lastPlate.kind", c.lastPlateKind or "nil")
    local here = exists(unit)
    for i = 1, #PLATE_FUNCTIONS do
        local row = PLATE_FUNCTIONS[i]
        local id = "P-08.lastPlate." .. row[1]
        if not here then
            r:put(id, "nounit")
        elseif row[3] then
            r:secOf(id, 1, _G[row[2]], row[3], unit)
        else
            r:secOf(id, 1, _G[row[2]], unit)
        end
    end
end

-- Notification system probes (N-03): what the client's cooldown manager, secrecy tables, duration objects, sounds and aura
-- events do. Nothing here is stored beyond counts, tokens and numbers; spell ids live in memory only and are never recorded.
-- Bounded: at most MAX_CATEGORIES categories, MAX_IDS entries per category, MAX_SPELLS spells, counters capped at COUNT_CAP.

local match = string.match
local MAX_CATEGORIES, MAX_IDS, MAX_SPELLS, BOOK_SPELLS, BOOK_SLOTS, SAMPLE_SIZE = 12, 40, 60, 40, 400, 6
local COUNT_CAP, MAX_CONTEXTS, MAX_UPDATES, SAMPLE_AGE, TRY_GAP, ARM_TIMEOUT = 9999, 24, 5, 30, 0.25, 120
local POWER_LAST = 20
local UPDATE_FIELDS = { "addedAuras", "updatedAuraInstanceIDs", "removedAuraInstanceIDs", "isFullUpdate" }
local DURATION_METHODS = { "IsZero", "HasExpired", "GetRemainingDuration", "HasSecretValues" }
local SECRECY_APIS = { "GetSpellCooldownSecrecy", "GetSpellAuraSecrecy", "GetSpellCastSecrecy", "GetPowerTypeSecrecy",
    "ShouldCooldownsBeSecret", "ShouldAurasBeSecret" }
local SPELL_APIS = { "GetSpellCooldown", "GetSpellCooldownDuration", "GetSpellCharges", "IsSpellUsable", "IsSpellInRange" }

-- Live state shared with Probe.lua (events) and the checks below; counters per context key, at most MAX_CONTEXTS keys.
local Notify = { byCtx = {}, contexts = 0, sample = nil, sampleAt = nil, pending = false, armedAt = 0, lastTry = 0,
    prev = {}, lastObs = -100, probeOn = false, tickerOn = false, castSince = false }
Checks.notify = Notify

local function bump(c, field)
    if c and c[field] < COUNT_CAP then
        c[field] = c[field] + 1
    end
end

local function bumpKey(map, key)
    local v = map[key] or 0
    if v < COUNT_CAP then
        map[key] = v + 1
    end
end

local function counters(key)
    if type(key) ~= "string" then
        return nil
    end
    local c = Notify.byCtx[key]
    if c == nil and Notify.contexts < MAX_CONTEXTS then
        c = { armed = 0, done = 0, skipped = 0, cdAll = 0, cdWithSpell = 0, cdWithoutSpell = 0, charges = 0, glowShow = 0,
            glowHide = 0, auraEvents = 0, updates = {}, n = {} }
        Notify.byCtx[key] = c
        Notify.contexts = Notify.contexts + 1
    end
    return c
end

-- The counters of ProbePlates.lua (P-39 to P-49) live in the same context entries.
Notify.counters, Notify.bumpKey = counters, bumpKey

function Notify.Reset()
    Notify.byCtx, Notify.contexts, Notify.sample, Notify.sampleAt, Notify.pending = {}, 0, nil, nil, false
end

local function safeCount(v)
    return type(v) == "number" and not isSecret(v) and v >= 0 and v or nil
end

-- Reads one field of a table-like value; the class of the result without touching it: plain|secret|nil|error.
local function fieldClass(t, key)
    local ok, v = pcall(index, t, key)
    if not ok then
        return "error"
    end
    if tableSecret(v) then
        return "secret"
    end
    return sec(v)
end

-- Kind of a call result: secret, nil, boolean (plain), type:<lua type>.
local function kindOf(v)
    if isSecret(v) then
        return "secret"
    end
    if v == nil then
        return "nil"
    end
    if type(v) == "boolean" then
        return "boolean"
    end
    return "type:" .. type(v)
end

-- The client's cooldown manager: per category the entry count and how many are known / linked / self aura / charges;
-- plus the spell ids behind them (memory only) for the secrecy histogram and the cooldown sample.
local function gatherViewer()
    local v = { exists = type(resolve("C_CooldownViewer")) == "table", cats = {}, spells = {}, essential = {}, tracked = nil }
    local setFn = resolve("C_CooldownViewer.GetCooldownViewerCategorySet")
    local infoFn = resolve("C_CooldownViewer.GetCooldownViewerCooldownInfo")
    local enum = resolve("Enum.CooldownViewerCategory")
    v.hasSet, v.hasInfo = type(setFn) == "function", type(infoFn) == "function"
    if type(enum) ~= "table" then
        return v
    end
    local list = {}
    for name, value in pairs(enum) do
        if type(name) == "string" and type(value) == "number" and match(name, "^%a+$") and #name <= 24 then
            list[#list + 1] = { name = name, value = value }
        end
    end
    sort(list, function(a, b)
        return a.value < b.value or (a.value == b.value and a.name < b.name)
    end)
    local seen, total = {}, 0
    for i = 1, math.min(#list, MAX_CATEGORIES) do
        local cat = list[i]
        local row = { name = cat.name, count = "missing", known = 0, linked = 0, selfAura = 0, charges = 0 }
        v.cats[#v.cats + 1] = row
        if v.hasSet then
            local ok, ids = pcall(setFn, cat.value, false)
            if not ok then
                row.count = errValue(ids)
            elseif tableSecret(ids) then
                row.count = "secret"
            elseif type(ids) ~= "table" then
                row.count = kindOf(ids)
            else
                row.count = math.min(#ids, COUNT_CAP)
                for n = 1, math.min(#ids, MAX_IDS) do
                    local id = ids[n]
                    if v.hasInfo and type(id) == "number" and not isSecret(id) then
                        local okI, info = pcall(infoFn, id)
                        if okI and type(info) == "table" and not tableSecret(info) then
                            local okK, known = pcall(index, info, "isKnown")
                            local okL, linked = pcall(index, info, "linkedSpellIDs")
                            local okS, selfAura = pcall(index, info, "selfAura")
                            local okC, charges = pcall(index, info, "charges")
                            local isKnown = okK and known == true
                            row.known = row.known + (isKnown and 1 or 0)
                            row.linked = row.linked + ((okL and type(linked) == "table" and not tableSecret(linked)
                                and #linked > 0) and 1 or 0)
                            row.selfAura = row.selfAura + ((okS and selfAura == true) and 1 or 0)
                            row.charges = row.charges + ((okC and charges == true) and 1 or 0)
                            local okSp, spell = pcall(index, info, "spellID")
                            if okSp and type(spell) == "number" and not isSecret(spell) then
                                if total < MAX_SPELLS and not seen[spell] then
                                    seen[spell] = true
                                    total = total + 1
                                    v.spells[#v.spells + 1] = spell
                                end
                                if isKnown and cat.name == "Essential" and #v.essential < SAMPLE_SIZE then
                                    v.essential[#v.essential + 1] = spell
                                end
                                if v.tracked == nil and (cat.name == "TrackedBuff" or cat.name == "TrackedBar") then
                                    v.tracked = spell
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return v
end

-- The first active spells of the spell book (memory only).
local function gatherBook(limit)
    local out = {}
    local book = resolve("C_SpellBook")
    if type(book) ~= "table" or type(book.GetNumSpellBookSkillLines) ~= "function" then
        return out
    end
    local okN, lines = pcall(book.GetNumSpellBookSkillLines)
    if not okN or type(lines) ~= "number" or isSecret(lines) then
        return out
    end
    local bank = resolve("Enum.SpellBookSpellBank.Player") or 0
    local spellType = resolve("Enum.SpellBookItemType.Spell")
    local scanned = 0
    for i = 1, math.min(lines, 12) do
        local okL, line = pcall(book.GetSpellBookSkillLineInfo, i)
        if okL and type(line) == "table" and not tableSecret(line) then
            local okO, offset = pcall(index, line, "itemIndexOffset")
            local okC, num = pcall(index, line, "numSpellBookItems")
            if okO and okC and safeCount(offset) and safeCount(num) then
                for slot = offset + 1, offset + num do
                    scanned = scanned + 1
                    if scanned > BOOK_SLOTS or #out >= limit then
                        return out
                    end
                    local okI, item = pcall(book.GetSpellBookItemInfo, slot, bank)
                    if okI and type(item) == "table" and not tableSecret(item) then
                        local okP, passive = pcall(index, item, "isPassive")
                        local okA, spell = pcall(index, item, "spellID")
                        if not (okA and type(spell) == "number") then
                            okA, spell = pcall(index, item, "actionID")
                        end
                        local okT, kind = pcall(index, item, "itemType")
                        if okP and passive ~= true and okA and type(spell) == "number" and not isSecret(spell)
                            and (spellType == nil or (okT and kind == spellType)) then
                            out[#out + 1] = spell
                        end
                    end
                end
            end
        end
    end
    return out
end

-- Up to SAMPLE_SIZE known Essential spells of the cooldown manager, else the first spell book spells.
local function gatherSample(viewer)
    viewer = viewer or gatherViewer()
    if #viewer.essential > 0 then
        return viewer.essential, "viewer"
    end
    local book = gatherBook(SAMPLE_SIZE)
    return book, #book > 0 and "book" or "none"
end

-- Group P-24: the cooldown manager of the client ---------------------------------------------------------------------
local function ctxViewer(r)
    local v = r.viewer
    r:put("P-24.exists", v.exists)
    local available = resolve("C_CooldownViewer.IsCooldownViewerAvailable")
    r:val("P-24.available", 1, available)
    r:val("P-24.reason", 2, available)
    r:put("P-24.categories", #v.cats)
    for i = 1, #v.cats do
        local row, id = v.cats[i], "P-24.cat." .. v.cats[i].name
        r:put(id .. ".count", row.count)
        if type(row.count) == "number" then
            r:put(id .. ".known", row.known)
            r:put(id .. ".linked", row.linked)
            r:put(id .. ".selfAura", row.selfAura)
            r:put(id .. ".charges", row.charges)
        end
    end
end

-- Group P-25: secrecy levels ---------------------------------------------------------------------------------------------
local function digit(ok, v)
    if not ok then
        return "e"
    end
    if isSecret(v) then
        return "s"
    end
    if v == nil then
        return "n"
    end
    if type(v) == "number" and v >= 0 and v <= 9 and v == math.floor(v) then
        return tostring(v)
    end
    return "x"
end

local function secrecyBuckets()
    local never, always, contextual = 0, 1, 2
    local enum = resolve("Enum.SecrecyLevel")
    if type(enum) == "table" then
        never = type(enum.NeverSecret) == "number" and enum.NeverSecret or never
        always = type(enum.AlwaysSecret) == "number" and enum.AlwaysSecret or always
        contextual = type(enum.ContextuallySecret) == "number" and enum.ContextuallySecret or contextual
    end
    return never, always, contextual
end

local function histogram(r, id, fn, spells)
    local never, always, contextual = secrecyBuckets()
    local h = { never = 0, always = 0, contextual = 0, other = 0, error = 0 }
    for i = 1, #spells do
        local ok, level = pcall(fn, spells[i])
        local bucket = "other"
        if not ok then
            bucket = "error"
        elseif not isSecret(level) and type(level) == "number" then
            bucket = level == never and "never" or level == always and "always" or level == contextual and "contextual" or "other"
        end
        h[bucket] = h[bucket] + 1
    end
    for bucket, n in pairs(h) do
        r:put(id .. "." .. bucket, n)
    end
end

local function ctxSecrecy(r)
    for i = 1, #SECRECY_APIS do
        r:put("P-25.api." .. SECRECY_APIS[i], type(resolve("C_Secrets." .. SECRECY_APIS[i])) == "function")
    end
    local state = resolve("C_RestrictedActions.GetAddOnRestrictionState")
    r:put("P-25.api.GetAddOnRestrictionState", type(state) == "function")
    r:val("P-25.state.cooldownsSecret", 1, resolve("C_Secrets.ShouldCooldownsBeSecret"))
    r:val("P-25.state.aurasSecret", 1, resolve("C_Secrets.ShouldAurasBeSecret"))
    local kinds = resolve("Enum.AddOnRestrictionType")
    if type(state) ~= "function" or type(kinds) ~= "table" then
        r:put("P-25.restrictionState", type(state) ~= "function" and "missing" or "noenum")
    else
        local keys = {}
        for key in pairs(kinds) do
            if type(key) == "string" and match(key, "^%a+$") and #key <= 24 and type(kinds[key]) == "number" then
                keys[#keys + 1] = key
            end
        end
        sort(keys)
        for i = 1, math.min(#keys, 12) do
            r:val("P-25.restrictionState." .. keys[i], 1, state, kinds[keys[i]])
        end
    end

    local spells, source = r.viewer.spells, "viewer"
    if #spells == 0 then
        spells, source = gatherBook(BOOK_SPELLS), "book"
    end
    if #spells == 0 then
        source = "none"
    end
    r:put("P-25.hist.source", source)
    r:put("P-25.hist.spells", #spells)
    local parts = { { "cooldown", "GetSpellCooldownSecrecy" }, { "aura", "GetSpellAuraSecrecy" }, { "cast", "GetSpellCastSecrecy" } }
    for i = 1, #parts do
        local fn = resolve("C_Secrets." .. parts[i][2])
        if type(fn) ~= "function" then
            r:put("P-25.hist." .. parts[i][1], "missing")
        else
            histogram(r, "P-25.hist." .. parts[i][1], fn, spells)
        end
    end

    local power = resolve("C_Secrets.GetPowerTypeSecrecy")
    if type(power) ~= "function" then
        return r:put("P-25.powerSecrecy", "missing")
    end
    local chars = {}
    for t = 0, POWER_LAST do
        chars[#chars + 1] = digit(pcall(power, t))
    end
    r:put("P-25.powerSecrecy", table.concat(chars))
end

-- Group P-26: cooldown behaviour on the sampled spells ---------------------------------------------------------------
local function durationObject(r, id, spell)
    local fn = resolve("C_Spell.GetSpellCooldownDuration")
    if type(fn) ~= "function" then
        return r:put(id .. ".durationObj", "missing")
    end
    local ok, obj = pcall(fn, spell)
    if not ok then
        return r:put(id .. ".durationObj", errValue(obj))
    end
    r:put(id .. ".durationObj", obj == nil and "nil" or typeName(obj))
    if obj == nil or isSecret(obj) or (type(obj) ~= "table" and type(obj) ~= "userdata") then
        return
    end
    for i = 1, #DURATION_METHODS do
        local name = DURATION_METHODS[i]
        local okM, method = pcall(index, obj, name)
        if not okM or type(method) ~= "function" then
            r:put(id .. ".obj." .. name, "missing")
        else
            local okC, result = pcall(method, obj)
            r:put(id .. ".obj." .. name, okC and sec(result) or "error")
        end
    end
end

local function infoClass(r, id, ok, info)
    if not ok then
        r:put(id, errValue(info))
    elseif tableSecret(info) then
        r:put(id, "secret")
    elseif type(info) ~= "table" then
        r:put(id, kindOf(info))
    else
        r:put(id, "plain")
        return info
    end
end

local function ctxCooldownBehaviour(r)
    for i = 1, #SPELL_APIS do
        r:put("P-26.api." .. SPELL_APIS[i], type(resolve("C_Spell." .. SPELL_APIS[i])) == "function")
    end
    local sample = r.sample
    r:put("P-26.sampleSource", r.sampleSource)
    r:put("P-26.sampleCount", #sample)
    local get = resolve("C_Spell.GetSpellCooldown")
    local charges = resolve("C_Spell.GetSpellCharges")
    local usable = resolve("C_Spell.IsSpellUsable")
    local range = resolve("C_Spell.IsSpellInRange")
    for i = 1, #sample do
        local spell, id = sample[i], "P-26." .. i
        if type(get) ~= "function" then
            r:put(id .. ".info", "missing")
        else
            local info = infoClass(r, id .. ".info", pcall(get, spell))
            if info then
                for _, field in ipairs({ "isActive", "isOnGCD", "startTime", "duration" }) do
                    r:put(id .. "." .. field, fieldClass(info, field))
                end
            end
        end
        durationObject(r, id, spell)
        if type(charges) ~= "function" then
            r:put(id .. ".charges.info", "missing")
        else
            local info = infoClass(r, id .. ".charges.info", pcall(charges, spell))
            if info then
                r:put(id .. ".charges.maxCharges", fieldClass(info, "maxCharges"))
                r:put(id .. ".charges.isActive", fieldClass(info, "isActive"))
            end
        end
        for _, row in ipairs({ { "usable", usable }, { "inRange", range } }) do
            if type(row[2]) ~= "function" then
                r:put(id .. "." .. row[1], "missing")
            else
                local ok, result = pcall(row[2], spell, row[1] == "inRange" and "target" or nil)
                r:put(id .. "." .. row[1], ok and kindOf(result) or errValue(result))
            end
        end
    end
end

-- Group P-27: OnCooldownDone with a duration object, cooldown and glow events ------------------------------------
local function ctxCooldownDone(r)
    local c = Notify.byCtx[r.key]
    local function n(field)
        return c and c[field] or 0
    end
    r:put("P-27.frame", Notify.frameState or "none")
    r:put("P-27.armed", n("armed"))
    r:put("P-27.done", n("done"))
    r:put("P-27.skippedNoPlainGcd", n("skipped"))
    r:put("P-27.event.cooldown", n("cdAll"))
    r:put("P-27.event.cooldownWithSpell", n("cdWithSpell"))
    r:put("P-27.event.cooldownWithoutSpell", n("cdWithoutSpell"))
    r:put("P-27.event.charges", n("charges"))
    r:put("P-27.event.glowShow", n("glowShow"))
    r:put("P-27.event.glowHide", n("glowHide"))
end

-- Group P-28: sounds (nothing is played, nothing is registered) ----------------------------------------------------
local function ctxSounds(r)
    r:put("P-28.api.PlaySound", type(resolve("PlaySound")) == "function")
    r:put("P-28.api.C_Sound.PlaySound", type(resolve("C_Sound.PlaySound")) == "function")
    r:put("P-28.api.PlaySoundFile", type(resolve("PlaySoundFile")) == "function")
    r:put("P-28.api.AddAuraSound", type(resolve("C_UnitAuras.AddAuraSound")) == "function")
    r:put("P-28.api.RemoveAuraSound", type(resolve("C_UnitAuras.RemoveAuraSound")) == "function")
    local enum = resolve("Enum.UnitAuraSoundTrigger")
    if type(enum) ~= "table" then
        return r:put("P-28.trigger", "missing")
    end
    local keys = {}
    for key, value in pairs(enum) do
        if type(key) == "string" and match(key, "^%a+$") and #key <= 24 and type(value) == "number" then
            keys[#keys + 1] = key
        end
    end
    sort(keys)
    for i = 1, math.min(#keys, 8) do
        r:put("P-28.trigger." .. keys[i], enum[keys[i]])
    end
end

-- Group P-29: auras ---------------------------------------------------------------------------------------------------
local function ctxAuraNotify(r)
    local spell = r.viewer.tracked
    local get = resolve("C_UnitAuras.GetPlayerAuraBySpellID")
    if type(get) ~= "function" then
        r:put("P-29.playerAura", "missing")
    elseif spell == nil then
        r:put("P-29.playerAura", "nospell")
    else
        local ok, result = pcall(get, spell)
        r:put("P-29.playerAura", ok and kindOf(result) or "error")
    end
    local c = Notify.byCtx[r.key]
    r:put("P-29.update.count", c and c.auraEvents or 0)
    local rows = c and c.updates or {}
    for i = 1, #rows do
        r:put("P-29.update." .. i .. ".info", rows[i].info)
        for j = 1, #UPDATE_FIELDS do
            r:put("P-29.update." .. i .. "." .. UPDATE_FIELDS[j], rows[i][UPDATE_FIELDS[j]])
        end
    end
end

-- Events (called by Probe.lua while the probe is on) -----------------------------------------------------------------

-- Class of one UNIT_AURA updateInfo for the player: the first MAX_UPDATES per context are classified.
function Notify.NoteAura(key, info)
    local c = counters(key)
    if not c then
        return
    end
    bump(c, "auraEvents")
    if #c.updates >= MAX_UPDATES then
        return
    end
    local row, whole, absent = {}, nil, false
    if info == nil then
        whole, absent = "nil", true
    elseif tableSecret(info) then
        whole = "secret"
    elseif type(info) ~= "table" then
        whole, absent = kindOf(info), true
    end
    row.info = whole or "plain"
    for i = 1, #UPDATE_FIELDS do
        if absent then
            row[UPDATE_FIELDS[i]] = "absent"
        elseif whole then
            row[UPDATE_FIELDS[i]] = whole
        else
            local class = fieldClass(info, UPDATE_FIELDS[i])
            row[UPDATE_FIELDS[i]] = class == "nil" and "absent" or class
        end
    end
    c.updates[#c.updates + 1] = row
end

local EVENT_FIELDS = { SPELL_UPDATE_CHARGES = "charges", SPELL_ACTIVATION_OVERLAY_GLOW_SHOW = "glowShow",
    SPELL_ACTIVATION_OVERLAY_GLOW_HIDE = "glowHide" }

-- Counts one client event; for SPELL_UPDATE_COOLDOWN `spell` only tells whether a payload came with it.
function Notify.NoteEvent(key, event, spell, second, third)
    local c = counters(key)
    if not c then
        return
    end
    if event == "SPELL_UPDATE_COOLDOWN" then
        bump(c, "cdAll")
        bump(c, sec(spell) == "nil" and "cdWithoutSpell" or "cdWithSpell")
    elseif EVENT_FIELDS[event] then
        bump(c, EVENT_FIELDS[event])
    elseif event == "SPELL_RANGE_CHECK_UPDATE" then
        bumpKey(c.n, "rangeCheck")
        bumpKey(c.n, (isSecret(spell) or isSecret(second) or isSecret(third)) and "rangeSecret" or "rangePlain")
    elseif event == "SPELL_UPDATE_USABLE" then
        bumpKey(c.n, "usable")
    elseif event == "ACTION_RANGE_CHECK_UPDATE" then
        bumpKey(c.n, "actionRange")
    end
end

local function onDone()
    Notify.pending = false
    bump(counters(Notify.keyOf and Notify.keyOf() or nil), "done")
end

-- The cooldown element that listens for OnCooldownDone; created on the first arming. It stays shown with zero alpha: a
-- hidden frame may not run its cooldown timer, and the notification system will not use a hidden one either.
local function ensureFrame()
    if Notify.cd then
        return Notify.cd
    end
    if Notify.frameState ~= nil then
        return nil
    end
    local ok, f = pcall(CreateFrame, "Cooldown", nil, UIParent)
    if not ok or f == nil then
        Notify.frameState = ok and "nil" or errValue(f)
        return nil
    end
    pcall(f.SetSize, f, 1, 1)
    pcall(f.SetAlpha, f, 0)
    pcall(f.SetHideCountdownNumbers, f, true)
    pcall(f.SetDrawEdge, f, false)
    pcall(f.SetDrawSwipe, f, false)
    pcall(f.SetScript, f, "OnCooldownDone", onDone)
    Notify.cd, Notify.frameState = f, "created"
    return f
end

local function sampleNow(now)
    if Notify.sample == nil or Notify.sampleAt == nil or now - Notify.sampleAt >= SAMPLE_AGE then
        Notify.sample = gatherSample()
        Notify.sampleAt = now
        Notify.prev = {}
    end
    return Notify.sample
end

-- Arms the frame from the duration object of a sampled spell that is active and not on the global cooldown. Called from
-- SPELL_UPDATE_COOLDOWN, at most every TRY_GAP seconds and only while no earlier arming is still running.
function Notify.TryArm(key)
    local get = resolve("C_Spell.GetSpellCooldown")
    local dur = resolve("C_Spell.GetSpellCooldownDuration")
    if type(get) ~= "function" or type(dur) ~= "function" then
        return
    end
    local now = GetTime()
    if now - Notify.lastTry < TRY_GAP or (Notify.pending and now - Notify.armedAt < ARM_TIMEOUT) then
        return
    end
    Notify.lastTry = now
    local c = counters(key)
    if not c then
        return
    end
    local list = sampleNow(now)
    for i = 1, #list do
        local ok, info = pcall(get, list[i])
        if ok and type(info) == "table" and not tableSecret(info) then
            local okA, active = pcall(index, info, "isActive")
            local okG, gcd = pcall(index, info, "isOnGCD")
            if okA and okG and not isSecret(active) and not isSecret(gcd) then
                if active == true and gcd ~= true then
                    local okD, obj = pcall(dur, list[i])
                    local frame = okD and obj ~= nil and ensureFrame() or nil
                    if frame and pcall(frame.SetCooldownFromDurationObject, frame, obj) then
                        Notify.pending, Notify.armedAt = true, now
                        bump(c, "armed")
                        return
                    end
                end
            else
                bump(c, "skipped")
            end
        end
    end
end

-- Group P-30 / P-31 state: the global cooldown flag in three places, own casts ---------------------------------------------
-- Everything is counted per context in c.n (fixed names, capped); spell ids stay in memory (sample, pending) only.

local FLAG_CLASSES = { "true", "false", "secret", "missing" }
local PLACES = { "a", "b", "c" }
local DELAY_BUCKETS = { "same", "lt025", "lt05", "lt15", "later" }
local OBSERVE_GAP, ACTIVE_WINDOW, OWN_CAST_GAP, DELAY_MAX, TICK = 0.1, 30, 2.5, 5, 0.5
local TICK_KEY = "probeGcd"

-- plain true / plain false / secret / missing (nil, other type or an error) without touching the value
local function flagClass(info, field)
    local ok, v = pcall(index, info, field)
    if not ok then
        return "missing"
    end
    if isSecret(v) then
        return "secret"
    end
    if v == true then
        return "true"
    end
    if v == false then
        return "false"
    end
    return "missing"
end

local function delayBucket(delay, same)
    if same then
        return "same"
    end
    return delay < 0.25 and "lt025" or delay < 0.5 and "lt05" or delay < 1.5 and "lt15" or "later"
end

local function expirePending(now)
    local p = Notify.pendingCast
    if p and now - p.t > DELAY_MAX then
        bumpKey((counters(p.key) or { n = {} }).n, "delay.later")
        Notify.pendingCast = nil
    end
end

local startTicker

-- One look at the sampled spells (or only `only`) from place a (SPELL_UPDATE_COOLDOWN), b (ticker) or c (own cast).
local function observe(place, key, now, only, same)
    local c = counters(key)
    local get = resolve("C_Spell.GetSpellCooldown")
    if not c or type(get) ~= "function" then
        return
    end
    local list = sampleNow(now)
    local gcdFlagged = false
    for i = 1, #list do
        local spell = list[i]
        if only == nil or only == spell then
            local act, gcd = "missing", "missing"
            local ok, info = pcall(get, spell)
            if ok and type(info) == "table" and not tableSecret(info) then
                act, gcd = flagClass(info, "isActive"), flagClass(info, "isOnGCD")
            end
            bumpKey(c.n, place .. ".isActive." .. act)
            bumpKey(c.n, place .. ".isOnGCD." .. gcd)
            if act == "true" then
                Notify.activeAt = now
                startTicker()
            end
            if place == "b" then
                if gcd == "true" and not gcdFlagged and (Notify.lastCast == nil or now - Notify.lastCast > OWN_CAST_GAP) then
                    gcdFlagged = true
                    bumpKey(c.n, "gcdWithoutCast")
                end
                if Notify.prev[i] == "false" and act == "true" and not Notify.castSince then
                    bumpKey(c.n, "flicker")
                end
                Notify.prev[i] = act
            end
            local p = Notify.pendingCast
            if p and p.spell == spell and act == "true" and gcd == "false" then
                bumpKey((counters(p.key) or c).n, "delay." .. delayBucket(now - p.t, same))
                Notify.pendingCast = nil
            end
        end
    end
end

-- The 0.5 s check: only while the probe is on and a sampled spell was seen active within ACTIVE_WINDOW seconds.
local function stopTicker()
    Notify.tickerOn = false
    if ns.E then
        ns.E.Cancel(TICK_KEY)
    end
end

local function tick()
    local now = GetTime()
    if Notify.activeAt == nil or now - Notify.activeAt > ACTIVE_WINDOW or not Notify.probeOn then
        return stopTicker()
    end
    expirePending(now)
    observe("b", Notify.keyOf and Notify.keyOf() or nil, now)
    Notify.castSince = false
end

function startTicker()
    if Notify.tickerOn or not Notify.probeOn or not ns.E then
        return
    end
    Notify.tickerOn = true
    Notify.castSince = false
    ns.E.Every(TICK_KEY, TICK, tick)
end

-- Place a: called from the SPELL_UPDATE_COOLDOWN handler, at most every OBSERVE_GAP seconds.
function Notify.ObserveEvent(key)
    local now = GetTime()
    if now - Notify.lastObs < OBSERVE_GAP then
        return
    end
    Notify.lastObs = now
    expirePending(now)
    observe("a", key, now)
end

-- Place c and P-31: an own cast (UNIT_SPELLCAST_SUCCEEDED of the player).
function Notify.NoteCast(key, spell)
    local c = counters(key)
    if not c then
        return
    end
    local now = GetTime()
    local kind = isSecret(spell) and "secret" or type(spell) == "number" and "plain" or "missing"
    bumpKey(c.n, "cast." .. kind)
    expirePending(now)
    if Notify.pendingCast then
        bumpKey((counters(Notify.pendingCast.key) or c).n, "delay.later")
        Notify.pendingCast = nil
    end
    Notify.lastCast, Notify.castSince = now, true
    if kind ~= "plain" then
        return
    end
    local list = sampleNow(now)
    for i = 1, #list do
        if list[i] == spell then
            Notify.pendingCast = { spell = spell, t = now, key = key }
            return observe("c", key, now, spell, true)
        end
    end
end

local function ctxGcdFlag(r)
    local c = Notify.byCtx[r.key]
    local n = c and c.n or {}
    for i = 1, #PLACES do
        for _, field in ipairs({ "isActive", "isOnGCD" }) do
            for j = 1, #FLAG_CLASSES do
                local k = PLACES[i] .. "." .. field .. "." .. FLAG_CLASSES[j]
                r:put("P-30." .. k, n[k] or 0)
            end
        end
    end
    r:put("P-30.gcdWithoutCast", n.gcdWithoutCast or 0)
    r:put("P-30.flicker", n.flicker or 0)
end

local function ctxOwnCast(r)
    local c = Notify.byCtx[r.key]
    local n = c and c.n or {}
    r:put("P-31.cast.plain", n["cast.plain"] or 0)
    r:put("P-31.cast.secret", n["cast.secret"] or 0)
    r:put("P-31.cast.missing", n["cast.missing"] or 0)
    for i = 1, #DELAY_BUCKETS do
        r:put("P-31.delay." .. DELAY_BUCKETS[i], n["delay." .. DELAY_BUCKETS[i]] or 0)
    end
end

-- Group P-32: group roles ---------------------------------------------------------------------------------------------
local ROLE_TOKENS = { TANK = true, HEALER = true, DAMAGER = true, NONE = true }
local ROLE_ORDER = { "TANK", "HEALER", "DAMAGER", "NONE", "secret", "error", "other", "nounit" }

local function roleToken(unit)
    if not exists(unit) then
        return "nounit"
    end
    local ok, role = pcall(UnitGroupRolesAssigned, unit)
    if not ok then
        return "error"
    end
    if isSecret(role) then
        return "secret"
    end
    return ROLE_TOKENS[role] and role or "other"
end

local function roleHistogram(r, id, units)
    local h = {}
    for i = 1, #units do
        local token = roleToken(units[i])
        h[token] = (h[token] or 0) + 1
    end
    for i = 1, #ROLE_ORDER do
        r:put(id .. "." .. ROLE_ORDER[i], h[ROLE_ORDER[i]] or 0)
    end
end

local function ctxRoles(r)
    if type(UnitGroupRolesAssigned) ~= "function" then
        return r:put("P-32.api", "missing")
    end
    r:put("P-32.player", roleToken("player"))
    roleHistogram(r, "P-32.party", { "party1", "party2", "party3", "party4" })
    local okRaid, raid = pcall(IsInRaid or function() return false end)
    local inRaid = okRaid and raid == true
    r:put("P-32.inRaid", inRaid)
    if inRaid then
        local units = {}
        for i = 1, 10 do
            units[i] = "raid" .. i
        end
        roleHistogram(r, "P-32.raid", units)
    end
end

-- P-21: aura instance ids of the player in the current context ---------------------------------------------------
local function ctxAuraIds(r)
    local fn = resolve("C_UnitAuras.GetUnitAuraInstanceIDs")
    if type(fn) ~= "function" then
        return r:put("P-21.kind", "missing")
    end
    local ok, ids = pcall(fn, "player", "HELPFUL")
    if not ok then
        return r:put("P-21.kind", "error")
    end
    if ids == nil then
        return r:put("P-21.kind", "nil")
    end
    if tableSecret(ids) then
        return r:put("P-21.kind", "secret")
    end
    if type(ids) ~= "table" then
        return r:put("P-21.kind", kindOf(ids))
    end
    r:put("P-21.kind", "table")
    r:put("P-21.count", math.min(#ids, MAX_IDS))
    r:put("P-21.first", #ids > 0 and sec(ids[1]) or "nil")
end

-- Group P-33: range and usable events ------------------------------------------------------------------------------------
local function ctxRangeEvents(r)
    local c = Notify.byCtx[r.key]
    local n = c and c.n or {}
    r:put("P-33.event.rangeCheck", n.rangeCheck or 0)
    r:put("P-33.event.rangeCheckPlain", n.rangePlain or 0)
    r:put("P-33.event.rangeCheckSecret", n.rangeSecret or 0)
    r:put("P-33.event.usable", n.usable or 0)
    r:put("P-33.event.actionRange", n.actionRange or 0)
end

function Notify.Start()
    Notify.probeOn = true
end

function Notify.Stop()
    Notify.pending, Notify.probeOn, Notify.pendingCast, Notify.prev = false, false, nil, {}
    stopTicker()
end

-- Group P-34 and P-35: counters kept by the modules (always on, plain integers); the probe only reads them -------------
local HIT_KEYS = { "canAllowedCombat", "canAllowedRest", "canRefusedCombat", "canRefusedRest", "setOk", "setFailed",
    "restored", "retries" }
local ALERT_KEYS = { "armed", "ends", "unknownEnds", "observations", "shortEnds", "resets", "swallowed" }

local function capped(v)
    return type(v) == "number" and v == v and math.min(math.max(v, 0), COUNT_CAP) or 0
end

local function ctxHitCounters(r)
    local NP = ns.NP
    local stats = NP and NP.hitStats
    if type(stats) ~= "table" then
        return r:put("P-34.state", "nomodule")
    end
    for i = 1, #HIT_KEYS do
        r:put("P-34." .. HIT_KEYS[i], capped(stats[HIT_KEYS[i]]))
    end
end

-- Group P-38: how the nameplates decided which plate is the target, inside an instance and outside (Update.lua).
local TARGET_KEYS = { "plateWorld", "plainWorld", "secretWorld", "plateInstance", "plainInstance", "secretInstance" }

local function ctxTargetCounters(r)
    local NP = ns.NP
    local stats = NP and NP.targetStats
    if type(stats) ~= "table" then
        return r:put("P-38.state", "nomodule")
    end
    for i = 1, #TARGET_KEYS do
        r:put("P-38." .. TARGET_KEYS[i], capped(stats[TARGET_KEYS[i]]))
    end
end

local function ctxResetCounters(r)
    local CD = ns.CD
    local stats = CD and CD.Alerts and CD.Alerts.stats
    if type(stats) ~= "table" then
        return r:put("P-35.state", "nomodule")
    end
    for i = 1, #ALERT_KEYS do
        r:put("P-35." .. ALERT_KEYS[i], capped(stats[ALERT_KEYS[i]]))
    end
    local read = CD.Watch and CD.Watch.RecordStats
    if type(read) ~= "function" then
        return r:put("P-35.records", "missing")
    end
    local ok, records, confirmed, variable, few = pcall(read)
    if not ok then
        return r:put("P-35.records", errValue(records))
    end
    r:put("P-35.records", capped(records))
    r:put("P-35.confirmed", capped(confirmed))
    r:put("P-35.variable", capped(variable))
    r:put("P-35.fewObservations", capped(few))
end

-- Group P-36: the tracked boosts of the alert row (kinds by the cooldown manager's lists, the client's container)
local function ctxTracked(r)
    local CD = ns.CD
    local W = CD and CD.Watch
    local T = CD and CD.Tracked
    if type(W) ~= "table" or type(W.TrackedStats) ~= "function" or type(T) ~= "table" then
        return r:put("P-36.state", "nomodule")
    end
    local ok, total, long, short, unknown = pcall(W.TrackedStats)
    if not ok then
        return r:put("P-36.entries", errValue(total))
    end
    r:put("P-36.entries", capped(total))
    r:put("P-36.long", capped(long))
    r:put("P-36.short", capped(short))
    r:put("P-36.unknown", capped(unknown))
    r:put("P-36.container", T.container ~= nil)
    r:put("P-36.failed", T.failed == true)
    -- full stacks: places the stack groups hold (0 while none is in use), or given up
    r:put("P-36.stackPlaces", type(T.stackPlaces) == "number" and T.stackPlaces or 0)
    r:put("P-36.stackFailed", T.stackFailed == true)
end

-- Group P-37: the DoT forecast (counters of the service, secrecy classes of the APIs it reads, the damage meter)
local DOT_KEYS = { "sent", "sentTarget", "applied", "noTarget", "guidPlain", "guidSecret", "tokenBound", "parsed",
    "parseFail", "descEmpty", "combat", "combatActionSecret", "combatSchoolSecret", "avoided" }
-- { stats key, probe key }
local DOT_NESTED = { { "meterTries", "meter.tries" }, { "meterOk", "meter.ok" }, { "meterSecret", "meter.secret" },
    { "meterMissing", "meter.missing" }, { "samples", "meter.samples" }, { "rejected", "meter.rejected" },
    { "widgetCreated", "widget.created" }, { "widgetFailed", "widget.failed" },
    { "fromData", "source.data" }, { "fromText", "source.text" }, { "calOk", "cal.ok" }, { "calNone", "cal.none" } }

local function ctxDots(r)
    local Dots = ns.Dots
    local stats = Dots and Dots.stats
    if type(stats) ~= "table" then
        return r:put("P-37.state", "nomodule")
    end
    r:put("P-37.state", Dots.Active and Dots.Active() and "active" or "off")
    for i = 1, #DOT_KEYS do
        r:put("P-37." .. DOT_KEYS[i], capped(stats[DOT_KEYS[i]]))
    end
    for i = 1, #DOT_NESTED do
        r:put("P-37." .. DOT_NESTED[i][2], capped(stats[DOT_NESTED[i][1]]))
    end
    local learn = Dots.Learn
    if type(learn) == "table" and type(learn.Stats) == "function" then
        local ok, info = pcall(learn.Stats)
        r:put("P-37.learn.records", ok and type(info) == "table" and capped(info.records) or errValue(info))
    else
        r:put("P-37.learn.records", "missing")
    end

    local available = resolve("C_DamageMeter.IsDamageMeterAvailable")
    if type(available) ~= "function" then
        r:put("P-37.meter.available", "missing")
    else
        local ok, value = pcall(available)
        if not ok then
            r:put("P-37.meter.available", errValue(value))
        elseif type(value) == "boolean" then
            r:put("P-37.meter.available", value)
        else
            r:put("P-37.meter.available", sec(value))
        end
    end

    r:secOf("P-37.api.comboPoints", 1, GetComboPoints, "player", "target")
    r:secOf("P-37.api.spellPower", 1, GetSpellBonusDamage, 6)
    r:secOf("P-37.api.attackPower", 1, UnitAttackPower, "player")
    r:secOf("P-37.api.spellCrit", 1, GetSpellCritChance, 6)
    r:secOf("P-37.api.channel", 1, UnitChannelInfo, "player")
    r:secOf("P-37.api.targetGuid", 1, UnitGUID, "target")
    r:put("P-37.api.tokenFromGuid", type(UnitTokenFromGUID) == "function")
    local plate = resolve("C_NamePlate.GetNamePlateForUnit")
    if type(plate) ~= "function" then
        r:put("P-37.api.plateForTarget", "missing")
    else
        local ok, frame = pcall(plate, "target")
        r:put("P-37.api.plateForTarget", not ok and "error" or (frame == nil and "nil" or "frame"))
    end
    -- whether the kill bar of the target frame (anchored to the secret health) reports a secret anchor
    local UF = ns.UF
    local okFrame, frame = false, nil
    if type(UF) == "table" and type(UF.Frame) == "function" then
        okFrame, frame = pcall(UF.Frame, "target")
    end
    local widget = okFrame and type(frame) == "table" and frame.zuiDotW or nil
    local kbar = type(widget) == "table" and widget.kbar or nil
    if type(kbar) ~= "table" or type(kbar.IsAnchoringSecret) ~= "function" then
        r:put("P-37.widget.anchorSecret", "missing")
    else
        local ok, value = pcall(kbar.IsAnchoringSecret, kbar)
        if not ok then
            r:put("P-37.widget.anchorSecret", errValue(value))
        elseif type(value) == "boolean" then
            r:put("P-37.widget.anchorSecret", value)
        else
            r:put("P-37.widget.anchorSecret", sec(value))
        end
    end
end

local EMPTY_VIEWER = { exists = false, cats = {}, spells = {}, essential = {} }

function Checks.NotifyContext(r)
    local okV, viewer = pcall(gatherViewer)
    if not okV then
        r:put("P-24.group", errValue(viewer))
        viewer = EMPTY_VIEWER
    end
    r.viewer = viewer
    local okS, sample, source = pcall(gatherSample, viewer)
    r.sample, r.sampleSource = okS and sample or {}, okS and source or "error"
    r:group("P-24", ctxViewer)
    r:group("P-25", ctxSecrecy)
    r:group("P-26", ctxCooldownBehaviour)
    r:group("P-27", ctxCooldownDone)
    r:group("P-28", ctxSounds)
    r:group("P-29", ctxAuraNotify)
    r:group("P-30", ctxGcdFlag)
    r:group("P-31", ctxOwnCast)
    r:group("P-32", ctxRoles)
    r:group("P-21", ctxAuraIds)
    r:group("P-33", ctxRangeEvents)
    r:group("P-34", ctxHitCounters)
    r:group("P-35", ctxResetCounters)
    r:group("P-36", ctxTracked)
    r:group("P-37", ctxDots)
    r:group("P-38", ctxTargetCounters)
    r:group("P-39", Checks.PlateCatalogue)
    if Checks.ToolsCatalogue then
        r:group("P-57", Checks.ToolsCatalogue)
    end
    if Checks.ActionsCatalogue then
        r:group("P-65", Checks.ActionsCatalogue)
    end
end

function Checks.Context(r)
    r:group("P-01", ctxResources)
    r:group("P-01.units", ctxVitals)
    r:group("P-02", ctxIdentity)
    r:group("P-03", ctxAuras)
    r:group("P-05", ctxBar)
    r:group("P-06", ctxCurves)
    r:group("P-12", ctxCooldowns)
    r:group("P-08", ctxPlates)
    r:group("P-24", Checks.NotifyContext)
end
