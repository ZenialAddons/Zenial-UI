local ADDON, ns = ...

-- In-game diagnostics: the checks behind /zui probe (see Probe.lua for storage, slash command and automation).
-- Privacy rule: a result is a boolean, a number, a fixed token ("plain", "secret", "nil", "missing", ...), a type
-- name, a short error text or an explicitly listed API value (class file, power token, CVar). Never a unit name,
-- GUID, realm, chat text or aura name. Secret values are classified, never compared or stored.

local C = ns.C

local pcall, type, select, pairs, ipairs, setmetatable = pcall, type, select, pairs, ipairs, setmetatable
local sub, gsub, gmatch = string.sub, string.gsub, string.gmatch
local concat, sort = table.concat, table.sort
local HUGE = math.huge
local issecretvalue, issecrettable = issecretvalue, issecrettable

local Checks = {
    counters = { plateAdded = 0, forbiddenAdded = 0, unitAura = 0, lastAdded = "none", lastPlate = nil, lastPlateKind = nil },
}
ns.ProbeChecks = Checks

-- What the nameplates module did with the plates the client added (P-08): per session, only counts. `seen` by kind of
-- unit, `treated` as what became of it, `left` by a short code for why a plate was left alone, `friendlyFrame` whether
-- a friendly plate already had the client's unit frame when it was added. Fixed tokens only, never a unit name.
Checks.plates = { seen = { friendlyPlayer = 0, friendlyNpc = 0, hostile = 0 }, treated = { bar = 0, name = 0, left = 0 },
    left = { style_off = 0, no_plate = 0, suspended = 0, broken = 0, bind_failed = 0 },
    friendlyFrame = { yes = 0, no = 0 } }

function Checks.NotePlate(kind, treated, why, hadFrame)
    local p = Checks.plates
    if p.seen[kind] == nil or p.treated[treated] == nil then
        return
    end
    p.seen[kind] = p.seen[kind] + 1
    p.treated[treated] = p.treated[treated] + 1
    if treated == "left" and p.left[why] ~= nil then
        p.left[why] = p.left[why] + 1
    end
    if kind ~= "hostile" then
        local key = hadFrame and "yes" or "no"
        p.friendlyFrame[key] = p.friendlyFrame[key] + 1
    end
end

local MAX_TEXT = 80

local function isSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end
Checks.isSecret = isSecret

local function tableSecret(v)
    return isSecret(v) or (issecrettable ~= nil and type(v) == "table" and issecrettable(v) == true)
end

-- Secrecy class of one value; the value itself is never read.
local function sec(v)
    if isSecret(v) then
        return "secret"
    end
    if v == nil then
        return "nil"
    end
    return "plain"
end

-- Keeps the message of an error, drops the "file.lua:123:" prefix and GUID-like fragments, cuts at 80 characters.
local function scrub(err)
    if isSecret(err) then
        return "secret"
    end
    if type(err) ~= "string" then
        return "type:" .. type(err)
    end
    local msg = gsub(err, "^.-%.lua:%d+:%s*", "")
    msg = gsub(msg, "^%[string \"[^\"]*\"%]:%d+:%s*", "")
    msg = gsub(msg, "%a+%-%d+%-%d+%-%x+[%-%x]*", "?")
    return sub(msg, 1, MAX_TEXT)
end

local function errValue(err)
    return "error:" .. scrub(err)
end

local function index(t, k)
    return t[k]
end

-- Dotted global path ("C_Secrets.HasSecretRestrictions") without raising.
local function resolve(path)
    local cur = _G
    for part in gmatch(path, "[^.]+") do
        local kind = type(cur)
        if kind ~= "table" and kind ~= "userdata" then
            return nil
        end
        local ok, nxt = pcall(index, cur, part)
        if not ok then
            return nil
        end
        cur = nxt
    end
    return cur
end

local function exists(unit)
    local ok, e = pcall(UnitExists, unit)
    if not ok then
        return false
    end
    return isSecret(e) or (e and true or false)
end

-- Run recorder ----------------------------------------------------------------------------------------------

