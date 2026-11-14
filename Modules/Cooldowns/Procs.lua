local ADDON, ns = ...

local C, D, Perf, Anim, CD = ns.C, ns.D, ns.Perf, ns.Anim, ns.CD

local pairs, type, min = pairs, type, math.min

-- The central proc display: when the client announces a proc (SPELL_ACTIVATION_OVERLAY_GLOW_SHOW / _HIDE, payload
-- spellID, documented as a plain number) the icon of the spell appears next to the class bar. Alpha animation only.
-- Blizzard's own activation overlay is left alone.
--
-- Rebuilding: on enable and on PLAYER_ENTERING_WORLD the display asks C_SpellActivationOverlay.IsSpellOverlayed for
-- the procs it already shows, the spells of the stored cooldown group lists and the spells on action slots 1 to
-- MAX_SLOTS (the ten standard bars). That is a few hundred plain calls, once per zone change.

local P = { ids = {}, byId = {}, pool = {}, want = {}, seen = {}, on = false, preview = false }
CD.ProcState = P

local MAX_IDS = 16        -- procs remembered at once; the display shows the newest procs.max of them
local MAX_SLOTS = 120
local SAMPLES = 3
local APPEAR_SECONDS = 0.2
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
    return { title = ns.L("Procs", "Procs"), group = "cooldowns", size = { w, h },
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

-- Glow with the glow knob, pulsing when the option says so; the host carries the alpha loop.
local function paintGlow(icon, cfg)
    ensureGlow(icon)
    local glow, host = icon.zuiGlow, icon.zuiHost
    if not glow then
        return
    end
    if Perf.k.glow then
        glow:Show()
        Anim.pulse(host, cfg.pulse == true)
    else
        glow:Hide()
        Anim.pulse(host, false)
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
    paintGlow(icon, cfg)
    icon:SetAlpha(0)
    icon:Show()
    Anim.fade(icon, 1, APPEAR_SECONDS)
    return icon
end

local function release(icon)
    P.byId[icon.zuiId] = nil
    icon.zuiId = nil
    icon:Hide()
    if icon.zuiHost then
        Anim.pulse(icon.zuiHost, false)
    end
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
        n = n + 1
        want[n] = ids[i]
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
    for i = 1, n do
        local id = want[i]
        local icon = P.byId[id] or acquire(id, cfg)
        icon:ClearAllPoints()
        icon:SetPoint("CENTER", P.content, "CENTER", (i - (n + 1) / 2) * step, 0)
    end
    CD.ProcsAlpha()
end

function CD.ProcsAlpha()
    local cfg = CD.Procs()
    if not cfg or not P.content then
        return
    end
    local alpha = 1
    if cfg.hideOutOfCombat == true and not P.preview and not C.inCombat() then
        alpha = 0
    end
    if P.alpha ~= alpha then
        P.alpha = alpha
        P.content:SetAlpha(alpha)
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
        if icon.zuiId then
            paintGlow(icon, cfg)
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

-- Spell ids come with the events; a secret or odd payload is ignored.
function CD.ProcShow(_, spellId)
    if not P.on or C.secret(spellId) or not CD.ValidId(spellId) then
        return
    end
    local at = indexOf(spellId)
    if at then
        table.remove(P.ids, at)
    end
    table.insert(P.ids, 1, spellId)
    for i = #P.ids, MAX_IDS + 1, -1 do
        P.ids[i] = nil
    end
    CD.ProcsReconcile()
end

function CD.ProcHide(_, spellId)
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

function CD.ProcsStart()
    P.on = true
    CD.ProcsStyle()
    if P.content then
        P.content:Show()
    end
end

function CD.ProcsStop()
    P.on = false
    wipe(P.ids)
    if P.content then
        P.content:Hide()
    end
    for i = 1, #P.pool do
        local icon = P.pool[i]
        if icon.zuiId then
            release(icon)
        end
    end
end

function CD.SetProcPreview(on)
    if P.preview ~= on then
        P.preview = on
        CD.ProcsReconcile()
    end
end
