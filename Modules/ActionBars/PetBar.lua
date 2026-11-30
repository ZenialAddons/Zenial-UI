local ADDON, ns = ...

local C, E, D, AB = ns.C, ns.E, ns.D, ns.AB

local px = ns.Pixel.px
local secret = C.secret

-- The pet bar: ten secure buttons that cast the pet's actions. Sources (Blizzard_ActionBar/Shared/PetActionBar.lua):
--   GetPetActionInfo(i)       name, texture, isToken, isActive, autoCastAllowed, autoCastEnabled, spellID
--   GetPetActionCooldown(i)   start, duration, enable
--   GetPetActionSlotUsable(i), IsPetAttackAction(i), PetHasActionBar(), UnitIsVisible("pet")
-- None of them is in the generated API documentation, so their secret flags are unknown: every value is checked
-- before it is used, and the whole update of a button runs behind a circuit breaker.

local spec = AB.SPECIAL.petbar
local KEY_BUTTON = "actionbars.petbar.button"
local KEY_STATE = "actionbars.petbar.state"
local KEY_COOLDOWN = "actionbars.petbar.cooldown"
local KEY_AUTOCAST = "actionbars.petbar.autocast"
spec.tipKey = "actionbars.petbar.tooltip"

-- Interface/Icons paths of the pet commands (PetActionBar.lua:5-14); they stand in for the real actions in the editor.
local SAMPLE = {
    { "Interface\\Icons\\Ability_GhoulFrenzy", active = true },
    { "Interface\\Icons\\Ability_Hunter_Pet_Assist" },
    { "Interface\\Icons\\Ability_Tracking" },
    { "Interface\\Icons\\Spell_Nature_TimeStop" },
    { "Interface\\Icons\\Ability_Racial_BloodRage", allowed = true, enabled = true },
    { "Interface\\Icons\\Ability_Defend", allowed = true },
    { "Interface\\Icons\\Ability_Seal" },
}

-- Secure button ------------------------------------------------------------------------------------------------------------------

-- Left click: the secure type "pet" calls CastPetAction(action) (SecureTemplates.lua:370), the same call Blizzard's
-- bindings make (BONUSACTIONBUTTONn). The right click toggles the autocast through the secure attributes of
-- refreshAutocast below (TogglePetAutocast is protected and is never called from addon code). A button without
-- those attributes does nothing on a right click: SecureButton_GetModifiedAttribute finds neither "*type2" nor a
-- plain "type", only "*type1". Out of combat.
function spec.secure(button, index)
    button:SetAttribute("*type1", "pet")
    button:SetAttribute("action", index)
    -- key presses reach the button through its override bindings; useOnKeyDown stays unset and follows the
    -- ActionButtonUseKeyDown setting (SecureActionButton_ShouldUseOnKeyDown). The right press is registered as well:
    -- with that setting on, the autocast macro of the right click only acts on the press.
    button:RegisterForClicks("AnyUp", "LeftButtonDown", "RightButtonDown")
end

function spec.secureOk(button, index)
    return button:GetAttribute("*type1") == "pet" and button:GetAttribute("action") == index
end

-- Right click: the macro "/petautocasttoggle <action name>" (Blizzard_ChatFrameBase/Mainline/SlashCommandsOverrides.lua:
-- PET_AUTOCASTTOGGLE, a secure slash command that calls C_Spell.ToggleSpellAutoCast). Only for actions that allow
-- autocast and whose name is a readable plain string; GetPetActionInfo returns a global token name instead of a spell
-- name when isToken is set (PetActionButtonMixin:UpdateButtonState), and such an action has no autocast. Everything
-- else keeps no right-click attributes.
local function autocastMacro(i)
    local name, _, isToken, _, allowed = GetPetActionInfo(i)
    if secret(name) or secret(isToken) or secret(allowed) or type(name) ~= "string" or name == ""
        or isToken or not (allowed == true or allowed == 1) then
        return nil
    end
    -- a macro line is parsed for options and conditions: names that could be read as such stay without an action
    if name:find("[%[%];\n\r]") then
        return nil
    end
    return "/petautocasttoggle " .. name
end

local function applyAutocast(b)
    local text = autocastMacro(b.zuiIndex)
    if b.zuiAutoMacro == text then
        return
    end
    b.zuiAutoMacro = text
    if text then
        b:SetAttribute("*type2", "macro")
        b:SetAttribute("*macrotext2", text)
    else
        b:SetAttribute("*type2", nil)
        b:SetAttribute("*macrotext2", nil)
    end