local Run = {}
Run.__index = Run

function Checks.NewRun()
    return setmetatable({ results = {}, n = 0, failed = 0 }, Run)
end

function Run:put(id, v)
    local out
    if isSecret(v) then
        out = "secret"
    else
        local t = type(v)
        if t == "boolean" then
            out = v
        elseif t == "number" then
            if v ~= v or v == HUGE or v == -HUGE then
                out = "nonfinite"
            else
                out = v
            end
        elseif t == "string" then
            out = sub(v, 1, MAX_TEXT + 6) -- room for the "error:" prefix
        elseif v == nil then
            out = "nil"
        else
            out = "type:" .. t
        end
    end
    self.n = self.n + 1
    if type(out) == "string" and sub(out, 1, 6) == "error:" and sub(id, -4) ~= ".err" then
        self.failed = self.failed + 1
    end
    self.results[id] = out
end

local function pickSec(n, ok, ...)
    if not ok then
        return errValue((...))
    end
    return sec((select(n, ...)))
end

local function pickVal(n, ok, ...)
    if not ok then
        return errValue((...))
    end
    return (select(n, ...))
end

-- Secrecy class of return value n of fn(...).
function Run:secOf(id, n, fn, ...)
    if type(fn) ~= "function" then
        return self:put(id, "missing")
    end
    self:put(id, pickSec(n, pcall(fn, ...)))
end

-- Return value n of fn(...) (booleans, numbers and listed strings only).
function Run:val(id, n, fn, ...)
    if type(fn) ~= "function" then
        return self:put(id, "missing")
    end
    self:put(id, pickVal(n, pcall(fn, ...)))
end

-- true when obj:name(...) ran without error.
function Run:accepts(id, obj, name, ...)
    if obj == nil or type(obj[name]) ~= "function" then
        return self:put(id, "missing")
    end
    local ok, err = pcall(obj[name], obj, ...)
    self:put(id, ok and true or errValue(err))
end

-- First return of obj:name(...).
function Run:ret(id, obj, name, ...)
    if obj == nil or type(obj[name]) ~= "function" then
        return self:put(id, "missing")
    end
    self:put(id, pickVal(1, pcall(obj[name], obj, ...)))
end

-- Runs a group of checks; an escaping error is recorded under id and the others still run.
function Run:group(id, fn, ...)
    local ok, err = pcall(fn, self, ...)
    if not ok then
        self:put(id .. ".group", errValue(err))
    end
end

-- Lua type of a value; type() is allowed on secrets and tells what an opaque value would be.
local function typeName(v)
    if isSecret(v) then
        return "secret:" .. type(v)
    end
    return type(v)
end

-- Scratch widgets: created once, hidden, parentless --------------------------------------------------------------

local scratch

local function make(root, kind, template)
    local ok, f = pcall(CreateFrame, kind, nil, root, template)
    if not ok or f == nil then
        return nil
    end
    pcall(f.Hide, f)
    return f
end

local function getScratch()
    if scratch then
        return scratch
    end
    scratch = {}
    local ok, root = pcall(CreateFrame, "Frame")
    if not ok or root == nil then
        return scratch
    end
    pcall(root.Hide, root)
    if type(root.SetParent) == "function" then
        pcall(root.SetParent, root, nil)
    end
    scratch.root = root
    scratch.frame = make(root, "Frame")
    scratch.bar = make(root, "StatusBar")
    scratch.cd = make(root, "Cooldown")
    if scratch.frame and type(scratch.frame.CreateTexture) == "function" then
        local okT, tex = pcall(scratch.frame.CreateTexture, scratch.frame)
        scratch.tex = okT and tex or nil
        local okF, fs = pcall(scratch.frame.CreateFontString, scratch.frame)
        scratch.fs = okF and fs or nil
    end
    return scratch
end

local curves = {}

