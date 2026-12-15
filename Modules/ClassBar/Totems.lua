local ADDON, ns = ...

local C, E, D, CBar = ns.C, ns.E, ns.D, ns.CBar

local guard = C.guard
local floor = math.floor
local GetTotemInfo, GetTotemDuration, GetTime = GetTotemInfo, GetTotemDuration, GetTime

-- Shaman totems: one icon per slot with a swipe from the client's duration object. Visibility goes through
-- SetAlphaFromBoolean while the slot is secret and through plain branching otherwise. Right click destroys the
-- totem through a secure button (SecureTemplates.lua: SECURE_ACTIONS.destroytotem reads the attribute
-- "totem-slot"); the buttons are protected, so everything that creates, sizes, positions or shows them runs out of
-- combat. The icons below them are only ever changed through alpha, swipe and texture while in combat.
local comp = { id = "totems", order = 10, fixedWidth = true, secure = true, static = true,
    globalEvents = { "PLAYER_TOTEM_UPDATE" }, totem = true }
CBar.Register(comp)

-- Slot constants (Blizzard_FrameXMLBase/Constants.lua): fire 1, earth 2, water 3, air 4. Blizzard shows a shaman's
-- totems in the order of SHAMAN_TOTEM_PRIORITIES (earth, fire, water, air).
local SLOT_FIRE = _G.FIRE_TOTEM_SLOT or 1
local SLOT_EARTH = _G.EARTH_TOTEM_SLOT or 2
local SLOT_WATER = _G.WATER_TOTEM_SLOT or 3
local SLOT_AIR = _G.AIR_TOTEM_SLOT or 4
local ELEMENT_COLOR = { [SLOT_FIRE] = "danger", [SLOT_EARTH] = "Disease", [SLOT_WATER] = "info", [SLOT_AIR] = "muted" }

local PREVIEW_ICONS = { "Interface\\Icons\\Spell_Nature_StrengthOfEarthTotem02",
    "Interface\\Icons\\Spell_Fire_SearingTotem" }

function comp.applies(class)
    return class == "SHAMAN" and type(GetTotemInfo) == "function"
end

local function slotCount()
    local n = _G.MAX_TOTEMS
    if type(n) ~= "number" or n < 1 then
        return 4
    end
    return n > 6 and 6 or n
end

-- Display order: Blizzard's priority list when it covers every slot, the client's slot order otherwise.
local function slotOrder(n)
    local order, priorities = {}, _G.SHAMAN_TOTEM_PRIORITIES
    if type(priorities) == "table" and #priorities >= n then
        for i = 1, n do
            order[i] = priorities[i]
        end
    else
        for i = 1, n do
            order[i] = i
        end
    end
    return order
end

function comp.wanted()
    local cfg = CBar.Cfg("totems")
    return cfg ~= nil and cfg.enabled == true
end

local function rowSize(cfg)
    local n = comp.count or slotCount()
    return n * cfg.size + (n - 1) * cfg.spacing, cfg.size
end

function comp.size()
    return rowSize(CBar.Cfg("totems"))
end

-- Slots -------------------------------------------------------------------------------------------------------------

local function clearSlot(slot)
    slot.icon:SetAlpha(0)
    slot.icon.cd:Clear()
end

-- Returns true while a totem may stand in the slot (a secret slot counts as active). Whether one stands is not the
-- first value of GetTotemInfo (that only says the slot can be used): see CBar.TotemAlpha.
local function updateSlot(slot)
    local icon = slot.icon
    local have, _, start, duration, tex = guard("classbar.totem.info", GetTotemInfo, slot.index)
    if not CBar.TotemAlpha(icon, slot.index, have, duration) then
        clearSlot(slot)
        return false
    end
    icon.tex:SetTexture(tex)
    local object = type(GetTotemDuration) == "function" and guard("classbar.totem.duration", GetTotemDuration,
        slot.index)
    if object then
        icon.cd:SetCooldownFromDurationObject(object)
    elseif CBar.Number(start) and CBar.Number(duration) then
        icon.cd:SetCooldown(start, duration)
    end
    return true
end

-- Every slot is read on every call, as Blizzard's own display does (TotemFrame.lua, TotemFrameMixin:Update): the
-- event names one slot, and a totem that went without an event of its own would keep icon and timer until the next
-- full pass. changed: the client slot of PLAYER_TOTEM_UPDATE (a plain number) or nil; it only serves the note below.
function comp.update(changed)
    local slots, active = comp.slots, comp.slotActive
    if not slots or comp.previewing then
        return
    end
    local single = CBar.Number(changed)
    local any = false
    for i = 1, #slots do
        local was = active[i]
        active[i] = updateSlot(slots[i])
        -- evidence for the diagnostics page, once per session: a totem was gone although the client announced
        -- another slot (readable values only; a secret slot always counts as active)
        if single and was and not active[i] and slots[i].index ~= changed and not comp.unannounced then
            comp.unannounced = true
            C.LogFailure("classbar.totem.unannounced", "slot " .. slots[i].index .. " empty, event for slot " .. changed)
        end
        any = any or active[i]
    end
    comp.anyActive = any
    CBar.Fade()
