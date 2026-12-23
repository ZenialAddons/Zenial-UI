local ADDON, ns = ...

local C, D, Perf, Anim, AB = ns.C, ns.D, ns.Perf, ns.Anim, ns.AB

local k = Perf.k
AB.colorRev = 0

-- What a button shows. The update functions below are plain code over plain values: the only values that may be
-- secret in combat are the display count (handed straight to SetText) and the cooldown (see Cooldown.lua). Range
-- and usability are documented as never secret, and are still checked before they are used.

AB.list = {}       -- every active button (enabled bar, index within the button count)
AB.rangeTint = true -- shared setting, copied by AB.ApplyShared
AB.grid = false    -- the cursor holds something that can be placed: empty slots show
AB.preview = false -- the layout editor is open: empty slots show

local list = AB.list
local secret = C.secret
local px = ns.Pixel.px

-- Colours --------------------------------------------------------------------------------------------------------------

local RANGE = { 0.8, 0.1, 0.1 }
local NO_POWER = { 0.5, 0.5, 1.0 }
local UNUSABLE = { 0.4, 0.4, 0.4 }

-- Icon tint by priority: out of range, out of power, not usable, normal.
function AB.PaintIcon(b)
    local code
    if b.zuiRangeOut then
        code = 3
    elseif b.zuiNoPower then
        code = 2
    elseif b.zuiUnusable then
        code = 1
    else
        code = 0
    end
    if b.zuiTint == code then
        return
    end
    b.zuiTint = code
    local tex = b.zuiTex
    if code == 3 then
        tex:SetVertexColor(RANGE[1], RANGE[2], RANGE[3])
        tex:SetDesaturated(false)
    elseif code == 2 then
        tex:SetVertexColor(NO_POWER[1], NO_POWER[2], NO_POWER[3])
        tex:SetDesaturated(false)
    elseif code == 1 then
        tex:SetVertexColor(UNUSABLE[1], UNUSABLE[2], UNUSABLE[3])
        tex:SetDesaturated(true)
    else
        tex:SetVertexColor(1, 1, 1)
        tex:SetDesaturated(false)
    end
end

-- Border and glow ------------------------------------------------------------------------------------------------------

local function setBorder(bf, key, r, g, b, a)
    if bf.zuiKey == key then
        return
    end
    bf.zuiKey = key
    if not key then
        bf.top:Hide()
        bf.bottom:Hide()
        bf.left:Hide()
        bf.right:Hide()
        return
    end
    bf.top:SetColorTexture(r, g, b, a)
    bf.bottom:SetColorTexture(r, g, b, a)
    bf.left:SetColorTexture(r, g, b, a)
    bf.right:SetColorTexture(r, g, b, a)
    bf.top:Show()
    bf.bottom:Show()
    bf.left:Show()
    bf.right:Show()
end

local function setGlow(b, on)
    local host = b.zuiGlowHost
    if on then
        local glow = b.zuiGlow
        if not glow then
            glow = D.glow(host)
            b.zuiGlow = glow
            glow:SetColor(D.color("accent"))
        end
        glow:Show()
        host:Show()
        Anim.pulse(host, true)
    elseif b.zuiGlow then
        b.zuiGlow:Hide()
        Anim.pulse(host, false)
    end
end

-- Border priority: proc (without glow), current action, equipped item. A proc with the glow knob shows the
-- glow instead and leaves the border to the other states. An ability that pays off now (Ready.lua) looks like a proc.
-- The mark of the active slot in a design that has one (params.activeNotch): one texture on the overlay of the state border (above
-- the accent edge, it pulses with it), made on the first active state and then only shown, hidden, given another file or another
-- place. The accent edge stays as it is. A file name lies on the bottom right quarter (ZENIAL Signature: the gold corner notch); a
-- table { texture, area = "right" } on the right half (Horde, Alliance: the mark at the middle of the right edge, clear of the key
-- binding at the top and the count at the bottom).
local function paintNotch(b, on)
    local tex = b.zuiNotch
    local file, right
    if on then
        local VD = ns.VisualDesigns
        local view = VD and VD.ViewFor()
        local spec = view and view.params and view.params.activeNotch or nil
        if type(spec) == "table" then
            file, right = spec.texture, spec.area == "right"
        else
            file, right = spec, false
        end
    end
    if not file then
        if tex then
            tex:Hide()
        end
        return
    end
    if not tex then
        tex = b.zuiBf:CreateTexture(nil, "OVERLAY", nil, 6)
        b.zuiNotch = tex
    end
    if tex.zuiRight ~= right then
        tex.zuiRight = right
        tex:ClearAllPoints()
        tex:SetPoint("TOPLEFT", b, right and "TOP" or "CENTER", 0, 0) -- the right half, or the bottom right quarter
        tex:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
    end
    if tex.zuiFile ~= file then
        tex.zuiFile = file
        tex:SetTexture(file)
    end
    tex:Show()
