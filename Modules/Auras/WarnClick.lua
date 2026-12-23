local ADDON, ns = ...

local C, E, DB, Auras = ns.C, ns.E, ns.DB, ns.Auras

local type = type

-- Reminders that fix themselves on a click (REMINDERS-PLAN.md 5). With the setting notify.fixClick every icon of the reminder
-- bars (Modules/Reminders/Bars.lua) that stands for an own spell of the player gets a secure button on top:
--   left click   casts that spell on the player (type1 = spell, spell1 = the highest learned rank, unit1 = player),
--   right click  hides the entry until the next login, the same call as the right click on the icon itself (Bars.IgnoreIcon).
-- Weapons (poisons, stones, oils and the imbues of a shaman, of which the player picks one), consumables and the group state
-- (the buff is missing on others, not on the player) get no button: their icon keeps its own tooltip and right click.
--
-- Rules of the secure buttons:
--   * Created, given attributes, moved, shown and hidden out of combat only (E.AfterCombat). A request in combat waits.
--   * They hang on ONE holder frame with the state driver "[combat] hide; show": the client hides every button for the whole
--     fight without addon code. Weapon and tracking reminders stay on the bars in combat and may come, move or go there; no
--     button can lie over the wrong icon then, and the icons take the mouse themselves (tooltip, right click).
--   * At the start of a fight (PLAYER_REGEN_DISABLED comes before the lockdown) every button is parked; after it they are
--     made anew for the icons as they are then.
--   * Before a left click goes through (PreClick, out of combat, so the attribute may still change) the button checks that
--     its icon still shows its entry and spell; if not (the icons moved in the frame before the buttons followed), the click
--     casts nothing and the buttons follow.
--   * A protected frame must not be anchored to an unprotected one (the icon would become unmovable and unhideable in
--     combat), so a button is anchored to UIParent at the icon's screen position, never to the icon.
--   * No button on a bar that is invisible out of combat (visibility "hidden" or "in combat only"): it would cast unseen.
--   * Off (the default), the reminder module off: no frame, no button, no driver is made; what exists is parked.

local WarnClick = {}
Auras.WarnClick = WarnClick

local MAX = 24 -- buttons at most (four bars, an entry is on one bar only)
local KEY_NEXT, KEY_AFTER, KEY_FAIL = "auras.warnclick.next", "auras.warnclick.after", "auras.warnclick.place"
local UNSEEN = { hidden = true, combat = true } -- visibility modes with alpha 0 out of combat

local holder
local buttons = {}
local running = false
local want, wantKey, wantSpell, wanted = {}, {}, {}, 0 -- reused by apply()

local function enabled()
    return running and DB.Get("notify.fixClick") == true
end

local function reminders()
    local R = ns.Reminders
    if type(R) == "table" and type(R.IconEntry) == "function" and type(R.ForEachIcon) == "function"
        and type(R.Knows) == "function" then
        return R
    end
end

-- The spell a left click on the icon casts and the entry key; nil when the icon has none to cast.
local function spellOf(R, icon)
    local key, cast, rec, state = R.IconEntry(icon)
    if not key or type(cast) ~= "number" or state == "group" or type(rec) ~= "table" or type(rec.data) ~= "table" then
        return nil
    end
    local data = rec.data
    if data.kind == "weapon" or rec.section == "consumables" then
        return nil
    end
    if R.Knows(cast) then
        return cast, key
    end
end

local function hideTip(button)
    local tip = GameTooltip
    if type(tip) == "table" and type(tip.GetOwner) == "function" and tip:GetOwner() == button then
        tip:Hide()
    end
end

-- The tooltip of the icon underneath, with the left click.
local function onEnter(self)
    local R = ns.Reminders
    if self.zuiIcon and type(R) == "table" and type(R.Tooltip) == "function" then
        R.Tooltip(self.zuiIcon, self, true)
    end
end

local function onLeave(self)
    hideTip(self)
end

-- Is the button still over the icon of its entry and spell.
local function current(button)
    local R, icon = reminders(), button.zuiIcon
    if not R or not icon or not icon:IsVisible() then
        return false
    end
    local spell, key = spellOf(R, icon)
    return key == button.zuiKey and spell == button.zuiSpell
end

-- Before the secure action: a button that no longer matches its icon casts nothing (out of combat only; in combat the
-- holder hides every button).
local function preClick(self, mouseButton)
    if mouseButton ~= "LeftButton" or C.inCombat() then
        return
    end
    if not current(self) then
        self:SetAttribute("type1", nil)
        WarnClick.Request()
    end
end

-- The right click is no secure action (only type1 is set): this hook runs after the click.
local function postClick(self, mouseButton)
    if mouseButton ~= "RightButton" then
        return
    end
    local R = ns.Reminders
    if current(self) and type(R.IgnoreIcon) == "function" then
        R.IgnoreIcon(self.zuiIcon)
    end
end

local function ensureHolder()
    if holder then
        return holder
    end
    holder = CreateFrame("Frame", nil, UIParent)
    holder:SetSize(1, 1)
    holder:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
    RegisterStateDriver(holder, "visibility", "[combat] hide; show")
    return holder
