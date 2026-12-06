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

-- Design families -----------------------------------------------------------------------------------------------------------
-- The carrier of a bar (Design/VisualDesigns.lua): a decoration child of the header, a few units larger than the buttons and
-- without a click area, behind the buttons. It carries the edge of the family and, on the main bar only, the end pieces: two
-- griffins (classic) or one pennant (alliance, horde). End pieces lie outside the carrier, are drawn only when nothing else
-- (another bar, the screen edge) is in their way, and go with the bar (disabled or hidden bar: nothing is drawn). On a vertical
-- bar only a single-ended piece stays, above the bar. Legacy, raid and modern draw nothing; minimal has no carrier plate.
-- The frame is created out of combat only (it is anchored to the protected header).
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

local function plainTexture(deco, name, sublevel)
    local t = deco.lines[name]
    if not t then
        t = deco.frame:CreateTexture(nil, "OVERLAY", nil, sublevel)
        t:Hide()
        deco.lines[name] = t
    end
    t:SetTexture(ns.D.tex.white)
    t:SetTexCoord(0, 1, 0, 1)
    t:ClearAllPoints()
    return t
end

-- One end piece: the client texture (or, if it does not load, the plain edge piece of Deco:Cap). A single-ended design gets a
-- pennant body in the material of the family behind its emblem. `top` puts the piece above the carrier (vertical bar).
local function drawCap(deco, plate, side, spec, body, scale, top, notched)
    local w, h = spec.size and spec.size[1] * scale or 0, spec.size and spec.size[2] * scale or 0
    local loaded = deco:Cap(side, spec)
    local t = deco.lines["cap" .. side]
    if not t or not t:IsShown() then
        return
    end
    if not loaded then
        if top then -- the plain piece lies along the top edge instead of beside the bar
            t:ClearAllPoints()
            t:SetPoint("BOTTOMLEFT", plate, "TOPLEFT", 0, 0)
            t:SetPoint("BOTTOMRIGHT", plate, "TOPRIGHT", 0, 0)
            t:SetHeight(ns.Pixel.px(spec.fallbackWidth or 3))
        end
        return
    end
    local near, far = side == "left" and "RIGHT" or "LEFT", side == "left" and "LEFT" or "RIGHT"
    local box
    if spec.ends == 1 and body and body.fill then
        local inset = ns.Pixel.px(4)
        local function anchor(tx)
            tx:ClearAllPoints()
            if top then
                tx:SetPoint("BOTTOM", plate, "TOP", 0, 0)
            else
                tx:SetPoint(near, plate, far, 0, 0)
            end
        end
        -- a notched pennant (horde): the body is shorter and two legs hang down at its ends, so the bottom edge is cut in
        -- (swallowtail). Plain textures only: without room (a tiny bar) the piece stays a plain rectangle.
        local cut = notched and h >= ns.Pixel.px(12) and math.floor(h * 0.22 + 0.5) or 0
        box = plainTexture(deco, "pennant", 1)
        box:SetVertexColor(body.fill[1], body.fill[2], body.fill[3], 1)
        box:SetSize(w, h - cut)
        anchor(box)
        box:Show()
        local edge = spec.edge
        local legW = cut > 0 and math.max(ns.Pixel.px(2), math.floor(w * 0.3 + 0.5)) or 0
        if cut > 0 then
            for _, side2 in ipairs({ "L", "R" }) do
                local left = side2 == "L"
                local leg = plainTexture(deco, "pennantLeg" .. side2, 1)
                leg:SetVertexColor(body.fill[1], body.fill[2], body.fill[3], 1)
                leg:SetSize(legW, cut)
                leg:SetPoint(left and "TOPLEFT" or "TOPRIGHT", box, left and "BOTTOMLEFT" or "BOTTOMRIGHT", 0, 0)
                leg:Show()
                local legRim = plainTexture(deco, "pennantLegRim" .. side2, 2)
                legRim:SetVertexColor(edge[1], edge[2], edge[3], edge[4])
                legRim:SetHeight(ns.Pixel.px(1))
                legRim:SetPoint("TOPLEFT", leg, "BOTTOMLEFT", 0, 0)
                legRim:SetPoint("TOPRIGHT", leg, "BOTTOMRIGHT", 0, 0)
                legRim:Show()
            end
        end
        local rim = plainTexture(deco, "pennantRim", 2)
        rim:SetVertexColor(edge[1], edge[2], edge[3], edge[4])
        rim:SetHeight(ns.Pixel.px(1))
        rim:SetPoint("TOPLEFT", box, "BOTTOMLEFT", legW, 0)
        rim:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", -legW, 0)
        rim:Show()
        t:ClearAllPoints()
        t:SetPoint("TOP", box, "TOP", 0, -inset)
        t:SetSize(w - inset * 2, h - cut - inset * 2)
    else
        t:SetSize(w, h)
        if top then
            t:ClearAllPoints()
            t:SetPoint("BOTTOM", plate, "TOP", 0, 0)
        end
    end
