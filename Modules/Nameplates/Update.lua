local ADDON, ns = ...

local C, D, NP = ns.C, ns.D, ns.NP

local UnitHealth, UnitHealthMax, UnitClass = UnitHealth, UnitHealthMax, UnitClass
local UnitIsPlayer, UnitIsTapDenied, UnitPlayerControlled = UnitIsPlayer, UnitIsTapDenied, UnitPlayerControlled
local UnitReaction, UnitAffectingCombat, UnitThreatSituation = UnitReaction, UnitAffectingCombat, UnitThreatSituation
local UnitGroupRolesAssigned = UnitGroupRolesAssigned
local UnitLevel, UnitClassification, UnitExists, UnitIsUnit = UnitLevel, UnitClassification, UnitExists, UnitIsUnit
local GetRaidTargetIndex = GetRaidTargetIndex
local IsInInstance = IsInInstance
local UnitShouldDisplaySpellTargetName, UnitSpellTargetName = UnitShouldDisplaySpellTargetName, UnitSpellTargetName
local setBar, secret = D.setBar, C.secret

-- What a plate shows for its unit. Everything unit-derived may be a secret value (API_CAPABILITIES A2): health, name
-- and the raid marker only travel to widget sinks; the colour decisions use plain data (tap state, reaction,
-- class of players) and skip a secret threat status.

local MARK = { elite = "+", rare = "R", rareelite = "R+", worldboss = "B" }
local RAID_ROWS, RAID_COLUMNS = 4, 4

-- The scale of SetAlphaFromBoolean is not documented (defaults 255 / 0): both numbers live in ns.C (Core/Compat.lua).
-- Assumption: 0 to 1 like SetAlpha.
local ALPHA_ON, ALPHA_OFF = C.ALPHA_ON, C.ALPHA_OFF

-- Colours ------------------------------------------------------------------------------------------------------------------

-- A yes/no answer of the client as a plain "yes": a secret answer (restricted content) counts as "no" here and is never
-- branched on, so the plain case behaves exactly as before.
local function yes(value)
    return not secret(value) and value and true or false
end

-- True while the unit fights the player: it is in combat and the player is on its threat table.
local function fightsPlayer(unit)
    if not yes(UnitAffectingCombat(unit)) then
        return false
    end
    local status = UnitThreatSituation("player", unit)
    return not secret(status) and status ~= nil
end

-- The colour of how the unit stands to the player. The question goes from the unit to the player: the other way round the client
-- answers "hostile" for a neutral creature (the player may attack it), so it would look like an aggressive one. `fight`: a neutral
-- unit that fights the player counts as an enemy (the health bar; the name keeps the plain stand).
local function reactionColor(unit, fight)
    local reaction = UnitReaction(unit, "player")
    if not reaction or secret(reaction) then
        return D.color("muted")
    end
    if reaction < 4 then
        return D.color("danger")
    elseif reaction == 4 then
        return D.color(fight and fightsPlayer(unit) and "danger" or "warning")
    end
    return D.color("success")
end

local function tankRole()
    local role = NP.M.db.threat.role
    if role == "TANK" then
        return true
    elseif role == "DAMAGER" then
        return false
    end
    return ns.Situation.role == "TANK"
end

-- True when the target of the enemy is a group member with the assigned role of a tank. The role is secret for units
-- outside the own group; the enemy's target then counts as unknown (the caller keeps the colour it had).
local function heldByTank(token)
    if not yes(UnitExists(token)) then
        return false
    end
    local role = UnitGroupRolesAssigned(token)
    return not secret(role) and role == "TANK"
end

-- Another tank holds the enemy: first from the group (ns.Holders: a member with a threat state of 2 or more on it who has the
-- tank role), otherwise the target of the enemy is a tank who is not the player (the player does not hold it, or the threat
-- status would say so). Anything unreadable is "no".
local function otherTankHolds(P, unit)
    local holders = ns.Holders
    if holders then
        -- the group says who holds it, also where the target of the enemy is secret; "none" and nil leave it to the target
        local kind = holders.Of(unit)
        if kind == "tank" then
            return true
        elseif kind == "me" or kind == "other" or kind == "pet" then
            return false
        end
    end
    local token = P.targetToken
    if P.targetTokenOf ~= unit then
        token = unit .. "target"
        P.targetToken, P.targetTokenOf = token, unit
    end
    return C.guard("plates.threatTarget", heldByTank, token) == true
