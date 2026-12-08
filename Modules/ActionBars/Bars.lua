local ADDON, ns = ...

local C, E, D, Pixel, Anim, AB, L = ns.C, ns.E, ns.D, ns.Pixel, ns.Anim, ns.AB, ns.L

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
            b.zuiCol, b.zuiRow = col, row
            b:Show()
            AB.StyleButton(b)
        else
            b.zuiCol, b.zuiRow = nil, nil
            b:Hide()
        end
    end
    -- the layout item reports the bar's size, so the editor overlay matches the buttons
    ns.Layout.Register("actionbar" .. bar.n, holderSpec(bar.n, w, h))
    bar.rev = bar.rev + 1
end

-- Design families -----------------------------------------------------------------------------------------------------------
-- The main bar only (Design/VisualDesigns.lua): a decoration child of the header without a click area and without any surface,
-- laid around the outermost VISIBLE buttons (a slot hidden by "hide empty" does not count). It carries the end pieces (two
-- griffins: classic; one pennant: alliance, horde) and the scale marks (tactical). End pieces lie outside, are drawn only when
-- nothing else (another bar, the screen edge) is in their way, and go with the bar: a disabled, hidden or wholly empty bar
-- draws nothing. They follow a change of the slots (AB.UpdateEmpty). On a vertical bar only a single-ended piece stays, above
-- the bar. The setting of a single button is its panel edge (Button.lua). Legacy, raid and modern draw nothing; minimal has
-- no end pieces. The frame is created and moved out of combat only (it is anchored to the protected header); a change in
-- combat is drawn after combat.
local function screenRect(f)
    if type(f.GetLeft) ~= "function" or type(f.GetRight) ~= "function" or type(f.GetTop) ~= "function"
        or type(f.GetBottom) ~= "function" then
        return nil
    end
    local l, r, t, b = f:GetLeft(), f:GetRight(), f:GetTop(), f:GetBottom()
    if not (l and r and t and b) then
        return nil
    end
    local s = f.GetEffectiveScale and f:GetEffectiveScale() or 1
    return l * s, r * s, t * s, b * s
end

local function overlaps(a1, a2, a3, a4, b1, b2, b3, b4)
    return a1 < b2 and b1 < a2 and a4 < b3 and b4 < a3
end

-- Is there room for a rectangle (screen units) next to the bar: on the screen and clear of every other visible bar?
local function roomFor(bar, l, r, t, b)
    if l < 0 or b < 0 then
        return false
    end
    if UIParent and type(UIParent.GetRight) == "function" then
        local _, ur, ut = screenRect(UIParent)
        if (ur and r > ur) or (ut and t > ut) then
            return false
        end
    end
    local function clear(other)
        if other == bar or not other.active or not other.header or not other.header:IsShown() then
            return true
        end
        local ol, or_, ot, ob = screenRect(other.header)
        return not (ol and overlaps(l, r, t, b, ol, or_, ot, ob))
    end
    for n = 1, AB.NUM_BARS do
        if AB.bars[n] and not clear(AB.bars[n]) then
            return false
        end
    end
    for i = 1, #AB.specials do
        if not clear(AB.specials[i]) then
            return false
        end
    end
    return true
end

-- One end piece: the client texture (or, if it does not load, the plain edge piece of Deco:Cap). The pennant is the cloth
-- sprite with the crest of the client. `top` puts the piece above the strip (vertical bar).
local function drawCap(deco, plate, side, spec, scale, top, drop)
    local loaded = deco:Cap(side, spec, scale, drop)
    local t = deco.lines["cap" .. side]
    if not t or not t:IsShown() then
        return
    end
    if t.zuiFallback then
        if top then -- the plain piece lies along the top edge instead of beside the bar
            t:ClearAllPoints()
            t:SetPoint("BOTTOMLEFT", plate, "TOPLEFT", 0, 0)
            t:SetPoint("BOTTOMRIGHT", plate, "TOPRIGHT", 0, 0)
            t:SetHeight(ns.Pixel.px(spec.fallbackWidth or 3))
        end
        return
    end
    local size = not spec.pennant and spec.size -- the banner is sized by Deco:Cap
    if size then
        t:SetSize(size[1] * scale, size[2] * scale)
    end
    if top then
        t:ClearAllPoints()
        t:SetPoint("BOTTOM", plate, "TOP", 0, spec.pennant and ns.Pixel.px(D.PENNANT.gap * scale) or 0)
    end
    return loaded
end

