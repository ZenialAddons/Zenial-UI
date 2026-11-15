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

function Checks.Context(r)
    r:group("P-01", ctxResources)
    r:group("P-01.units", ctxVitals)
    r:group("P-02", ctxIdentity)
    r:group("P-03", ctxAuras)
    r:group("P-05", ctxBar)
    r:group("P-06", ctxCurves)
    r:group("P-12", ctxCooldowns)
    r:group("P-08", ctxPlates)
end
