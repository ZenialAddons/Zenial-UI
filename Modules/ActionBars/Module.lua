local ADDON, ns = ...

local C, E, AB, L = ns.C, ns.E, ns.AB, ns.L

-- The action bars module: up to eight bars of own secure buttons that take over the slots, key bindings and look
-- of Blizzard's main and multi bars. Turning the module off needs a reload (no OnDisable).
local M = ns.Modules.New("actionbars", {
    title = L("Aktionsleisten", "Action bars"),
    desc = L("Bis zu acht eigene Aktionsleisten mit Seitenwechsel, Tastenanzeige und Abklingzeiten.",
        "Up to eight own action bars with paging, key display and cooldowns."),
    group = "combat",
    default = true,
    conflicts = { "Bartender4", "Dominos", "ElvUI" },
    hints = { { addon = "ZenialUtility",
        text = L("ZENIAL Utility zeigt die Rang-Anzeige nur auf Blizzards Aktionstasten, nicht auf diesen Leisten.",
            "ZENIAL Utility shows its rank display only on Blizzard's action buttons, not on these bars.") } },
})
AB.module = M

M.passive = false -- true while the client uses the gamepad interface

-- Events ---------------------------------------------------------------------------------------------------------------------
-- File-level functions only: the hot handlers allocate nothing.

local function onCooldown()
    E.NextFrame("zui_ab_cd", AB.CooldownPass)
end

local function onUsable()
    E.NextFrame("zui_ab_usable", AB.UsablePass)
end

local function onState()
    E.NextFrame("zui_ab_state", AB.StatePass)
end

local function onFull()
    E.NextFrame("zui_ab_full", AB.RefreshAll)
end

-- entering the world: the bindings may have changed meanwhile, so the cached key texts are read again
local function onWorld()
    AB.UpdateHotkeys()
    onFull()
end

local function onSlot(_, slot)
    AB.SlotChanged(slot)
end

local function onRange(_, slot, inRange, checksRange)
    AB.RangeChanged(slot, inRange, checksRange)
end

local function setProc(spell, on)
    if type(spell) ~= "number" or C.secret(spell) then
        return
    end
    local buttons = AB.spellMap[spell]
    if buttons then
        for i = 1, #buttons do
            AB.SetProc(buttons[i], on)
        end
    end
end

-- The glow events never arrive on the current client (probe P-27), so the highlight on the keys stays dark there; the path
-- stays for clients that send them. Seeing one is noted for the settings that depend on it (CD.ProcEventsSeen).
local function noteEvent()
    local CD = ns.CD
    if type(CD) == "table" and type(CD.NoteProcEvent) == "function" then
        CD.NoteProcEvent()
    end
end

local function onGlowShow(_, spell)
    noteEvent()
    setProc(spell, true)
end

local function onGlowHide(_, spell)
    noteEvent()
    setProc(spell, false)
end

local function onBindings()
    AB.UpdateHotkeys()
    AB.SpecialHotkeys()
    E.AfterCombat("zui_ab_bindings", AB.MirrorBindings)
end

local function lockCheck()
    if AB.LockChanged() then
        AB.Defer("zui_ab_lock", AB.ApplyLock)
    end
end

local function onCvar()
    E.NextFrame("zui_ab_lockcheck", lockCheck)
end

local function onGridShow()
    AB.SetGrid(true)
end

local function onGridHide()
    AB.SetGrid(false)
end

-- The editor's previews end synchronously when combat starts; this one is visual only, so it needs no deferral.
local function onCombatStart()
    AB.SetPreview(false)
    AB.ApplyAlphaAll()
end

-- The leave-vehicle button could not be moved when Blizzard's bars went (Blizzard.lua: AB.FreeVehicleButton): asked
-- again when the vehicle state changes and after combat, one frame later so Blizzard's own handler has run.
local function onVehicle()
    if AB.blizzardHidden and not AB.vehicleButtonFreed then
        E.NextFrame("zui_ab_vehicle", AB.FreeVehicleButton)
    end
