local ADDON, ns = ...

local C, E, D, L, RM = ns.C, ns.E, ns.D, ns.L, ns.RM
local Grp, Bars = RM.Group, RM.Bars

local type, pairs, pcall, format = type, pairs, pcall, string.format

-- The button that buffs the group (GROUP-BUFF-PLAN.md): layout item "groupbuff". Modules/Reminders/GroupBuff.lua decides who gets
-- what; this file asks it on the events, draws the answer and puts it on a secure button. GroupPanel.lua is the overview.
--   left click or key   casts the next order            wheel   another blessing for this member, with shift for its class
--   right click         opens and closes the overview
--
-- Rules of the secure buttons (this one and those of the overview, GB.NewSecure and GB.Arm):
--   * Made, given attributes, moved, shown and hidden out of combat only. They hang on holders with "[combat] hide; show".
--   * A key bound to a button also reaches it while it is hidden, so hiding is no protection: the attributes are cleared at the
--     start of a fight and whenever there is nothing to do, and a secure click hook drops every left click in combat or without
--     an existing unit. Without the hook (the client refuses it) a button is never armed.
--   * The three attributes are set and cleared together: a spell without a unit would go to the current target. They are the
--     ones for any modifier ("*type1"): a key bound with shift, control or alt clicks with that modifier held.
--   * Before the secure action (PreClick) the button asks whether the same player still stands behind the unit, and whether press
--     and release belong to the same member. If not, the click casts nothing and the order is made anew afterwards.
--   * Icon, texts and tooltip are plain regions and frames.
--
-- Work: nothing without a group, for a class without group buffs, in combat or switched off (no aura, bag or cast event, no clock).
-- Events only mark what is dirty; one tick every TICK seconds runs at most one evaluation. Range has no event: a look every RANGE
-- seconds while something is open or the overview is up, every AWAY seconds while somebody out of reach lacks something.
local GB = { NAME = "ZenialUIGroupBuff", ID = "groupbuff" }
RM.GroupButton = GB

GB.COMMAND = "CLICK " .. GB.NAME .. ":LeftButton" -- Bindings.xml
_G["BINDING_NAME_" .. GB.COMMAND] = L("Nächstes Gruppenmitglied buffen", "Buff the next group member")

local OWNER = "reminders.group"
local KEY_TICK, KEY_AFTER = "reminders.group.tick", "reminders.group.after"
local TICK, RANGE, AWAY, LOCKED = 0.2, 1, 3, 1
local IDLE = 10       -- ticks without work before the clock stops
local GCD = 1.5       -- a cast that fails this soon after another one failed for the global cooldown, not for the member
local ANSWER = 3      -- seconds in which the answer to a click is expected
local DRIVER = "[combat] hide; show"
local HOOK = "if button == 'LeftButton' then if PlayerInCombat() then return false end "
    .. "local u = self:GetAttribute('*unit1') if not u or not UnitExists(u) then return false end end"

-- Beside the reminder bars at the top centre, on the side of the group frames and clear of a raid of 40.
GB.PLACE = { point = "TOP", anchor = "hud", x = -212, y = -110 }
local SIDE, NAME_H = 22, 18 -- room for the name: on each side of the icon, and below it

local ctx = Grp.NewContext()
GB.ctx = ctx

local state = {
    enabled = false,   -- the module runs
    on = false,        -- the button is switched on, shown in the layout, and the class can buff a group
    live = false,      -- in a group with something to do: the events of the members are registered
    roster = false, all = false, spells = false, dirty = false, -- what the next run reads again
    units = {},        -- unit -> true: its auras changed
    known = {},        -- unit -> true: a member of the group
    ticking = false, idle = 0, rangeAt = nil,
    editor = false, binding = false, handled = false,
    lastCast = 0, runs = 0,
    away = 0, pvp = 0, -- members that lack something and cannot be reached, or are left out for their PvP flag
}
GB.state = state

