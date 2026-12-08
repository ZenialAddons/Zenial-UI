local ADDON, ns = ...

local C, E = ns.C, ns.E
local GF = ns.GroupFrames

local type = type
local find = string.find

-- The fixed action buttons of the group frames (settings: <party|raid>.actions, the class list in actionSpells; design and
-- findings: _dev/addons/ZenialUI/GROUP-ACTIONS-VISUALS-A1.md). One row of buttons beside every member; a button casts the spell
-- the player set up on exactly the unit its member frame shows at the moment of the click.
--
-- Frame hierarchy and secure rules:
--   * Button = SecureActionButtonTemplate, child of the real member button (the secure header's child, never the header or a
--     preview frame). `useparent-unit` makes SecureButton_GetModifiedUnit read the `unit` attribute of the member at every
--     click, so the secure header handing the member another unit in combat is followed without addon code. The button never
--     holds a unit token of its own (no `unit`, `unit1`, `unitsuffix`), no `useparent*`, no check*cast and no harm/helpbutton
--     attribute: nothing of the click casting of the member is inherited, and a missing unit can not turn into the target.
--   * Only `type1 = spell` and `spell1 = <id>` (unmodified left click). No wildcard: a modified click or another button finds
--     no action and does nothing. The spell is an id (GF.ResolveSpell), so the rank and the client language do not matter.
--   * The click hook (SecureHandlerWrapScript on OnClick, header = one shared controller) throws the click away when the
--     member has no unit or the unit does not exist. SECURE_ACTIONS.spell would otherwise cast on the current target.
--   * Clicks are registered for LeftButtonUp and LeftButtonDown: SecureActionButton_OnClick acts exactly once per click whatever
--     ActionButtonUseKeyDown says.
--   * There is no Lua OnClick, no cast from addon code and no automatic choice of a spell. PostClick only lets the probe watch.
--   * Everything protected (creating, anchors, size, attributes, Show and Hide) happens out of combat (A.Sync, after combat when
--     need be). In combat the buttons stay as they are: visible, clickable, at their place. Nothing is hidden by Alpha 0 and
--     no mouse switch is used: a slot without a spell is hidden for real, its place stays reserved (GF.Spec).
--   * Icon, cooldown, usability, range and the tooltip are plain child regions and unprotected hooks. Anything unknown (secret
--     or missing answer) looks neutral, never "unusable".
-- Off (the default): no frame, no controller, no clock, no event.

local A = {}
GF.Actions = A

local SYNC = "zui_gf_actions_sync"
local BUILD = "zui_gf_actions_build"
local KEY_CD, KEY_STATE, KEY_ICON, KEY_TIP = "groupframes.actions.cooldown", "groupframes.actions.state",
    "groupframes.actions.icon", "groupframes.actions.tooltip"
-- one guard key per API function: a failure of one must not silence the other
local KEY_CD_DURATION, KEY_RANGE = "groupframes.actions.cooldownDuration", "groupframes.actions.range"
local OWNER = "groupframes.actions"
local RANGE_KEY, RANGE_EVERY, RANGE_BUDGET = "zui_gf_actions_range", 0.4, 40
local PLACEHOLDER = "Interface\\Icons\\INV_Misc_QuestionMark"

-- the click hook: a click without a member unit (or with a unit that does not exist) is dropped
local PRE = "local u = self:GetParent():GetAttribute('unit') if not u or not UnitExists(u) then return false end"

local controller
local slots = {} -- every button that exists, in creation order
local scratch = { party = {}, raid = {} } -- the settings of one kind (GF.ActionsConfig keeps the table)
local specs = { party = {}, raid = {} }
local running = false
local ticking = false
local cursor = 1

-- Settings -----------------------------------------------------------------------------------------------------------------------

-- The row settings of one kind, or nil while they are off (or for a party in the raid style: the raid header shows it).
local function config(kind)
    local gs = GF.settings(kind)
    if not gs then
        return nil, nil
    end
    return GF.ActionsConfig(kind, gs, scratch[kind]), gs
end

