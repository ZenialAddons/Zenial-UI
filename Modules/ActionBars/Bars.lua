local ADDON, ns = ...

local C, E, Pixel, Anim, AB, L = ns.C, ns.E, ns.Pixel, ns.Anim, ns.AB, ns.L

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

-- Bars: the secure header, the buttons, the geometry and the layout holder of each of the eight bars.

AB.bars = {}
AB.specials = {} -- the pet bar and the stance bar once created (Special.lua)
AB.passive = false -- the client uses the gamepad interface: nothing is created, hidden or bound

local PER_BAR = AB.PER_BAR

-- Deferral ------------------------------------------------------------------------------------------------------------

-- Protected work waits for the end of combat; the player is told once per fight (shared setting).
function AB.Defer(key, fn)
    if C.inCombat() then
        local shared = AB.Shared()
        if shared and shared.lockInCombatNote and not AB.noted then
            AB.noted = true
            ns.Print(L("Änderungen an den Aktionsleisten werden nach dem Kampf angewendet.",
                "Changes to the action bars are applied after combat."))
        end
    end
    E.AfterCombat(key, fn)
end

-- Geometry -----------------------------------------------------------------------------------------------------------

-- size and gap are snapped to whole physical pixels, so the holder size reported to the layout is exactly what
-- the buttons occupy.
function AB.Geometry(cfg, number)
    local count = number or max(1, min(PER_BAR, floor(cfg.buttons)))
    local size = Pixel.snap(cfg.buttonSize)
    local gap = cfg.spacing > 0 and Pixel.snap(cfg.spacing) or 0
    local cols = max(1, min(floor(cfg.perRow), count))
    local rows = ceil(count / cols)
    return size, gap, cols, rows, cols * size + (cols - 1) * gap, rows * size + (rows - 1) * gap, count
end

local function holderSpec(n, w, h)
    local place = AB.PLACE[n]
    return {
        title = AB.Title(n), group = "actionbars", size = { w, h },
        default = { point = place.point, anchor = place.anchor, x = place.x, y = place.y },
        protected = true,
    }
end

-- Lock setting --------------------------------------------------------------------------------------------------------

-- Blizzard reads Settings.GetValue("lockActionBars"), a CVar setting (Blizzard_SettingsDefinitions_Frame/
-- ActionBars.lua:91). The secure drag snippet reads the copy that lives in the header attribute "zuilocked".
local function readLock()
    local value
    if type(Settings) == "table" and type(Settings.GetValue) == "function" then
        value = C.guard("actionbars.lock", Settings.GetValue, "lockActionBars")
    end
    if value == nil then
        value = C.guard("actionbars.lock.cvar", GetCVarBool, "lockActionBars")
    end
    return value == true or value == 1 or value == "1"
end

-- Does a bar header still carry another lock value than the setting says? (a CVAR_UPDATE of any other variable
-- must not announce deferred work in combat)
function AB.LockChanged()
    local locked = readLock()
    for n = 1, AB.NUM_BARS do
        local bar = AB.bars[n]
        if bar and bar.header:GetAttribute("zuilocked") ~= locked then
            return true
        end
    end
    return false
end

function AB.ApplyLock()
    local locked = readLock()
    for n = 1, AB.NUM_BARS do
        local bar = AB.bars[n]
        if bar and bar.header:GetAttribute("zuilocked") ~= locked then
            bar.header:SetAttribute("zuilocked", locked)
        end
    end
end

-- Visual state of a header: alpha, hover ---------------------------------------------------------------------------------

function AB.TargetAlpha(bar)
    local cfg = AB.Cfg(bar.n)
    if not cfg then
        return 1
    end
    if AB.preview then
        return 1
    end
    if bar.suppressed then
        return 0 -- the pet bar while the client would not show it
    end
    if not bar.hovered then
        if cfg.visibility == "mouseover" then
            return 0
        end
        if cfg.fadeOutOfCombat > 0 and not C.fighting() then
            return cfg.fadeOutOfCombat
        end
    end
    return cfg.alpha
end

-- Alpha is not protected: allowed in combat.
function AB.ApplyAlpha(bar)
    if bar.header then
        Anim.fade(bar.header, AB.TargetAlpha(bar), 0.15)
    end
end

function AB.ApplyAlphaAll()
    for n = 1, AB.NUM_BARS do
        local bar = AB.bars[n]
        if bar and bar.active then
            AB.ApplyAlpha(bar)
        end
    end
    local specials = AB.specials
    for i = 1, #specials do
        if specials[i].active then
            AB.ApplyAlpha(specials[i])
        end
    end
    AB.ExtraAlphaAll()
end

local function mouseOver(frame)
    if type(frame.IsMouseOver) == "function" then
        return frame:IsMouseOver() == true
    end
    if type(MouseIsOver) == "function" then
        return MouseIsOver(frame) == true
    end
    return false
end

function AB.Hover(bar)
    if not bar.hovered then
        bar.hovered = true
        AB.ApplyAlpha(bar)
    end
end

-- Moving from one button to the next fires leave and enter in one frame: the check waits for the next frame.
local function leavePass()
    for n = 1, AB.NUM_BARS do
        local bar = AB.bars[n]
        if bar and bar.hovered and not C.guard("actionbars.mouse", mouseOver, bar.header) then
            bar.hovered = false
            AB.ApplyAlpha(bar)
        end
    end
    local specials = AB.specials
    for i = 1, #specials do
        local bar = specials[i]
        if bar.hovered and not C.guard("actionbars.mouse", mouseOver, bar.header) then
            bar.hovered = false
            AB.ApplyAlpha(bar)
        end
    end
