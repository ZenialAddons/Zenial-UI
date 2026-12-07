local ADDON, ns = ...

local C = ns.C
local GF = ns.GroupFrames
local A = GF.Actions
local MB = GF.MissingBuffs

local type, pairs = type, pairs

-- The context buttons of the action row: revive, dispel and the missing buffs of a member (settings: <party|raid>.actions, the class
-- list in actionSpells). They come and go with the situation, so they are never part of a combat: design and findings in
-- _dev/addons/ZenialUI/GROUP-ACTIONS-VISUALS-A1.md section 5. Fixed buttons (Actions.lua) are the ones that stay in combat; for a
-- battle resurrection or an emergency dispel the player puts the spell in a fixed slot.
--
--   Member (header child)
--     Holder   SecureHandlerBaseTemplate, child of the member, `useparent-unit`; carries the attribute `zuiArmed`
--       Slot   SecureActionButtonTemplate, child of the holder (Actions.lua NewSlot), `useparent-unit`, `type1 = spell`, `spell1 = id`
--
-- The gate has two parts that do not trust each other:
--   * One state driver on the shared controller (`[combat] 0; 1`). Its snippet runs on the secure side the moment combat starts:
--     every holder loses `zuiArmed` and is hidden. At the end of combat it does nothing: the holders stay hidden.
--   * Only this addon arms a holder, and only out of combat after it judged again (the order: slot attributes, `zuiArmed`, Show). A
--     click hook on every slot (SecureHandlerWrapScript, header = the holder) drops the click in combat, without `zuiArmed`, and
--     without a member unit. The driver alone would not do: its manager shows and hides with a delay.
-- The unit is the one of the member at the click (`useparent-unit`); no token is stored. A member that gets another unit is disarmed
-- and its slots cleared at once (out of combat), and in combat the holder is away anyway: nothing of the old judgement survives.
-- Nothing here is written to a secure frame in combat. The judgement reads the unit of the frame and the current settings every time.

local PRE = "if PlayerInCombat() or not control:GetAttribute('zuiArmed') then return false end "
    .. "local u = self:GetParent():GetParent():GetAttribute('unit') if not u or not UnitExists(u) then return false end"
local SNIPPET = "if newstate ~= '0' then return end for i = 1, self:GetAttribute('zn') do "
    .. "local h = self:GetFrameRef('h' .. i) if h then h:SetAttribute('zuiArmed', nil) h:Hide() end end"
local DRIVER = "[combat] 0; 1"
local MAX_SLOTS = GF.ACTIONS_LIMITS.context[2] + GF.ACTIONS_LIMITS.missing[2]

local Cx = {}
GF.Context = Cx

local state = { party = { cfg = {}, spec = {} }, raid = { cfg = {}, spec = {} } }
local scratch = { party = {}, raid = {} }
local plan
local dirty = true
local holders = {} -- the context of every holder, in the order of the frame refs of the controller
local wired = false
local generation = 0
local wishSpell, wishKey = {}, {}
local harm = {}