local press = { serial = 0 }  -- the left press in progress: button, id, done
local click = { serial = 0 }  -- the member the last click was for: id, kind, greater, spell, at
local holder, root, button, icon, label
local request, tick

local function now()
    return ctx.read.now()
end

local function fighting()
    return C.fighting() or C.inCombat()
end

-- Secure buttons ----------------------------------------------------------------------------------------------------------------

local function refuse(b)
    GB.Arm(b, nil)
    state.roster = true
    request()
end

local function preClick(self, mouse, down)
    if mouse ~= "LeftButton" or C.inCombat() then
        return
    end
    local rec = self.zuiRec
    local id = self.zuiSpell and rec.id or nil
    local serial, done = press.serial, false
    if down then
        serial = serial + 1
        press.serial, press.button, press.id, press.done = serial, self, id, false
    elseif press.button == self then
        press.button, done = nil, press.done
        if not done and press.id ~= id then
            refuse(self) -- another member came up between press and release
            return
        end
    end
    if not id then
        return
    end
    if not Grp.SamePlayer(ctx, rec) then
        refuse(self)
        return
    end
    if not done then
        click.id, click.kind, click.greater, click.spell = id, rec.kind, rec.greater, self.zuiSpell
        click.at, click.serial = now(), serial
    end
end

-- The right click is no secure action (only the left one has a type).
local function postClick(self, mouse)
    if mouse == "RightButton" and not C.inCombat() then
        self.zuiRight(self)
    end
end

-- A secure button without visuals, disarmed and hidden. `right` runs on a right click out of combat.
function GB.NewSecure(parent, name, right)
    local b = CreateFrame("Button", name, parent, "SecureActionButtonTemplate")
    b:RegisterForClicks("LeftButtonUp", "LeftButtonDown", "RightButtonUp")
    b.zuiRec, b.zuiRight = {}, right
    b.zuiHooked = type(SecureHandlerWrapScript) == "function"
        and pcall(SecureHandlerWrapScript, b, "OnClick", root, HOOK) or false
    b:SetScript("PreClick", preClick)
    b:SetScript("PostClick", postClick)
    b:Hide()
    return b
end

-- What a left click casts: `spell` on `unit`, the player `guid`; id, kind and greater as Grp.Sent takes them. nil: nothing.
-- Out of combat only.
function GB.Arm(b, spell, unit, guid, id, kind, greater)
    local rec = b.zuiRec
    if not (spell and unit and guid and b.zuiHooked) then
        spell, unit, guid, id = nil, nil, nil, nil
    end
    rec.unit, rec.guid, rec.id, rec.kind, rec.greater = unit, guid, id, kind, greater
    if b.zuiSpell ~= spell or b.zuiUnit ~= unit then
        b.zuiSpell, b.zuiUnit = spell, unit
        b:SetAttribute("*unit1", unit)
        b:SetAttribute("*spell1", spell)
        b:SetAttribute("*type1", spell and "spell" or nil)
    end
end

function GB.NewHolder(name, parent)
    local frame = CreateFrame("Frame", name, parent, "SecureHandlerStateTemplate")
    frame:SetSize(1, 1)
    return frame
end

-- From now on the client hides the holder for every fight. Before the first button on it is armed; a holder that only ever carried
-- the sample of the editor needs none (the sample goes in the handler that starts the fight).
function GB.Drive(frame)
    if not frame.zuiDriven then
        frame.zuiDriven = true
        RegisterStateDriver(frame, "visibility", DRIVER)
    end
end

-- Texts --------------------------------------------------------------------------------------------------------------------------

local function tooltip()
    local tip = _G.GameTooltip
    if type(tip) == "table" and type(tip.SetOwner) == "function" then
        return tip
    end
end

function GB.HideTip(owner)
    local tip = tooltip()
    if tip and type(tip.GetOwner) == "function" and tip:GetOwner() == owner then
        tip:Hide()
    end
end