end

local function familyBar(bar)
    local VD = ns.VisualDesigns
    local plate = bar.plate
    local deco = plate and plate.zuiDeco
    local cfg = bar.n and AB.Cfg(bar.n)
    local view = VD and bar.active and cfg and cfg.visibility ~= "hidden" and VD.ViewFor()
    local border = view and VD.Style(view, "border", "normal")
    if not border or border.native or view.family == "minimal" then
        if deco then
            deco:Hide()
        end
        return
    end
    if not plate then
        if C.inCombat() then
            return
        end
        plate = CreateFrame("Frame", nil, bar.header)
        plate:EnableMouse(false)
        bar.plate = plate
    end
    local rim = ns.Pixel.px(border.edgeWidth or 1) + (border.hem and ns.Pixel.px(border.hem.width or 1) or 0)
    local pad = rim + (border.ticks and ns.Pixel.px(2) or 0)
    plate:ClearAllPoints()
    plate:SetPoint("TOPLEFT", bar.header, "TOPLEFT", -pad, pad)
    plate:SetPoint("BOTTOMRIGHT", bar.header, "BOTTOMRIGHT", pad, -pad)
    deco = D.FamilyDeco(plate)
    deco.frame:SetFrameLevel(bar.header:GetFrameLevel()) -- behind the buttons
    deco:Begin()
    -- the carrier surface: the body colour of the family, else the dark surface of the style
    local body = VD.Style(view, "body", "normal")
    local fill = body and body.fill
    if not fill then
        local r, g, b = D.color("bg")
        fill = { r, g, b, (body and body.bgAlpha or 0.8) * 0.6 }
    end
    local surface = plainTexture(deco, "plate", 0)
    surface:SetVertexColor(fill[1], fill[2], fill[3], fill[4])
    surface:SetAllPoints(plate)
    surface:Show()
    -- the edge: ornaments that need room inside the carrier ring (rivets, stars, gloss) are left out
    border.rivets, border.stars, border.shine = nil, nil, nil
    if border.notch then
        border.notch = math.min(border.notch, pad)
    end
    deco:Frame(border, { width = bar.w })

    -- end pieces: the main bar only
    if bar.n ~= 1 then
        return
    end
    local spec = VD.Style(view, "barCap", "normal")
    if not spec or (spec.ends or 0) <= 0 or not spec.texture then
        return
    end
    local vertical = (bar.cols or 1) == 1 and (bar.rows or 1) > 1
    local scale = math.max(0.5, math.min(1.5, (bar.size or 36) / 36))
    local w, h = spec.size[1] * scale, spec.size[2] * scale
    local hl, hr, ht, hb = screenRect(bar.header)
    local es = bar.header.GetEffectiveScale and bar.header:GetEffectiveScale() or 1
    local sides = spec.ends >= 2 and { "left", "right" } or { spec.side or "left" }
    if vertical then
        if spec.ends >= 2 then
            return -- two-ended pieces do not turn: left out on a vertical bar
        end
        if hl and not roomFor(bar, hl, hr, ht + pad * es + h * es, ht) then
            return
        end
        drawCap(deco, plate, sides[1], spec, body, scale, true, view.family == "horde")
        return
    end
    local mid = hl and (ht + hb) / 2
    for i = 1, #sides do
        local side = sides[i]
        if hl then
            local l, r = hl - (pad + w) * es, hl - pad * es
            if side == "right" then
                l, r = hr + pad * es, hr + (pad + w) * es
            end
            if not roomFor(bar, l, r, mid + h * es / 2, mid - h * es / 2) then
                side = nil
            end
        end
        if side then
            drawCap(deco, plate, side, spec, body, scale, false, view.family == "horde")
        end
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
