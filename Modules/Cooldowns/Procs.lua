local ADDON, ns = ...

local C, D, Perf, Anim, CD = ns.C, ns.D, ns.Perf, ns.Anim, ns.CD

local pairs, type, min = pairs, type, math.min

-- The alert row (layout item "procs"): when the client announces a proc (SPELL_ACTIVATION_OVERLAY_GLOW_SHOW / _HIDE,
-- payload spellID, documented as a plain number) the icon of the spell appears next to the class bar and stays while the
-- proc lasts. Short-lived hints (CD.Hint, for example an early reset) use the same row for about HINT_SECONDS and fade
-- out. Alpha animation only. Blizzard's own activation overlay is left alone.
--
-- Rebuilding: on enable and on PLAYER_ENTERING_WORLD the display asks C_SpellActivationOverlay.IsSpellOverlayed for
-- the procs it already shows, the spells of the stored cooldown group lists and the spells on action slots 1 to
-- MAX_SLOTS (the ten standard bars). That is a few hundred plain calls, once per zone change.

local P = { ids = {}, byId = {}, pool = {}, want = {}, seen = {}, hints = {}, holds = {}, on = false, preview = false }
CD.ProcState = P

local MAX_IDS = 16        -- procs remembered at once; the display shows the newest procs.max of them
local MAX_SLOTS = 120
local SAMPLES = 3
local APPEAR_SECONDS = 0.2
local HINT_SECONDS = 1.6      -- a hint stays this long, then fades out
local HINT_FADE = 0.25
local HELD_ALPHA = 0.55      -- a held hint is paler than a proc
local MAX_HELD = 4           -- held icons shown at once; further ones wait
local MAX_HOLDS = 16
local SPEC_ID = "procs"

