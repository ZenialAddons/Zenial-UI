local ADDON, ns = ...

local C, E, NP = ns.C, ns.E, ns.NP

local type, pairs, next = type, pairs, next
local secret = C.secret

-- The play context of the nameplates (contract u3-design.md section 1): the dimensions the rules of the design book ask about, read
-- through one small guarded reader each, and the design every bar plate gets from them. A value is the one named by
-- NP.Rules.DIMENSIONS or nil = unknown (secret, missing API, a call that raised, a breaker that tripped). Without an enabled, valid rule
-- with a usable design nothing here runs: no event is registered, no reader is called, P.designId stays nil.
--   NP.Context.global                     the global dimensions (rebuilt on their events, only the needed ones)
--   NP.Context.Needs() -> set             dimension -> true for the book of this revision (empty = context off)
--   NP.Context.Active() -> boolean
--   NP.Context.Read(dim, P)               one dimension of a plate (unit dimensions), or the global one when P is nil
--   NP.Context.PvpFlag()                  the player's PvP flag alone: true, false or nil (a read, nothing is kept)
--   NP.Context.Rebuild(P)                 reads the unit dimensions of a plate afresh and sets P.ctxKey / P.designId (bind, restyle)
--   NP.Context.Pick(P) -> designID | nil  the design the rules give the plate from its context; nil = the profile-wide one
--   NP.Context.Touch(P, dim)              one unit dimension changed: re-read, re-pick, restyle that plate when the design changed
--   NP.Context.Snapshot(P, into) -> into  global + unit values of a plate as one context table (for Explain, the editor)
--   NP.Context.UnitEvents() -> list|nil   the unit events the plates must listen to besides their legacy list
--   NP.Context.Sync() / Reset()           register / unregister the global events for the needed dimensions (the module calls them)
local CTX = {}
NP.Context = CTX

local G = {}
CTX.global = G

local Rules = NP.Rules
local HANDLER = NP.HANDLER

local GLOBAL = { "instance", "group", "role", "worldPvp" }
local UNIT = { "reaction", "unitType", "classification", "quest", "combat", "target", "focus", "mouseover" }

-- value -> small integer per dimension (0 = unknown); the key of a context is a mixed-radix number, so it is built by arithmetic
local CODE, RADIX = {}, {}
do
    for _, list in ipairs({ GLOBAL, UNIT }) do
        for i = 1, #list do
            local dim = list[i]
            local def = Rules.DIMENSIONS[dim]
            local codes = {}
            if def.boolean then
                codes[true], codes[false] = 1, 2
                RADIX[dim] = 3
            else
                for j = 1, #def.values do
                    codes[def.values[j]] = j
                end
                RADIX[dim] = #def.values + 1
            end
            CODE[dim] = codes
        end
    end
end
local UNIT_SPAN = 1
for i = 1, #UNIT do
    UNIT_SPAN = UNIT_SPAN * RADIX[UNIT[i]]
end

local KEY = {}
for _, list in ipairs({ GLOBAL, UNIT }) do
    for i = 1, #list do
        KEY[list[i]] = "plates.context." .. list[i]
    end
end
local KEY_PICK, KEY_RESTYLE = "plates.context.pick", "plates.context.restyle"

-- Readers --------------------------------------------------------------------------------------------------------------------------

-- true, false or nil: a secret value, a missing value and anything that is not a boolean are unknown
local function plainBool(v)
    if secret(v) then
        return nil
    end
    if v == true or v == false then
        return v
    end
    return nil
end

local INSTANCE = { none = "world", party = "party", raid = "raid", pvp = "pvp", arena = "arena", scenario = "scenario" }

local function rawInstance()
    local _, kind = IsInInstance()
    if secret(kind) or type(kind) ~= "string" then
        return nil
    end
    return INSTANCE[kind]
end

local function rawGroup()
    local raid = plainBool(IsInRaid())
    if raid == true then
        return "raid"
    elseif raid == nil then
        return nil
    end
    local party = plainBool(IsInGroup())
    if party == true then
        return "party"
    elseif party == false then
        return "solo"
    end
    return nil
end

local ROLE = { TANK = true, HEALER = true, DAMAGER = true }

local function rawRole()
    local Situation = ns.Situation
    local role = Situation and Situation.role
    if secret(role) or type(role) ~= "string" or not ROLE[role] then
        return nil
    end
    return role
