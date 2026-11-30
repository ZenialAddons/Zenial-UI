local ADDON, ns = ...

-- The ring on the screen (insecure drawing only; it decides nothing, the choice is made by the snippet of Secure.lua).
-- Nothing exists before the first press: the frames are built on the first RV.Show. While the ring is visible an OnUpdate
-- moves the highlight (same maths as the snippet: RX.Pick) and BAG_UPDATE_DELAYED / SPELL_UPDATE_COOLDOWN refresh the icons;
-- hidden, neither runs. Cooldowns follow Modules/ActionBars/Cooldown.lua: duration objects, isActive is never secret,
-- no value is compared or computed.

local C, E, D = ns.C, ns.E, ns.D
local RS, RA, RX = ns.RadialStore, ns.RadialActions, ns.RadialSecure

local RV = {}
ns.RadialView = RV

local RADIUS, ICON = 70, 40
local DIM = 0.6
local NAME = "ZenialUIRadialRing"
local KEY_CD = "radial.cooldown"
local KEY_ITEM_CD = "radial.cooldown.item"
local KEY_MOUNT = "radial.mountspell"

local sin, cos, rad = math.sin, math.cos, math.rad

RV.frame = nil -- built on the first Show

local state = { n = nil, ox = 0, oy = 0 }

-- Cooldown ---------------------------------------------------------------------------------------------------------------

local function spellCooldown(cd, spellID)
    local info = C_Spell.GetSpellCooldown(spellID)
    if C_Spell.GetSpellCooldownDuration then
        if info and info.isActive then
            cd.zuiOn = true
            cd:SetCooldownFromDurationObject(C_Spell.GetSpellCooldownDuration(spellID), true)
        elseif cd.zuiOn then
            cd.zuiOn = false
            cd:Clear()
        end
        return true
    end
    if type(info) == "table" and type(info.startTime) == "number" and type(info.duration) == "number" then
        cd:SetCooldown(info.startTime, info.duration) -- (0, 0) clears it, no comparison needed
    end
    return true
end

local function itemCooldown(cd, itemID)
    local start, duration = C_Item.GetItemCooldown(itemID)
    -- a secret start/duration cannot be drawn with SetCooldown: no swipe then (and nothing is compared)
    if type(start) == "number" and type(duration) == "number" and not C.secret(start) and not C.secret(duration) then
        cd:SetCooldown(start, duration)
    end
    return true
end

local function mountSpell(id)
    if C_MountJournal and C_MountJournal.GetMountInfoByID then
        local _, spellID = C_MountJournal.GetMountInfoByID(id)
        return spellID
    end
end

local function updateCooldown(f, entry)
    local kind = entry and entry.kind
    if kind == "spell" and C_Spell and C_Spell.GetSpellCooldown then
        C.guard(KEY_CD, spellCooldown, f.cd, entry.id)
    elseif kind == "mount" and C_Spell and C_Spell.GetSpellCooldown then
        local spellID = C.guard(KEY_MOUNT, mountSpell, entry.id)
        if spellID then
            C.guard(KEY_CD, spellCooldown, f.cd, spellID)
        end
    elseif kind == "item" and C_Item and C_Item.GetItemCooldown then
        C.guard(KEY_ITEM_CD, itemCooldown, f.cd, entry.id)
    elseif f.cd.zuiOn then
        f.cd.zuiOn = false
        f.cd:Clear()
    end
end

-- Frames -----------------------------------------------------------------------------------------------------------------

local function cursorPosition()
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    return x / scale, y / scale
end

local function entryFrame(ring, i)
    local f = ring.entries[i]
    if not f then
        f = CreateFrame("Frame", nil, ring)
        f:SetSize(ICON, ICON)
        f.panel = D.panel(f, { surface = "raised" })
        f.tex = f:CreateTexture(nil, "ARTWORK")
        f.tex:SetPoint("TOPLEFT", f, "TOPLEFT", 3, -3)
        f.tex:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
        f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        f.cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
        f.cd:SetAllPoints(f.tex)
        if f.cd.SetDrawEdge then f.cd:SetDrawEdge(false) end
        if f.cd.SetDrawBling then f.cd:SetDrawBling(false) end
        f.count = D.text(f, "strong", "tiny")
        f.count:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
        ring.entries[i] = f
    end
    return f
end

local function setLabel(ring, idx)
    local info = idx and ring.infos[idx]
    ring.label:SetText(info and info.label or "")