end

function AB.PaintState(b)
    local bf = b.zuiBf
    local proc = b.zuiProc == true or b.zuiReady == true
    local glowOn = proc and k.glow == true
    local staticProc = proc and not glowOn
    local kind, r, g, bl, a
    if staticProc or b.zuiCurrent then
        kind = 1
        r, g, bl = D.color("accent")
        a = 1
    elseif b.zuiEquipped then
        kind = 2
        r, g, bl = D.color("success")
        a = 0.9
    end
    -- the colour revision makes a theme change repaint an unchanged state
    setBorder(bf, kind and (kind + AB.colorRev * 10) or false, r, g, bl, a)
    if b.zuiCurrent or b.zuiNotch then
        paintNotch(b, b.zuiCurrent == true)
    end
    Anim.pulse(bf, kind == 1 and b.zuiFlash == true)
    if glowOn or b.zuiGlow then
        setGlow(b, glowOn)
    end
end

-- Contents -----------------------------------------------------------------------------------------------------------

function AB.UpdateEmpty(b)
    local show = AB.SlotShown(b)
    b.zuiBg:SetAlpha(show and 1 or 0)
    AB.FamilyButton(b) -- the design setting goes with the background
    local bar = b.zuiBar
    if bar and bar.n == 1 then
        AB.FamilyBarFollow(bar) -- the end pieces sit at the outermost visible buttons
    end
end

function AB.UpdateTexts(b)
    local cfg = AB.Cfg(b.zuiBar.n)
    if not cfg then
        return
    end
    local ov, slot = b.zuiOv, b.slot
    local has = b.zuiHas
    local key = has and b.zuiKeyText or nil
    if cfg.showHotkeys and key and key ~= "" then
        ov.hot:SetText(key)
        ov.hot:Show()
    else
        ov.hot:SetText("")
    end
    if cfg.showMacroNames and has and C_ActionBar.UsesActionText(slot) then
        ov.name:SetText(C_ActionBar.GetActionText(slot) or "")
    else
        ov.name:SetText("")
    end
    AB.UpdateCount(b)
end

-- The count may be a secret string in combat; it only goes to SetText.
function AB.UpdateCount(b)
    local count = b.zuiOv.count
    local cfg = AB.Cfg(b.zuiBar.n)
    if b.zuiHas and cfg and cfg.showCount then
        count:SetText(C_ActionBar.GetActionDisplayCount(b.slot))
    else
        count:SetText("")
    end
end

-- The spell behind the slot, for the proc map. Spells and macros that cast a spell, as on Blizzard's buttons
-- (ActionButton.lua: GetActionInfo, then id == spellID).
local function spellOf(slot)
    if type(GetActionInfo) == "function" then
        local kind, id, sub = GetActionInfo(slot)
        if (kind == "spell" or (kind == "macro" and sub == "spell")) and type(id) == "number" and not secret(id) then
            return id
        end
        return nil
    end
    local id = C_ActionBar.GetSpell(slot)
    if type(id) == "number" and not secret(id) then
        return id
    end
end

local function keySpell(b)
    local id = C.guard("actionbars.spell", spellOf, b.slot)
    if id ~= b.zuiSpell then
        if b.zuiSpell then
            AB.dropFrom(AB.spellMap, b.zuiSpell, b)
        end
        b.zuiSpell = id
        if id then
            AB.addTo(AB.spellMap, id, b)
        end
    end
end

-- The renew mark: a pulsing border round the button in the info colour, with a glow while the performance profile has one.
local REFRESH_EDGE = 2