-- Title and up to three short lines, the last ones muted.
function GB.ShowTip(owner, title, r, g, b, text, choice, hint)
    local tip = tooltip()
    if not tip then
        return
    end
    tip:SetOwner(owner, "ANCHOR_RIGHT")
    tip:SetText(title or "", r, g, b)
    if text then
        tip:AddLine(text, 1, 1, 1, true)
    end
    if choice then
        tip:AddLine(choice, 1, 1, 1, true)
    end
    if hint then
        local mr, mg, mb = D.color("muted")
        tip:AddLine(hint, mr, mg, mb, true)
    end
    tip:Show()
end

function GB.ChoiceText(choice)
    if choice == "unit" then
        return L("Eigene Wahl", "Own choice")
    elseif choice == "class" then
        return L("Wahl für die Klasse", "Choice for the class")
    end
    return L("Automatisch", "Automatic")
end

local function showTip()
    local tr, tg, tb = D.color("text")
    local m = GB.shownMember
    if not m then
        local text = L("In Reichweite fehlt nichts.", "Nothing is missing in range.")
        if state.away > 0 then
            text = format(L("%d nicht erreichbar", "%d not reachable"), state.away)
        end
        GB.ShowTip(button, L("Gruppenbuffs", "Group buffs"), tr, tg, tb, text,
            state.pvp > 0 and format(L("%d für PvP markiert", "%d flagged for PvP"), state.pvp) or nil,
            L("Rechtsklick: Übersicht", "Right click: overview"))
        return
    end
    local text
    if GB.shownGreater then
        text = format(L("Gruppenversion für %d Spieler", "Group version for %d players"), GB.shownGreater)
    else
        text = m.name or ""
    end
    local choose = Grp.CanChoose(ctx)
    GB.ShowTip(button, ctx.read.spellName(GB.shownSpell) or L("Gruppenbuffs", "Group buffs"), tr, tg, tb, text,
        choose and GB.ChoiceText(m.choice) or nil,
        choose and L("Mausrad: Segen wechseln, mit Umschalt für die Klasse. Rechtsklick: Übersicht",
            "Wheel: change the blessing, with shift for the class. Right click: overview")
        or L("Rechtsklick: Übersicht", "Right click: overview"))
end

-- The button -----------------------------------------------------------------------------------------------------------------------

local function spec()
    local size = RM.GroupSize()
    return { title = L("Gruppenbuff-Knopf", "Group buff button"), group = "reminders", size = { size + 2 * SIDE, size + NAME_H },
        default = GB.PLACE, resizable = false, protected = true }
end

local function releasePin()
    if ctx.pin ~= nil then
        Grp.Pin(ctx, nil)
        return true
    end
end

local function onEnter()
    GB.over = true
    if not GB.Previewing() then
        showTip()
    end
end

local function onLeave()
    GB.over = false
    GB.HideTip(button)
    if releasePin() and state.live and not fighting() then
        GB.Now()
    end
end

-- The wheel changes settings and attributes, it never casts. The button stays on the member until the mouse leaves it.
local function onWheel(_, delta)
    local m = GB.shownMember
    if not m or fighting() or not state.live or not Grp.CanChoose(ctx) then
        return
    end
    Grp.Pin(ctx, m.id)
    local dir = delta > 0 and -1 or 1
    if IsShiftKeyDown() then
        Grp.CycleClass(ctx, m.class, dir)
    else
        Grp.CycleUnit(ctx, m, dir)
    end
    GB.Now()
    if GB.over and GB.shownMember then
        showTip()
    end
end

local function togglePanel()
    if not GB.Previewing() and state.live then
        RM.GroupPanel.Toggle()
    end
end

