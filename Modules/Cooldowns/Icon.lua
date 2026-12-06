local ADDON, ns = ...

local C, D, Perf, Anim, CD = ns.C, ns.D, ns.Perf, ns.Anim, ns.CD

local type, pcall = type, pcall
local secret, guard = C.secret, C.guard

-- One cooldown icon: spell texture, cooldown swipe, charge count, dimmed look and the ready feedback.
--
-- What is read and how (SpellSharedDocumentation.lua, SpellCooldownInfo and SpellChargeInfo):
--   C_Spell.GetSpellCooldown(id)       -> { isActive, isOnGCD, isEnabled } are NeverSecret; startTime and duration are not
--   C_Spell.GetSpellCooldownDuration(id, ignoreGCD) -> duration object, only ever handed to the Cooldown widget
--   C_Spell.GetSpellCharges(id)        -> { maxCharges, isActive } NeverSecret, currentCharges secret in combat
--   C_Spell.GetSpellChargeDuration(id) -> duration object for the recharge
-- The code never compares or calculates with startTime, duration or currentCharges: the count goes to
-- SetFormattedText, the swipe to SetCooldownFromDurationObject. isOnGCD is only reliable while answering
-- SPELL_UPDATE_COOLDOWN (documented), and the module only looks at it there and from the cooldown-done script.

local SWIPE_NONE, SWIPE_COOLDOWN, SWIPE_CHARGE = 0, 1, 2
local FLASH_SECONDS = 0.45
local GLOW_SECONDS = 0.7
local DIM = 0.55

local function getInfo(id)
    return C_Spell.GetSpellCooldown(id)
end

local function getCharges(id)
    return C_Spell.GetSpellCharges(id)
end

-- ignoreGCD true: the global cooldown never makes it into the swipe
local function setCooldownSwipe(cd, id)
    cd:SetCooldownFromDurationObject(C_Spell.GetSpellCooldownDuration(id, true), true)
end

local function setChargeSwipe(cd, id)
    cd:SetCooldownFromDurationObject(C_Spell.GetSpellChargeDuration(id), true)
end

-- A plain, readable boolean (the flags are documented NeverSecret; the check is still made at runtime).
local function plainBool(v)
    if v == nil or secret(v) then
        return nil
    end
    if type(v) == "boolean" then
        return v
    end
    return nil
end

-- Creation -------------------------------------------------------------------------------------------------------------------

local function onCooldownDone()
    if CD.OnCooldownDone then
        CD.OnCooldownDone()
    end
end

local function endGlow(icon)
    local glow = icon.zuiGlow
    if glow and GetTime() >= (icon.zuiGlowUntil or 0) - 0.01 then
        glow:Hide()
    end
end

-- parent: the content frame of the group. The icon starts hidden.
-- The icon frame of the visual design family (Design/VisualDesigns.lua): a thin frame in the material of the family over the
-- icon edge, a child frame without a click area; swipe, number and duration stay as they are. No view (legacy, raid): nothing.
local function familyFrame(aux)
    local icon, VD = aux.icon, ns.VisualDesigns
    local view = VD and VD.ViewFor({})
    local deco = icon.zuiDeco
    if not view then
        if deco then
            deco:Hide()
        end
        return
    end
    deco = D.FamilyDeco(icon)
    deco:Begin()
    deco:Frame(VD.Style(view, "iconFrame", "normal"), {})
end

function CD.NewIcon(parent, size)
    local icon = D.icon(parent, size)
    icon.count:SetText("")
    -- the ready flash: a white veil that rises and falls once (Anim.flash needs a base alpha below 1)
    local flash = icon:CreateTexture(nil, "OVERLAY")
    flash:SetAllPoints(icon.tex)
    flash:SetColorTexture(1, 1, 1, 0.6)
    flash:SetAlpha(0)
    icon.zuiFlash = flash
    icon.zuiEnd = function()
        endGlow(icon)
    end
    -- OnCooldownDone is how Blizzard's cooldown viewer notices an expired swipe (CooldownViewer.lua); a client
    -- without that script simply relies on SPELL_UPDATE_COOLDOWN.
    pcall(icon.cd.SetScript, icon.cd, "OnCooldownDone", onCooldownDone)
    local aux = { icon = icon }
    D.register(aux, familyFrame)
    familyFrame(aux)
    icon:Hide()
    return icon