local function wipe(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

local function dims(cfg)
    return cfg.max * cfg.size + (cfg.max - 1) * cfg.spacing, cfg.size
end

local function spec(cfg)
    local w, h = dims(cfg)
    return { title = ns.L("Hinweisreihe", "Alert row"), group = "cooldowns", size = { w, h },
        default = { point = "BOTTOM", anchor = "hud", x = 0, y = 290 }, resizable = false, protected = false }
end

local function ensure(cfg)
    if P.holder then
        return
    end
    P.w, P.h = dims(cfg)
    P.holder = ns.Layout.Register(SPEC_ID, spec(cfg))
    local content = CreateFrame("Frame", nil, P.holder)
    content:SetAllPoints(P.holder)
    P.content = content
    -- held hints are only asked for out of combat: the row stays visible while it has some
    ns.Visibility.Attach("cooldowns.procs", {
        frame = content, preview = function() return P.preview end,
        keep = function() return #P.holds > 0 end,
        read = function()
            local own = CD.Procs()
            return own and own.visibility or "always"
        end,
    })
end

-- Icons ------------------------------------------------------------------------------------------------------------------

local function ensureGlow(icon)
    if not Perf.k.glow or icon.zuiGlowK then
        return
    end
    local host = CreateFrame("Frame", nil, icon)
    host:SetAllPoints(icon)
    local glow = D.glow(host)
    glow:SetColor(D.color("accent"))
    icon.zuiHost, icon.zuiGlow, icon.zuiGlowK = host, glow, true
end

-- The shared effects (ns.FX) when they exist; they know the performance profile and the animation level.
local function effects()
    local F = ns.FX
    if type(F) == "table" and type(F.Play) == "function" then
        return F
    end
    return nil
end

-- The lasting glow of a proc: the shared effect ("glow") while the service applies to the proc, the glow object of this
-- file otherwise (glow knob and pulse option, as before the notification system). The flag zuiProcGlow is ours; the field
-- zuiFX belongs to the effects service and is never touched here.
local function glowMode(id)
    if effects() and CD.NotifyOn("proc", id > 0 and id or nil) then
        return "fx"
    end
    return "old"
end

local function paintGlow(icon, cfg, mode)
    if mode == "fx" then
        local F = effects()
        if F then
            icon.zuiProcGlow = true
            CD.Safe(CD.KEY_FX, F.Play, icon, "glow")
            return
        end
    end
    ensureGlow(icon)
    local glow, host = icon.zuiGlow, icon.zuiHost
    if not glow then
        return
    end
    if Perf.k.glow then
        glow:Show()
        Anim.pulse(host, Perf.k.animLevel >= 2) -- pulses at the animation level "Standard" or "Prominent"
    else
        glow:Hide()
        Anim.pulse(host, false)
    end
end

local function stopGlow(icon)
    if icon.zuiProcGlow then
        icon.zuiProcGlow = nil
        local F = ns.FX
        if type(F) == "table" and type(F.Stop) == "function" then
            CD.Safe(CD.KEY_FX, F.Stop, icon, "glow")
        end
    end
    if icon.zuiGlow then
        icon.zuiGlow:Hide()
    end
    if icon.zuiHost then
        Anim.pulse(icon.zuiHost, false)
    end
end

-- Only icons of an active proc (and the editor samples) glow; a hint is a short pop, not a state.
local function lit(id)
    if id < 0 then
        return true
    end
    for i = 1, #P.ids do
        if P.ids[i] == id then
            return not CD.NotifyDenies("proc", id)
        end
    end
    return false
end

local function syncGlow(icon, cfg, on, id)
    local mode = on and glowMode(id) or nil
    if icon.zuiGlowMode ~= mode then
        if icon.zuiGlowMode then
            stopGlow(icon)
        end
        if mode then
            paintGlow(icon, cfg, mode)
        end
        icon.zuiGlowMode = mode
    end
end

local function acquire(id, cfg)
    local icon
    for i = 1, #P.pool do
        if P.pool[i].zuiId == nil then
            icon = P.pool[i]
            break
        end
    end
    if not icon then
        icon = D.icon(P.content, cfg.size)
        icon.cd:Hide()
        icon.count:SetText("")
        P.pool[#P.pool + 1] = icon
    end
    icon.zuiId = id
    P.byId[id] = icon
    icon:SetSize2(cfg.size)
    icon.tex:SetTexture(id > 0 and CD.Texture(id) or CD.UNKNOWN_ICON)
    icon:SetAlpha(0)
    icon.zuiTarget = nil
    icon:Show()
    return icon
end

local function release(icon)
    P.byId[icon.zuiId] = nil
    icon.zuiId = nil
    icon.zuiTarget = nil
    icon:Hide()
    stopGlow(icon)
    icon.zuiGlowMode = nil
    if icon.zuiName then
        icon.zuiName:Hide()
    end
    -- whatever the service still plays on this icon (pop, ring, glow) must not hang on a reused icon
    local F = ns.FX
    if type(F) == "table" and type(F.Stop) == "function" then
        CD.Safe(CD.KEY_FX, F.Stop, icon)
    end
end

local function hintIndex(id)
    for i = 1, #P.hints do
        if P.hints[i].id == id then
            return i
        end
    end
end

function P.hintFading(id)
    local at = hintIndex(id)
    return at ~= nil and P.hints[at].fading == true
end

-- With notify.kinds.reset.text a reset hint carries the name of the spell under its icon (one label per icon,
-- made on first use and reused).
local function resetTextOn()
    local profile = ns.DB.profile
    local notify = profile and profile.notify
    local kinds = type(notify) == "table" and notify.kinds
    local reset = type(kinds) == "table" and kinds.reset
    return type(reset) == "table" and reset.text == true
end

local function showName(icon, id, isLit)
    local at = hintIndex(id)
    local want = at ~= nil and not isLit and P.hints[at].kind == "reset" and not P.hints[at].fading and resetTextOn()
    if want then
        local label = icon.zuiName
        if not label then
            label = D.text(icon, "body", "tiny", "theme")
            label:SetPoint("TOP", icon, "BOTTOM", 0, -2)
            icon.zuiName = label
        end
        if icon.zuiNameId ~= id then
            icon.zuiNameId = id
            label:SetText(CD.Name(id))
        end
        label:Show()
    elseif icon.zuiName and icon.zuiName:IsShown() then
        icon.zuiName:Hide()
    end
end

local function holdIndex(id, kind)
    for i = 1, #P.holds do
        local hold = P.holds[i]
        if (id == nil or hold.id == id) and (kind == nil or hold.kind == kind) then
            return i
        end
    end
end

local function inWant(want, n, id)
    for j = 1, n do
        if want[j] == id then
            return true
        end
    end
    return false
end

-- Display ------------------------------------------------------------------------------------------------------------------

-- Brings the icons in line with the proc list (and the samples while the editor is open): newest first, centred.
function CD.ProcsReconcile()
    local cfg = CD.Procs()
    if not cfg or not P.on then
        return
    end
    ensure(cfg)
    local want, n = P.want, 0
    local ids = P.ids
    for i = 1, #ids do
        if n >= cfg.max then
            break
        end
        -- a proc switched off for its spell is not shown at all
        if not CD.NotifyDenies("proc", ids[i]) then
            n = n + 1
            want[n] = ids[i]
        end
    end
    -- hints fill what the procs leave free, the newest first
    local hints = P.hints
    for i = 1, #hints do
        if n >= cfg.max then
            break
        end
        local id = hints[i].id
        if not inWant(want, n, id) then
            n = n + 1
            want[n] = id
        end
    end
    -- held hints come last, at most MAX_HELD of them; the others wait
    local holds, held = P.holds, 0
    for i = 1, #holds do
        if n >= cfg.max or held >= MAX_HELD then
            break
        end
        local id = holds[i].id
        if not inWant(want, n, id) then
            n = n + 1
            want[n] = id
            held = held + 1
        end
    end
    if P.preview then
        local sample = 0
        while n < min(SAMPLES, cfg.max) do
            sample = sample + 1
            n = n + 1
            want[n] = -sample
        end
    end
    for i = n + 1, #want do
        want[i] = nil
    end
    for id, icon in pairs(P.byId) do
        local keep = false
        for i = 1, n do
            if want[i] == id then
                keep = true
                break
            end
        end
        if not keep then
            release(icon)
        end
    end
    local step = cfg.size + cfg.spacing
    -- while the tracked boosts hold the middle (CD.Tracked, the client's own container), the icons grow to the left of it
    local tracked = CD.Tracked
    local left = type(tracked) == "table" and tracked.Place(cfg) == true
    for i = 1, n do
        local id = want[i]
        local icon = P.byId[id] or acquire(id, cfg)
        local isLit = lit(id)
        syncGlow(icon, cfg, isLit, id)
        -- full for a proc and a hint (a fading hint goes to nothing), pale for a spell that is only held
        local target = HELD_ALPHA
        if isLit or (hintIndex(id) and not P.hintFading(id)) then
            target = 1
        elseif P.hintFading(id) then
            target = 0
        end
        if icon.zuiTarget ~= target then
            icon.zuiTarget = target
            Anim.fade(icon, target, target == 0 and HINT_FADE or APPEAR_SECONDS)
        end
        icon:ClearAllPoints()
        icon:SetPoint("CENTER", P.content, "CENTER", left and -i * step or (i - (n + 1) / 2) * step, 0)
        showName(icon, id, isLit)
        -- a held icon plays the recipe of its kind once, the first time it shows
        if target == HELD_ALPHA then
            local hold = P.holds[holdIndex(id)]
            if hold and not hold.played then
                hold.played = true
                local F = ns.FX
                if type(F) == "table" and type(F.PlayRecipe) == "function" then
                    CD.Safe(CD.KEY_FX, F.PlayRecipe, icon, hold.kind)
                end
            end
        end
    end
    CD.ProcsAlpha()
    -- the click surface of the reminders (Auras/WarnClick.lua) follows the icons
    ns.E.Fire("ZUI_HINT_ICONS_CHANGED")
end

-- The visible icon of the alert row that shows a spell; nil when there is none. Read only: the caller must not anchor
-- a protected frame to it.
function CD.HintIcon(spellID)
    local icon = P.on and P.byId[spellID] or nil
    if icon and icon.zuiId == spellID and icon:IsVisible() then
        return icon
    end
    return nil
end

function CD.ProcsAlpha()
    if P.content then
        ns.Visibility.Refresh("cooldowns.procs")
    end
end

-- Size, spacing or the glow options changed: restyle every icon in use and report the new holder size.
function CD.ProcsStyle()
    local cfg = CD.Procs()
    if not cfg or not P.on then
        return
    end
    ensure(cfg)
    local w, h = dims(cfg)
    if w ~= P.w or h ~= P.h then
        P.w, P.h = w, h
        P.holder = ns.Layout.Register(SPEC_ID, spec(cfg))
    end
    for i = 1, #P.pool do
        local icon = P.pool[i]
        icon:SetSize2(cfg.size)
        if icon.zuiId and icon.zuiGlowMode then
            paintGlow(icon, cfg, icon.zuiGlowMode)
        end
    end
    CD.ProcsReconcile()
end

-- Events -------------------------------------------------------------------------------------------------------------------

local function indexOf(id)
    for i = 1, #P.ids do
        if P.ids[i] == id then
            return i
        end
    end
end

-- Whether the glow events have arrived on this client in this session (they never did in the probe, P-27). Settings and
-- texts that only make sense with the events ask this; the message ZUI_PROC_EVENTS goes out once, at the first event.
local eventsSeen = false

function CD.ProcEventsSeen()
    return eventsSeen
end

function CD.NoteProcEvent()
    if not eventsSeen then
        eventsSeen = true
        ns.E.Fire("ZUI_PROC_EVENTS")
    end
end

-- Spell ids come with the events; a secret or odd payload is ignored.
function CD.ProcShow(_, spellId)
    CD.NoteProcEvent()
    if not P.on or C.secret(spellId) or not CD.ValidId(spellId) then
        return
    end
    CD.Safe(CD.KEY_WATCH, CD.Watch.RecordProc, spellId)
    local at = indexOf(spellId)
    if at then
        table.remove(P.ids, at)
    end
    table.insert(P.ids, 1, spellId)
    for i = #P.ids, MAX_IDS + 1, -1 do
        P.ids[i] = nil
    end
    CD.ProcsReconcile()
    -- a proc that was not there before: the notification (the icon is there unless the cap left it out)
    local icon = at == nil and P.byId[spellId] or nil
    if icon and not CD.NotifyDenies("proc", spellId) then
        CD.NotifyFire("proc", icon, spellId, false)
    end
end

function CD.ProcHide(_, spellId)
    CD.NoteProcEvent()
    if not P.on or C.secret(spellId) or not CD.ValidId(spellId) then
        return
    end
    local at = indexOf(spellId)
    if at then
        table.remove(P.ids, at)
        CD.ProcsReconcile()
    end
end

-- The spell behind an action slot, as on Blizzard's buttons: spells and macros that cast a spell.
local function slotSpell(slot)
    if type(GetActionInfo) == "function" then
        local kind, id, sub = GetActionInfo(slot)
        if (kind == "spell" or (kind == "macro" and sub == "spell")) and type(id) == "number" and not C.secret(id) then
            return id
        end
        return nil
    end
    local id = C_ActionBar.GetSpell(slot)
    if type(id) == "number" and not C.secret(id) then
        return id
    end
end

local function overlayed(id)
    return C_SpellActivationOverlay.IsSpellOverlayed(id)
end

local function consider(id, found)
    local seen = P.seen
    if seen[id] or not CD.ValidId(id) then
        return
    end
    seen[id] = true
    if C.guard(CD.KEY_OVERLAY, overlayed, id) == true then
        found[#found + 1] = id
    end
end

-- Asks the client which of the known candidate spells are overlayed right now and rebuilds the list from that.
function CD.ProcsRebuild()
    if not P.on then
        return
    end
    wipe(P.seen)
    local found = {}
    for i = 1, #P.ids do
        consider(P.ids[i], found)
    end
    local class = CD.Class()
    for n = 1, CD.GROUPS do
        local list = CD.List(n, class)
        for i = 1, list and #list or 0 do
            consider(list[i], found)
        end
    end
    for slot = 1, MAX_SLOTS do
        local id = C.guard("cooldowns.slot", slotSpell, slot)
        if id then
            consider(id, found)
        end
    end
    wipe(P.ids)
    for i = #found, 1, -1 do
        if #P.ids < MAX_IDS then
            P.ids[#P.ids + 1] = found[i]
        end
    end
    CD.ProcsReconcile()
end

-- Hints ---------------------------------------------------------------------------------------------------------------------

-- Phase one at HINT_SECONDS: the icon fades out (a proc for the same spell keeps it); phase two removes the hint.
local function expireHints()
    if not P.on then
        return
    end
    local hints, now = P.hints, GetTime()
    local changed = false
    for i = #hints, 1, -1 do
        local hint = hints[i]
        if hint.gone <= now + 0.001 then
            table.remove(hints, i)
            changed = true
        elseif hint.due <= now + 0.001 and not hint.fading then
            local icon = P.byId[hint.id]
            if indexOf(hint.id) then
                table.remove(hints, i)
                changed = true
            elseif icon then
                hint.fading = true
                changed = true
            end
        end
    end
    if changed then
        CD.ProcsReconcile()
    end
end

-- Puts the icon of a spell into the row for a short while (kind: "reset", "charge", ...). One icon per spell; the
-- row keeps its icon cap, the oldest hint gives way, and procs keep their places. Returns the icon, or nil when the
-- row is off or has no room.
function CD.Hint(spellID, kind)
    local cfg = CD.Procs()
    if not P.on or not cfg or C.secret(spellID) or not CD.ValidId(spellID) then
        return nil
    end
    local hints, now = P.hints, GetTime()
    local at = hintIndex(spellID)
    if at then
        table.remove(hints, at)
    end
    table.insert(hints, 1, { id = spellID, kind = kind, due = now + HINT_SECONDS, gone = now + HINT_SECONDS + HINT_FADE })
    for i = #hints, cfg.max + 1, -1 do
        hints[i] = nil
    end
    C_Timer.After(HINT_SECONDS, expireHints)
    C_Timer.After(HINT_SECONDS + HINT_FADE, expireHints)
    CD.ProcsReconcile()
    local icon = P.byId[spellID]
    if not icon then
        -- no room: the caller reports elsewhere, so the hint must not turn up later
        table.remove(hints, hintIndex(spellID))
    end
    return icon
end

-- Shows the icon of a spell in the row until CD.HintRelease (paler than a proc, no glow, after procs and hints). The
-- request is remembered while the row is switched off or hidden and shows when it is visible again. Returns true when it
-- is registered; nil when the module is off or the input is odd.
function CD.HintHold(spellID, kind)
    local m = ns.Cooldowns
    if not (type(m) == "table" and type(m.State) == "function" and m.State().active) then
        return nil
    end
    if C.secret(spellID) or not CD.ValidId(spellID) or type(kind) ~= "string" then
        return nil
    end
    if holdIndex(spellID, kind) then
        return true
    end
    if #P.holds >= MAX_HOLDS then
        return nil
    end
    P.holds[#P.holds + 1] = { id = spellID, kind = kind }
    if P.on then
        CD.ProcsReconcile()
    end
    return true
end

-- Ends the hold of a spell and kind; spellID nil ends every hold of that kind.
function CD.HintRelease(spellID, kind)
    if C.secret(spellID) or (spellID ~= nil and type(spellID) ~= "number") then
        return
    end
    local changed = false
    while true do
        local at = holdIndex(spellID, kind)
        if not at then
            break
        end
        table.remove(P.holds, at)
        changed = true
    end
    if changed and P.on then
        CD.ProcsReconcile()
    end
end

function CD.ProcsStart()
    P.on = true
    CD.ProcsStyle()
    if P.content then
        P.content:Show()
    end
    if CD.Tracked then
        CD.Tracked.Start()
    end
end

function CD.ProcsStop()
    P.on = false
    if CD.Tracked then
        CD.Tracked.Stop()
    end
    wipe(P.ids)
    wipe(P.hints)
    if P.content then
        P.content:Hide()
    end
    for i = 1, #P.pool do
        local icon = P.pool[i]
        if icon.zuiId then
            release(icon)
        end
    end
    ns.E.Fire("ZUI_HINT_ICONS_CHANGED")
end

function CD.SetProcPreview(on)
    if P.preview ~= on then
        P.preview = on
        CD.ProcsReconcile()
    end
end

-- The module is switched off: the requests of the holders go with it.
function CD.HintsClear()
    wipe(P.holds)
    wipe(P.hints)
end