local function getCurves()
    if curves.done then
        return curves
    end
    curves.done = true
    local ok, color = pcall(function()
        local curve = C_CurveUtil.CreateColorCurve()
        curve:AddPoint(0, CreateColor(1, 0, 0, 1))
        curve:AddPoint(1, CreateColor(0, 1, 0, 1))
        return curve
    end)
    curves.color = ok and color or nil
    curves.colorErr = (not ok) and errValue(color) or nil
    local okN, numeric = pcall(function()
        local curve = C_CurveUtil.CreateCurve()
        curve:AddPoint(0, 0.2)
        curve:AddPoint(1, 1)
        return curve
    end)
    curves.numeric = okN and numeric or nil
    curves.numericErr = (not okN) and errValue(numeric) or nil
    return curves
end

-- Static checks -----------------------------------------------------------------------------------------------

local API = { "issecretvalue", "issecrettable", "canaccessvalue", "UnitHealth", "UnitPower", "UnitHealthPercent",
    "UnitHealthMissing", "UnitPowerPercent", "UnitCastingDuration", "UnitChannelDuration",
    "UnitGetDetailedHealPrediction", "CreateUnitHealPredictionCalculator", "C_CurveUtil.CreateCurve",
    "C_CurveUtil.CreateColorCurve", "C_CurveUtil.EvaluateColorFromBoolean", "CurveConstants",
    "C_DurationUtil.CreateDuration", "C_DurationUtil.CreateDurationTextBinding", "C_UnitAuras.GetUnitAuras",
    "C_UnitAuras.GetAuraDuration", "C_UnitAuras.GetAuraDispelTypeColor", "C_UnitAuras.GetAuraApplicationDisplayCount",
    "C_UnitAuras.GetAuraDataByIndex", "C_Secrets.HasSecretRestrictions", "C_Secrets.GetPowerTypeSecrecy",
    "C_Secrets.ShouldCooldownsBeSecret", "C_Secrets.ShouldAurasBeSecret",
    "C_RestrictedActions.IsAddOnRestrictionActive", "C_ActionBar.GetActionCooldownDuration",
    "C_ActionBar.GetActionCooldown", "C_ActionBar.GetActionTexture", "C_ActionBar.IsUsableAction",
    "C_ActionBar.EnableActionRangeCheck", "C_ActionBar.RegisterActionUIButton", "C_ActionBar.GetBonusBarOffset",
    "C_Spell.GetSpellCooldownDuration", "C_Spell.IsSpellInRange", "C_SpellActivationOverlay.IsSpellOverlayed",
    "C_NamePlate.GetNamePlateForUnit", "C_NamePlate.GetNamePlates", "C_ClickBindings", "C_EditMode",
    "C_EncodingUtil.CompressString", "C_AddOnProfiler.GetAddOnMetric", "C_AddOnProfiler.MeasureCall",
    "C_SpecializationInfo.GetSpecialization", "C_SpecializationInfo.GetActiveSpecGroup", "C_Traits",
    "C_PetInfo.GetPetHappiness", "GetTotemInfo", "GetTotemDuration", "GetWeaponEnchantInfo", "GetShapeshiftFormInfo",
    "GetShapeshiftForm", "GetNumShapeshiftForms", "GetBonusBarOffset", "GetMaxPlayerLevel", "GetComboPoints",
    "GetRaidRosterInfo", "UnitGroupRolesAssigned", "UnitThreatSituation", "UnitDetailedThreatSituation",
    "UnitInRange", "GetRaidTargetIndex", "FocusUnit", "RegisterStateDriver", "RegisterUnitWatch",
    "SecureCmdOptionParse", "SetOverrideBindingClick", "GetBindingKey", "C_Container.GetContainerNumSlots",
    "C_Container.SortBags", "C_QuestLog.GetNumQuestWatches", "C_Reputation.GetWatchedFactionData",
    "TooltipDataProcessor", "ColorPickerFrame", "MenuUtil", "C_UI.Reload", "GetPhysicalScreenSize",
    "securecallfunction", "C_InputInterfaceStyle", "C_GameRules", "C_ChatInfo.InChatMessagingLockdown",
    "Minimap.SetMaskTexture", "C_PvP.IsBattleground" }