-- Out of combat only.
local function build()
    if button then
        return
    end
    root = GB.NewHolder(GB.NAME .. "Root", holder)
    root:SetPoint("CENTER", holder, "CENTER", 0, 0)
    button = GB.NewSecure(root, GB.NAME, togglePanel)
    button:SetPoint("TOP", holder, "TOP", 0, 0)
    button:SetScript("OnEnter", onEnter)
    button:SetScript("OnLeave", onLeave)
    button:SetScript("OnMouseWheel", onWheel)
    button:EnableMouseWheel(false)
    icon = D.icon(button, RM.GroupSize())
    icon:EnableMouse(false)
    icon:SetPoint("CENTER", button, "CENTER", 0, 0)
    icon.count:SetText("")
    Bars.Dress(icon)
    label = D.text(button, "strong", "small", "thin")
    label:SetPoint("TOP", button, "BOTTOM", 0, -3)
    label:SetWordWrap(false)
    GB.button, GB.icon, GB.label = button, icon, label
end

local textures = {}

-- The icon of a spell (asked once).
function GB.Texture(spell)
    if not spell then
        return nil
    end
    local texture = textures[spell]
    if not texture then
        texture = ctx.read.spellIcon(spell) or "Interface\\Icons\\INV_Misc_QuestionMark"
        textures[spell] = texture
    end
    return texture
end

local shown = {}

-- mode "open" (count, name), "done" (a check) or "away" (somebody out of reach still lacks something). Only what changed is touched.
local function paint(mode, texture, count, name, class, group)
    local size = RM.GroupSize()
    if shown.size ~= size then
        button:SetSize(size, size)
        icon:SetSize2(size)
    end
    if shown.texture ~= texture then
        shown.texture = texture
        icon.tex:SetTexture(texture)
    end
    if shown.mode ~= mode or shown.group ~= group or shown.size ~= size then
        shown.mode, shown.group, shown.size = mode, group, size
        local open = mode == "open"
        icon.tex:SetDesaturated(not open)
        local v = open and 1 or 0.5
        icon.tex:SetVertexColor(v, v, v)
        if mode == "done" then
            Bars.Badge(icon, "check", "success", size)
        elseif mode == "away" then
            Bars.Badge(icon, "waiting", "muted", size)
        else
            Bars.Badge(icon, group and "group" or nil, "accent", size)
        end
    end
    if shown.count ~= count then
        shown.count = count
        if count then
            icon.count:SetFormattedText("%d", count)
        else
            icon.count:SetText("")
        end
    end
    if shown.name ~= name then
        shown.name = name
        label:SetText(name or "")
    end
    if name and shown.class ~= class then
        shown.class = class
        label:SetTextColor(D.classColor(class))
    end
end

local function idleTexture()
    for i = 1, #ctx.kinds do
        if ctx.kinds[i].best then
            return GB.Texture(ctx.kinds[i].best)
        end
    end
    return "Interface\\Icons\\Spell_Holy_PrayerOfFortitude"
end

-- The order the button stands for: the next one, or the one of the member the player is choosing for.
local function currentOrder()
    if ctx.pin == nil then
        return ctx.orders[1]
    end
    for i = 1, ctx.n do
        if ctx.orders[i].member.id == ctx.pin then
            return ctx.orders[i]
        end
    end
end