-- Does any kind want buttons? (Reads the settings only.) The context buttons (ActionContext.lua) count: they use the same events.
function A.Wanted()
    for i = 1, #GF.KINDS do
        local cfg = config(GF.KINDS[i])
        if cfg and (cfg.fixed > 0 or cfg.context > 0 or cfg.missing > 0) then
            return true
        end
    end
    return false
end

-- Visuals ------------------------------------------------------------------------------------------------------------------------

local function plainBool(value)
    if C.secret(value) or type(value) ~= "boolean" then
        return nil
    end
    return value
end

local function unitOf(slot)
    local unit = slot.zuiMember and slot.zuiMember:GetAttribute("unit")
    return type(unit) == "string" and unit or nil
end

local function setIcon(slot, spell)
    local texture
    if spell and type(C_Spell) == "table" and type(C_Spell.GetSpellTexture) == "function" then
        texture = C.guard(KEY_ICON, C_Spell.GetSpellTexture, spell)
    end
    if spell then
        slot.zuiIcon:SetTexture(texture or PLACEHOLDER)
    else
        slot.zuiIcon:SetTexture(nil)
    end
end

-- What one spell answers right now, read once per bundled update and shared by every button with that spell (the answer does not
-- depend on the member). `active` is the never secret isActive of the cooldown, `object` the duration object that goes straight into
-- the widget, `start`/`duration` the plain fallback, `unusable` only a plain "false" of IsSpellUsable. Whatever is secret or missing
-- stays neutral. The range is not part of it: it depends on the unit of the member and has its own clock (rangeTick).
local function readSpell(spell, into)
    into.active, into.object, into.start, into.duration, into.unusable = nil, nil, nil, nil, false
    if type(C_Spell) ~= "table" then
        return into
    end
    local info = type(C_Spell.GetSpellCooldown) == "function" and C.guard(KEY_CD, C_Spell.GetSpellCooldown, spell) or nil
    if type(info) == "table" then
        into.active = plainBool(info.isActive)
        if into.active == true then
            if type(C_Spell.GetSpellCooldownDuration) == "function" then
                into.object = C.guard(KEY_CD_DURATION, C_Spell.GetSpellCooldownDuration, spell, false)
            end
            into.start, into.duration = C.plain(info.startTime), C.plain(info.duration)
        end
    end
    if type(C_Spell.IsSpellUsable) == "function" then
        into.unusable = plainBool((C.guard(KEY_STATE, C_Spell.IsSpellUsable, spell))) == false
    end
    return into
end

-- Cooldown: the duration object goes straight into the widget; a plain start and duration are the fallback. Whatever is secret or
-- missing leaves the swipe cleared.
local function paintCooldown(slot, data)
    local cd = slot.zuiCd
    if data.active == true then
        slot.zuiCdOn = true
        if data.object ~= nil and cd.SetCooldownFromDurationObject then
            cd:SetCooldownFromDurationObject(data.object, true)
        elseif type(data.start) == "number" and type(data.duration) == "number" then
            cd:SetCooldown(data.start, data.duration)
        elseif cd.Clear then
            cd:Clear()
        end
    elseif slot.zuiCdOn then
        slot.zuiCdOn = false
        if cd.Clear then
            cd:Clear()
        end
    end
end

-- The range of the unit of the member: only a plain "false" counts (slot.zuiOut); secret, missing, failing or unknown is neutral.
local function readRange(slot)
    local spell = slot.zuiSpell
    local out = false
    local unit = spell and unitOf(slot)
    if unit and type(C_Spell) == "table" and type(C_Spell.IsSpellInRange) == "function" then
        out = plainBool((C.guard(KEY_RANGE, C_Spell.IsSpellInRange, spell, unit))) == false
    end
    slot.zuiOut = out
end