end

-- Who holds the enemy, from plain evidence only: "tank" (a group member with the tank role), "other" (somebody who plainly is not the
-- player and has another role) or nil (nothing exists, or anything needed is secret or unreadable).
local function holderOf(token)
    local exists = UnitExists(token)
    if secret(exists) or not exists then
        return nil
    end
    local me = UnitIsUnit(token, "player")
    if secret(me) or me ~= false then
        return nil
    end
    local role = UnitGroupRolesAssigned(token)
    if secret(role) or role == nil then
        return nil
    end
    return role == "TANK" and "tank" or "other"
end

local function holder(P, unit)
    local holders = ns.Holders
    if holders then
        local kind = holders.Of(unit)
        if kind == "tank" then
            return "tank"
        elseif kind == "other" or kind == "pet" then
            return "other"
        elseif kind == "me" then
            return nil
        end
    end
    local token = P.targetToken
    if P.targetTokenOf ~= unit then
        token = unit .. "target"
        P.targetToken, P.targetTokenOf = token, unit
    end
    return C.guard("plates.threatTarget", holderOf, token)
end

-- The widget kinds of Widgets/Combat.lua use the same two decisions as the bar colour: no second copy of the rules.
NP.TankRole = tankRole
NP.OtherTankHolds = otherTankHolds
NP.Holder = holder

-- Threat status of the player on the unit: 3 securely tanking, 2 insecurely tanking, 1 not tanking but higher
-- threat than the tank, 0 lower threat, nil not on the threat table. The first colour is "has aggro", the second
-- "losing or gaining", the third "no aggro"; a tank wants the aggro, everyone else does not. A tank without aggro sees
-- red, unless another tank holds the enemy: then it is the calm colour "info".
local function threatColor(P, unit)
    if not yes(UnitAffectingCombat(unit)) then
        return nil
    end
    local status = UnitThreatSituation("player", unit)
    if secret(status) or status == nil then
        return nil
    end
    local tank = tankRole()
    if status >= 3 then
        return D.color(tank and "success" or "danger")
    elseif status >= 1 then
        return D.color("warning")
    end
    if tank then
        return D.color(otherTankHolds(P, unit) and "info" or "danger")
    end
    return D.color("success")
end

local function paint(P, r, g, b)
    if P.cr ~= r or P.cg ~= g or P.cb ~= b then
        P.cr, P.cg, P.cb = r, g, b
        D.barColor(P.bar, r, g, b)
    end
end

-- Order: tapped by others, threat (hostile units in combat), class of players, reaction.
function NP.UpdateColor(P)
    if not P.barOn then
        return
    end
    local unit = P.unit
    -- tapped by others: only when both answers are plain (a secret answer is "not known", the colour goes on to the next rule)
    if yes(UnitIsTapDenied(unit)) then
        local controlled = UnitPlayerControlled(unit)
        if not secret(controlled) and not controlled then
            paint(P, D.color("muted"))
            return
        end
    end
    if P.threatOn then
        local r, g, b = threatColor(P, unit)
        if r then
            paint(P, r, g, b)
            return
        end
    end
    if P.classColors and yes(UnitIsPlayer(unit)) then
        local _, class = UnitClass(unit)
        if not secret(class) and class then
            paint(P, D.barClassColor(class))
            return
        end
    end
    paint(P, D.tint(reactionColor(unit, true)))
end

-- Health, name, level -------------------------------------------------------------------------------------------------------

function NP.UpdateHealth(P)
    if not P.barOn then
        return
    end
    local unit = P.unit
    setBar(P.bar, UnitHealth(unit), UnitHealthMax(unit))
    if P.showHealthText then
        P.healthRender(P.healthText, unit)
    end
    -- the DoT forecast follows the health (Dots.lua); one field read for a plate without one
    local dot = P.dotW
    if dot and dot.on then
        NP.DotHealth(P)
    end
end

-- Keys of the colour caches, built once: the update paths never concatenate.
local NAME_KEY, LEVEL_KEY = "nameR", "levelR"
local NAME_G, NAME_B, LEVEL_G, LEVEL_B = "nameRg", "nameRb", "levelRg", "levelRb"

local function cacheColor(P, fs, key, kg, kb, r, g, b)
    if P[key] ~= r or P[kg] ~= g or P[kb] ~= b then
        P[key], P[kg], P[kb] = r, g, b
        fs:SetTextColor(r, g, b)
    end