-- Brings the button and the overview in line with the last run. Out of combat only.
local function apply()
    local preview = GB.Previewing()
    if not button and not preview and not state.live then
        return
    end
    build()
    if state.live then
        GB.Drive(root)
    end
    local order, member
    if state.live and not preview and not ctx.locked then
        order = currentOrder()
        member = order and order.member or Grp.Find(ctx, ctx.pin)
        if ctx.pin ~= nil and not member then
            ctx.pin = nil
        end
    end
    GB.shownMember = member
    GB.shownGreater = order and order.greater and order.covers or nil
    GB.shownSpell = order and order.spell or member and member.spell or nil
    local show = true
    if preview then
        paint("open", idleTexture(), 3, "Torvald", "WARRIOR", false)
    elseif not state.live then
        show = false
    elseif member then
        paint(order and "open" or "done", GB.Texture(GB.shownSpell), ctx.open > 0 and ctx.open or nil, member.name, member.class,
            GB.shownGreater ~= nil)
    elseif not ctx.locked then
        paint(state.away + state.pvp > 0 and "away" or "done", idleTexture(), nil, nil, nil, false)
        show = RM.GroupCfg().hideDone ~= true or RM.GroupPanel.IsOpen()
    else
        show = button:IsShown() -- the auras are not readable yet: it stays as it is
    end
    if order then
        GB.Arm(button, order.spell, order.unit, order.guid, order.member.id, order.kind, order.greater)
    else
        GB.Arm(button, nil)
    end
    -- the wheel is taken only where it does something, everywhere else the camera keeps it
    local wheel = member ~= nil and Grp.CanChoose(ctx)
    if button.zuiWheel ~= wheel then
        button.zuiWheel = wheel
        button:EnableMouseWheel(wheel)
    end
    if button:IsShown() ~= show then
        button:SetShown(show)
        if not show then
            GB.over = false
            GB.HideTip(button)
        end
    end
    RM.GroupPanel.Update(ctx, state.live and not preview)
end

-- Runs ----------------------------------------------------------------------------------------------------------------------------

local function clearUnits()
    local units = state.units
    for unit in pairs(units) do
        units[unit] = false -- the keys stay: marking them again needs no memory
    end
end

local function readUnits()
    for unit, marked in pairs(state.units) do
        if marked then
            Grp.ScanUnit(ctx, unit)
        end
    end
end

-- Members that came back into reach: their auras were not readable from afar. True when one was read again.
local function readReturned(fresh)
    local any = false
    for i = 1, ctx.count do
        local m = ctx.roster[i]
        if not fresh and m.near and m.zuiNear == false then
            any = Grp.ScanUnit(ctx, m.unit) or any
        end
        m.zuiNear = m.near
    end
    return any
end

local function countLeft()
    local away, pvp = 0, 0
    for i = 1, ctx.count do
        local m = ctx.roster[i]
        if m.state == "unreachable" or m.state == "unknown" then
            away = away + 1
        elseif m.skip and m.state == "missing" then
            pvp = pvp + 1
        end
    end
    state.away, state.pvp = away, pvp
end

local function schedule()
    local t = now()
    if ctx.locked then
        state.all, state.rangeAt = true, t + LOCKED -- the auras can stay secret for a moment after the fight
    elseif ctx.open > 0 or RM.GroupPanel.IsOpen() then
        state.rangeAt = t + RANGE
    elseif state.away + state.pvp > 0 then
        state.rangeAt = t + AWAY
    else
        state.rangeAt = nil
    end
end

local function evaluate(fresh)
    state.runs = state.runs + 1
    local cfg = RM.GroupCfg()
    Grp.Run(ctx, cfg)
    if readReturned(fresh) then
        Grp.Run(ctx, cfg)
    end
    countLeft()
    schedule()
end

local function startClock()
    state.idle = 0
    if not state.ticking then
        state.ticking = true
        E.Every(KEY_TICK, TICK, tick)
    end
end

local function stopClock()
    if state.ticking then
        state.ticking = false
        E.Cancel(KEY_TICK)
    end
end

local syncLive

-- Reads what is dirty, evaluates and draws. Out of combat only.
local function run()
    if fighting() or not state.enabled then
        return
    end
    local fresh = false
    state.dirty = false
    if state.spells then
        state.spells, state.roster = false, true
        Grp.Spells(ctx)
        GB.Handled()
    end
    if state.roster then
        state.roster, state.all, fresh = false, false, true
        Grp.Roster(ctx)
        syncLive()
    elseif state.all then
        state.all, fresh = false, true
        Grp.ScanAll(ctx)
    else
        readUnits()
    end
    clearUnits()
    if state.live then
        evaluate(fresh)
    end
    apply()
    if state.live and (state.rangeAt or ctx.nextWake) then
        startClock()
    end
end

