local ADDON, ns = ...

local C, E, DB, Auras = ns.C, ns.E, ns.DB, ns.Auras

local type = type

-- Reminders that fix themselves on a click (FOREVER-TOOLS-PLAN.md 3.2). With the setting notify.fixClick every reminder
-- icon of the alert row (Warn.lua holds them, Cooldowns/Procs.lua draws them) gets an own secure button on top:
--   left click   casts the missing spell on the player (type1 = spell, spell1 = the highest rank that is wanted, unit1 =
--                player; a weapon spell has no unit: the game puts it on the weapon itself),
--   right click  ignores the buff like the switch of "Long-term buffs" in the notifications (every rank of the entry).
--
-- Rules of the secure buttons:
--   * Created, given attributes, moved, shown and hidden out of combat only (E.AfterCombat). A request in combat waits.
--   * They hang on ONE holder frame with the state driver "[combat] hide; show": the client hides the holder (and with it
--     every button) when the fight starts and shows it when it is over, without addon code. Hiding the buttons one by one
--     from Lua would be blocked in combat, and a driver on each button would have to be taken off again to park it.
--     Buttons that are parked after the fight stay hidden themselves.
--   * A protected frame must not be anchored to an unprotected one (the icon of the alert row would become unmovable and
--     unhideable in combat), so a button is anchored to UIParent at the icon's screen position, never to the icon.
--   * Off (the default): no frame, no button, no driver is made; what exists is parked.

local WarnClick = {}
Auras.WarnClick = WarnClick

local MAX = 4 -- the alert row shows at most four held icons
local KEY_NEXT, KEY_AFTER, KEY_FAIL = "auras.warnclick.next", "auras.warnclick.after", "auras.warnclick.place"

local holder
local buttons = {}
local running = false

local function enabled()
    return running and DB.Get("notify.fixClick") == true
end

-- The tooltip: the spell and the two clicks.
local function onEnter(self)
    local tip = GameTooltip
    if not self.zuiName or type(tip) ~= "table" or type(tip.SetOwner) ~= "function" then
        return
    end
    tip:SetOwner(self, "ANCHOR_TOP")
    tip:SetText(self.zuiName)
    tip:AddLine(ns.L("Linksklick: wirken, Rechtsklick: ignorieren", "Left click: cast, right click: ignore"), 1, 1, 1)
    tip:Show()
end

local function hideTip(button)
    local tip = GameTooltip
    if type(tip) == "table" and type(tip.GetOwner) == "function" and tip:GetOwner() == button then
        tip:Hide()
    end
end

local function onLeave(self)
    hideTip(self)
end

-- The right click is no secure action (only type1 is set): this hook runs after the click and ignores every rank.
local function onClick(self, mouseButton)
    if mouseButton ~= "RightButton" then
        return
    end
    local ids, Notify = self.zuiIds, ns.Notify
    if type(ids) ~= "table" or type(Notify) ~= "table" or type(Notify.SetSpellOff) ~= "function" then
        return
    end
    for i = 1, #ids do
        Notify.SetSpellOff(ids[i], "auras", true)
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
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetFrameStrata("HIGH")
    b:SetScript("OnEnter", onEnter)
    b:SetScript("OnLeave", onLeave)
    b:SetScript("PostClick", onClick)
    b:Hide()
    return b
end

local function park(button)
    hideTip(button)
    button:Hide()
    button:SetAttribute("type1", nil)
    button:SetAttribute("spell1", nil)
    button:SetAttribute("unit1", nil)
    button.zuiId, button.zuiIds, button.zuiName = nil, nil, nil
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

local function bind(button, entry, icon)
    if not C.guard(KEY_FAIL, place, button, icon) then
        return false
    end
    button.zuiId, button.zuiIds, button.zuiName = entry.id, entry.ids, entry.name
    button:SetAttribute("type1", "spell")
    button:SetAttribute("spell1", entry.id)
    button:SetAttribute("unit1", (not entry.weapon) and "player" or nil)
    button:Show()
    return true
end

-- Out of combat only. Brings the buttons in line with the reminders that are held now.
local function apply()
    local Warn, CD = Auras.Warn, ns.CD
    local want, n = {}, 0
    if enabled() and type(Warn) == "table" and type(Warn.Held) == "function" and type(CD) == "table"
        and type(CD.HintIcon) == "function" then
        local list = Warn.Held()
        for i = 1, #list do
            if n >= MAX then
                break
            end
            local icon = CD.HintIcon(list[i].id)
            if icon then
                n = n + 1
                want[n] = { entry = list[i], icon = icon }
            end
        end
    end
    if n == 0 and not holder then
        return
    end
    local used = 0
    for i = 1, n do
        local button = buttons[used + 1]
        if not button then
            button = newButton()
            buttons[used + 1] = button
        end
        if bind(button, want[i].entry, want[i].icon) then
            used = used + 1
        else
            park(button)
        end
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
    if path == "notify.fixClick" then
        WarnClick.Request()
    end
end

-- Called by Warn.Enable with the module (its message handlers belong to the module).
function WarnClick.Enable(m)
    running = true
    m:On("ZUI_WARN_HELD_CHANGED", WarnClick.Request)
    m:On("ZUI_HINT_ICONS_CHANGED", WarnClick.Request)
    m:On("ZUI_LAYOUT_CHANGED", WarnClick.Request)
    m:On("ZUI_PROFILE_CHANGED", WarnClick.Request)
    m:On("ZUI_SETTING_CHANGED", onSetting)
    WarnClick.Request()
end

function WarnClick.Disable()
    running = false
    if holder then
        E.NextFrame(KEY_NEXT, afterFrame)
    end
end

-- The buttons for tests and diagnostics.
function WarnClick.Buttons()
    return buttons
end