end

local function onCombatEnd()
    AB.noted = false
    AB.ApplyAlphaAll()
    onVehicle()
end

local function onEditor(_, open)
    AB.SetPreview(open == true)
end

local function relayout()
    for n = 1, AB.NUM_BARS do
        local bar = AB.bars[n]
        if bar and bar.active then
            AB.LayoutBar(bar)
        end
    end
    AB.RestyleAll()
    AB.RelayoutSpecial()
    AB.ExtraRelayout()
end

local function onScale()
    AB.Defer("zui_ab_scale", relayout)
end

-- Diagnostics of the paging conditions: the client says which bonus bar page is current; the main bar should be on
-- it. A mismatch is recorded once for the diagnostics page, so a probe result can correct AB.PAGE_CONDITIONS.
local function checkPaging()
    local bar = AB.bars[1]
    if not (bar and bar.active) or type(C_ActionBar.HasBonusActionBar) ~= "function" then
        return
    end
    if C_ActionBar.HasBonusActionBar() ~= true or C_ActionBar.GetActionBarPage() ~= 1 then
        return
    end
    local expected, page = C_ActionBar.GetBonusBarIndex(), bar.header:GetAttribute("zuipage")
    if expected ~= page then
        local note = tostring(expected) .. "/" .. tostring(page)
        if AB.pagingNote ~= note then
            AB.pagingNote = note
            C.LogFailure("actionbars.paging.mismatch", "client bonus bar page " .. tostring(expected)
                .. ", main bar page " .. tostring(page))
        end
    end
end

local function onBonus()
    onFull()
    E.NextFrame("zui_ab_paging", checkPaging)
    onVehicle()
end

-- The gamepad interface ----------------------------------------------------------------------------------------------------

local function isGamepad()
    local style = C.guard("actionbars.style", C_InputInterfaceStyle.GetCurrentStyle)
    local kinds = Enum and Enum.InputDeviceInterfaceType
    return style ~= nil and kinds ~= nil and style == kinds.Gamepad
end

local PASSIVE_REASON = L("Die Gamepad-Oberfläche ist aktiv, deshalb bleiben Blizzards Leisten unberührt.",
    "The gamepad interface is active, so Blizzard's bars are left alone.")

local started = false

-- The module runs: the leave-vehicle button's layout item follows its setting from now on (VehicleLeave.lua).
local function startVehicle()
    if AB.vehicleSystem then
        AB.vehicleSystem.Enable()
    end
end

local function register(self)
    self:On("ACTIONBAR_SLOT_CHANGED", onSlot)
    self:On("ACTIONBAR_UPDATE_COOLDOWN", onCooldown)
    self:On("ACTIONBAR_UPDATE_USABLE", onUsable)
    self:On("ACTION_USABLE_CHANGED", onUsable)
    self:On("SPELL_UPDATE_USABLE", onUsable)
    self:On("ACTIONBAR_UPDATE_STATE", onState)
    self:On("START_AUTOREPEAT_SPELL", onState)
    self:On("STOP_AUTOREPEAT_SPELL", onState)
    self:On("PLAYER_ENTER_COMBAT", onState)
    self:On("PLAYER_LEAVE_COMBAT", onState)
    self:On("PLAYER_EQUIPMENT_CHANGED", onState)
    self:On("SPELL_UPDATE_CHARGES", onState)
    self:On("BAG_UPDATE_DELAYED", onState)
    self:On("ACTION_RANGE_CHECK_UPDATE", onRange)
    self:On("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", onGlowShow)
    self:On("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", onGlowHide)
    self:On("ACTIONBAR_SHOWGRID", onGridShow)
    self:On("ACTIONBAR_HIDEGRID", onGridHide)
    self:On("UPDATE_BINDINGS", onBindings)
    self:On("PLAYER_ENTERING_WORLD", onWorld)
    self:On("UPDATE_SHAPESHIFT_FORM", onFull)
    self:On("UPDATE_BONUS_ACTIONBAR", onBonus)
    self:On("UNIT_EXITED_VEHICLE", onVehicle)
    self:On("CVAR_UPDATE", onCvar)
    self:On("PLAYER_REGEN_DISABLED", onCombatStart)
    self:On("PLAYER_REGEN_ENABLED", onCombatEnd)
    self:On("ZUI_EDITOR", onEditor)
    self:On("ZUI_SCALE_CHANGED", onScale)
    AB.RegisterPetEvents(self)
    AB.RegisterStanceEvents(self)
    AB.RegisterExtraEvents(self)
