local ADDON, ns = ...

local C, E, AB = ns.C, ns.E, ns.AB

local secret = C.secret
local max, min = math.max, math.min

-- The stance bar: one secure button per shapeshift form, aura or stance. Sources (Blizzard_ActionBar/Shared/
-- StanceBar.lua, StanceBarMixin:UpdateState):
--   GetNumShapeshiftForms()    the number of forms
--   GetShapeshiftFormInfo(i)   texture, isActive, isCastable, spellID
--   GetShapeshiftFormCooldown(i)   start, duration, enable
-- Blizzard's button calls CastShapeshiftForm(id); there is no secure action type for it. The button here casts the
-- form's spell through the secure type "spell" (SecureTemplates.lua:396, CastSpellByID), whose attribute follows the
-- form list out of combat. None of the shapeshift functions is in the generated API documentation: every value is
-- checked before it is used, and the update of a button runs behind a circuit breaker.

local spec = AB.SPECIAL.stancebar
local KEY_BUTTON = "actionbars.stancebar.button"
local KEY_STATE = "actionbars.stancebar.state"
local KEY_COOLDOWN = "actionbars.stancebar.cooldown"
local KEY_COUNT = "actionbars.stancebar.count"
local KEY_FORMS = "actionbars.stancebar.forms"
spec.tipKey = "actionbars.stancebar.tooltip"

local flag, setCurrent, setUnusable = AB.Flag, AB.SetCurrent, AB.SetUnusable
local clearCooldown = AB.ClearSpecialCooldown

local function numForms()
    if type(GetNumShapeshiftForms) ~= "function" then
        return 0
    end
    local n = C.guard(KEY_FORMS, GetNumShapeshiftForms)
    if type(n) ~= "number" or secret(n) or n < 0 then
        return 0
    end
    return n
end

function spec.available()
    return numForms() > 0
end

function spec.countNow()
    return numForms()
end

-- Secure button ------------------------------------------------------------------------------------------------------------------

-- The spell attribute is set from the form list (AB.StanceAttrs), out of combat.
function spec.secure(button)
    button:SetAttribute("type", "spell")
    button:RegisterForClicks("AnyUp", "LeftButtonDown")
end

function spec.secureOk(button)
    return button:GetAttribute("type") == "spell"
end

local function spellOf(index)
    if type(GetShapeshiftFormInfo) ~= "function" then
        return nil
    end
    local _, _, _, spellID = GetShapeshiftFormInfo(index)
    if type(spellID) == "number" and not secret(spellID) then
        return spellID
    end
end

local function setSpell(b, spellID)
    if b.zuiSpellAttr ~= spellID then
        b.zuiSpellAttr = spellID
        b:SetAttribute("spell", spellID)
    end
end

