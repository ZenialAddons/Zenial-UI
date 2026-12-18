local ADDON, ns = ...

local C = { has = {}, broken = {}, failures = {}, counts = {} }
ns.C = C

local MAX_FAILURES = 50
local BREAKER_LIMIT = 3

local issecretvalue = issecretvalue
local InCombatLockdown = InCombatLockdown
local pcall = pcall
local tostring = tostring

function C.secret(v)
    if not issecretvalue then
        return false
    end
    return issecretvalue(v) == true
end

function C.plain(v)
    if C.secret(v) then
        return nil
    end
    return v
end

-- The level of weapons and armour (the game's own number for this very item, through its link); nil for anything else or while
-- the data is not there. No table. Shared by the bags and the character window.
function C.ItemLevelOf(itemID, link)
    local items = _G.C_Item
    if itemID == nil or link == nil or not (items and items.GetItemInfoInstant and items.GetDetailedItemLevelInfo) then
        return nil
    end
    local classes = _G.Enum and _G.Enum.ItemClass
    local class = select(6, items.GetItemInfoInstant(itemID))
    if classes == nil or class == nil or (class ~= classes.Weapon and class ~= classes.Armor) then
        return nil
    end
    local level = C.plain((items.GetDetailedItemLevelInfo(link)))
    if type(level) == "number" and level > 1 then
        return level
    end
    return nil
end

-- Full unit names. On this client UnitName(unit) returns the first name and the surname (players only); the client
-- joins them with Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR. Either part may be secret.
local nameSeparator

local function readSeparator()
    local consts = Constants and Constants.CharacterNameSeparatorConsts
    local value = type(consts) == "table" and consts.CHARACTERNAME_SURNAME_SEPARATOR or nil
    if type(value) == "string" and not C.secret(value) and value ~= "" then
        return value
    end
    return " "
end

-- A secret value is tested for secrecy first: it must not be compared or tested for truth.
local function surnamePresent(surname)
    if C.secret(surname) then
        return true
    end
    return surname ~= nil and surname ~= ""
end

local function setPlain(fs, name)
    if C.secret(name) then
        fs:SetText(name)
    else
        fs:SetText(name or "")
    end
end

local function readName(unit)
    -- no circuit breaker: three failures for one odd unit must not blank every name for the session
    return C.call(UnitName, unit)
end

-- Writes the full name of the unit into a font string. A secret part is never concatenated or measured: it goes to
-- SetFormattedText, and SetText(name) is the fallback when that raises.
function C.SetUnitName(fs, unit)
    C.SetNameParts(fs, readName(unit))
end

-- The two parts of a unit's name (either may be secret) for a display that writes them later, when the unit may have no token.
C.NameParts = readName

function C.SetNameParts(fs, name, surname)
    if not surnamePresent(surname) then
        setPlain(fs, name)
        return
    end
    nameSeparator = nameSeparator or readSeparator()
    if C.secret(name) or C.secret(surname) then
        if not pcall(fs.SetFormattedText, fs, "%s%s%s", name, nameSeparator, surname) then
            setPlain(fs, name)
        end
        return
    end
    fs:SetText((name or "") .. nameSeparator .. surname)
end

-- The full name as a plain string ("" without a name), or nil when a part is secret.
function C.FullName(unit)
    local name, surname = readName(unit)
    if C.secret(name) or C.secret(surname) then
        return nil
    end
    if not surnamePresent(surname) then
        return name or ""
    end
    nameSeparator = nameSeparator or readSeparator()
    return (name or "") .. nameSeparator .. surname
end

function C.call(fn, ...)
    local ok, a, b, c, d, e, f = pcall(fn, ...)
    if ok then
        return a, b, c, d, e, f
    end
    return nil
end

local failures = C.failures

-- Bounded log for the diagnostics page.
function C.LogFailure(key, err)
    if #failures >= MAX_FAILURES then
        table.remove(failures, 1)
    end
    failures[#failures + 1] = { key = key, err = tostring(err), time = GetTime and GetTime() or 0 }
end

function C.guard(key, fn, ...)
    if C.broken[key] then
        return nil
    end
    local ok, a, b, c, d, e, f = pcall(fn, ...)
    if ok then
        return a, b, c, d, e, f
    end
    local count = (C.counts[key] or 0) + 1
    C.counts[key] = count
    C.LogFailure(key, a)
    if count >= BREAKER_LIMIT then
        C.broken[key] = true
    end
    return nil
end

function C.ResetGuard(key)
    C.broken[key] = nil
    C.counts[key] = nil
end

-- Lockdown state: the answer for every decision about protected calls.
function C.inCombat()
    return InCombatLockdown() == true
end

-- Alpha values for SetAlphaFromBoolean and SetAlpha (the scale is 0 to 1).
C.ALPHA_ON = 1
C.ALPHA_OFF = 0

-- "The player is fighting", kept as a flag by Core/Events.lua (the first PLAYER_REGEN_DISABLED handler sets it).
-- InCombatLockdown() is most likely still false inside the combat-start handler, so visual decisions taken there
-- (fade, hide out of combat, pulse) use this; decisions about protected calls keep C.inCombat().
local fightingFlag = false

function C.fighting()
    return fightingFlag
end

function C.SetFighting(on)
    fightingFlag = on == true
end

-- Re-reads the real state (load, PLAYER_ENTERING_WORLD).
function C.SyncFighting()
    local on = InCombatLockdown() == true
    if not on and type(UnitAffectingCombat) == "function" then
        local ok, value = pcall(UnitAffectingCombat, "player")
        on = ok and value == true
    end
    fightingFlag = on
end
C.SyncFighting()

-- Unknown events throw in this client, so every registration is protected.
function C.event(frame, event)
    return (pcall(frame.RegisterEvent, frame, event))
end

function C.unitEvent(frame, event, unit1, unit2)
    if unit1 == nil then
        return C.event(frame, event)
    end
    return (pcall(frame.RegisterUnitEvent, frame, event, unit1, unit2))
end

-- Feature tests only; never version numbers.
local has = C.has
has.secrets = type(issecretvalue) == "function"
has.interpolation = type(Enum) == "table" and type(Enum.StatusBarInterpolation) == "table"
has.curves = type(C_CurveUtil) == "table" and type(C_CurveUtil.CreateCurve) == "function"
    and type(CurveConstants) == "table"
has.healthPercent = type(UnitHealthPercent) == "function"
has.durationObjects = type(C_DurationUtil) == "table" and type(C_DurationUtil.CreateDuration) == "function"
has.editMode = type(C_EditMode) == "table"
has.clickBindings = type(C_ClickBindings) == "table"
has.profiler = type(C_AddOnProfiler) == "table" and type(C_AddOnProfiler.GetAddOnMetric) == "function"
    and type(Enum) == "table" and type(Enum.AddOnProfilerMetric) == "table"
has.auraContainer = nil -- stays unknown until a module has tested the container in game

local probeOk, bar = pcall(CreateFrame, "StatusBar")
if probeOk and bar then
    has.timerDuration = type(bar.SetTimerDuration) == "function"
    local texOk, tex = pcall(bar.CreateTexture, bar)
    has.alphaFromBoolean = texOk and tex ~= nil and type(tex.SetAlphaFromBoolean) == "function"
else
    has.timerDuration = false
    has.alphaFromBoolean = false
end

-- Function names verified against Blizzard_APIDocumentationGenerated/EncodingUtilDocumentation.lua.
C.enc = {}
if type(C_EncodingUtil) == "table" and type(C_EncodingUtil.CompressString) == "function"
    and type(C_EncodingUtil.DecompressString) == "function" then
    local ok, packed = pcall(C_EncodingUtil.CompressString, "zenial-ui-probe")
    local ok2, plain = false, nil
    if ok and type(packed) == "string" then
        ok2, plain = pcall(C_EncodingUtil.DecompressString, packed)
    end
    if ok2 and plain == "zenial-ui-probe" then
        has.encoding = true
        C.enc.compress = C_EncodingUtil.CompressString
        C.enc.decompress = C_EncodingUtil.DecompressString
    end
end
has.encoding = has.encoding == true