local FRAMES = { "PlayerFrame", "TargetFrame", "FocusFrame", "PetFrame", "PartyFrame", "CompactPartyFrame",
    "CompactRaidFrameContainer", "CompactRaidFrameManager", "BossTargetFrameContainer", "PlayerCastingBarFrame",
    "BuffFrame", "DebuffFrame", "MainActionBar", "MultiBarBottomLeft", "MultiBarBottomRight", "MultiBarRight",
    "MultiBarLeft", "StanceBar", "PetActionBar", "MultiCastActionBarFrame", "MicroMenuContainer", "BagsBar",
    "ObjectiveTrackerFrame", "MinimapCluster", "StatusTrackingBarManager", "EditModeManagerFrame",
    "ArenaEnemyFramesContainer", "TotemFrame", "ComboFrame", "GameTooltip", "LootFrame", "ChatFrame1" }

-- { class name, scratch key, method }
local WIDGETS = { { "StatusBar", "bar", "SetTimerDuration" }, { "StatusBar", "bar", "SetValue" },
    { "Texture", "tex", "SetAlphaFromBoolean" }, { "Texture", "tex", "SetVertexColorFromBoolean" },
    { "Texture", "tex", "SetTextureSliceMargins" }, { "Texture", "tex", "SetSpriteSheetCell" },
    { "Texture", "tex", "SetMask" }, { "Cooldown", "cd", "SetCooldownFromDurationObject" },
    { "Frame", "frame", "SetRolesets" }, { "Frame", "frame", "IsRolesetFiltered" },
    { "Region", "tex", "IsAnchoringSecret" }, { "FontString", "fs", "SetFormattedText" } }

-- { template, frame type }
local TEMPLATES = { { "SecureUnitButtonTemplate", "Button" }, { "SecureActionButtonTemplate", "Button" },
    { "SecureHandlerStateTemplate", "Frame" }, { "SecureGroupHeaderTemplate", "Frame" },
    { "SecureGroupPetHeaderTemplate", "Frame" }, { "SecureAuraHeaderTemplate", "Frame" },
    { "CooldownFrameTemplate", "Cooldown" }, { "BackdropTemplate", "Frame" },
    { "ContainerFrameItemButtonTemplate", "ItemButton" } }

local CONTAINER_METHODS = { "AddAuraGroup", "AddAuraSlot", "SetAuraProcessingPolicy", "AddItemEnchantment" }

local tried = {} -- id -> { ok, err, frame }; every template is tried once per session
local containerCall

-- Creates a hidden frame from a template; skipped (nil) in combat.
local function tryTemplate(r, id, kind, template)
    local known = tried[id]
    if known == nil then
        if C.inCombat() then
            r:put(id, "combat")
            return nil
        end
        local s = getScratch()
        if not s.root then
            r:put(id, errValue("no scratch frame"))
            return nil
        end
        local ok, f = pcall(CreateFrame, kind, nil, s.root, template)
        known = { ok = ok and f ~= nil, err = (not ok) and errValue(f) or nil, frame = ok and f or nil }
        tried[id] = known
        if known.frame then
            pcall(known.frame.Hide, known.frame)
        end
    end
    r:put(id, known.ok)
    if known.err then
        r:put(id .. ".err", known.err)
    end
    return known
end

local function staticApi(r)
    for i = 1, #API do
        r:put("S.api." .. API[i], resolve(API[i]) ~= nil)
    end
end