end

function AB.HoverLeft()
    E.NextFrame("zui_ab_leave", leavePass)
end

-- Creation and layout ------------------------------------------------------------------------------------------------------

local function onShow(self)
    local bar = self.zuiBar
    bar.shown = true
    for i = 1, #bar.buttons do
        local b = bar.buttons[i]
        if b.zuiActive then
            AB.RefreshButton(b)
        end
    end
end

local function onHide(self)
    self.zuiBar.shown = false
end

-- Out of combat only.
local function create(n)
    local cfg = AB.Cfg(n)
    local size, gap, cols, rows, w, h = AB.Geometry(cfg)
    local bar = { n = n, buttons = {}, count = 0, rev = 0, shown = true }
    bar.holder = ns.Layout.Register("actionbar" .. n, holderSpec(n, w, h))
    local header = CreateFrame("Frame", "ZenialUIBar" .. n, bar.holder, "SecureHandlerStateTemplate")
    header.zuiBar = bar
    bar.header = header
    header:HookScript("OnShow", onShow)
    header:HookScript("OnHide", onHide)
    AB.bars[n] = bar
    return bar
end

-- Buttons, positions and sizes. Out of combat only.
function AB.LayoutBar(bar)
    local cfg = AB.Cfg(bar.n)
    local size, gap, cols, rows, w, h, count = AB.Geometry(cfg)
    bar.size, bar.gap, bar.cols, bar.rows, bar.w, bar.h, bar.count = size, gap, cols, rows, w, h, count
    for i = #bar.buttons + 1, count do
        bar.buttons[i] = AB.NewButton(bar, i)
    end
    local header = bar.header
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", bar.holder, "TOPLEFT", 0, 0)
    header:SetSize(w, h)
    for i = 1, #bar.buttons do
        local b = bar.buttons[i]
        if i <= count then
            local col, row = (i - 1) % cols, floor((i - 1) / cols)
            if cfg.rowsUp == true then
                row = rows - 1 - row -- button 1 in the bottom row, further rows above it
            end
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
    -- the layout item reports the bar's size, so the editor overlay matches the buttons
    ns.Layout.Register("actionbar" .. bar.n, holderSpec(bar.n, w, h))
    bar.rev = bar.rev + 1
end

-- The enabled flag of every button follows the bar and the button count.
local function activate(bar, on)
    local count = bar.count
    for i = 1, #bar.buttons do
        AB.SetActive(bar.buttons[i], on and i <= count and not AB.passive)
    end
end

-- Applies one bar from its settings. `what` selects the work: "geometry", "visibility", or nil for everything.
-- Out of combat only (callers go through AB.Defer).
function AB.ApplyBar(n, what)
    local cfg = AB.Cfg(n)
    if not cfg then
        return
    end
    local bar = AB.bars[n]
    local on = cfg.enabled == true and not AB.passive
    if not on then
        if bar and bar.active then
            bar.active = false
            activate(bar, false)
            AB.SetVisibility(bar.header, "hide")
            AB.ClearBindings(bar)
            E.AfterCombat("zui_ab_blizzard", AB.HideBlizzard) -- Blizzard's bar gets the keys and the place back
        end
        return
    end
    local fresh = bar == nil
    bar = bar or create(n)
    if fresh or what == nil or what == "geometry" then
        AB.LayoutBar(bar)
    end
    local wasActive = bar.active
    bar.active = true
    if fresh or what == nil or what == "geometry" or not wasActive then
        activate(bar, true)
    end
    AB.SetVisibility(bar.header, AB.VisibilityDriver(cfg.visibility))
    if n == 1 and not bar.header.zuiPageDriver then
        AB.RegisterPaging(bar.header)
    end
    AB.ApplyAlpha(bar)
    if fresh or what == nil or not wasActive then
        AB.MirrorBar(bar)
    end
    if not wasActive then
        E.AfterCombat("zui_ab_blizzard", AB.HideBlizzard) -- switched on later: Blizzard's bar goes
    end
    if fresh then
        AB.ApplyLock() -- a bar created later needs the bar lock in its header, too (zuilocked)
    end
end

-- The self-check failed: leave the bars the way the client had them. Out of combat only.
function AB.Teardown()
    for n = 1, AB.NUM_BARS do
        local bar = AB.bars[n]
        if bar and bar.header then
            bar.active = false
            activate(bar, false)
            AB.SetVisibility(bar.header, "hide")
            AB.ClearBindings(bar)
        end
    end
    AB.barsChecked = false
    AB.TeardownSpecial()
    AB.TeardownExtras()
end

function AB.ApplyAll()
    for n = 1, AB.NUM_BARS do
        AB.ApplyBar(n)
    end
    AB.ApplyLock()
    AB.ApplySpecialAll()
    AB.ApplyExtraAll()
end

-- Passive: the gamepad interface is active. Nothing is torn down that was never built.
function AB.SetPassive(on)
    on = on == true
    if AB.passive == on then
        return
    end
    AB.passive = on
    AB.Defer("zui_ab_passive", AB.ApplyAll)
end

function AB.SetPreview(on)
    on = on == true
    if AB.preview == on then
        return
    end
    AB.preview = on
    local list = AB.list
    for i = 1, #list do
        AB.UpdateEmpty(list[i])
    end
    AB.SpecialPreview()
    AB.ApplyAlphaAll()
end

function AB.SetGrid(on)
    on = on == true
    if AB.grid == on then
        return
    end
    AB.grid = on
    local list = AB.list
    for i = 1, #list do
        AB.UpdateEmpty(list[i])
    end
end