end

local function newButton()
    local b = CreateFrame("Button", nil, ensureHolder(), "SecureActionButtonTemplate")
    -- press and release: SecureActionButton_OnClick acts once per click, on the one ActionButtonUseKeyDown asks for
    b:RegisterForClicks("LeftButtonUp", "LeftButtonDown", "RightButtonUp")
    b:SetFrameStrata("HIGH")
    b:SetScript("OnEnter", onEnter)
    b:SetScript("OnLeave", onLeave)
    b:SetScript("PreClick", preClick)
    b:SetScript("PostClick", postClick)
    b:Hide()
    return b
end

local function park(button)
    hideTip(button)
    button:Hide()
    button:SetAttribute("type1", nil)
    button:SetAttribute("spell1", nil)
    button:SetAttribute("unit1", nil)
    button.zuiIcon, button.zuiKey, button.zuiSpell = nil, nil, nil
end

local function parkAll()
    for i = 1, #buttons do
        park(buttons[i])
    end
end

-- Size and position on the screen of the icon; false when the client has no rectangle for it yet.
local function place(button, icon)
    local x, y = icon:GetCenter()
    if type(x) ~= "number" or type(y) ~= "number" then
        return false
    end
    local k = icon:GetEffectiveScale() / holder:GetEffectiveScale()
    button:ClearAllPoints()
    button:SetSize(icon:GetWidth() * k, icon:GetHeight() * k)
    button:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x * k, y * k)
    return true
end

local function bind(button, icon, key, spell)
    if not C.guard(KEY_FAIL, place, button, icon) then
        return false
    end
    button.zuiIcon, button.zuiKey, button.zuiSpell = icon, key, spell
    button:SetAttribute("type1", "spell")
    button:SetAttribute("spell1", spell)
    button:SetAttribute("unit1", "player")
    button:Show()
    return true
end

local source -- the reminder module during one apply()

local function collect(icon, _, _, _, n)
    if wanted >= MAX or not icon:IsVisible() then
        return
    end
    local RM = ns.RM
    local cfg = RM and RM.BarCfg and RM.BarCfg(n)
    if cfg and UNSEEN[cfg.visibility] then
        return
    end
    local spell, key = spellOf(source, icon)
    if spell then
        wanted = wanted + 1
        want[wanted], wantKey[wanted], wantSpell[wanted] = icon, key, spell
    end
end

-- Out of combat only. Brings the buttons in line with the icons of the bars now.
local function apply()
    wanted = 0
    source = enabled() and reminders() or nil
    if source then
        source.ForEachIcon(collect)
    end
    source = nil
    if wanted == 0 and not holder then
        return
    end
    local used = 0
    for i = 1, wanted do
        local button = buttons[used + 1]
        if not button then
            button = newButton()
            buttons[used + 1] = button
        end
        if bind(button, want[i], wantKey[i], wantSpell[i]) then
            used = used + 1
        else
            park(button)
        end
        want[i] = nil
    end
    for i = used + 1, #buttons do
        park(buttons[i])
    end
end

local function afterFrame()
    E.AfterCombat(KEY_AFTER, apply)
end

-- Bundled to the next frame (the icons have their places by then); waits for the end of a fight.
function WarnClick.Request()
    if not (enabled() or holder) then
        return
    end
    E.NextFrame(KEY_NEXT, afterFrame)
end

local function onSetting(_, path)
    if path == "notify.fixClick" or (type(path) == "string" and path:find("^modules%.reminders%.bars%.")) then
        WarnClick.Request()
    end
end

-- The fight starts: nothing stays from before it (the lockdown is not on yet in this handler; if it is, the holder's driver
-- hides the buttons and they are brought in line after the fight).
local function onCombatStart()
    if holder and not C.inCombat() then
        parkAll()
    end
end

local function onCombatEnd()
    if enabled() or holder then
        E.AfterCombat(KEY_AFTER, apply)
    end
end

-- Called by the reminder module's OnEnable with the module (its message handlers belong to the module).
function WarnClick.Enable(m)
    running = true
    m:On("ZUI_REMINDER_ICONS_CHANGED", WarnClick.Request)
    m:On("ZUI_LAYOUT_CHANGED", WarnClick.Request)
    m:On("ZUI_SCALE_CHANGED", WarnClick.Request)
    m:On("ZUI_PROFILE_CHANGED", WarnClick.Request)
    m:On("ZUI_SETTING_CHANGED", onSetting)
    m:On("PLAYER_REGEN_DISABLED", onCombatStart)
    m:On("PLAYER_REGEN_ENABLED", onCombatEnd)
    WarnClick.Request()
end

-- The module is off: every button is parked now, or right after the fight.
function WarnClick.Disable()
    running = false
    if holder then
        E.AfterCombat(KEY_AFTER, apply)
    end
end

-- The buttons for tests and diagnostics.
function WarnClick.Buttons()
    return buttons
end