-- The outermost visible slots of a bar as a box in grid units, nil when no button shows.
local function visibleSpan(bar)
    local c0, c1, r0, r1
    for i = 1, math.min(bar.count or 0, #bar.buttons) do
        local b = bar.buttons[i]
        if b.zuiCol and AB.SlotShown(b) then
            c0 = c0 and math.min(c0, b.zuiCol) or b.zuiCol
            c1 = c1 and math.max(c1, b.zuiCol) or b.zuiCol
            r0 = r0 and math.min(r0, b.zuiRow) or b.zuiRow
            r1 = r1 and math.max(r1, b.zuiRow) or b.zuiRow
        end
    end
    return c0, c1, r0, r1
end

local function hideCarrier(bar)
    local plate, plateFrame = bar.plate, bar.plateFrame
    if plate and plate.zuiDeco then
        plate.zuiDeco:Hide()
    end
    if plateFrame and plateFrame.zuiDeco then
        plateFrame.zuiDeco:Hide()
    end
    local frame = bar.plateFrame
    if frame then
        if frame.zuiPanel then
            frame.zuiPanel:SetFamilyPlate(nil)
        end
        frame:Hide()
    end
    bar.famC0, bar.famC1, bar.famR0, bar.famR1, bar.famHas = nil, nil, nil, nil, nil
end

-- Carrier frames of the main bar: `plateFrame` is the frame of the visible span (no plate, no edge: it carries the end pieces), `plate` the plain span itself (scale marks).
local function carrier(bar)
    local header = bar.header
    local plate = bar.plate
    if not plate then
        plate = CreateFrame("Frame", nil, header)
        plate:EnableMouse(false)
        bar.plate = plate
    end
    local frame = bar.plateFrame
    if not frame then
        frame = CreateFrame("Frame", nil, header)
        frame:EnableMouse(false)
        bar.plateFrame = frame
    end
    return plate, frame
end

local function familyBar(bar)
    local VD = ns.VisualDesigns
    if bar.n ~= 1 then
        return
    end
    local cfg = AB.Cfg(bar.n)
    local view = VD and bar.active and cfg and cfg.visibility ~= "hidden" and VD.ViewFor()
    local border = view and VD.Style(view, "border", "normal")
    local spec = view and VD.Style(view, "barCap", "normal")
    local ticks = border and not border.native and (border.ticks or 0) > 1
    local caps = spec and (spec.ends or 0) > 0 and (spec.texture or spec.pennant) and view.family ~= "minimal"
    local c0, c1, r0, r1
    if ticks or caps then
        c0, c1, r0, r1 = visibleSpan(bar)
    end
    if not c0 then
        hideCarrier(bar)
        -- a design without scale marks and end pieces needs no carrier however the slots change: FamilyBarFollow leaves it be
        if ticks or caps then
            bar.famIdle = nil
        else
            bar.famIdle = view or false
        end
        return
    end
    bar.famIdle = nil
    if C.inCombat() then
        E.AfterCombat("zui_ab_family", AB.FamilyBars)
        return
    end
    local plate, frame = carrier(bar)
    bar.famC0, bar.famC1, bar.famR0, bar.famR1, bar.famHas = c0, c1, r0, r1, true
    local step = (bar.size or 36) + (bar.gap or 0)
    local x0, y0 = c0 * step, r0 * step
    local x1, y1 = c1 * step + (bar.size or 36), r1 * step + (bar.size or 36)
    local below = ticks and ns.Pixel.px(2) or 0 -- the scale marks lie in a thin band below the buttons
    plate:ClearAllPoints()
    plate:SetPoint("TOPLEFT", bar.header, "TOPLEFT", x0, -y0)
    plate:SetPoint("BOTTOMRIGHT", bar.header, "TOPLEFT", x1, -y1 - below)
    -- no frame round the bar (any family): the frame only carries the end pieces, no surface, no edge, no hairline. The frames of the
    -- buttons stay.
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", plate, "TOPLEFT", 0, 0)
    frame:SetPoint("BOTTOMRIGHT", plate, "BOTTOMRIGHT", 0, 0)
    frame:SetFrameLevel(math.max(0, bar.header:GetFrameLevel()))
    frame:Show()
    local deco = D.FamilyDeco(plate, { level = 0 })
    deco:Begin()
    if ticks then
        deco:Frame({ ticks = border.ticks, segmentColor = border.segmentColor, edge = border.edge, edgeWidth = 0 },
            { width = x1 - x0 })
    end
    local capDeco = D.FamilyDeco(frame, { level = 0 })
    capDeco:Begin()
    if not caps then
        return
    end
    local vertical = (bar.cols or 1) == 1 and (bar.rows or 1) > 1
    local scale = math.max(0.5, math.min(1.5, (bar.size or 36) / 36))
    local w, h = spec.size and spec.size[1] * scale, spec.size and spec.size[2] * scale
    local gap, drop = 0, 0
    if spec.pennant then
        -- the hanging banner: its size is fixed by the sprite (at most 1.5 key heights), it hangs clear of the strip at its outer
        -- end, centred on the strip when the strip is taller than the banner, else from its top edge
        local P = D.PENNANT
        w, h, gap = P.size[1] * scale, P.size[2] * scale, P.gap * scale
        drop = math.max(0, ((y1 + below - y0) - h) / 2)
    end
    local hl, hr, ht, hb = screenRect(bar.header)
    local es = bar.header.GetEffectiveScale and bar.header:GetEffectiveScale() or 1
    local bl, br, bt, bb
    if hl then
        bl, br, bt, bb = hl + x0 * es, hl + x1 * es, ht - y0 * es, ht - (y1 + below) * es
    end
    local sides = spec.ends >= 2 and { "left", "right" } or { spec.side or "left" }
    if vertical then
        if spec.ends >= 2 then
            return -- two-ended pieces do not turn: left out on a vertical bar
        end
        if bl then
            local mid = (bl + br) / 2
            local half = spec.pennant and w * es / 2 or (br - bl) / 2
            if not roomFor(bar, mid - half, mid + half, bt + (h + gap) * es, bt) then
                return
            end
        end
        drawCap(capDeco, frame, sides[1], spec, scale, true)
        return
    end
    local mid = bl and (bt + bb) / 2
    for i = 1, #sides do
        local side = sides[i]
        if bl then
            local l, r = bl - (w + gap) * es, bl
            if side == "right" then
                l, r = br, br + (w + gap) * es
            end
            local top = spec.pennant and bt - drop * es or mid + h * es / 2
            if not roomFor(bar, l, r, top, top - h * es) then
                side = nil
            end
        end
        if side then
            drawCap(capDeco, frame, side, spec, scale, false, drop)
        end
    end
end

-- A change of the shown slots: the carrier follows when the box of visible buttons changed (or a design needs it).
function AB.FamilyBarFollow(bar)
    if bar.n ~= 1 or not bar.buttons[1] or not bar.buttons[1].zuiCol then
        return
    end
    if not bar.plate and not (ns.VisualDesigns and ns.VisualDesigns.ViewFor()) then
        return -- legacy: nothing was drawn, nothing to follow
    end
    local idle = bar.famIdle
    if idle ~= nil then
        local cfg = AB.Cfg(bar.n)
        local view = ns.VisualDesigns.ViewFor()
        if idle == ((bar.active and cfg and cfg.visibility ~= "hidden" and view) or false) then
            return
        end
    end
    local c0, c1, r0, r1 = visibleSpan(bar)
    -- compared as numbers: this runs on every slot change and allocates nothing
    if c0 ~= bar.famC0 or c1 ~= bar.famC1 or r0 ~= bar.famR0 or r1 ~= bar.famR1 or (c0 ~= nil and not bar.famHas) then
        familyBar(bar)
    end
end

function AB.FamilyBars()
    for n = 1, AB.NUM_BARS do
        local bar = AB.bars[n]
        if bar then
            familyBar(bar)
        end
    end
end
AB.FamilyBar = familyBar

-- The enabled flag of every button follows the bar and the button count.
local function activate(bar, on)
    local count = bar.count
    for i = 1, #bar.buttons do
        AB.SetActive(bar.buttons[i], on and i <= count and not AB.passive)
    end
end

-- Another bar switched on or off, or changed its size, button count or spacing: it may now reach (or leave) the place of the
-- main bar's end pieces, so the main bar checks its room again. Queued for after combat inside familyBar.
local function neighbourChanged(n)
    local main = AB.bars[1]
    if n ~= 1 and main and main.header then
        familyBar(main)
    end
end
AB.NeighbourChanged = neighbourChanged

-- Applies one bar from its settings. `what` selects the work: "geometry", "visibility", or nil for everything.
-- Out of combat only (callers go through AB.Defer).
function AB.ApplyBar(n, what)
    AB.ApplyBarOnly(n, what)
    neighbourChanged(n)
end

function AB.ApplyBarOnly(n, what)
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
            familyBar(bar)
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
    familyBar(bar)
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
            familyBar(bar)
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

-- What the buttons of one bar show now, for the preview in the settings (which may not touch the protected buttons): a list
-- of { icon, key, has } for the places 1..count, read from the own textures and texts. nil when the module is off or the bar
-- does not exist. A secret value becomes nil.
local function plainRead(slotKey, fn, ...)
    local v = C.guard(slotKey, fn, ...)
    if C.secret(v) or v == nil then
        return nil
    end
    return v
end

function AB.Snapshot(key)
    if not (ns.Modules and ns.Modules.IsActive("actionbars")) then
        return nil
    end
    local bar
    if type(key) == "string" then
        for i = 1, #AB.specials do
            if AB.specials[i].key == key then
                bar = AB.specials[i]
            end
        end
    else
        bar = AB.bars[key]
    end
    if not bar then
        return nil
    end
    local out = {}
    for i = 1, bar.count or 0 do
        local b = bar.buttons[i]
        local tex = b and b.zuiTex
        local has = b ~= nil and b.zuiHas == true
        local icon = has and tex and plainRead("actionbars.snapshot.icon", tex.GetTexture, tex) or nil
        local text = b and b.zuiKeyText
        if C.secret(text) or text == "" then
            text = nil
        end
        out[i] = { icon = icon, key = has and text or nil, has = has }
    end
    return out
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