end

-- The colour of the name: the setting of the plate (default, white, the class of a player, the reaction of the unit). The
-- default is the text colour; a plate without a bar takes the class colour of players when class colours are on, and the name of
-- a player takes the colour of its reaction when the module says so (playerNames).
function NP.UpdateNameColor(P)
    if not P.showName then
        return
    end
    local unit, fs = P.unit, P.nameText
    local mode = P.nameColorMode
    if mode == "white" then
        cacheColor(P, fs, NAME_KEY, NAME_G, NAME_B, D.color("white"))
        return
    elseif mode == "reaction" then
        cacheColor(P, fs, NAME_KEY, NAME_G, NAME_B, reactionColor(unit))
        return
    end
    if (mode == "class" or (not P.barOn and P.classColors)) and yes(UnitIsPlayer(unit)) then
        local _, class = UnitClass(unit)
        if not secret(class) and class then
            cacheColor(P, fs, NAME_KEY, NAME_G, NAME_B, D.classColor(class))
            return
        end
    end
    -- a design that leaves the colour of the name open: players by their reaction (the setting playerNames), red for the ones the
    -- own character can attack and, with "both", green for the others
    local names = P.playerNames
    if names and mode ~= "class" and yes(UnitIsPlayer(unit)) then
        if P.hostile then
            cacheColor(P, fs, NAME_KEY, NAME_G, NAME_B, D.color("danger"))
            return
        elseif names == "both" then
            cacheColor(P, fs, NAME_KEY, NAME_G, NAME_B, D.color("success"))
            return
        end
    end
    cacheColor(P, fs, NAME_KEY, NAME_G, NAME_B, D.color("text"))
end

function NP.UpdateName(P)
    if not P.showName then
        return
    end
    C.SetUnitName(P.nameText, P.unit)
    NP.FitPlateName(P) -- (a long name of a stored design: smaller, then two lines)
    NP.UpdateNameColor(P)
end

local function difficulty(level)
    if level < 1 then
        return D.color("danger")
    end
    local color = GetCreatureDifficultyColor and GetCreatureDifficultyColor(level)
    if type(color) == "table" and type(color.r) == "number" then
        return color.r, color.g, color.b
    end
    return D.color("text")
end

function NP.UpdateLevel(P)
    if not P.showLevel then
        return
    end
    local unit, fs = P.unit, P.levelText
    local level = UnitLevel(unit)
    if secret(level) or type(level) ~= "number" then
        fs:SetText("")
        return
    end
    if level < 1 then
        fs:SetText("??")
    elseif P.classKind then
        -- the badge says it
        fs:SetFormattedText("%d", level)
    else
        fs:SetFormattedText("%d%s", level, MARK[UnitClassification(unit)] or "")
    end
    -- the difficulty colour only depends on the level: looked up when the level changes
    if P.colorLevel ~= level then
        P.colorLevel = level
        cacheColor(P, fs, LEVEL_KEY, LEVEL_G, LEVEL_B, difficulty(level))
    end
end

-- Raid marker --------------------------------------------------------------------------------------------------------------

-- The index is a number or nil, possibly secret: a truth test is allowed, the sprite cell takes the secret.
function NP.UpdateRaid(P)
    if not P.raidOn then
        return
    end
    local index = GetRaidTargetIndex(P.unit)
    local tex = P.raidIcon
    if index then
        tex:SetSpriteSheetCell(index, RAID_ROWS, RAID_COLUMNS)
        tex:Show()
    else
        tex:Hide()
    end
end

-- Target highlight and dimming -------------------------------------------------------------------------------------------------

local function fromBoolean(frame, flag, whenTrue, whenFalse)
    frame:SetAlphaFromBoolean(flag, whenTrue, whenFalse)
    return true
end

-- Counters for the probe (P-38), plain integers per session: how the target of a plate was decided, inside an instance
-- and outside. plate = the client named the plate of the target; plain / secret = the fallback through UnitIsUnit.
local TARGET_STATS = { plateWorld = 0, plainWorld = 0, secretWorld = 0, plateInstance = 0, plainInstance = 0,
    secretInstance = 0 }
NP.targetStats = TARGET_STATS