local function staticWidgets(r)
    local s = getScratch()
    for i = 1, #WIDGETS do
        local w = WIDGETS[i]
        local obj = s[w[2]]
        r:put("S.widget." .. w[1] .. "." .. w[3], obj ~= nil and type(obj[w[3]]) == "function")
    end
    local enum = resolve("Enum.StatusBarInterpolation")
    if type(enum) == "table" then
        local keys = {}
        for key in pairs(enum) do
            keys[#keys + 1] = key
        end
        sort(keys)
        r:put("S.enum.StatusBarInterpolation", concat(keys, ","))
    else
        r:put("S.enum.StatusBarInterpolation", "missing")
    end
end

local function staticFrames(r)
    for i = 1, #FRAMES do
        r:put("S.frame." .. FRAMES[i], resolve(FRAMES[i]) ~= nil)
    end
end

local function staticTemplates(r)
    for i = 1, #TEMPLATES do
        tryTemplate(r, "S.template." .. TEMPLATES[i][1], TEMPLATES[i][2], TEMPLATES[i][1])
    end
    -- P-04: the aura container
    local known = tryTemplate(r, "S.template.CustomAuraContainerTemplate", "AuraContainer", "CustomAuraContainerTemplate")
    for i = 1, #CONTAINER_METHODS do
        local id = "P-04.method." .. CONTAINER_METHODS[i]
        if known == nil then
            r:put(id, "combat")
        elseif not known.ok then
            r:put(id, "nocontainer")
        else
            r:put(id, type(known.frame[CONTAINER_METHODS[i]]) == "function")
        end
    end
    if known == nil then
        r:put("P-04.call.AddAuraGroup", "combat")
    elseif not known.ok then
        r:put("P-04.call.AddAuraGroup", "nocontainer")
    else
        -- once only: a second AddAuraGroup with the same key would raise by design
        if containerCall == nil then
            local frame = known.frame
            if type(frame.AddAuraGroup) ~= "function" then
                containerCall = "missing"
            else
                local ok, err = pcall(frame.AddAuraGroup, frame, "zuiProbe", "HARMFUL|RAID_PLAYER_DISPELLABLE")
                containerCall = ok and true or errValue(err)
            end
        end
        r:put("P-04.call.AddAuraGroup", containerCall)
    end
end

local function typeList(ok, ...)
    if not ok then
        return errValue((...))
    end
    local n = select("#", ...)
    if n == 0 then
        return "none"
    end
    local list = {}
    for i = 1, n do
        list[i] = typeName((select(i, ...)))
    end
    return concat(list, ",")
end

local function staticProfiler(r)
    local ns_ = resolve("C_AddOnProfiler")
    if type(ns_) ~= "table" then
        r:put("P-10.enabled", "missing")
        r:put("P-10.measureCall", "missing")
        return
    end
    r:val("P-10.enabled", 1, ns_.IsEnabled)
    if type(ns_.MeasureCall) ~= "function" then
        r:put("P-10.measureCall", "missing")
    else
        r:put("P-10.measureCall", typeList(pcall(ns_.MeasureCall, function() end)))
    end
end

local function numSpecializations()
    local global = resolve("GetNumSpecializations")
    if type(global) == "function" then
        return pickVal(1, pcall(global))
    end
    local byClass = resolve("C_SpecializationInfo.GetNumSpecializationsForClassID")
    if type(byClass) == "function" then
        local _, _, _, classID = pcall(UnitClass, "player")
        return pickVal(1, pcall(byClass, classID))
    end
    return "missing"
end

local function staticPlayer(r)
    r:val("P-11.maxLevel", 1, resolve("GetMaxPlayerLevel"))
    r:val("P-11.level", 1, UnitLevel, "player")
    r:val("P-11.spec", 1, resolve("C_SpecializationInfo.GetSpecialization"))
    local group = resolve("GetActiveSpecGroup") or resolve("C_SpecializationInfo.GetActiveSpecGroup")
    r:val("P-11.activeSpecGroup", 1, group)
    r:put("P-11.numSpecs", numSpecializations())
    r:val("P-11.powerType", 1, UnitPowerType, "player")
    r:val("P-11.powerToken", 2, UnitPowerType, "player")
    r:val("P-11.numForms", 1, resolve("GetNumShapeshiftForms"))
end

local MACROS = { { "bonusbar", "[bonusbar:1] 1; 0" }, { "stance", "[stance:1] 1; 0" }, { "form", "[form] 1; 0" },
    { "combat", "[combat] 1; 0" }, { "group", "[group:raid] raid; [group:party] party; solo" } }

local function staticStances(r)
    r:val("P-14.bonusBarOffset", 1, resolve("GetBonusBarOffset") or resolve("C_ActionBar.GetBonusBarOffset"))
    r:val("P-14.shapeshiftForm", 1, resolve("GetShapeshiftForm"))
    local parse = resolve("SecureCmdOptionParse")
    for i = 1, #MACROS do
        r:val("P-14.macro." .. MACROS[i][1], 1, parse, MACROS[i][2])
    end
end

local function screenSize()
    if type(GetPhysicalScreenSize) ~= "function" then
        return "missing"
    end
    local ok, w, h = pcall(GetPhysicalScreenSize)
    if not ok then
        return errValue(w)
    end
    if type(w) == "number" and type(h) == "number" then
        return w .. "x" .. h
    end
    return "nil"
end

local function staticSystem(r)
    r:val("P-16.chatLockdown", 1, resolve("C_ChatInfo.InChatMessagingLockdown"))
    r:val("P-18.inputStyle", 1, resolve("C_InputInterfaceStyle.GetCurrentStyle"))
    r:val("P-18.experiencePreset", 1, resolve("C_GameRules.GetForeverExperiencePreset"))
    r:val("P-18.cvar.uiScale", 1, GetCVar, "uiScale")
    r:val("P-18.cvar.useUiScale", 1, GetCVar, "useUiScale")
    r:put("P-18.screenSize", screenSize())
    r:ret("P-18.uiParentScale", UIParent, "GetEffectiveScale")
end

local function staticBar(r)
    local s = getScratch()
    if not s.bar then
        return r:put("P-09.static.anchoringSecret", "missing")
    end
    r:accepts("P-09.static.setValue", s.bar, "SetMinMaxValues", 0, 100)
    r:accepts("P-09.static.setPlain", s.bar, "SetValue", 50)
    r:ret("P-09.static.anchoringSecret", s.bar, "IsAnchoringSecret")
end

-- The hint line under the quest tracker (Modules/Skins/TrackerHint.lua): which quest log API answered "quests in this area",
-- how many, and how many tracked quests the tracker did not lay out.
local function staticQuestHint(r)
    local hint = ns.Skins and ns.Skins.Hint
    if type(hint) ~= "table" then
        return r:put("QT.api", "missing")
    end
    local count, api, map = hint.Zone()
    r:put("QT.api", api)
    r:put("QT.zone", count)
    r:put("QT.map", map)
    r:put("QT.getQuestsOnMap", type(resolve("C_QuestLog.GetQuestsOnMap")) == "function")
    local missing, watched, shown, collapsed = hint.Missing()
    r:put("QT.notLaidOut", missing)
    r:put("QT.watched", watched)
    r:put("QT.shown", shown)
    r:put("QT.collapsed", collapsed)
    -- the order "area first" (TrackerSort.lua): "reorder" or "off"; the old CVar trackQuestSorting for information (value or "missing")
    local order = ns.Skins.Sort
    if type(order) == "table" then
        local way, cvar, insert = order.State()
        r:put("QT.sort", way)
        r:put("QT.cvar", cvar)
        r:put("QT.insert", insert or "untested")
    end
end

function Checks.Static(r)
    r:group("S.api", staticApi)
    r:group("S.widget", staticWidgets)
    r:group("S.frame", staticFrames)
    r:group("S.template", staticTemplates)
    r:group("P-10", staticProfiler)
    r:group("P-11", staticPlayer)
    r:group("P-14", staticStances)
    r:group("P-16", staticSystem)
    r:group("P-09", staticBar)
    r:group("QT", staticQuestHint)
    if Checks.Bags then
        r:group("BG", Checks.Bags)
    end
end

-- Shared with ProbeContext.lua.
Checks.kit = { isSecret = isSecret, tableSecret = tableSecret, sec = sec, errValue = errValue, index = index,
    resolve = resolve, exists = exists, typeName = typeName, pickSec = pickSec, getScratch = getScratch,
    getCurves = getCurves, pickVal = pickVal, tryTemplate = tryTemplate }