end

-- The shown spell: nil shows a sample (question mark, no state).
function CD.BindIcon(icon, id)
    if icon.zuiSpell ~= id then
        -- effects of the shared service must not hang on an icon that now shows another spell
        local F = ns.FX
        if type(F) == "table" and type(F.Stop) == "function" then
            CD.Safe(CD.KEY_FX, F.Stop, icon)
        end
    end
    icon.zuiSpell = id
    icon.zuiState = nil
    icon.zuiOn, icon.zuiSwipe, icon.zuiCode, icon.zuiCharge = nil, SWIPE_NONE, nil, false
    icon.tex:SetTexture(id and CD.Texture(id) or CD.UNKNOWN_ICON)
    icon.cd:Clear()
    icon.count:SetText("")
end

-- Look ------------------------------------------------------------------------------------------------------------------------

-- Dimmed and desaturated while on cooldown (when the option is on). An icon that is ready takes the tint of its state
-- (range, resource, usable: icon.zuiState, filled in by the state pass in Group.lua) with the colours of the action bars;
-- otherwise full colour.
local function paint(icon, dim)
    local st = icon.zuiState
    local code = dim and 1 or 0
    if not dim and st and icon.zuiOn == false and (st.zuiRangeOut or st.zuiNoPower or st.zuiUnusable) then
        local AB = ns.AB
        if type(AB) == "table" and type(AB.PaintIcon) == "function" then
            code = 2
            CD.Safe(CD.KEY_STATES, AB.PaintIcon, st)
        end
    end
    if code == 2 then
        icon.zuiCode = 2
        return
    end
    if icon.zuiCode == code then
        return
    end
    icon.zuiCode = code
    if st then
        st.zuiTint = nil
    end
    local tex = icon.tex
    if code == 1 then
        tex:SetDesaturated(true)
        tex:SetVertexColor(DIM, DIM, DIM)
    else
        tex:SetDesaturated(false)
        tex:SetVertexColor(1, 1, 1)
    end
end

-- Paints the icon again from what it knows (a state changed).
function CD.PaintIcon(icon, cfg)
    paint(icon, icon.zuiOn == true and cfg.desaturate == true)
end

-- Applies the option set of the group (swipe, countdown numbers, size); the next pass repaints the state.
function CD.StyleIcon(icon, cfg, size)
    icon:SetSize2(size)
    local cd = icon.cd
    if cd.SetDrawSwipe then
        cd:SetDrawSwipe(cfg.showSwipe == true)
    end
    if cd.SetHideCountdownNumbers then
        cd:SetHideCountdownNumbers(cfg.showCountdown ~= true)
    end
    icon.zuiCode = nil
end

local function showGlow(icon)
    if not Perf.k.glow then
        return
    end
    local glow = icon.zuiGlow
    if not glow or icon.zuiGlowK ~= true then
        glow = D.glow(icon)
        glow:SetColor(D.color("accent"))
        icon.zuiGlow, icon.zuiGlowK = glow, true
    end
    glow:Show()
    icon.zuiGlowUntil = GetTime() + GLOW_SECONDS
    C_Timer.After(GLOW_SECONDS, icon.zuiEnd)
end

-- Cooldown went from active to ready: with the notification service the effect is its "ready" notification (quiet while
-- a reset was just reported for the spell); without it one flash and, with the glow knob, a short accent glow. The
-- per-group switch stays in charge either way. Two reports in the same frame (end of the cooldown and end of the
-- recharge) count once.
local function ready(icon, cfg)
    if cfg.flashOnReady ~= true then
        return
    end
    local now = GetTime()
    if icon.zuiReadyAt == now then
        return
    end
    icon.zuiReadyAt = now
    local id = icon.zuiSpell
    -- the service plays it, or declines (off, quiet time, flood protection): then the group's own flash stays
    if CD.NotifyFire("ready", icon, id, CD.ResetRecent ~= nil and CD.ResetRecent(id) or false) then
        return
    end
    Anim.flash(icon.zuiFlash, FLASH_SECONDS)
    showGlow(icon)