-- One pass over all plates for a target change (NP.TargetPass): the plate of the target and the instance state are asked once for
-- the whole pass instead of once per plate. Outside a pass every call asks the client as before.
local passState = { plate = nil, plateKnown = false, inInstance = nil }
local pass = nil

local function count(kind)
    local inInstance
    if pass then
        if pass.inInstance == nil then
            pass.inInstance = C.guard("plates.instance", IsInInstance) == true
        end
        inInstance = pass.inInstance or nil
    else
        inInstance = C.guard("plates.instance", IsInInstance)
    end
    local key = kind .. (inInstance == true and "Instance" or "World")
    TARGET_STATS[key] = TARGET_STATS[key] + 1
end

-- The plate frame the client keeps for the target, or nil. In a dungeon UnitIsUnit(plate, "target") is secret and the
-- target's GUID too, but the client still names the plate of the target (probe P-37.api.plateForTarget "frame" in
-- dungeon/party/combat); a frame is compared as a plain table.
local function plateOfTarget()
    return C_NamePlate.GetNamePlateForUnit("target")
end

local function targetPlate()
    if pass and pass.plateKnown then
        return pass.plate
    end
    local plate = C.guard("plates.targetPlate", plateOfTarget)
    if secret(plate) or plate == nil then
        plate = nil
    end
    if pass then
        pass.plate, pass.plateKnown = plate, true
    end
    return plate
end

-- Runs fn (the loop over the plates of one PLAYER_TARGET_CHANGED) with the target plate and the instance state asked once.
-- The pass ends with fn, also when it fails.
function NP.TargetPass(fn, ...)
    if pass then
        return fn(...)
    end
    pass = passState
    pass.plate, pass.plateKnown, pass.inInstance = nil, false, nil
    local ok, err = pcall(fn, ...)
    pass.plate = nil
    pass = nil
    if not ok then
        error(err, 0)
    end
end

-- True, false, or a secret boolean; nil when the comparison is not available (unit tokens that cannot be compared).
-- First the plate the client names for the target; without one (no plate, the preview) UnitIsUnit as before.
local function decideTarget(P, counting)
    local plate = P.plate and targetPlate()
    if plate then
        if counting then
            count("plate")
        end
        return plate == P.plate
    end
    local flag = C.guard("plates.target", UnitIsUnit, P.unit, "target")
    if counting and flag ~= nil then
        count(secret(flag) and "secret" or "plain")
    end
    return flag
end

local function isTarget(P)
    return decideTarget(P, true)
end
-- The rules of the book (Context.lua) ask the same question without raising the counters of the probe (P-38).
function NP.IsTargetQuiet(P)
    return decideTarget(P, false)
end

-- Plain flag: ordinary branching. Secret flag: only the boolean-driven setters see it. Without them the highlight
-- stays off and the plate is not dimmed.
-- The plate of the target is drawn larger (target.scale). A secret answer cannot be branched on and there is no setter
-- driven by a secret boolean for the scale: the plate then keeps its size.
local function grow(P, on)
    if P.scaledUp ~= on then
        P.scaledUp = on
        NP.ApplyScale(P)
        if NP.AnchorRestyled then
            NP.AnchorRestyled(P)
        end
    end
end

function NP.UpdateTarget(P)
    local hl, dim = P.hlOn and P.hl, P.dim
    local glow = hl and P.hlGlowOn and P.hlGlow -- the glow of the target (Widgets/Effects.lua) follows the same decision
    local dimOn = dim < 0.999
    local growOn = P.tscale > 1.0001
    if not hl and not dimOn and not growOn then
        return
    end
    if not UnitExists("target") then
        if hl then
            hl:SetAlpha(ALPHA_OFF)
        end
        if glow then
            glow:SetAlpha(ALPHA_OFF)
        end
        P:SetAlpha(1)
        P.alphaSecret = false
        if growOn then
            grow(P, false)
        end
        return
    end
    local flag = isTarget(P)
    if secret(flag) then
        if growOn then
            grow(P, false)
        end
        if C.has.alphaFromBoolean and C.broken["plates.alphaBoolean"] ~= true then
            if hl and C.guard("plates.alphaBoolean", fromBoolean, hl, flag, ALPHA_ON, ALPHA_OFF) ~= true then
                hl:SetAlpha(ALPHA_OFF)
            end
            if glow and C.guard("plates.alphaBoolean", fromBoolean, glow, flag, ALPHA_ON, ALPHA_OFF) ~= true then
                glow:SetAlpha(ALPHA_OFF)
            end
            if dimOn then
                if C.guard("plates.alphaBoolean", fromBoolean, P, flag, 1, dim) == true then
                    P.alphaSecret = true
                else
                    P:SetAlpha(1)
                    P.alphaSecret = false
                end
            end
        else
            if hl then
                hl:SetAlpha(ALPHA_OFF)
            end
            if glow then
                glow:SetAlpha(ALPHA_OFF)
            end
            P:SetAlpha(1)
            P.alphaSecret = false
        end
        return
    end
    local on = flag == true
    if hl then
        hl:SetAlpha(on and ALPHA_ON or ALPHA_OFF)
    end
    if glow then
        glow:SetAlpha(on and ALPHA_ON or ALPHA_OFF)
    end
    P:SetAlpha((on or not dimOn) and 1 or dim)
    P.alphaSecret = false
    if growOn then
        grow(P, on)
    end