end

-- the instance reader the other dimensions build on: its own breaker, shared by the dimension and by worldPvp
local function instanceNow()
    return C.guard(KEY.instance, rawInstance)
end

-- instance == world AND the player's PvP flag, three-valued: false as soon as one part is plainly false (a plainly non-world instance
-- needs no flag), else unknown when a part is unknown, else true.
local function rawWorldPvp()
    local kind = instanceNow()
    if kind ~= nil and kind ~= "world" then
        return false
    end
    local flag = plainBool(UnitIsPVP("player"))
    if flag == false then
        return false
    end
    if kind == nil or flag == nil then
        return nil
    end
    return true
end

local GLOBAL_READ = { instance = rawInstance, group = rawGroup, role = rawRole, worldPvp = rawWorldPvp }

local function rawReaction(P)
    return P.hostile == true and "hostile" or "friendly"
end

local function rawUnitType(P)
    if P.playerKnown ~= true then
        return nil
    end
    return P.isPlayer == true and "player" or "npc"
end

local function rawClassification(P)
    local unit = P.unit
    local value = UnitClassification(unit)
    if secret(value) or type(value) ~= "string" then
        return nil
    end
    local Class = ns.UF and ns.UF.Class
    if not (Class and Class.Of) then
        return nil
    end
    local kind = Class.Of(value) -- elite, rare, rareelite, boss; nil = nothing worth a mark
    if kind == "rareelite" then
        return "rare"
    elseif kind == "rare" or kind == "boss" then
        return kind
    elseif kind == "elite" then
        -- an elite of level "??" is a boss; a secret or missing level never makes one (a non-elite unit keeps its own class)
        local level = UnitLevel(unit)
        if not secret(level) and level == -1 then
            return "boss"
        end
        return "elite"
    end
    return "normal"
end

local function rawQuest(P)
    return plainBool(C_QuestLog.UnitIsRelatedToActiveQuest(P.unit))
end

local function rawCombat(P)
    return plainBool(UnitAffectingCombat(P.unit))
end

local function rawTarget(P)
    return plainBool(NP.IsTargetQuiet(P))
end

local function rawFocus(P)
    return plainBool(UnitIsUnit(P.unit, "focus"))
end

local function rawMouseover(P)
    return plainBool(UnitIsUnit(P.unit, "mouseover"))
end

local UNIT_READ = { reaction = rawReaction, unitType = rawUnitType, classification = rawClassification, quest = rawQuest,
    combat = rawCombat, target = rawTarget, focus = rawFocus, mouseover = rawMouseover }

-- One dimension: the plate's (unit dimensions) or the global one (P nil). nil = unknown.
function CTX.Read(dim, P)
    local fn = P and UNIT_READ[dim] or GLOBAL_READ[dim]
    if not fn then
        return nil
    end
    return C.guard(KEY[dim], fn, P)
end
local read = CTX.Read

-- The player's own PvP flag alone (true, false or nil = not readable): what a settings page needs to say "PvP in the open world"
-- for a place other than the one the player stands in. Reads only; no event, no state.
local function rawPvpFlag()
    return plainBool(UnitIsPVP("player"))
end

function CTX.PvpFlag()
    return C.guard("plates.context.pvpFlag", rawPvpFlag)
end

-- What the active book needs ---------------------------------------------------------------------------------------------------------

local needs = {}
local needsOn = false
local needsVersion, needsBook
local gKey = 0
local picks = {}   -- context key -> design id | false (no rule matched / the profile-wide design is the same), per revision of the book
local scratch = {} -- the context handed to the resolver on a cache miss
local COMBAT_EVENTS, LEVEL_EVENTS, BOTH_EVENTS = { "UNIT_FLAGS" }, { "UNIT_LEVEL" }, { "UNIT_FLAGS", "UNIT_LEVEL" }
local unitEvents

local origClassification = HANDLER.UNIT_CLASSIFICATION_CHANGED
local origLevel = HANDLER.UNIT_LEVEL

local function keyOfGlobal()
    local key = 0
    for i = 1, #GLOBAL do
        local dim = GLOBAL[i]
        key = key * RADIX[dim] + (CODE[dim][G[dim]] or 0)
    end
    gKey = key
end

local function unitKey(ctx)
    local key = 0
    for i = 1, #UNIT do
        local dim = UNIT[i]
        key = key * RADIX[dim] + (CODE[dim][ctx[dim]] or 0)
    end
    return key