end

local autocastQueued = false

local function refreshAutocast()
    autocastQueued = false
    local bar = AB.SpecialBar("petbar")
    if not (bar and bar.active) or bar.preview then
        return
    end
    for i = 1, bar.count do
        local b = bar.buttons[i]
        if b and b.zuiActive then
            C.guard(KEY_AUTOCAST, applyAutocast, b)
        end
    end
end

-- Coalesced under one key; attributes of a secure button change out of combat only.
function AB.PetAutocastRefresh()
    if autocastQueued then
        return
    end
    autocastQueued = true
    E.AfterCombat("zui_ab_petauto", refreshAutocast)
end

-- Drawn parts: four corner markers for "autocast possible", one filled marker for "autocast on".
function spec.decorate(b)
    local ov = b.zuiOv
    local marks = {}
    for i = 1, 4 do
        marks[i] = ov:CreateTexture(nil, "OVERLAY")
        marks[i]:SetSize(px(4), px(4))
        marks[i]:Hide()
    end
    marks[1]:SetPoint("TOPLEFT", ov, "TOPLEFT", px(2), -px(2))
    marks[2]:SetPoint("TOPRIGHT", ov, "TOPRIGHT", -px(2), -px(2))
    marks[3]:SetPoint("BOTTOMLEFT", ov, "BOTTOMLEFT", px(2), px(2))
    marks[4]:SetPoint("BOTTOMRIGHT", ov, "BOTTOMRIGHT", -px(2), px(2))
    ov.marks = marks
    local on = ov:CreateTexture(nil, "OVERLAY")
    on:SetSize(px(8), px(8))
    on:SetPoint("BOTTOM", ov, "BOTTOM", 0, px(3))
    on:Hide()
    ov.autoOn = on
end

local function paintMarks(b)
    local ov = b.zuiOv
    local marks = ov.marks
    local r, g, bl = D.color("text")
    for i = 1, 4 do
        marks[i]:SetColorTexture(r, g, bl, 0.85)
    end
    r, g, bl = D.color("success")
    ov.autoOn:SetColorTexture(r, g, bl, 1)
    b.zuiMarkRev = AB.colorRev
end

local function setAutocast(b, allowed, enabled)
    if b.zuiAutoAllowed == allowed and b.zuiAutoEnabled == enabled and b.zuiMarkRev == AB.colorRev then
        return
    end
    local ov = b.zuiOv
    if b.zuiMarkRev ~= AB.colorRev then
        paintMarks(b)
    end
    b.zuiAutoAllowed, b.zuiAutoEnabled = allowed, enabled
    local marks = ov.marks
    for i = 1, 4 do
        if allowed then
            marks[i]:Show()
        else
            marks[i]:Hide()
        end
    end
    if allowed and enabled then
        ov.autoOn:Show()
    else
        ov.autoOn:Hide()
    end
end

-- Display -----------------------------------------------------------------------------------------------------------------------

local flag, setCurrent, setUnusable = AB.Flag, AB.SetCurrent, AB.SetUnusable
local clearCooldown = AB.ClearSpecialCooldown

-- The pet cooldown API has no duration object (nothing like GetActionCooldownDuration exists for pet actions in the
-- documentation), so the plain numbers are used while they are plain; a secret value shows no swipe.
local function petCooldown(b)
    AB.PlainCooldown(b, GetPetActionCooldown(b.zuiIndex))
end

local function showEmpty(b, has)
    b.zuiHas = has
    AB.SpecialEmpty(b)
end

local function previewButton(b)
    local sample = SAMPLE[b.zuiIndex]
    if sample then
        b.zuiTex:SetTexture(sample[1])
        b.zuiTex:Show()
        showEmpty(b, true)
        setCurrent(b, sample.active == true, false)
        setAutocast(b, sample.allowed == true, sample.enabled == true)
        setUnusable(b, false)
    else
        b.zuiTex:Hide()
        showEmpty(b, false)
        setCurrent(b, false, false)
        setAutocast(b, false, false)
    end
    clearCooldown(b)
end