end

function comp.idle()
    return comp.anyActive ~= true and not comp.previewing
end

-- Layout and secure buttons (out of combat only) ------------------------------------------------------------------------

local function haveSecure()
    return type(_G.DestroyTotem) == "function"
end

local function makeButton(slot)
    local btn = CreateFrame("Button", "ZenialUIClassBarTotem" .. slot.index, comp.frame, "SecureActionButtonTemplate")
    -- both directions: SecureActionButton_OnClick (SecureTemplates.lua:802) acts on the press when the CVar
    -- ActionButtonUseKeyDown is set and on the release otherwise, so exactly one of the two destroys the totem
    btn:RegisterForClicks("RightButtonUp", "RightButtonDown")
    btn:SetAttribute("type2", "destroytotem")
    btn:SetAttribute("totem-slot2", slot.index)
    slot.btn = btn
    return btn
end

-- The client's countdown number is made for action buttons: on a small totem icon "5 m" is wider than the icon.
local function timerFont(icon, size)
    local cd = icon.cd
    if type(cd.GetCountdownFontString) ~= "function" then
        return
    end
    local ok, fs = pcall(cd.GetCountdownFontString, cd)
    if ok and fs then
        local points = floor(size * 0.4 + 0.5)
        D.font(fs, "number", points < 9 and 9 or points, "theme")
    end
end

-- Sizes and positions everything; the caller makes sure the player is out of combat.
function comp.applyLayout()
    local cfg = CBar.Cfg("totems")
    local row = comp.frame
    local w, h = rowSize(cfg)
    row:SetSize(w, h)
    local destroy = cfg.destroyOnRightClick == true and haveSecure()
    for i = 1, #comp.slots do
        local slot = comp.slots[i]
        local x = (i - 1) * (cfg.size + cfg.spacing)
        slot.icon:SetSize2(cfg.size)
        timerFont(slot.icon, cfg.size)
        slot.icon:ClearAllPoints()
        slot.icon:SetPoint("TOPLEFT", row, "TOPLEFT", x, 0)
        slot.back:ClearAllPoints()
        slot.back:SetPoint("TOPLEFT", row, "TOPLEFT", x, 0)
        slot.back:SetSize(cfg.size, cfg.size)
        if destroy and not slot.btn then
            makeButton(slot)
        end
        local btn = slot.btn
        if btn then
            btn:ClearAllPoints()
            btn:SetPoint("TOPLEFT", row, "TOPLEFT", x, 0)
            btn:SetSize(cfg.size, cfg.size)
            btn:SetFrameLevel(slot.icon:GetFrameLevel() + 8)
            btn:SetAttribute("type2", destroy and "destroytotem" or nil)
            btn:SetShown(destroy)
        end
    end
end

-- Cheap parts that may change in combat.
function comp.style()
    local cfg = CBar.Cfg("totems")
    if not comp.slots then
        return
    end
    for i = 1, #comp.slots do
        local slot = comp.slots[i]
        local r, g, b = D.color(ELEMENT_COLOR[slot.index] or "muted")
        slot.back:SetColorTexture(r, g, b, 0.22)
        slot.icon.cd:SetHideCountdownNumbers(not cfg.showTimer)
    end
end

-- Structural change (size, spacing, destroy switch): protected children, so after combat.
function comp.relayout()
    E.AfterCombat("zui_classbar_totem_layout", function()
        if comp.frame then
            comp.applyLayout()
            CBar.Changed()
        end
    end)
end

function comp.create(parent)
    local n = slotCount()
    local row = CreateFrame("Frame", nil, parent)
    row:SetPoint("TOP", parent, "TOP", 0, 0)
    comp.frame, comp.count = row, n
    comp.slots, comp.slotActive = {}, {}
    local order = slotOrder(n)
    local cfg = CBar.Cfg("totems")
    for i = 1, n do
        local slot = { index = order[i] }
        slot.back = row:CreateTexture(nil, "BACKGROUND")
        slot.icon = D.icon(row, cfg.size)
        slot.icon:SetAlpha(0)
        if slot.icon.cd.SetReverse then
            -- like the buffs and Blizzard's totem buttons: the time that has passed is dark
            slot.icon.cd:SetReverse(true)
        end
        if ns.TotemRange then
            -- a child of the icon: it fades with it, so a slot without a totem shows no outline
            slot.mark = ns.TotemRange.NewMark(slot.icon, slot.index)
        end
        comp.slots[i] = slot
        comp.slotActive[i] = false
    end
    comp.applyLayout()
end

-- Editor and preview: two totems with timers. Only alpha, texture and swipe change.
function comp.preview(on)
    if not comp.slots then
        return
    end
    comp.previewing = on == true
    if not on then
        comp.update()
        return
    end
    for i = 1, #comp.slots do
        local icon = comp.slots[i].icon
        if PREVIEW_ICONS[i] then
            icon:SetAlpha(1)
            icon.tex:SetTexture(PREVIEW_ICONS[i])
            icon.cd:SetCooldown(GetTime() - 20 * i, 120)
        else
            clearSlot(comp.slots[i])
        end
    end
end