end

local function activePlates()
    local M = NP.M
    return M and M.bound or nil
end

local function eligible(P)
    return P.ctxKey ~= nil and P.bound == true
end

-- The design the rules give a plate with this context key: cached per key, resolved on a miss. nil when no rule matched, or the rule's
-- design is the one the profile-wide resolution (override, fallback) would use anyway.
local function pickOf(P, key)
    local cached = picks[key]
    if cached == nil then
        for i = 1, #GLOBAL do
            scratch[GLOBAL[i]] = G[GLOBAL[i]]
        end
        local ctx = P.ctx
        for i = 1, #UNIT do
            scratch[UNIT[i]] = ctx[UNIT[i]]
        end
        local id, rule = C.guard(KEY_PICK, Rules.Resolve, needsBook, scratch)
        if rule ~= nil and type(id) == "string" and id ~= needsBook.fallback then
            cached = id
        else
            cached = false
        end
        picks[key] = cached
    end
    return cached or nil
end

local hoverPass, questPass, flagsHandler, classificationHandler, levelHandler

local function applyHooks()
    HANDLER.UNIT_CLASSIFICATION_CHANGED = needs.classification and classificationHandler or origClassification
    HANDLER.UNIT_LEVEL = needs.classification and levelHandler or origLevel
    HANDLER.UNIT_FLAGS = needs.combat and flagsHandler or nil
    CTX.hover = needs.mouseover and hoverPass or nil
    CTX.quest = needs.quest and questPass or nil
    if needs.combat and needs.classification then
        unitEvents = BOTH_EVENTS
    elseif needs.combat then
        unitEvents = COMBAT_EVENTS
    elseif needs.classification then
        unitEvents = LEVEL_EVENTS -- (the level decides whether an elite is a boss)
    else
        unitEvents = nil
    end
end

-- a usable manual override decides every plate: the rules can never pick, so nothing is needed
local function overrideUsable(book)
    local manual = book.manualOverride
    return type(manual) == "string" and NP.DesignUsable(book, manual)
end

-- All unit dimensions of a plate, read afresh (the needed ones; the others are cleared).
local function rereadUnit(P)
    local ctx = P.ctx
    for i = 1, #UNIT do
        local dim = UNIT[i]
        if needs[dim] then
            ctx[dim] = read(dim, P)
        else
            ctx[dim] = nil
        end
    end
end

-- Context, key and design of one plate from scratch (no freshness check: the callers did it). A plate that does not take part (the
-- context is off, a name plate, an example plate) has no key and no design.
local function build(P)
    local ctx = P.ctx
    if not needsOn or P.mode ~= "bar" or P.preview then
        if ctx then
            for i = 1, #UNIT do
                ctx[UNIT[i]] = nil
            end
        end
        P.ctxKey, P.designId = nil, nil
        return
    end
    if not ctx then
        ctx = {}
        P.ctx = ctx
    end
    rereadUnit(P)
    local key = gKey * UNIT_SPAN + unitKey(ctx)
    P.ctxKey = key
    P.designId = pickOf(P, key)
end

local function recompute()
    needsVersion, needsBook = NP.version, NP.Book()
    for dim in pairs(needs) do
        needs[dim] = nil
    end
    if not overrideUsable(needsBook) then
        local set = Rules.Dimensions(needsBook)
        for dim in pairs(set) do
            if CODE[dim] then
                needs[dim] = true
            end
        end
    end
    needsOn = next(needs) ~= nil
    for i = 1, #GLOBAL do
        local dim = GLOBAL[i]
        if needs[dim] then
            G[dim] = read(dim)
        else
            G[dim] = nil
        end
    end
    keyOfGlobal()
    for key in pairs(picks) do
        picks[key] = nil
    end
    applyHooks()
    -- the global part of every key changed with the global values: the plates are keyed and picked again in the same step (their
    -- restyle is the job of whatever moved the version: the settings pass, the scale pass)
    local bound = activePlates()
    if bound then
        for _, P in pairs(bound) do
            if P.ctxKey ~= nil or (needsOn and P.bound == true) then
                build(P)
            end
        end
    end
end

local function fresh()
    if needsVersion ~= NP.version or needsBook ~= NP.Book() then
        recompute()
    end
end

function CTX.Needs()
    fresh()
    return needs