-- "ok" (also for everything unknown), "range" (a plain false answer for the unit of the member), "unusable" (a plain false).
-- Built from what the last readings stored on the button.
local function paintState(slot)
    local state = slot.zuiOut and "range" or slot.zuiUnusable and "unusable" or "ok"
    if slot.zuiState == state then
        return
    end
    slot.zuiState = state
    local icon = slot.zuiIcon
    if state == "range" then
        icon:SetVertexColor(0.9, 0.35, 0.35)
        icon:SetDesaturated(false)
    elseif state == "unusable" then
        icon:SetVertexColor(0.6, 0.6, 0.7)
        icon:SetDesaturated(true)
    else
        icon:SetVertexColor(1, 1, 1)
        icon:SetDesaturated(false)
    end
end

local function applySpell(slot, data)
    paintCooldown(slot, data)
    slot.zuiUnusable = data.unusable
    paintState(slot)
end

local one = {}

-- One button, read for itself (a button that was just arranged): cooldown, usability and range.
local function refreshSlot(slot)
    if slot.zuiSpell then
        applySpell(slot, readSpell(slot.zuiSpell, one))
        readRange(slot)
        paintState(slot)
    end
end

-- A bundled update (SPELL_UPDATE_COOLDOWN / SPELL_UPDATE_USABLE): every spell is read once for all visible buttons that carry it;
-- hidden bars (empty group slot, parked, holder away) are skipped, arrange refreshes a button when it comes back.
local byId = {}
local dataPool = {}

local function refreshAll()
    local used = 0
    for i = 1, #slots do
        local slot = slots[i]
        local spell = slot.zuiSpell
        if spell and slot:IsVisible() then
            local data = byId[spell]
            if data == nil then
                used = used + 1
                data = dataPool[used]
                if data == nil then
                    data = {}
                    dataPool[used] = data
                end
                byId[spell] = readSpell(spell, data)
            end
            applySpell(slot, data)
        end
    end
    for k in pairs(byId) do
        byId[k] = nil
    end
end

local function onEnter(self)
    local spell = self.zuiSpell
    local tip = GameTooltip
    if not spell or type(tip) ~= "table" or type(tip.SetOwner) ~= "function" then
        return
    end
    tip:SetOwner(self, "ANCHOR_RIGHT")
    if type(tip.SetSpellByID) == "function" then
        C.guard(KEY_TIP, tip.SetSpellByID, tip, spell)
    end
    tip:Show()
end

local function onLeave(self)
    local tip = GameTooltip
    if type(tip) == "table" and type(tip.GetOwner) == "function" and tip:GetOwner() == self then
        tip:Hide()
    end
end

-- The range clock: a shared one, only while a group is up. Each pass reads the range of a bounded number of visible buttons, one
-- unit each (the answer depends on the unit, so it is not shared between buttons). A full round takes ceil(visible / RANGE_BUDGET)
-- passes of RANGE_EVERY: 40 members with 8 fixed buttons (320) = 8 passes = 3.2 s; hidden buttons only cost a visibility check.
local function rangeTick()
    local n = #slots
    if n == 0 then
        return
    end
    local painted, visited = 0, 0
    while painted < RANGE_BUDGET and visited < n do
        if cursor > n then
            cursor = 1
        end
        local slot = slots[cursor]
        cursor = cursor + 1
        visited = visited + 1
        if slot.zuiSpell and slot:IsVisible() then
            readRange(slot)
            paintState(slot)
            painted = painted + 1
        end
    end
end

-- Frames -------------------------------------------------------------------------------------------------------------------------

local function ensureController()
    if not controller then
        -- the header of the click hooks (a handler frame); the one later secure parts (context buttons) share
        controller = CreateFrame("Frame", "ZenialUIGroupActions", UIParent, "SecureHandlerStateTemplate")
    end
    return controller
end

function A.Controller()
    return controller
end

-- The controller, made when first needed (out of combat): the context buttons (ActionContext.lua) hang their driver on it.
function A.EnsureController()
    return ensureController()
end

-- Observation only (the probe, Core/ProbeActions.lua): called after every click, never part of the action.
local clickProbe

function A.SetClickProbe(fn)
    clickProbe = fn
end

local function onPostClick(self, button, down)
    local probe = clickProbe
    if probe then
        probe(self, button, down)
    end
end