local function refreshEdges(host)
    local w = px(REFRESH_EDGE)
    local top, bottom, left, right = host:CreateTexture(nil, "OVERLAY"), host:CreateTexture(nil, "OVERLAY"),
        host:CreateTexture(nil, "OVERLAY"), host:CreateTexture(nil, "OVERLAY")
    top:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
    top:SetPoint("TOPRIGHT", host, "TOPRIGHT", 0, 0)
    top:SetHeight(w)
    bottom:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", 0, 0)
    bottom:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    bottom:SetHeight(w)
    left:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
    left:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", 0, 0)
    left:SetWidth(w)
    right:SetPoint("TOPRIGHT", host, "TOPRIGHT", 0, 0)
    right:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
    right:SetWidth(w)
    host.edges = { top, bottom, left, right }
    host.glow = D.glow(host)
end

function AB.PaintRefresh(b)
    local host = b.zuiRefreshHost
    if not host then
        return
    end
    if b.zuiRefresh then
        if not host.edges then
            refreshEdges(host)
        end
        local r, g, bl = D.color("info")
        for _, edge in ipairs(host.edges) do
            edge:SetColorTexture(r, g, bl, 1)
            edge:Show()
        end
        host.glow:SetColor(r, g, bl, 1)
        host.glow:Show()
        host:Show()
        Anim.pulse(host, true)
    else
        Anim.pulse(host, false)
        host:Hide()
    end
end

function AB.UpdateRefresh(b)
    local R = ns.Dots and ns.Dots.Refresh
    local on = false
    if R and b.zuiSpell and b.zuiHas and R.Any() then
        on = R.Matches(b.zuiSpell) == true
    end
    if b.zuiRefresh ~= on and (on or b.zuiRefresh) then
        b.zuiRefresh = on
        AB.PaintRefresh(b)
    end
end

function AB.UpdateRefreshAll()
    for i = 1, #list do
        AB.UpdateRefresh(list[i])
    end
end

function AB.UpdateProc(b)
    local id = b.zuiSpell
    local on = false
    if id and b.zuiHas then
        on = C.guard("actionbars.overlay", C_SpellActivationOverlay.IsSpellOverlayed, id) == true
    end
    if b.zuiProc ~= on then
        b.zuiProc = on
        AB.PaintState(b)
    end
end

function AB.SetProc(b, on)
    if b.zuiProc ~= on then
        b.zuiProc = on
        AB.PaintState(b)
    end
end

function AB.UpdateUsable(b)
    local usable, lacking = C_ActionBar.IsUsableAction(b.slot)
    if secret(usable) or secret(lacking) then
        return
    end
    local noPower = usable ~= true and lacking == true
    local unusable = usable ~= true and not noPower
    if b.zuiNoPower ~= noPower or b.zuiUnusable ~= unusable then
        b.zuiNoPower, b.zuiUnusable = noPower, unusable
        AB.PaintIcon(b)
    end
end

function AB.SetRange(b, out)
    if b.zuiRangeOut ~= out then
        b.zuiRangeOut = out
        AB.PaintIcon(b)
    end
end

-- Initial range state of a slot (the update event only reports changes).
local function readRange(b)
    local shared = AB.Shared()
    if not (shared and shared.rangeTint) or not b.zuiHas then
        return false
    end
    local inRange = C.guard("actionbars.range.read", C_ActionBar.IsActionInRange, b.slot)
    return inRange == false
end

function AB.RefreshRange(b)
    AB.SetRange(b, readRange(b))
end

function AB.UpdateState(b)
    local slot = b.slot
    local current = C_ActionBar.IsCurrentAction(slot) == true or C_ActionBar.IsAutoRepeatAction(slot) == true
    local equipped = C_ActionBar.IsEquippedAction(slot) == true
    local flash = current and (C_ActionBar.IsAutoRepeatAction(slot) == true or C_ActionBar.IsAttackAction(slot) == true)
    if b.zuiCurrent ~= current or b.zuiEquipped ~= equipped or b.zuiFlash ~= flash then
        b.zuiCurrent, b.zuiEquipped, b.zuiFlash = current, equipped, flash
        AB.PaintState(b)
    end
end