local function clear(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

-- Settings -----------------------------------------------------------------------------------------------------------------------

-- What a frame wants from the context buttons, read from the settings of the moment: buffs, dispel, revive. Real group buttons only.
function Cx.Wants(frame)
    local kind = frame.zuiKind
    local gs = frame.zuiIsGroup and kind and GF.settings(kind) or nil
    local cfg = gs and GF.ActionsConfig(kind, gs, scratch[kind]) or nil
    if not cfg then
        return false, false, false
    end
    local a = gs.actions
    return cfg.missing > 0, cfg.context > 0 and a.dispel ~= false, cfg.context > 0 and a.revive ~= false
end

-- The settings, rows and plan of both kinds, read again when something may have changed (Dirty).
local function refresh()
    dirty = false
    for i = 1, #GF.KINDS do
        local kind = GF.KINDS[i]
        local st = state[kind]
        local gs = GF.settings(kind)
        local cfg = gs and GF.ActionsConfig(kind, gs, st.cfg) or nil
        st.on, st.row = false, nil
        if cfg then
            local a = gs.actions
            st.buffs = cfg.missing > 0
            st.dispel = cfg.context > 0 and a.dispel ~= false
            st.revive = cfg.context > 0 and a.revive ~= false
            st.hideDuplicates = a.hideDuplicateMissingIcons ~= false
            st.on = st.buffs or st.dispel or st.revive
            if st.on then
                local spec = GF.Spec(kind, gs, GF.bracket or "small", st.spec)
                st.row = spec.strip
                st.on = st.row ~= nil
            end
        end
    end
    plan = GF.ActionPlan()
end

function Cx.Dirty()
    dirty = true
end

-- The secure side ----------------------------------------------------------------------------------------------------------------

local function wire()
    if wired then
        return
    end
    local ctl = A.EnsureController()
    ctl:SetAttribute("_onstate-zctx", SNIPPET)
    RegisterStateDriver(ctl, "zctx", DRIVER)
    wired = true
end

local function unwire()
    if wired then
        UnregisterStateDriver(A.Controller(), "zctx")
        wired = false
    end
end

local function newContext(member)
    local ctl = A.EnsureController()
    local holder = CreateFrame("Frame", nil, member, "SecureHandlerBaseTemplate")
    holder:SetAttribute("useparent-unit", true)
    holder:SetPoint("TOPLEFT", member, "TOPLEFT", 0, 0)
    holder:SetSize(1, 1)
    holder:Hide()
    local ctx = { holder = holder, slots = {}, keys = {}, wish = {} }
    holders[#holders + 1] = ctx
    SecureHandlerSetFrameRef(ctl, "h" .. #holders, holder)
    ctl:SetAttribute("zn", #holders)
    member.zuiCtx = ctx
    wire()
    return ctx
end

-- Out of combat: the holder loses its arming and goes away.
local function disarm(ctx)
    ctx.armed = false
    clear(ctx.keys)
    if not C.inCombat() then
        ctx.holder:SetAttribute("zuiArmed", nil)
        ctx.holder:Hide()
    end
end

-- Out of combat: disarmed, every slot parked (hidden, no action), nothing of the judgement kept.
local function release(ctx)
    ctx.sig = nil
    if C.inCombat() then
        ctx.armed = false
        return
    end
    disarm(ctx)
    for n = 1, MAX_SLOTS do
        local slot = ctx.slots[n]
        if slot then
            A.Park(slot)
        end
    end
end

local function arm(ctx)
    generation = generation + 1
    ctx.holder:SetAttribute("zuiArmed", generation)
    ctx.holder:Show()
    ctx.armed = true
end

-- Combat starts: the controller of the secure side takes the holders away; the addon only forgets that it armed them.
function Cx.CombatStart(frame)
    local ctx = frame.zuiCtx
    if ctx then
        ctx.sig, ctx.armed = nil, false
        clear(ctx.keys)
    end
end

-- Combat starts, for every holder that exists (Module.lua, a global handler that runs whatever the member frame shows; the handler of
-- the element above only runs for visible frames). Plain fields only: the record never says "armed" when the holder is not.
function Cx.CombatStartAll()
    for i = 1, #holders do
        local ctx = holders[i]
        ctx.sig, ctx.armed = nil, false
        clear(ctx.keys)
    end
end

-- The member got another unit: nothing of the old judgement may stay armed.
function Cx.Retarget(frame)
    local ctx = frame.zuiCtx
    if ctx then
        release(ctx)
    end
end

-- The roster changed (out of combat): a token may now be another person. Every holder is disarmed and its slots cleared at once and
-- the members are judged again in the next batch. In combat the holders are away already; the end of combat judges everyone.
function Cx.Roster()
    if #holders == 0 or C.inCombat() then
        return
    end
    for i = 1, #GF.KINDS do
        local children = GF.children[GF.KINDS[i]]
        for m = 1, #children do
            local member = children[m]
            if member.zuiCtx then
                release(member.zuiCtx)
                MB.Schedule(member)
            end
        end
    end
end

-- Judgement ----------------------------------------------------------------------------------------------------------------------

-- An ally the player may resurrect: dead (not a ghost), connected, a friend, in sight, with no resurrection on its way. Every answer
-- must be a readable boolean; anything else is not an answer. "Dead" alone is never "revivable".
local function reviveEligible(unit)
    local ask = MB.Ask
    return ask("UnitExists", unit) == true and ask("UnitIsConnected", unit) == true
        and ask("UnitIsDeadOrGhost", unit) == true and ask("UnitIsGhost", unit) == false
        and ask("UnitIsFriend", "player", unit) == true and ask("UnitIsVisible", unit) == true
        and ask("UnitHasIncomingResurrection", unit) ~= true
end

local function dispels(types, set)
    for i = 1, #types do
        if set[types[i]] then
            return true
        end
    end
    return false
end

local function listed(list, fam)
    for i = 1, #list do
        if list[i] == fam then
            return true
        end
    end
    return false
end

-- What the member should show: wishSpell[n] / wishKey[n] for slot n (the context places first, then the buffs). Returns the number.
local function judgeMember(unit, st, list, have)
    clear(wishSpell)
    clear(wishKey)
    local wishes = 0
    local places, room = st.cfg.context, st.cfg.missing
    if plan == nil then
        return 0
    end
    if places > 0 then
        local n = 0
        if st.revive and plan.revive and reviveEligible(unit) then
            n = 1
            wishSpell[1] = plan.revive
        elseif st.dispel and #plan.dispels > 0 then
            local set = MB.Harmful(unit, harm)
            if set then
                for i = 1, #plan.dispels do
                    local entry = plan.dispels[i]
                    -- no data for the spell (entry.types nil): no button
                    if entry.spell and entry.types and n < places and dispels(entry.types, set) then
                        n = n + 1
                        wishSpell[n] = entry.spell
                    end
                end
            end
        end
        wishes = n
    end
    if st.buffs and list ~= nil and #plan.buffs > 0 then
        local k = 0
        for i = 1, #plan.buffs do
            local entry = plan.buffs[i]
            local fam = entry.spell and k < room and MB.Family(entry.familyKey) or nil
            -- only a single target spell of the family: never the group version, never a spell of another family
            if fam and fam.chains[entry.spell] then
                local missing
                if fam.ambiguous then
                    missing = have ~= nil and MB.Covered(fam, have, entry.spell) == false
                else
                    missing = listed(list, fam)
                end
                if missing then
                    k = k + 1
                    wishSpell[places + k] = entry.spell
                    wishKey[places + k] = fam.key
                    wishes = wishes + 1
                end
            end
        end
    end
    return wishes
end

-- Judges one member (out of combat; the caller is the batched check of the missing buff element, which has read the buffs once:
-- `list` is the three-valued answer of GF.MissingBuffs.Detect, `have` the spell IDs it read) and puts the holder in line. Returns
-- the set of buff families that have a button on show, for the duplicate icons, or nil.
function Cx.Apply(frame, list, have)
    if C.inCombat() then
        return nil
    end
    if dirty then
        refresh()
    end
    local st = state[frame.zuiKind]
    local ctx = frame.zuiCtx
    local unit = frame.unit
    if not st or not st.on or unit == nil or frame.zuiPreview then
        if ctx then
            release(ctx)
        end
        return nil
    end
    local wishes = judgeMember(unit, st, list, have)
    local total = st.cfg.context + st.cfg.missing
    if ctx == nil then
        if wishes == 0 then
            return nil
        end
        ctx = newContext(frame)
    end
    -- the holder itself is the truth: a record that says armed while the holder lost its arming is stale and arms again
    local stale = ctx.armed and ctx.holder:GetAttribute("zuiArmed") == nil
    -- the wish of every place against the one the holder was set up with (ctx.wish, one table per holder: nothing is built here)
    local changed = ctx.sig ~= true
    local last = ctx.wish
    for n = 1, MAX_SLOTS do
        local spell = n <= total and wishSpell[n] or nil
        if not changed and last[n] ~= spell then
            changed = true
        end
        last[n] = spell
    end
    if changed or ctx.armed ~= (wishes > 0) or stale then
        disarm(ctx)
        local row = st.row
        clear(ctx.keys)
        for n = 1, total do
            local spell = wishSpell[n]
            local slot = ctx.slots[n]
            if slot == nil and spell ~= nil then
                slot = A.NewSlot(frame, ctx.holder, ctx.holder, PRE)
                ctx.slots[n] = slot
            end
            if slot then
                A.Arrange(slot, frame, row, row.fixed + n, spell)
            end
            if spell and wishKey[n] then
                ctx.keys[wishKey[n]] = true
            end
        end
        for n = total + 1, MAX_SLOTS do
            if ctx.slots[n] then
                A.Park(ctx.slots[n])
            end
        end
        ctx.sig = true
        if wishes > 0 then
            arm(ctx)
        end
    end
    if st.hideDuplicates and ctx.armed and next(ctx.keys) then
        return ctx.keys
    end
    return nil
end

-- Settings, class list or spell book changed (out of combat): the controller and the holders follow the settings, every holder is
-- disarmed and every member is judged again in the next batch. Returns whether anything is wanted.
function Cx.Sync()
    refresh()
    local on = false
    for i = 1, #GF.KINDS do
        if state[GF.KINDS[i]].on then
            on = true
        end
    end
    if on and #holders > 0 then
        wire()
    elseif not on then
        unwire()
    end
    for i = 1, #GF.KINDS do
        local kind = GF.KINDS[i]
        local children = GF.children[kind]
        for m = 1, #children do
            local member = children[m]
            if member.zuiCtx then
                release(member.zuiCtx)
            end
            if state[kind].on and member.unit ~= nil then
                MB.Schedule(member)
            end
        end
    end
    return on
end

-- The holders that exist (the probe samples them): the list belongs to this file.
function Cx.Holders()
    return holders
end

function Cx.Wired()
    return wired
end