-- Out of combat only (AB.Defer, or the bar's own layout).
function AB.StanceAttrs()
    local bar = AB.SpecialBar("stancebar")
    if not bar then
        return
    end
    for i = 1, #bar.buttons do
        setSpell(bar.buttons[i], i <= bar.count and spellOf(i) or nil)
    end
end

function spec.afterLayout()
    AB.StanceAttrs()
end

-- Display ------------------------------------------------------------------------------------------------------------------------

-- The spell's cooldown as a duration object (isActive is never secret), the way the main bars do it.
local function viaSpell(b, spellID)
    local info = C_Spell.GetSpellCooldown(spellID)
    if info and info.isActive then
        b.zuiCdOn = true
        b.zuiCd:SetCooldownFromDurationObject(C_Spell.GetSpellCooldownDuration(spellID, AB.ignoreGcd), true)
    elseif b.zuiCdOn then
        b.zuiCdOn = false
        b.zuiCd:Clear()
    end
    return true
end

local function stanceCooldown(b)
    local spellID = b.zuiSpellID
    if spellID and type(C_Spell) == "table" and type(C_Spell.GetSpellCooldownDuration) == "function"
        and type(C_Spell.GetSpellCooldown) == "function" and not C.broken[KEY_COOLDOWN] then
        C.guard(KEY_COOLDOWN, viaSpell, b, spellID)
    else
        AB.PlainCooldown(b, GetShapeshiftFormCooldown(b.zuiIndex))
    end
end

local function stale()
    E.AfterCombat("zui_ab_stance_attrs", AB.StanceAttrs)
end

local function refreshButton(b)
    local texture, isActive, isCastable, spellID = GetShapeshiftFormInfo(b.zuiIndex)
    if texture then
        b.zuiTex:SetTexture(texture)
        b.zuiTex:Show()
        b.zuiHas = true
        AB.SpecialEmpty(b)
        setCurrent(b, flag(isActive), false)
        setUnusable(b, not flag(isCastable))
        if type(spellID) == "number" and not secret(spellID) then
            b.zuiSpellID = spellID
            if b.zuiSpellAttr ~= spellID then
                stale() -- the secure attribute follows after combat
            end
        else
            b.zuiSpellID = nil
        end
        stanceCooldown(b)
    else
        b.zuiTex:Hide()
        b.zuiHas = false
        AB.SpecialEmpty(b)
        setCurrent(b, false, false)
        setUnusable(b, false)
        b.zuiSpellID = nil
        clearCooldown(b)
    end
    return true
end

function spec.refresh(bar)
    if not bar.active then
        return
    end
    local buttons = bar.buttons
    for i = 1, bar.count do
        local b = buttons[i]
        if b.zuiActive then
            b.zuiKeyText = AB.KeyText(b)
            C.guard(KEY_BUTTON, refreshButton, b)
            AB.SpecialTexts(b)
        end
    end
end

function spec.tooltip(b)
    GameTooltip:SetShapeshift(b:GetID())
end

-- The passes ------------------------------------------------------------------------------------------------------------------------

-- The form list changed: the buttons are created, shown and given their spells again, out of combat.
local function applyBar()
    AB.ApplySpecialBar("stancebar")
end

local function checkCount()
    local cfg = AB.Cfg("stancebar")
    if not (cfg and cfg.enabled) or AB.passive then
        return
    end
    local bar = AB.SpecialBar("stancebar")
    local n = numForms()
    local active = bar ~= nil and bar.active == true
    if (not active and n > 0) or (active and (n == 0 or bar.count ~= max(1, min(spec.max, n)))) then
        E.AfterCombat("zui_ab_stance", applyBar)
    end
end

function AB.StancePass()
    C.guard(KEY_COUNT, checkCount)
    local bar = AB.SpecialBar("stancebar")
    if not (bar and bar.active and bar.shown) then
        return
    end
    local buttons = bar.buttons
    for i = 1, bar.count do
        local b = buttons[i]
        if b.zuiActive then
            C.guard(KEY_BUTTON, refreshButton, b)
        end
    end
end

function AB.StanceCooldownPass()
    local bar = AB.SpecialBar("stancebar")
    if not (bar and bar.active and bar.shown) then
        return
    end
    local buttons = bar.buttons
    for i = 1, bar.count do
        local b = buttons[i]
        if b.zuiActive then
            C.guard(KEY_STATE, stanceCooldown, b)
        end
    end
end

-- Events ------------------------------------------------------------------------------------------------------------------------------

local function onStance()
    E.NextFrame("zui_ab_stance_pass", AB.StancePass)
end

local function onStanceCooldown()
    E.NextFrame("zui_ab_stance_cd", AB.StanceCooldownPass)
end

-- ActionBarController: UPDATE_SHAPESHIFT_FORM, _FORMS and _USABLE update the bar; StanceBarMixin: the cooldown event.
local EVENTS = { "UPDATE_SHAPESHIFT_FORM", "UPDATE_SHAPESHIFT_FORMS", "UPDATE_SHAPESHIFT_USABLE",
    "PLAYER_ENTERING_WORLD" }

function AB.RegisterStanceEvents(module)
    for i = 1, #EVENTS do
        module:On(EVENTS[i], onStance)
    end
    module:On("UPDATE_SHAPESHIFT_COOLDOWN", onStanceCooldown)
end