-- Everything for one button; used when its slot changes, on login and after paging.
function AB.RefreshButton(b)
    local slot = b.slot
    if not slot or not b.zuiActive then
        return
    end
    local has = C_ActionBar.HasAction(slot) == true
    b.zuiHas = has
    local texture = has and C_ActionBar.GetActionTexture(slot) or nil
    if texture then
        b.zuiTex:SetTexture(texture)
        b.zuiTex:Show()
    else
        b.zuiTex:Hide()
    end
    keySpell(b)
    if b.zuiKeyText == nil then
        -- the key text only changes with the bindings (AB.UpdateHotkeys), not with every refresh
        b.zuiKeyText = AB.KeyText(b)
    end
    if has then
        AB.UpdateUsable(b)
        AB.UpdateState(b)
        b.zuiRangeOut = readRange(b)
        AB.UpdateCooldown(b)
    else
        b.zuiNoPower, b.zuiUnusable, b.zuiRangeOut = false, false, false
        b.zuiCurrent, b.zuiEquipped, b.zuiFlash = false, false, false
        b.zuiCdOn = false
        b.zuiCd:Clear()
    end
    AB.PaintIcon(b)
    AB.UpdateProc(b)
    AB.UpdateRefresh(b)
    AB.Ready.Update(b)
    AB.PaintState(b)
    AB.UpdateTexts(b)
    AB.UpdateEmpty(b)
end

function AB.RefreshAll()
    for i = 1, #list do
        if list[i].zuiBar.shown then
            AB.RefreshButton(list[i])
        end
    end
end

-- Passes: one per frame at most, plain loops without allocation ------------------------------------------------------

local function shown(b)
    return b.zuiBar.shown
end

function AB.UsablePass()
    for i = 1, #list do
        local b = list[i]
        if b.zuiHas and shown(b) then
            AB.UpdateUsable(b)
        end
    end
end

function AB.CooldownPass()
    for i = 1, #list do
        local b = list[i]
        if b.zuiHas and shown(b) then
            AB.UpdateCooldown(b)
        end
    end
end

function AB.StatePass()
    for i = 1, #list do
        local b = list[i]
        if b.zuiHas and shown(b) then
            AB.UpdateState(b)
            AB.UpdateCount(b)
        end
    end
end

-- A slot changed content (ACTIONBAR_SLOT_CHANGED); slot 0 means all of them.
function AB.SlotChanged(slot)
    if secret(slot) or type(slot) ~= "number" then
        return
    end
    if slot == 0 then
        AB.RefreshAll()
        return
    end
    local buttons = AB.slotMap[slot]
    if buttons then
        for i = 1, #buttons do
            -- a hidden bar refreshes when it is shown again (its OnShow)
            if buttons[i].zuiBar.shown then
                AB.RefreshButton(buttons[i])
            end
        end
    end
end

function AB.RangeChanged(slot, inRange, checksRange)
    if secret(slot) or secret(inRange) or secret(checksRange) then
        return
    end
    local buttons = AB.slotMap[slot]
    if not buttons then
        return
    end
    local out = AB.rangeTint and checksRange == true and inRange == false
    for i = 1, #buttons do
        AB.SetRange(buttons[i], out)
    end
end

-- The glow knob or the theme changed: border colours and glow are recomputed.
local function restyle(b)
    b.zuiTint = nil
    AB.StyleButton(b)
    AB.PaintIcon(b)
    if b.zuiGlow then
        b.zuiGlow:SetColor(D.color("accent"))
    end
    AB.PaintState(b)
end

function AB.RestyleAll()
    AB.colorRev = AB.colorRev + 1
    for i = 1, #list do
        restyle(list[i])
    end
    AB.RestyleSpecial(restyle)
    AB.FamilyBars()
end

-- Cursor and tooltip ---------------------------------------------------------------------------------------------------

local function showTooltip(b)
    if type(GameTooltip_SetDefaultAnchor) == "function" then
        GameTooltip_SetDefaultAnchor(GameTooltip, b)
    else
        GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    end
    GameTooltip:SetAction(b.slot)
end

function AB.OnButtonEnter(b)
    AB.Hover(b.zuiBar, true)
    if b.zuiHas and b.slot then
        C.guard("actionbars.tooltip", showTooltip, b)
    end
end

function AB.OnButtonLeave(b)
    if GameTooltip:GetOwner() == b then
        GameTooltip:Hide()
    end
    AB.HoverLeft(b.zuiBar)
end

-- Called by AB.SetActive.
function AB.ListAdd(b)
    for i = 1, #list do
        if list[i] == b then
            return
        end
    end
    list[#list + 1] = b
end

function AB.ListRemove(b)
    for i = 1, #list do
        if list[i] == b then
            table.remove(list, i)
            return
        end
    end
end