end

-- Cast target ------------------------------------------------------------------------------------------------------------------

-- The target of the spell the unit casts, as a line under the cast bar. UnitShouldDisplaySpellTargetName is not secret
-- (it is false without a cast and for spells without a target); the name itself is secret text and only goes to SetText.
local function showCastTarget(P)
    local unit = P.unit
    local show = UnitShouldDisplaySpellTargetName(unit)
    if not secret(show) and show == true then
        P.castTarget:SetText(UnitSpellTargetName(unit))
    else
        P.castTarget:SetText("")
    end
    return true
end

function NP.UpdateCastTarget(P)
    if not P.castTargetOn or not P.castTarget then
        return
    end
    if C.guard("plates.castTarget", showCastTarget, P) == nil then
        P.castTarget:SetText("")
    end
end

-- The cast ended (or the plate lets go of its unit): nothing stays behind.
function NP.ClearCastTarget(P)
    local fs = P.castTarget
    if fs then
        fs:SetText("")
    end
end

-- Classification ------------------------------------------------------------------------------------------------------------------

local function classOf(unit)
    return ns.UF.Class.OfUnit(unit)
end

-- Elite, rare and boss units: a border around the bar in the colour of the kind (with the section "rank" of the bar) and a badge
-- before the name (with the setting "rankIcon" of the name, while the name is shown). The value is checked for a secret
-- (UF.Class.Of): a secret classification shows nothing. Work only on a change.
function NP.UpdateClass(P)
    local border, badge = P.classBorderOn, P.classBadgeOn and P.showName
    if not (border or badge) then
        return
    end
    local kind = C.guard("plates.class", classOf, P.unit)
    if P.classKind == kind and P.classShown == (kind ~= nil) then
        return
    end
    local before = P.classKind
    P.classKind, P.classShown = kind, kind ~= nil
    if kind then
        local Class = ns.UF.Class
        if border then
            local r, g, b = Class.Colors(kind)
            NP.PaintClassBorder(P, r, g, b)
        end
        if badge then
            Class.SetBadge(P.classBadge, kind)
        end
        P.classBadge:SetShown(badge == true)
        P.classFrame:SetShown(border == true)
    else
        P.classBadge:Hide()
        P.classFrame:Hide()
    end
    if before ~= kind then
        NP.PlaceName(P)
    end
    NP.UpdateLevel(P)
end

-- Quest mark ---------------------------------------------------------------------------------------------------------------------

local function relatedToQuest(unit)
    return C_QuestLog.UnitIsRelatedToActiveQuest(unit)
end

-- Shown only when the answer is plainly true; a secret or missing answer shows nothing.
function NP.UpdateQuest(P)
    local mark = P.quest
    if not P.questOn then
        mark:Hide()
        return
    end
    local value = C.guard("plates.quest", relatedToQuest, P.unit)
    if secret(value) or value ~= true then
        mark:Hide()
    else
        mark:Show()
    end
end

-- Everything -------------------------------------------------------------------------------------------------------------------

function NP.UpdateAll(P)
    NP.UpdateColor(P)
    NP.UpdateHealth(P)
    NP.UpdateName(P)
    NP.UpdateClass(P)
    NP.UpdateLevel(P)
    NP.UpdateRaid(P)
    NP.UpdateTarget(P)
    NP.UpdateQuest(P)
    NP.UpdateCastTarget(P)
end