end

-- The first icon of the spell that a group shows right now, or nil.
function CD.ShownIcon(id)
    for n = 1, CD.GROUPS do
        local g = CD.groups[n]
        if g and g.on then
            for i = 1, g.count do
                local icon = g.icons[i]
                if icon.zuiSpell == id and icon.zuiVis ~= false and icon:IsShown() then
                    return icon
                end
            end
        end
    end
    return nil
end

-- A recharge ended (all charges back): ready feedback on every icon of the spell that a group shows.
function CD.ReadyForSpell(id)
    for n = 1, CD.GROUPS do
        local g = CD.groups[n]
        local cfg = g and g.on and CD.Cfg(n)
        if cfg then
            for i = 1, g.count do
                local icon = g.icons[i]
                if icon.zuiSpell == id and icon.zuiVis ~= false and icon:IsShown() then
                    ready(icon, cfg)
                end
            end
        end
    end
end

-- Update --------------------------------------------------------------------------------------------------------------------

-- Reads the spell once and updates swipe, count and look. Returns the plain "on cooldown" state: true, false, or
-- nil when the flag is not available as a plain value (the icon then stays in full colour and shows the swipe only).
function CD.UpdateIcon(icon, cfg)
    local id = icon.zuiSpell
    local active
    local info = guard(CD.KEY_INFO, getInfo, id)
    if type(info) == "table" then
        local isActive = plainBool(info.isActive)
        if isActive ~= nil then
            active = isActive
            -- the global cooldown is no cooldown
            if isActive and plainBool(info.isOnGCD) == true then
                active = false
            end
        end
    end

    -- charges: maxCharges and isActive are never secret, currentCharges only goes to the text sink
    local charges = guard(CD.KEY_CHARGES, getCharges, id)
    local chargeSpell, recharging = false, false
    if type(charges) == "table" then
        local maxCharges = charges.maxCharges
        if type(maxCharges) == "number" and not secret(maxCharges) and maxCharges > 1 then
            chargeSpell = true
            recharging = plainBool(charges.isActive) == true
            icon.count:SetFormattedText("%d", charges.currentCharges)
        end
    end
    if not chargeSpell and icon.zuiCharge then
        icon.count:SetText("")
    end
    icon.zuiCharge = chargeSpell

    -- swipe: the recharge of a charge spell, otherwise the cooldown; nothing while the plain flag says "ready"
    local want = SWIPE_NONE
    if chargeSpell and recharging then
        want = SWIPE_CHARGE
    elseif active ~= false then
        want = SWIPE_COOLDOWN
    end
    local cd = icon.cd
    if want == SWIPE_NONE then
        if icon.zuiSwipe ~= SWIPE_NONE then
            icon.zuiSwipe = SWIPE_NONE
            cd:Clear()
        end
    else
        local key = want == SWIPE_CHARGE and CD.KEY_CHARGE_DURATION or CD.KEY_DURATION
        if C.broken[key] then
            if icon.zuiSwipe ~= SWIPE_NONE then
                icon.zuiSwipe = SWIPE_NONE
                cd:Clear()
            end
        else
            guard(key, want == SWIPE_CHARGE and setChargeSwipe or setCooldownSwipe, cd, id)
            icon.zuiSwipe = want
        end
    end

    -- look and ready feedback from the plain flag
    local was = icon.zuiOn
    icon.zuiOn = active
    paint(icon, active == true and cfg.desaturate == true)
    if was == true and active == false then
        ready(icon, cfg)
        if CD.StatesDirty then
            CD.StatesDirty()    -- a ready icon takes its tint
        end
    end
    return active
end

-- Whether the icon shows in mode `mode` for the plain state.
function CD.ShowsIn(mode, active)
    if active == nil or mode == "all" then
        return true
    end
    if mode == "cooling" then
        return active == true
    end
    return active == false
end

-- A sample icon for the editor: full colour, no swipe.
function CD.SampleIcon(icon)
    paint(icon, false)
    icon.count:SetText("")
end
