local ADDON, ns = ...

local C, E, AB, L = ns.C, ns.E, ns.AB, ns.L

local floor, max, min = math.floor, math.max, math.min

-- The pet bar and the stance bar share this file: one secure header per bar (SecureHandlerStateTemplate, visibility
-- through a state driver), ten buttons created in advance, a layout item, key bindings mirrored with override
-- bindings, Blizzard's bar silenced through ns.Blizz.Silence after the own bar passed the self-check. What differs
-- (secure attributes, data, display) lives in PetBar.lua and StanceBar.lua and is plugged into AB.SPECIAL[key]:
--   spec.available()      the bar can exist (the stance bar needs at least one form)
--   spec.countNow()       the number of buttons the bar shows
--   spec.secure(b, i)     secure attributes and clicks of one button (out of combat)
--   spec.secureOk(b, i)   the attributes are in place (self-check)
--   spec.decorate(b)      extra drawn parts of a button (out of combat)
--   spec.afterLayout(bar) work after the buttons were placed (out of combat)
--   spec.refresh(bar)     full display update of the bar (combat safe: regions and non-protected children only)
--   spec.tooltip(b)       fills the tooltip
--   spec.activated(bar)   the bar became active (events that only this bar needs)
-- The buttons of these bars are kept out of AB.list (the main bars' passes) and live in AB.specialList.

local specialList = {}
AB.specialList = specialList
AB.blizzardSpecial = {} -- key -> true once Blizzard's bar was silenced
AB.specialsChecked = false -- the self-check passed (set by AB.SelfCheck's caller)

local function specialBar(key)
    local specials = AB.specials
    for i = 1, #specials do
        if specials[i].key == key then
            return specials[i]
        end
    end
end
AB.SpecialBar = specialBar

-- Visibility drivers -----------------------------------------------------------------------------------------------------
-- Macro conditionals are evaluated by the client and are not in the Blizzard UI source (API_CAPABILITIES B1, marker c):
-- this table is the one place that names them. [pet]: the player has a pet. [overridebar], [vehicleui],
-- [possessbar]: the client shows another bar instead of the stance bar (Blizzard's StanceBarMixin:ShouldShow).
local PET = "[pet]"
local OTHER_BAR = "[overridebar][vehicleui][possessbar] hide; "

local DRIVERS = {
    petbar = {
        always = PET .. " show; hide",
        combat = "[pet,combat] show; hide",
        nocombat = "[pet,nocombat] show; hide",
        mouseover = PET .. " show; hide", -- the alpha does the hiding, a protected frame cannot follow the mouse
        hidden = "hide",
    },
    stancebar = {
        always = OTHER_BAR .. "show",
        combat = OTHER_BAR .. "[combat] show; hide",
        nocombat = OTHER_BAR .. "[combat] hide; show",
        mouseover = OTHER_BAR .. "show",
        hidden = "hide",
    },
}

function AB.SpecialDriver(key, mode)
    local set = DRIVERS[key]
    return set[mode] or set.always
end

-- Geometry and layout -----------------------------------------------------------------------------------------------------

local function holderSpec(spec, w, h)
    local place = spec.place
    return {
        title = AB.SpecialTitle(spec.key), group = "actionbars", size = { w, h },
        default = { point = place.point, anchor = place.anchor, x = place.x, y = place.y },
        protected = true,
    }
end

local function countOf(spec)
    return max(1, min(spec.max, spec.countNow()))
end

-- Buttons ---------------------------------------------------------------------------------------------------------------------

local function showTip(b)
    if type(GameTooltip_SetDefaultAnchor) == "function" then
        GameTooltip_SetDefaultAnchor(GameTooltip, b)
    else
        GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    end
    b.zuiBar.spec.tooltip(b)
end

local function onEnter(self)
    self.zuiOv.hl:Show()
    AB.Hover(self.zuiBar)
    if self.zuiHas then
        C.guard(self.zuiBar.spec.tipKey, showTip, self)
    end
end

local function onLeave(self)
    self.zuiOv.hl:Hide()
    self.zuiOv.press:Hide()
    if GameTooltip:GetOwner() == self then
        GameTooltip:Hide()
    end
    AB.HoverLeft(self.zuiBar)
end

local function onDown(self)
    -- only a real mouse press shows the press layer; key bindings may never deliver the matching release
    if self:IsMouseOver() then
        self.zuiOv.press:Show()
    end
end

local function onUp(self)
    self.zuiOv.press:Hide()
end

-- Out of combat only.
local function newButton(bar, index)
    local spec = bar.spec
    local b = CreateFrame("CheckButton", spec.button .. index, bar.header, "SecureActionButtonTemplate")
    b.zuiBar, b.zuiIndex = bar, index
    b:SetID(index)
    spec.secure(b, index)
    AB.BuildLook(b)
    b.zuiOv.name:SetText("")
    b.zuiOv.count:SetText("")
    if spec.decorate then
        spec.decorate(b)
    end
    b:HookScript("OnEnter", onEnter)
    b:HookScript("OnLeave", onLeave)
    b:HookScript("OnMouseDown", onDown)
    b:HookScript("OnMouseUp", onUp)
    AB.StyleButton(b)
    return b
end

-- Active means: the bar is enabled, the index is within the button count, and the module is not passive.
local function setActive(b, active)
    active = active == true
    if b.zuiActive == active then
        return
    end
    b.zuiActive = active
    if active then
        specialList[#specialList + 1] = b
    else
        for i = 1, #specialList do
            if specialList[i] == b then
                table.remove(specialList, i)
                break
            end
        end
    end
end

local function activate(bar, on)
    local count = bar.count
    for i = 1, #bar.buttons do
        setActive(bar.buttons[i], on and i <= count and not AB.passive)
    end
end

function AB.SpecialTexts(b)
    local cfg = AB.Cfg(b.zuiBar.key)
    local ov = b.zuiOv
    local key = b.zuiHas and b.zuiKeyText or nil
    if cfg and cfg.showHotkeys and key and key ~= "" then
        ov.hot:SetText(key)
        ov.hot:Show()
    else
        ov.hot:SetText("")
    end
end

-- Whether the slot shows its background: a slot with content, or any slot while the editor is open.
function AB.SpecialEmpty(b)
    b.zuiBg:SetAlpha((b.zuiHas or AB.preview) and 1 or 0)
    if b.zuiTextHas ~= b.zuiHas then
        b.zuiTextHas = b.zuiHas -- the hotkey text only shows on a slot with content
        AB.SpecialTexts(b)
    end
end

-- Shared display helpers of both bars (combat safe: regions and non-protected children only) -----------------------------------

local secret = C.secret

-- A boolean from the client that may be absent, 0/1 or secret: only a plain true counts.
function AB.Flag(v)
    if v == nil or secret(v) then
        return false
    end
    return v == true or v == 1
end

function AB.SetCurrent(b, active, flash)
    if b.zuiCurrent ~= active or b.zuiFlash ~= flash then
        b.zuiCurrent, b.zuiFlash = active, flash
        AB.PaintState(b)
    end
end

function AB.SetUnusable(b, unusable)
    if b.zuiUnusable ~= unusable then
        b.zuiUnusable = unusable
        AB.PaintIcon(b)
    end
end

function AB.ClearSpecialCooldown(b)
    if b.zuiCdOn then
        b.zuiCdOn = false
        b.zuiCdStart, b.zuiCdDur = nil, nil
        b.zuiCd:Clear()
    end
end

-- start, duration, enable as the old cooldown functions return them. Cooldown:SetCooldown refuses secret values, so
-- a secret one shows no swipe at all.
function AB.PlainCooldown(b, start, duration, enable)
    if secret(start) or secret(duration) or secret(enable) then
        AB.ClearSpecialCooldown(b)
        return
    end
    if type(start) == "number" and type(duration) == "number" and enable ~= 0 and enable ~= false and enable ~= nil
        and duration > 0 and start > 0 then
        if b.zuiCdStart ~= start or b.zuiCdDur ~= duration then
            b.zuiCdStart, b.zuiCdDur = start, duration
            b.zuiCd:SetCooldown(start, duration)
        end
        b.zuiCdOn = true
    else
        AB.ClearSpecialCooldown(b)
    end
end

-- Creation, layout, visibility ------------------------------------------------------------------------------------------------

local function onShow(self)
    local bar = self.zuiBar
    bar.shown = true
    bar.spec.refresh(bar)
end

local function onHide(self)
    self.zuiBar.shown = false
end

-- Out of combat only.
local function create(spec)
    local cfg = AB.Cfg(spec.key)
    local _, _, _, _, w, h = AB.Geometry(cfg, countOf(spec))
    local bar = { n = spec.key, key = spec.key, spec = spec, buttons = {}, count = 0, rev = 0, shown = true }
    bar.holder = ns.Layout.Register(spec.key, holderSpec(spec, w, h))
    local header = CreateFrame("Frame", spec.header, bar.holder, "SecureHandlerStateTemplate")
    header.zuiBar = bar
    bar.header = header
    header:HookScript("OnShow", onShow)
    header:HookScript("OnHide", onHide)
    AB.specials[#AB.specials + 1] = bar
    return bar
end

-- Buttons, positions and sizes. Out of combat only.
function AB.LayoutSpecial(bar)
    local spec = bar.spec
    local cfg = AB.Cfg(bar.key)
    local size, gap, cols, rows, w, h, count = AB.Geometry(cfg, countOf(spec))
    bar.size, bar.gap, bar.cols, bar.rows, bar.w, bar.h, bar.count = size, gap, cols, rows, w, h, count
    for i = #bar.buttons + 1, spec.max do
        bar.buttons[i] = newButton(bar, i)
    end
    local header = bar.header
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", bar.holder, "TOPLEFT", 0, 0)
    header:SetSize(w, h)
    for i = 1, #bar.buttons do
        local b = bar.buttons[i]
        if i <= count then
            local col, row = (i - 1) % cols, floor((i - 1) / cols)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", header, "TOPLEFT", col * (size + gap), -row * (size + gap))
            b:SetSize(size, size)
            b.zuiSize = size
            b:Show()
            AB.StyleButton(b)
        else
            b:Hide()
        end
    end
    if spec.afterLayout then
        spec.afterLayout(bar)
    end
    -- the layout item reports the bar's size, so the editor overlay matches the buttons
    ns.Layout.Register(spec.key, holderSpec(spec, w, h))
    bar.rev = bar.rev + 1
end

-- The state driver of the header: the preview shows the bar whatever the client would do.
local function applyDriver(bar)
    local cfg = AB.Cfg(bar.key)
    if not cfg then
        return
    end
    AB.SetVisibility(bar.header, bar.preview and "show" or AB.SpecialDriver(bar.key, cfg.visibility))
end

-- Applies one bar from its settings. `what` selects the work: "geometry", "visibility", or nil for everything.
-- Out of combat only (callers go through AB.Defer).
function AB.ApplySpecialBar(key, what)
    local spec = AB.SPECIAL[key]
    local cfg = AB.Cfg(key)
    if not cfg then
        return
    end
    local bar = specialBar(key)
    local on = cfg.enabled == true and not AB.passive and spec.available()
    if not on then
        if bar and bar.active then
            bar.active = false
            activate(bar, false)
            AB.SetVisibility(bar.header, "hide")
            AB.ClearBindings(bar)
            E.AfterCombat("zui_ab_blizzard_special", AB.HideBlizzardSpecial) -- Blizzard's bar comes back
        end
        return
    end
    local fresh = bar == nil
    bar = bar or create(spec)
    local relayout = fresh or what == nil or what == "geometry" or bar.count ~= countOf(spec)
    if relayout then
        AB.LayoutSpecial(bar)
    end
    local wasActive = bar.active
    bar.active = true
    bar.preview = AB.preview == true
    if relayout or not wasActive then
        activate(bar, true)
    end
    applyDriver(bar)
    AB.ApplyAlpha(bar)
    if fresh or what == nil or not wasActive or relayout then
        AB.MirrorBar(bar)
    end
    if not wasActive and bar.checked then
        E.AfterCombat("zui_ab_blizzard_special", AB.HideBlizzardSpecial) -- switched on again: Blizzard's bar goes again
    end
    if spec.activated then
        spec.activated(bar)
    end
    if bar.shown then
        spec.refresh(bar)
    end
    -- a bar that appears after the start (the first form was learned, the bar was switched on) is checked here
    if AB.specialsChecked and not bar.checked then
        local ok, why = AB.SpecialSelfCheck(key)
        if ok then
            E.AfterCombat("zui_ab_blizzard_special", AB.HideBlizzardSpecial)
        else
            C.LogFailure("actionbars.special." .. key, why)
            bar.active = false
            activate(bar, false)
            AB.SetVisibility(bar.header, "hide")
            AB.ClearBindings(bar)
        end
    end
end

function AB.ApplySpecialAll()
    for i = 1, #AB.SPECIAL_KEYS do
        AB.ApplySpecialBar(AB.SPECIAL_KEYS[i])
    end
end

-- The self-check failed: leave the bars the way the client had them. Out of combat only.
function AB.TeardownSpecial()
    local specials = AB.specials
    for i = 1, #specials do
        local bar = specials[i]
        bar.active = false
        bar.checked = false
        activate(bar, false)
        AB.SetVisibility(bar.header, "hide")
        AB.ClearBindings(bar)
    end
end

-- Scale or resolution changed: sizes snap to the physical grid again. Out of combat only.
function AB.RelayoutSpecial()
    local specials = AB.specials
    for i = 1, #specials do
        if specials[i].active then
            AB.LayoutSpecial(specials[i])
        end
    end
end

function AB.RestyleSpecial(fn)
    for i = 1, #specialList do
        fn(specialList[i])
    end
end

function AB.SpecialHotkeys()
    for i = 1, #specialList do
        local b = specialList[i]
        local text = AB.KeyText(b)
        if b.zuiKeyText ~= text then
            b.zuiKeyText = text
            AB.SpecialTexts(b)
        end
    end
end

-- The editor: the bars show whatever the client would do about their visibility, and sample content where the
-- real bar is empty. Protected work only out of combat; the combat-start handler still counts as out of combat.
function AB.SpecialPreview()
    local specials = AB.specials
    if #specials == 0 then
        return
    end
    if C.inCombat() then
        E.AfterCombat("zui_ab_special_preview", AB.SpecialPreview)
        return
    end
    for i = 1, #specials do
        local bar = specials[i]
        if bar.active and bar.preview ~= (AB.preview == true) then
            bar.preview = AB.preview == true
            applyDriver(bar)
            bar.spec.refresh(bar)
        end
    end
end

-- Self-check and Blizzard's bars --------------------------------------------------------------------------------------------------

-- Does what the bars were promised to be. Returns true, or false and the reason. `only` limits it to one bar.
function AB.SpecialSelfCheck(only)
    for i = 1, #AB.SPECIAL_KEYS do
        local key = AB.SPECIAL_KEYS[i]
        if not only or only == key then
            local spec, cfg = AB.SPECIAL[key], AB.Cfg(key)
            if cfg and cfg.enabled and spec.available() then
                local title = AB.SpecialTitle(key)
                local bar = specialBar(key)
                if not bar or not bar.header then
                    return false, string.format(L("%s wurde nicht erzeugt.", "%s was not created."), title)
                end
                if #bar.buttons < spec.max then
                    return false, string.format(L("%s hat nur %d von %d Tasten.", "%s has %d of %d buttons."),
                        title, #bar.buttons, spec.max)
                end
                for n = 1, spec.max do
                    local b = bar.buttons[n]
                    if b:GetName() ~= spec.button .. n or b:GetID() ~= n or not spec.secureOk(b, n) then
                        return false, string.format(L("Taste %d der %s hat keine Belegung.",
                            "Button %d of the %s has no assignment."), n, title)
                    end
                end
                bar.checked = true
            end
        end
    end
    return true
end

-- Silences Blizzard's PetActionBar and StanceBar, each only when its own bar exists, is enabled and passed the
-- self-check; gives it back (ns.Blizz.Unsilence) once its own bar is off. ns.Blizz.Silence is the only way to silence
-- (HideBase, never Hide). Returns the number silenced now.
function AB.HideBlizzardSpecial()
    if C.inCombat() or not AB.specialsChecked then
        return 0
    end
    local count = 0
    for i = 1, #AB.SPECIAL_KEYS do
        local key = AB.SPECIAL_KEYS[i]
        local spec, bar = AB.SPECIAL[key], specialBar(key)
        if bar and bar.active and bar.checked and not AB.blizzardSpecial[key] then
            local frame = _G[spec.blizzard]
            if type(frame) == "table" and type(frame.SetParent) == "function"
                and ns.Blizz.Silence(frame, "actionbars.blizzard", { name = spec.blizzard }) then
                AB.blizzardSpecial[key] = true
                count = count + 1
            end
        elseif AB.blizzardSpecial[key] and not (bar and bar.active) then
            local frame = _G[spec.blizzard]
            if type(frame) == "table" then
                ns.Blizz.Unsilence(frame)
            end
            AB.blizzardSpecial[key] = nil
        end
    end
    return count
end

-- Settings ----------------------------------------------------------------------------------------------------------------------------

local pending = {} -- key -> "all" or a set of work names
local flush = {}

for i = 1, #AB.SPECIAL_KEYS do
    local key = AB.SPECIAL_KEYS[i]
    flush[key] = function()
        local p = pending[key]
        pending[key] = nil
        if p == "all" then
            AB.ApplySpecialBar(key)
        elseif p then
            if p.geometry then
                AB.ApplySpecialBar(key, "geometry")
            end
            if p.visibility then
                AB.ApplySpecialBar(key, "visibility")
            end
        end
        AB.NeighbourChanged(0) -- the pet/stance bar may now reach (or leave) the place of the main bar's end pieces
    end
end

local function request(key, what)
    local p = pending[key]
    if what == nil or p == "all" then
        pending[key] = "all"
    else
        p = p or {}
        p[what] = true
        pending[key] = p
    end
    AB.Defer("zui_ab_special_" .. key, flush[key])
end

local GEOMETRY = { perRow = true, buttonSize = true, spacing = true }

-- A setting of one bar changed (`opt` nil: all of them). Only the bar concerned is touched.
function AB.SpecialSetting(key, opt)
    if opt == nil or opt == "enabled" then
        request(key, nil)
    elseif GEOMETRY[opt] then
        request(key, "geometry")
    elseif opt == "visibility" then
        request(key, "visibility")
    else
        local bar = specialBar(key)
        if bar and bar.active then
            if opt == "alpha" or opt == "fadeOutOfCombat" then
                AB.ApplyAlpha(bar)
            elseif opt == "showHotkeys" then
                for i = 1, #bar.buttons do
                    if bar.buttons[i].zuiActive then
                        AB.SpecialTexts(bar.buttons[i])
                    end
                end
            end
        end
    end
end

function AB.SpecialSettingAll()
    for i = 1, #AB.SPECIAL_KEYS do
        request(AB.SPECIAL_KEYS[i], nil)
    end
end