-- After something the player did: evaluate with what is known and draw at once.
function GB.Now()
    if state.live and not fighting() then
        evaluate(true)
        apply()
        startClock()
    end
end

-- One evaluation follows with the next tick, however many events come in; in combat it waits for the end of the fight.
request = function()
    if state.on then
        state.dirty = true
        if not fighting() then
            startClock()
        end
    end
end

tick = function()
    if fighting() or not state.on then
        stopClock()
        return
    end
    local t = now()
    if state.dirty or state.rangeAt and t >= state.rangeAt or ctx.nextWake and t >= ctx.nextWake then
        state.idle = 0
        run()
    elseif not state.rangeAt and not ctx.nextWake then
        state.idle = state.idle + 1
        if state.idle >= IDLE then
            stopClock()
        end
    end
end

-- Events ----------------------------------------------------------------------------------------------------------------------------

local function onAura(_, unit)
    if type(unit) == "string" and not C.secret(unit) and state.known[unit] and not fighting() then
        state.units[unit] = true
        request()
    end
end

local function onRoster()
    state.roster = true
    request()
end

local function onSpells()
    state.spells = true
    request()
end

local castFrame
local CASTS = { "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED" }

-- The answer to a click: served, the next member comes up at once; failed (line of sight, range), the member goes to the end.
local function onCast(_, event, _, _, spell)
    local t, last = now(), state.lastCast
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        state.lastCast = t
    end
    if C.secret(spell) or click.id == nil or click.spell ~= spell or t > click.at + ANSWER then
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        Grp.Sent(ctx, click.id, click.kind, click.greater)
    elseif t < last + GCD then
        return
    else
        Grp.Fail(ctx, click.id)
    end
    if press.serial == click.serial then
        press.done = true
    end
    click.id = nil
    releasePin()
    GB.Now()
end

local LIVE = { "BAG_UPDATE_DELAYED" }

local function listen(on)
    if on then
        E.On("UNIT_AURA", onAura, OWNER)
        E.On("PLAYER_ROLES_ASSIGNED", onRoster, OWNER)
        for i = 1, #LIVE do
            E.On(LIVE[i], request, OWNER)
        end
        castFrame = castFrame or CreateFrame("Frame")
        E.UnitEvents(castFrame, OWNER, "player", CASTS, onCast)
    else
        E.Off("UNIT_AURA", onAura)
        E.Off("PLAYER_ROLES_ASSIGNED", onRoster)
        for i = 1, #LIVE do
            E.Off(LIVE[i], request)
        end
        if castFrame then
            E.ReleaseUnitFrame(castFrame)
        end
    end
end

-- The members' events only in a group with something to do, never in combat.
syncLive = function()
    local want = state.on and #ctx.kinds > 0 and ctx.count > 0 and not fighting()
    local known = state.known
    for unit in pairs(known) do
        known[unit] = nil
    end
    if want then
        for i = 1, ctx.count do
            local m = ctx.roster[i]
            known[m.unit], known[m.token] = true, true
        end
    end
    if want ~= state.live then
        state.live = want
        listen(want)
        if not want then
            state.rangeAt, state.away, state.pvp, click.id = nil, 0, 0, nil
            ctx.pin = nil
        end
    end
end

-- The fight begins: the lockdown is not on yet in this handler, so everything is disarmed; if it is, the click hook holds.
local function onCombatStart()
    stopClock()
    syncLive()
    ctx.pin, press.button, press.id, click.id = nil, nil, nil, nil
    clearUnits()
    if button then
        GB.over = false
        GB.HideTip(button)
        if not C.inCombat() then
            GB.Arm(button, nil)
            RM.GroupPanel.Disarm()
        end
    end
end

local function refresh()
    if state.enabled then
        run()
    end
end

local function onCombatEnd()
    state.roster = true
    E.AfterCombat(KEY_AFTER, refresh)
end

-- Switching ---------------------------------------------------------------------------------------------------------------------------