end

-- Builds the bars, checks them, and only then silences Blizzard's. Returns true, or false and the reason.
local function build()
    AB.passive = false
    AB.ApplyAll()
    local ok, why, enabled = AB.SelfCheck()
    if not ok then
        AB.Teardown()
        return false, why
    end
    AB.barsChecked = true
    E.AfterCombat("zui_ab_blizzard", AB.HideBlizzard)
    -- the pet and stance bars passed the same check (AB.SelfCheck): Blizzard's own go, each when its replacement exists
    AB.specialsChecked = true
    E.AfterCombat("zui_ab_blizzard_special", AB.HideBlizzardSpecial)
    return true
end

local function onTransition()
    if isGamepad() then
        M.passive, M.reason = true, PASSIVE_REASON
        AB.SetPassive(true)
        return
    end
    M.passive, M.reason = false, nil
    if started then
        AB.SetPassive(false)
        return
    end
    AB.Defer("zui_ab_start", function()
        local ok, why = build()
        if ok then
            started = true
            register(M)
            startVehicle()
            AB.SetPreview(ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true)
        else
            C.LogFailure("actionbars.start", why)
            M.failed, M.reason = true, why
        end
    end)
end

function M:OnEnable()
    AB.ApplyShared()
    self:On("INPUT_DEVICE_INTERFACE_TRANSITION", onTransition)
    if isGamepad() then
        self.passive, self.reason = true, PASSIVE_REASON
        AB.passive = true
        return
    end
    local ok, why = build()
    if not ok then
        error(string.format(L("Selbstprüfung der Aktionsleisten fehlgeschlagen: %s", "Action bar self-check failed: %s"),
            tostring(why)), 0)
    end
    started = true
    register(self)
    startVehicle()
    AB.SetPreview(ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true)
end

-- Settings ------------------------------------------------------------------------------------------------------------------

local pending = {} -- bar number -> "all" or a set of work names
local flush = {}

for n = 1, AB.NUM_BARS do
    flush[n] = function()
        local p = pending[n]
        pending[n] = nil
        if p == "all" then
            AB.ApplyBar(n)
        elseif p then
            if p.geometry then
                AB.ApplyBar(n, "geometry")
            end
            if p.visibility then
                AB.ApplyBar(n, "visibility")
            end
        end
    end
end

local function request(n, what)
    local p = pending[n]
    if what == nil or p == "all" then
        pending[n] = "all"
    else
        p = p or {}
        p[what] = true
        pending[n] = p
    end
    AB.Defer("zui_ab_bar" .. n, flush[n])
end

local FULL = { enabled = true, buttons = true }
local GEOMETRY = { perRow = true, rowsUp = true, buttonSize = true, spacing = true }
local TEXT = { showHotkeys = true, showMacroNames = true, showCount = true }

local function eachButton(n, fn)
    local bar = AB.bars[n]
    if bar then
        for i = 1, #bar.buttons do
            if bar.buttons[i].zuiActive then
                fn(bar.buttons[i])
            end
        end
    end
end