end

local function highlight(ring, idx)
    if ring.selected == idx then
        return
    end
    ring.selected = idx
    local r, g, b = D.color("accent")
    for i = 1, ring.slots do
        local f = ring.entries[i]
        if i == idx then
            f.panel:SetBorderColor(r, g, b, 1)
            f:SetAlpha(1)
        else
            f.panel:SetBorderColor(nil)
            f:SetAlpha(DIM)
        end
    end
    setLabel(ring, idx)
end

local function onUpdate(ring)
    local x, y = cursorPosition()
    highlight(ring, (RX.Pick(x - state.ox, y - state.oy, ring.slots)))
end

local function buildRing()
    local ring = CreateFrame("Frame", NAME, UIParent)
    ring:SetFrameStrata("FULLSCREEN_DIALOG")
    ring:EnableMouse(false)
    ring:SetSize(RADIUS * 2 + ICON, RADIUS * 2 + ICON)
    ring.entries, ring.infos, ring.list, ring.slots = {}, {}, {}, 0
    ring.label = D.text(ring, "strong", "small")
    ring.label:SetPoint("CENTER", ring, "CENTER", 0, 0)
    ring:SetScript("OnUpdate", onUpdate)
    ring:Hide()
    return ring
end

-- Icon, grey, count and cooldown of one slot from the entry's display info.
local function paint(ring, i)
    local f = ring.entries[i]
    local entry = ring.list[i]
    if not entry then
        ring.infos[i] = nil
        f:Hide()
        return
    end
    local info = RA.Info(entry)
    ring.infos[i] = info
    f.tex:SetTexture(info.icon)
    if info.coords then
        f.tex:SetTexCoord(info.coords[1], info.coords[2], info.coords[3], info.coords[4])
    else
        f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end
    f.tex:SetDesaturated(info.missing == true or info.usable == false)
    f.count:SetText(entry.kind == "item" and info.count or "")
    updateCooldown(f, entry)
    f:Show()
end

local function refreshVisible()
    local ring = RV.frame
    if ring and ring:IsShown() then
        for i = 1, ring.slots do
            paint(ring, i)
        end
        setLabel(ring, ring.selected)
    end
end

-- Public -----------------------------------------------------------------------------------------------------------------

function RV.Hide()
    local ring = RV.frame
    if ring then
        E.Off("BAG_UPDATE_DELAYED", refreshVisible)
        E.Off("SPELL_UPDATE_COOLDOWN", refreshVisible)
        ring:Hide()
        ring.selected = nil
    end
    state.n = nil
end

-- Plain frames, so this is allowed in combat. A ring without an entry in its visible slots draws nothing.
function RV.Show(n)
    local data = RX.shown[n] -- the copy the vault holds: the ring shows what the button fires, also after a change in combat
    if not data or not data.slots or data.slots < 1 then
        RV.Hide()
        return
    end
    local slots = data.slots
    local ring = RV.frame
    if not ring then
        ring = buildRing()
        RV.frame = ring
    end
    state.n = n
    state.ox, state.oy = cursorPosition()
    ring:ClearAllPoints()
    ring:SetPoint("CENTER", UIParent, "BOTTOMLEFT", state.ox, state.oy)
    for i = 1, #ring.entries do
        ring.entries[i]:Hide()
    end
    ring.slots = slots
    for i = 1, slots do
        local f = entryFrame(ring, i)
        local angle = rad((i - 1) * 360 / slots)
        f:ClearAllPoints()
        f:SetPoint("CENTER", ring, "CENTER", RADIUS * sin(angle), RADIUS * cos(angle))
        ring.list[i] = data.entries[i]
        paint(ring, i)
    end
    ring.selected = false -- forces the first highlight pass
    highlight(ring, nil)
    ring:Show()
    E.On("BAG_UPDATE_DELAYED", refreshVisible, "radial.view")
    E.On("SPELL_UPDATE_COOLDOWN", refreshVisible, "radial.view")
end

-- Cooldown, count and grey of the shown ring; nothing happens while it is hidden.
function RV.Refresh(n)
    if state.n and (n == nil or n == state.n) then
        refreshVisible()
    end
end

RX.onPress = function(n) RV.Show(n) end
RX.onRelease = function(n) if n == state.n then RV.Hide() end end
RX.onCancel = function(n) if n == state.n then RV.Hide() end end