-- Does the button deal with the group: the bars show no group reminders then (RM.CountsGroup).
function GB.Handles()
    return state.on and #ctx.kinds > 0
end

-- Tells the module when that changed.
function GB.Handled()
    local handles = GB.Handles()
    if handles ~= state.handled then
        state.handled = handles
        if ns.Reminders and ns.Reminders.GroupChanged then
            ns.Reminders.GroupChanged()
        end
    end
end

function GB.Previewing()
    return state.enabled and RM.GroupCfg().enabled == true and (state.editor or state.binding) and not C.fighting()
end

local function setOn(on)
    if state.on == on then
        return
    end
    state.on = on
    if on then
        state.spells = true
        E.On("SPELLS_CHANGED", onSpells, OWNER)
        E.On("GROUP_ROSTER_UPDATE", onRoster, OWNER)
        E.On("PLAYER_ENTERING_WORLD", onRoster, OWNER)
        E.On("PLAYER_REGEN_DISABLED", onCombatStart, OWNER)
        E.On("PLAYER_REGEN_ENABLED", onCombatEnd, OWNER)
    else
        stopClock()
        syncLive()
        E.Off("SPELLS_CHANGED", onSpells)
        E.Off("GROUP_ROSTER_UPDATE", onRoster)
        E.Off("PLAYER_ENTERING_WORLD", onRoster)
        E.Off("PLAYER_REGEN_DISABLED", onCombatStart)
        E.Off("PLAYER_REGEN_ENABLED", onCombatEnd)
        state.dirty = false
    end
end

-- Brings everything in line with the settings and the layout. The element exists for every class (the editor shows a sample);
-- work begins only where the class can buff a group and the layout shows the element. Out of combat.
local function sync()
    local wanted = state.enabled and RM.GroupCfg().enabled == true
    if wanted then
        local size = RM.GroupSize()
        if not holder or GB.size ~= size or not ns.Layout.Item(GB.ID) then
            GB.size = size
            holder = ns.Layout.Register(GB.ID, spec())
        end
    elseif ns.Layout.Item(GB.ID) then
        ns.Layout.Unregister(GB.ID)
    end
    setOn(wanted and Grp.HasClass() and not ns.Layout.IsHidden(GB.ID))
    if state.on then
        run()
    else
        apply()
    end
    GB.Handled()
end

function GB.Sync()
    E.AfterCombat(KEY_AFTER, sync)
end

local function onLayout()
    if state.enabled then
        GB.Sync()
        RM.GroupPanel.Moved()
    end
end

-- Called by the module: it runs, it stops.
function GB.Enable()
    state.enabled = true
    E.On("ZUI_LAYOUT_CHANGED", onLayout, OWNER)
    GB.Sync()
end

function GB.Disable()
    state.enabled = false
    E.Off("ZUI_LAYOUT_CHANGED", onLayout)
    GB.Sync()
end

-- Settings changed; `spells`: which buffs count, or another profile.
function GB.Changed(spells)
    state.spells = state.spells or spells == true
    GB.Sync()
end

-- The sample of the layout editor and of the key binding mode, in every class and without a group.
function GB.SetPreview(on)
    if state.editor ~= on then
        state.editor = on
        if not on and button and not C.inCombat() then
            apply() -- the fight begins with the editor open: the sample goes now, before the lockdown
        end
        E.AfterCombat(KEY_AFTER, sync)
    end
end

local function forBinding(on)
    state.binding = on and GB.Handles()
    if state.enabled and not C.inCombat() then
        apply()
    end
    return state.binding and button or nil
end

if ns.AB and ns.AB.Keybind and ns.AB.Keybind.Add then
    ns.AB.Keybind.Add(GB.COMMAND, forBinding)
end

-- The design changed: D.icon restyles itself, the badge and the colours come anew.
function GB.Restyle()
    if button then
        shown.mode, shown.class = nil, nil
        RM.GroupPanel.Restyle()
        if not fighting() then
            apply()
        end
    end
end