local function build(slot, member)
    slot:SetFrameLevel(member:GetFrameLevel() + 12)
    local border = slot:CreateTexture(nil, "BACKGROUND")
    border:SetAllPoints(slot)
    border:SetColorTexture(0, 0, 0, 0.85)
    local inset = ns.Pixel and ns.Pixel.px and ns.Pixel.px(1) or 1
    local icon = slot:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", slot, "TOPLEFT", inset, -inset)
    icon:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", -inset, inset)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local cd = CreateFrame("Cooldown", nil, slot, "CooldownFrameTemplate")
    cd:SetAllPoints(icon)
    if cd.SetDrawEdge then
        cd:SetDrawEdge(false)
    end
    if cd.SetDrawBling then
        cd:SetDrawBling(false)
    end
    slot.zuiIcon, slot.zuiCd, slot.zuiMember = icon, cd, member
    slot:SetScript("OnEnter", onEnter)
    slot:SetScript("OnLeave", onLeave)
    slot:SetScript("PostClick", onPostClick)
end

-- One button of one member under `parent` (the member itself for the fixed row, a holder for the context buttons), hooked under
-- `header` with the click hook `pre`. Out of combat only. Nothing else may touch these attributes.
local function makeSlot(member, parent, header, pre)
    local slot = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate")
    slot:SetAttribute("useparent-unit", true)
    slot:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
    SecureHandlerWrapScript(slot, "OnClick", header, pre)
    build(slot, member)
    slot:Hide()
    slots[#slots + 1] = slot
    return slot
end

local function newSlot(member, index)
    local slot = makeSlot(member, member, ensureController(), PRE)
    slot.zuiIndex = index
    return slot
end

function A.NewSlot(member, parent, header, pre)
    return makeSlot(member, parent, header, pre)
end

-- Puts a button away: hidden for real (no active, invisible click area), the action cleared, the visuals empty.
local function park(slot)
    onLeave(slot)
    slot:Hide()
    slot:SetAttribute("type1", nil)
    slot:SetAttribute("spell1", nil)
    slot.zuiSpell, slot.zuiState, slot.zuiCdOn = nil, nil, false
    if slot.zuiCd.Clear then
        slot.zuiCd:Clear()
    end
    setIcon(slot, nil)
end

-- Anchor, size and action of one button. Only changed values are written.
-- The row beside a member of a design with an identity starts at the body of the plate (the health bar), not at the top of the
-- frame where the strap with the name stands. Top and bottom rows and designs without an identity keep the place of GF.Spec.
function GF.ActionRowY(member, row)
    if row.side ~= "left" and row.side ~= "right" then
        return row.y
    end
    local box = member.zuiGFIdentity and member.zuiIdBox
    if not (box and box.health.shown) then
        return row.y
    end
    if find(row.point, "TOP", 1, true) then
        return row.y - box.health.t
    end
    local bottom = box.power.shown and box.power.t + box.power.h or box.health.t + box.health.h
    return row.y + (member.zuiH or member:GetHeight()) - bottom
end

local function arrange(slot, member, row, index, spell)
    local left = find(row.point, "LEFT", 1, true) and row.x or row.x - row.w
    local point = find(row.point, "TOP", 1, true) and "TOPLEFT" or "BOTTOMLEFT"
    local x, y, size = left + GF.ActionSlotOffset(row, index), GF.ActionRowY(member, row), row.size
    if slot.zuiPt ~= point or slot.zuiRel ~= row.relPoint or slot.zuiX ~= x or slot.zuiY ~= y or slot.zuiSz ~= size then
        slot.zuiPt, slot.zuiRel, slot.zuiX, slot.zuiY, slot.zuiSz = point, row.relPoint, x, y, size
        slot:ClearAllPoints()
        slot:SetPoint(point, member, row.relPoint, x, y)
        slot:SetSize(size, size)
    end
    if spell == nil then
        if slot.zuiSpell ~= nil or slot:IsShown() then
            park(slot)
        end
        return
    end
    if slot.zuiSpell ~= spell then
        slot:SetAttribute("type1", "spell")
        slot:SetAttribute("spell1", spell)
        slot.zuiSpell = spell
        slot.zuiState, slot.zuiCdOn = nil, false
        setIcon(slot, spell)
    end
    if not slot:IsShown() then
        slot:Show()
    end
    refreshSlot(slot)
end

A.Park, A.Arrange = park, arrange

local function pool(member)
    local list = member.zuiActionSlots
    if not list then
        list = {}
        member.zuiActionSlots = list
    end
    return list
end

local function parkAll(kind)
    local children, max = GF.children[kind], GF.ACTIONS_LIMITS.fixed[2]
    for i = 1, #children do
        local list = children[i].zuiActionSlots
        if list then
            for j = 1, max do -- the pool has holes (a slot is made for a known spell only)
                if list[j] then
                    park(list[j])
                end
            end
        end
    end
end

-- Events and clock ---------------------------------------------------------------------------------------------------------------

local function later()
    E.NextFrame(KEY_STATE, refreshAll)
end

local FOLLOW = { side = "right", point = "TOPLEFT", y = 0 }

local function resync()
    if C.inCombat() then
        E.AfterCombat(SYNC, A.Sync)
    else
        E.NextFrame(BUILD, A.Sync)
    end
end

local function setRunning(on)
    if on == running then
        return
    end
    running = on
    if on then
        E.On("SPELL_UPDATE_COOLDOWN", later, OWNER)
        E.On("SPELL_UPDATE_USABLE", later, OWNER)
        E.On("SPELLS_CHANGED", resync, OWNER)
    else
        E.OffAll(OWNER)
        E.Cancel(KEY_STATE)
    end
end

function A.Running()
    return running
end

function A.Ticking()
    return ticking
end

-- The range clock runs while buttons exist and the player is in a group (the frames of a lone player have nothing to range).
function A.UpdateTicker()
    local want = running and IsInGroup() == true
    if want == ticking then
        return
    end
    ticking = want
    if want then
        E.Every(RANGE_KEY, RANGE_EVERY, rangeTick)
    else
        E.Cancel(RANGE_KEY)
    end
end

-- A member button got another unit: the range answer belongs to the new unit. Nothing protected.
function A.UnitChanged(member)
    local ctx = member.zuiCtx
    if running and (member.zuiActionSlots or ctx) then
        -- the old range answer belonged to the old unit: read it again for this member (its buttons only)
        local list = member.zuiActionSlots
        for i = 1, list and GF.ACTIONS_LIMITS.fixed[2] or 0 do
            if list[i] and list[i].zuiSpell then
                readRange(list[i])
            end
        end
        later()
    end
end

-- Sync ---------------------------------------------------------------------------------------------------------------------------

-- Brings the buttons in line with the settings, the class list and the spellbook: creates what is missing (once per member, never
-- again), moves, shows and parks. Out of combat, otherwise after combat (one entry, the latest settings win).
function A.Sync()
    if GF.Context then
        GF.Context.Dirty()
    end
    if C.inCombat() then
        E.AfterCombat(SYNC, A.Sync)
        return
    end
    local plan
    local any = false
    for i = 1, #GF.KINDS do
        local kind = GF.KINDS[i]
        local cfg, gs = config(kind)
        local spec = cfg and GF.Spec(kind, gs, GF.bracket or "small", specs[kind]) or nil
        local row = spec and spec.strip
        if row and row.fixed > 0 then
            plan = plan or GF.ActionPlan()
            local list = plan and plan.fixed
            local need = list and #list or 0
            if need > row.fixed then
                need = row.fixed
            end
            local children = GF.children[kind]
            if need > 0 then
                any = true
            end
            local limit = need > 0 and row.fixed or 0
            local max = GF.ACTIONS_LIMITS.fixed[2]
            for m = 1, #children do
                local member = children[m]
                local mine = member.zuiActionSlots
                if limit > 0 then
                    mine = pool(member)
                    for index = 1, limit do
                        local slot = mine[index]
                        local entry = index <= need and list[index] or nil
                        local spell = entry and entry.spell or nil
                        if slot == nil and spell ~= nil then
                            slot = newSlot(member, index)
                            mine[index] = slot
                        end
                        if slot then
                            arrange(slot, member, row, index, spell)
                        end
                    end
                end
                if mine then
                    for index = limit + 1, max do
                        local slot = mine[index]
                        if slot then
                            park(slot)
                        end
                    end
                end
            end
        else
            parkAll(kind)
        end
    end
    local context = GF.Context and GF.Context.Sync() or false
    setRunning(any or context)
    A.UpdateTicker()
end

-- The silhouette of a member changed (another design, another size): the row follows. Protected, so out of combat (Sync waits).
function A.Follow(member)
    if not (A.Running() or A.Wanted()) then
        return
    end
    local key = GF.ActionRowY(member, FOLLOW)
    if key ~= member.zuiActionKey then
        member.zuiActionKey = key
        resync()
    end
end

-- A header button appeared (the secure header creates them itself): the new one gets its buttons in the next frame, after combat
-- when it appeared in combat. Nothing is made while the feature is off.
function A.ChildAdded()
    if not A.Wanted() then
        return
    end
    resync()
end

-- Preview ------------------------------------------------------------------------------------------------------------------------

-- A plain row of example icons beside a preview frame: no secure frame, no click, no unit or aura call. `spec.strip` is nil
-- while the row is off, which puts the row away. The fixed places show the icons of the list in their order; the places for
-- resurrect, dispel and missing buffs show their spells dimmed (they are only there now and then); a place nothing is set up
-- for shows the placeholder.
local DIM = 0.5

local function previewIcon(frame, index)
    local icon = frame.icons[index]
    if not icon then
        icon = frame:CreateTexture(nil, "ARTWORK")
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        frame.icons[index] = icon
    end
    return icon
end

local function textureOf(id)
    if id and type(C_Spell) == "table" and type(C_Spell.GetSpellTexture) == "function" then
        return C.guard(KEY_ICON, C_Spell.GetSpellTexture, id)
    end
end

function A.ShowPreview(member, spec)
    local row = spec.strip
    local frame = member.zuiPrevActions
    if not row or row.total < 1 then
        if frame then
            frame:Hide()
        end
        return
    end
    if not frame then
        frame = CreateFrame("Frame", nil, member)
        frame.icons = {}
        member.zuiPrevActions = frame
    end
    local plan = GF.ActionPlan()
    local left = find(row.point, "LEFT", 1, true) and row.x or row.x - row.w
    local point = find(row.point, "TOP", 1, true) and "TOPLEFT" or "BOTTOMLEFT"
    -- the spells of the places after the fixed ones: resurrect first, then the dispels (the places of the context), then the buffs
    local context, buffs = {}, {}
    if plan then
        local stored = GF.ActionSpellList(plan.class)
        if stored and stored.revive then
            context[#context + 1] = stored.revive
        end
        for _, e in ipairs(plan.dispels) do
            context[#context + 1] = e.id
        end
        for _, e in ipairs(plan.buffs) do
            buffs[#buffs + 1] = e.id
        end
    end
    for index = 1, row.total do
        local id, dimmed
        if index <= row.fixed then
            local entry = plan and plan.fixed[index]
            id = entry and entry.id
        elseif index <= row.fixed + row.context then
            id, dimmed = context[index - row.fixed], true
        else
            id, dimmed = buffs[index - row.fixed - row.context], true
        end
        local icon = previewIcon(frame, index)
        icon:ClearAllPoints()
        icon:SetPoint(point, member, row.relPoint, left + GF.ActionSlotOffset(row, index), GF.ActionRowY(member, row))
        icon:SetSize(row.size, row.size)
        icon:SetTexture(textureOf(id) or PLACEHOLDER)
        icon:SetAlpha(id and (dimmed and DIM or 1) or (dimmed and 0.25 or 0.4))
        icon:Show()
    end
    for index = row.total + 1, #frame.icons do
        frame.icons[index]:Hide()
    end
    frame:Show()
end

function A.HidePreview(member)
    if member.zuiPrevActions then
        member.zuiPrevActions:Hide()
    end
end