end

function CTX.Active()
    fresh()
    return needsOn
end

function CTX.UnitEvents()
    fresh()
    return unitEvents
end

-- What a plan needs, as it stands: never recomputes (styling a plate must not rebuild the context; whoever bumps NP.version calls Update first).
function CTX.UnitEventsNow()
    return unitEvents
end

-- The settings, the detail, the scale or the book changed (NP.version moved): needs, global values, keys and picks of every bound plate
-- follow now, before any plate is styled. The restyle of the plates is the job of the caller's pass.
function CTX.Update()
    fresh()
end

-- A plate -----------------------------------------------------------------------------------------------------------------------------

function CTX.Pick(P)
    fresh()
    if not needsOn or P.ctx == nil or P.mode ~= "bar" or P.preview then
        return nil
    end
    return pickOf(P, gKey * UNIT_SPAN + unitKey(P.ctx))
end

-- All unit dimensions of a bar plate, read afresh. Nothing of the last unit of the frame survives.
function CTX.Rebuild(P)
    fresh()
    build(P)
end

local function restyle(P)
    NP.RestylePlate(P)
    return true
end

-- The context key of the plate changed: the design follows. An equal design is only stored; a changed one restyles THAT plate.
local function update(P)
    local key = gKey * UNIT_SPAN + unitKey(P.ctx)
    if key == P.ctxKey then
        return
    end
    P.ctxKey = key
    local design = pickOf(P, key)
    if design == P.designId then
        return
    end
    P.designId = design
    C.guard(KEY_RESTYLE, restyle, P)
end

function CTX.Touch(P, dim)
    if not needs[dim] or not eligible(P) then
        return
    end
    local ctx = P.ctx
    local value = read(dim, P)
    if ctx[dim] == value then
        return
    end
    ctx[dim] = value
    update(P)
end
local touch = CTX.Touch

local function touchAll(dim)
    local bound = activePlates()
    if not bound then
        return
    end
    for _, P in pairs(bound) do
        touch(P, dim)
    end
end

-- A global dimension changed: every bound bar plate follows.
local function repickAll()
    keyOfGlobal()
    local bound = activePlates()
    if not bound then
        return
    end
    for _, P in pairs(bound) do
        if eligible(P) then
            update(P)
        end
    end
end

function CTX.Snapshot(P, into)
    fresh()
    into = into or {}
    for i = 1, #GLOBAL do
        into[GLOBAL[i]] = G[GLOBAL[i]]
    end
    local ctx = P and P.ctx
    for i = 1, #UNIT do
        into[UNIT[i]] = ctx and ctx[UNIT[i]] or nil
    end
    return into
end

-- Unit events and passes the module drives --------------------------------------------------------------------------------------------

function classificationHandler(P)
    if origClassification then
        origClassification(P)
    end
    touch(P, "classification")
end

function levelHandler(P)
    if origLevel then
        origLevel(P)
    end
    touch(P, "classification")
end

function flagsHandler(P)
    touch(P, "combat")
end

-- the quest pass of the module (one per frame however many QUEST_LOG_UPDATE come)
function questPass()
    touchAll("quest")
end

local function pointerMaybe()
    if type(UnitExists) ~= "function" then
        return false
    end
    local exists = UnitExists("mouseover")
    return not secret(exists) and exists == true
end

-- The hover pass of the module: true while the pointer is (or may be) on a plate, so the pass keeps running until it leaves.
function hoverPass()
    local bound = activePlates()
    if not bound then
        return false
    end
    local any = false
    for _, P in pairs(bound) do
        if eligible(P) then
            touch(P, "mouseover")
            local value = P.ctx.mouseover
            if value == true or (value == nil and pointerMaybe()) then
                any = true
            end
        end
    end
    return any
end

function CTX.WantsHover()
    fresh()
    return needs.mouseover == true
end

-- Global events ---------------------------------------------------------------------------------------------------------------------------

local function rebuildGlobal(dims)
    local changed = false
    for i = 1, #dims do
        local dim = dims[i]
        if needs[dim] then
            local value = read(dim)
            if G[dim] ~= value then
                G[dim] = value
                changed = true
            end
        end
    end
    if changed then
        repickAll()
    end
end

local WORLD_DIMS = { "instance", "worldPvp" }
local GROUP_DIMS = { "group" }
local ROLE_DIMS = { "role" }
local PVP_DIMS = { "worldPvp" }