-- Unit event -> update, one plate at a time.
local HANDLER = {
    UNIT_HEALTH = NP.UpdateHealth,
    UNIT_MAXHEALTH = NP.UpdateHealth,
    UNIT_NAME_UPDATE = NP.UpdateName,
    UNIT_LEVEL = NP.UpdateLevel,
    UNIT_CLASSIFICATION_CHANGED = function(P)
        NP.UpdateClass(P)
        NP.UpdateLevel(P)
    end,
    UNIT_THREAT_LIST_UPDATE = NP.UpdateColor,
    UNIT_THREAT_SITUATION_UPDATE = NP.UpdateColor,
    UNIT_SPELLCAST_START = NP.UpdateCastTarget,
    UNIT_SPELLCAST_CHANNEL_START = NP.UpdateCastTarget,
    UNIT_SPELLCAST_STOP = NP.ClearCastTarget,
    UNIT_SPELLCAST_CHANNEL_STOP = NP.ClearCastTarget,
    UNIT_SPELLCAST_INTERRUPTED = NP.ClearCastTarget,
}
NP.HANDLER = HANDLER

-- Widget kinds --------------------------------------------------------------------------------------------------------------------

-- The lifecycle of the kinds that listen or need to know when the plate gets or loses its unit (WidgetRegistry.lua). Every call runs
-- through the breaker of the kind (C.guard), so a failing kind switches only itself off: a kind whose breaker is open is skipped here
-- and is not acquired by the next style (Frame.lua), and the call that trips it schedules that style (NP.KindTripped, Module.lua).
-- None of this allocates, and a plate whose plan has no such kind does nothing here.
local Get = NP.Widgets.Get

local function call(spec, fn, P, handle, inst, event)
    local key = spec.guardKey
    if C.broken[key] then
        return
    end
    C.guard(key, fn, P, handle, inst, event)
    if C.broken[key] and NP.KindTripped then
        NP.KindTripped()
    end
end

-- The instances of a plan that listen to an event, for the plate: only those that are acquired on it. Called by the event handler of
-- the module with `P.dispatch[event]`.
function NP.RunKinds(P, list, event)
    local handles = P.handles
    for i = 1, #list do
        local inst = list[i]
        local handle = handles[inst.id]
        if handle then
            local spec = Get(inst.kind)
            call(spec, spec.Update, P, handle, inst, event)
        end
    end
end

-- The plate got its unit and showed everything the core updates know: every acquired instance is marked as bound (P.kindBound: it
-- gets its Unbind later), then Bind and the full Update.
function NP.BindWidgets(P)
    local plan = P.plan
    if not plan then
        return
    end
    local bound = P.kindBound
    if not bound then
        bound = {}
        P.kindBound = bound
    end
    for id in pairs(bound) do
        bound[id] = nil
    end
    local widgets, handles = plan.widgets, P.handles
    for i = 1, #widgets do
        local inst = widgets[i]
        local handle = handles[inst.id]
        if handle then
            bound[inst.id] = true
            local spec = Get(inst.kind)
            if spec.Bind then
                call(spec, spec.Bind, P, handle, inst)
            end
            if spec.Update then
                call(spec, spec.Update, P, handle, inst, nil)
            end
        end
    end
end

-- The plate lets go of its unit (or is restyled): the kinds that were bound show nothing of it any more. Needs the plan and the
-- handles of the binding, so it runs before the plan changes.
function NP.UnbindWidgets(P)
    local plan, bound = P.plan, P.kindBound
    if not plan or not bound then
        return
    end
    local widgets, handles = plan.widgets, P.handles
    for i = 1, #widgets do
        local inst = widgets[i]
        local handle = handles[inst.id]
        if handle and bound[inst.id] then
            bound[inst.id] = nil
            local spec = Get(inst.kind)
            if spec.Unbind then
                call(spec, spec.Unbind, P, handle, inst)
            end
        end
    end
    for id in pairs(bound) do
        bound[id] = nil
    end
end

-- The plate was refreshed while it holds its unit (and not restyled): the full Update.
function NP.UpdateWidgets(P)
    local plan = P.plan
    if not plan then
        return
    end
    local widgets, handles = plan.widgets, P.handles
    for i = 1, #widgets do
        local inst = widgets[i]
        local handle = handles[inst.id]
        if handle then
            local spec = Get(inst.kind)
            if spec.Update then
                call(spec, spec.Update, P, handle, inst, nil)
            end
        end
    end
end