local function refreshButton(b)
    if b.zuiBar.preview then
        previewButton(b)
        return true
    end
    local i = b.zuiIndex
    local _, texture, isToken, isActive, allowed, enabled = GetPetActionInfo(i)
    if texture then
        if flag(isToken) and type(texture) == "string" and not secret(texture) then
            texture = _G[texture]
        end
        b.zuiTex:SetTexture(texture)
        b.zuiTex:Show()
        showEmpty(b, true)
        local active = flag(isActive)
        setCurrent(b, active, active and flag(IsPetAttackAction(i)))
        setAutocast(b, flag(allowed), flag(enabled))
        setUnusable(b, not flag(GetPetActionSlotUsable(i)))
        petCooldown(b)
    else
        b.zuiTex:Hide()
        showEmpty(b, false)
        setCurrent(b, false, false)
        setAutocast(b, false, false)
        setUnusable(b, false)
        clearCooldown(b)
    end
    return true
end

-- The client shows the bar while the pet has one and is visible (PetActionBarMixin:OnEvent). The state driver only
-- knows [pet]; the rest is decided here, with the alpha, which is allowed in combat.
local function updateSuppressed(bar)
    local has = false
    if type(PetHasActionBar) == "function" then
        has = PetHasActionBar() == true and UnitIsVisible("pet") == true
    end
    local suppressed = not has and not bar.preview
    if bar.suppressed ~= suppressed then
        bar.suppressed = suppressed
        AB.ApplyAlpha(bar)
    end
end

function spec.refresh(bar)
    if not bar.active then
        return
    end
    C.guard(KEY_STATE, updateSuppressed, bar)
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

-- The passes ------------------------------------------------------------------------------------------------------------------

local function pass(state)
    local bar = AB.SpecialBar("petbar")
    if not (bar and bar.active and bar.shown) then
        return
    end
    if state then
        C.guard(KEY_STATE, updateSuppressed, bar)
    end
    local buttons = bar.buttons
    for i = 1, bar.count do
        local b = buttons[i]
        if b.zuiActive then
            if state then
                C.guard(KEY_BUTTON, refreshButton, b)
            elseif not bar.preview then
                C.guard(KEY_COOLDOWN, petCooldown, b)
            end
        end
    end
end

function AB.PetPass()
    pass(true)
end

function AB.PetCooldownPass()
    pass(false)
end

-- Bar properties ---------------------------------------------------------------------------------------------------------------

function spec.available()
    return true
end

function spec.countNow()
    return spec.max
end

-- Blizzard shows the tooltip of the action through the same call (PetActionButtonMixin_OnEnter).
function spec.tooltip(b)
    GameTooltip:SetPetAction(b:GetID())
end

-- Events ---------------------------------------------------------------------------------------------------------------------------

local function onPet()
    E.NextFrame("zui_ab_pet", AB.PetPass)
end

local function onPetCooldown()
    E.NextFrame("zui_ab_petcd", AB.PetCooldownPass)
end

local function onPetUnit()
    E.NextFrame("zui_ab_pet", AB.PetPass)
    AB.PetAutocastRefresh()
end

local function onPetBar()
    E.NextFrame("zui_ab_pet", AB.PetPass)
    AB.PetAutocastRefresh()
end

-- The events of PetActionBarMixin:OnLoad that matter to the display (PET_BAR_SHOWGRID and the drag events belong to
-- the drag handling, which this bar leaves to the client's default).
local EVENTS = { "PET_BAR_UPDATE", "PET_BAR_UPDATE_USABLE", "PET_UI_UPDATE", "UPDATE_VEHICLE_ACTIONBAR",
    "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "PLAYER_FARSIGHT_FOCUS_CHANGED", "PLAYER_MOUNT_DISPLAY_CHANGED",
    "PLAYER_TARGET_CHANGED", "PLAYER_ENTERING_WORLD" }

function AB.RegisterPetEvents(module)
    for i = 1, #EVENTS do
        module:On(EVENTS[i], EVENTS[i] == "PET_BAR_UPDATE" and onPetBar or onPet)
    end
    module:On("PET_BAR_UPDATE_COOLDOWN", onPetCooldown)
end

-- Unit events per frame (architecture 3.3): UNIT_PET of the player, UNIT_FLAGS and UNIT_AURA of the pet. Created the
-- first time the bar becomes active.
local unitFrames
function spec.activated()
    AB.PetAutocastRefresh()
    unitFrames = unitFrames or { CreateFrame("Frame"), CreateFrame("Frame") }
    -- registered again whenever a failed start released the frames (E.OffAll), not only the first time
    if not E.unitFrames[unitFrames[1]] then
        E.UnitEvents(unitFrames[1], "actionbars", "player", { "UNIT_PET" }, onPetUnit)
    end
    if not E.unitFrames[unitFrames[2]] then
        E.UnitEvents(unitFrames[2], "actionbars", "pet", { "UNIT_FLAGS", "UNIT_AURA" }, onPet)
    end
end