local function onEntering()
    rebuildGlobal(WORLD_DIMS)
end
local function onZone()
    rebuildGlobal(WORLD_DIMS)
end
local function onGroup()
    rebuildGlobal(GROUP_DIMS)
end
local function onRole()
    rebuildGlobal(ROLE_DIMS)
end
local function onFlags(_, unit)
    if type(unit) == "string" and not secret(unit) and unit ~= "player" then
        return
    end
    rebuildGlobal(PVP_DIMS)
end
-- The restriction state changed (an encounter, a challenge mode, the combat): nothing read before may stand. One pass reads the needed
-- global dimensions and every needed unit dimension of every bound bar plate again; an unchanged key is nothing, a changed design
-- restyles that plate. No allocation.
local function onRestriction()
    fresh()
    if not needsOn then
        return
    end
    for i = 1, #GLOBAL do
        local dim = GLOBAL[i]
        if needs[dim] then
            G[dim] = read(dim)
        end
    end
    keyOfGlobal()
    local bound = activePlates()
    if not bound then
        return
    end
    for _, P in pairs(bound) do
        if eligible(P) then
            rereadUnit(P)
            update(P)
        end
    end
end
local function onTarget()
    touchAll("target")
end
local function onFocus()
    touchAll("focus")
end

local EVENTS = {
    { event = "PLAYER_ENTERING_WORLD", handler = onEntering, dims = WORLD_DIMS },
    { event = "ZONE_CHANGED_NEW_AREA", handler = onZone, dims = WORLD_DIMS },
    { event = "GROUP_ROSTER_UPDATE", handler = onGroup, dims = GROUP_DIMS },
    { event = "ZUI_ROLE_CHANGED", handler = onRole, dims = ROLE_DIMS },
    { event = "PLAYER_FLAGS_CHANGED", handler = onFlags, dims = PVP_DIMS },
    { event = "PLAYER_TARGET_CHANGED", handler = onTarget, dims = { "target" } },
    { event = "PLAYER_FOCUS_CHANGED", handler = onFocus, dims = { "focus" } },
    -- whatever the rules need: the restriction state decides what is readable
    { event = "ADDON_RESTRICTION_STATE_CHANGED", handler = onRestriction, always = true },
    { event = "PLAYER_REGEN_DISABLED", handler = onRestriction, always = true },
    { event = "PLAYER_REGEN_ENABLED", handler = onRestriction, always = true },
}
local registered = {}
local factionFrame, factionOn

-- UNIT_FACTION of the player only (the flag of the player changes with it): a frame of its own, not the bus (which would hear every unit)
local function onFaction()
    rebuildGlobal(PVP_DIMS)
end

local function wanted(dims)
    for i = 1, #dims do
        if needs[dims[i]] then
            return true
        end
    end
    return false
end

-- Registers what the needed dimensions ask for and drops the rest. Called by the module whenever the global events are synchronised.
function CTX.Sync()
    fresh()
    for i = 1, #EVENTS do
        local spec = EVENTS[i]
        local want = spec.always and needsOn or (spec.dims and wanted(spec.dims))
        if want and not registered[spec.event] then
            if E.On(spec.event, spec.handler, NP.OWNER) then
                registered[spec.event] = true
            end
        elseif not want and registered[spec.event] then
            E.Off(spec.event, spec.handler)
            registered[spec.event] = nil
        end
    end
    local wantFaction = needs.worldPvp == true
    if wantFaction and not factionOn then
        factionFrame = factionFrame or CreateFrame("Frame")
        E.UnitEvents(factionFrame, NP.OWNER, "player", { "UNIT_FACTION" }, onFaction)
        factionOn = true
    elseif not wantFaction and factionOn then
        E.ReleaseUnitFrame(factionFrame)
        factionOn = false
    end
end

-- The module was enabled again: its event owner lost everything at the disable.
function CTX.Reset()
    for i = 1, #EVENTS do
        local spec = EVENTS[i]
        if registered[spec.event] then
            E.Off(spec.event, spec.handler) -- (an enable of a module that is still active keeps its registrations: drop them, Sync adds the needed)
            registered[spec.event] = nil
        end
    end
    if factionOn then
        E.ReleaseUnitFrame(factionFrame)
    end
    factionOn = false
    needsVersion, needsBook = nil, nil
end