local function barSetting(n, key)
    if key == nil or FULL[key] then
        request(n, nil)
    elseif GEOMETRY[key] then
        request(n, "geometry")
    elseif key == "visibility" then
        request(n, "visibility")
    elseif key == "alpha" or key == "fadeOutOfCombat" then
        if AB.bars[n] and AB.bars[n].active then
            AB.ApplyAlpha(AB.bars[n])
        end
    elseif TEXT[key] then
        eachButton(n, AB.UpdateTexts)
    elseif key == "showEmpty" then
        eachButton(n, AB.UpdateEmpty)
    end
end

-- Shared values: read straight from the profile by the code that needs them; the ones with a side effect apply it.
function AB.ApplyShared()
    local shared = AB.Shared()
    if not shared then
        return
    end
    AB.SetShowGcd(shared.showGcd)
    AB.rangeTint = shared.rangeTint == true
    local list = AB.list
    for i = 1, #list do
        local b = list[i]
        if shared.rangeTint then
            AB.AcquireRange(b)
            if b.zuiHas and b.zuiLinked then
                b.zuiRangeOut = nil
                AB.RefreshRange(b)
            end
        else
            AB.ReleaseRange(b)
            AB.SetRange(b, false)
        end
    end
    AB.Ready.Sync()
    E.NextFrame("zui_ab_cd", AB.CooldownPass)
end

function M:OnSettings(path)
    if not path then
        AB.ApplyShared()
        for n = 1, AB.NUM_BARS do
            request(n, nil)
        end
        AB.SpecialSettingAll()
        AB.ExtraSettingAll()
        return
    end
    local rest = string.match(path, "^modules%.actionbars%.(.+)$")
    if not rest then
        return
    end
    if rest == "menuBlock" then
        AB.MenuBlock.Refresh()
        return
    end
    local n, key = string.match(rest, "^bar(%d)%.(.+)$")
    if not n then
        n = string.match(rest, "^bar(%d)$")
    end
    n = tonumber(n)
    if n then
        if n >= 1 and n <= AB.NUM_BARS then
            barSetting(n, key)
        end
        return
    end
    -- modules.actionbars.micromenu.<option>, .bagbar.<option>, .totembar.<option>: only that element is touched
    local extra, extraOption = string.match(rest, "^(%l+)%.(.+)$")
    if not extra then
        extra = string.match(rest, "^(%l+)$")
    end
    if extra and AB.extras[extra] then
        AB.ExtraSetting(extra, extraOption)
        -- orientation, spacing or the line of one row change the other row of the menu block
        if (extra == "micromenu" or extra == "bagbar") and AB.MenuBlock.On() then
            AB.MenuBlock.Refresh()
        end
        return
    end
    -- modules.actionbars.petbar.<option> and .stancebar.<option>: only that bar is touched
    local special, option = string.match(rest, "^(%l+bar)%.(.+)$")
    if not special then
        special = string.match(rest, "^(%l+bar)$")
    end
    if special and AB.SPECIAL[special] then
        AB.SpecialSetting(special, option)
        return
    end
    -- modules.actionbars.vehicleleave.enabled is not handled here: the layout system follows it itself
    -- (ZUI_SETTING_CHANGED, Layout/Systems.lua); it falls through to the shared values like any other key.
    AB.ApplyShared()
end

-- Re-anchoring regions of a protected button's children waits for the end of combat.
function M:OnTheme()
    E.AfterCombat("zui_ab_restyle", AB.RestyleAll)
    AB.ExtraTheme()
end

-- The layout changed: the totem bar follows its holder from outside, so it is anchored and scaled again. The end pieces of
-- the main bar (griffins, pennant) check their room again: a bar moved into or out of their place hides or returns them.
function M:OnLayout()
    E.AfterCombat("zui_ab_extra_layout", AB.ExtraLayoutChanged)
    E.AfterCombat("zui_ab_family", AB.FamilyBars)
end

function M:OnPerf()
    E.AfterCombat("zui_ab_restyle", AB.RestyleAll)
end
