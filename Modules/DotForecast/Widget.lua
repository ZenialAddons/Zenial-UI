local ADDON, ns = ...

local C, D, Dots, Pixel = ns.C, ns.D, ns.Dots, ns.Pixel

local type, floor = type, math.floor
local CreateFrame = CreateFrame
local UnitHealth, UnitHealthMax = UnitHealth, UnitHealthMax
local AbbreviateNumbers = AbbreviateNumbers

-- The display of the DoT forecast on one health bar (DOT-FORECAST.md 7): the damage the dots still deal as a strip at the end
-- of the health fill, the kill mark and the number. One widget per bar, shared by the target and focus frames, the nameplates
-- and the settings preview. The health values may be secret: they only travel to status bar limits, the client compares them.
local W = { version = 1 }
Dots.Widget = W

local STATS = Dots.stats
-- One breaker key per host kind: three failures of a plate widget must not switch off the target frame.
local KEYS = {
    unit = { create = "dots.widget.create.unit", fill = "dots.widget.fill.unit", style = "dots.widget.style.unit" },
    plate = { create = "dots.widget.create.plate", fill = "dots.widget.fill.plate", style = "dots.widget.style.plate" },
    stage = { create = "dots.widget.create.stage", fill = "dots.widget.fill.stage", style = "dots.widget.style.stage" },
}
local broken = C.broken
local FLAT = "Interface\\Buttons\\WHITE8X8"
local MAX_SEG = 4

local SCHOOL = {
    [32] = { 0.62, 0.42, 1.0 }, [4] = { 1.0, 0.52, 0.16 }, [8] = { 0.42, 0.86, 0.32 }, [64] = { 0.95, 0.56, 0.95 },
    [16] = { 0.45, 0.76, 1.0 }, [2] = { 1.0, 0.90, 0.50 }, [1] = { 0.90, 0.26, 0.26 },
}
local BITS = { 64, 32, 16, 8, 4, 2, 1 }

-- The colour of a school mask; a mixed mask takes its highest known school. Nil for a mask without a known school.
local function schoolColor(mask)
    local c = SCHOOL[mask]
    if c then
        return c
    end
    if type(mask) == "number" then
        for i = 1, #BITS do
            local bit = BITS[i]
            if mask % (bit * 2) >= bit then
                return SCHOOL[bit]
            end
        end
    end
    return nil
end

W.SchoolColor = schoolColor

-- The kill mark: a clipping window and in it an invisible bar 200 times as wide. What hangs at the end of its fill lies in the
-- window only when the bar is full (value = forecast, limit = health): the client compares the secret health, not Lua.
function W.KillWindow(host, level)
    local win = CreateFrame("Frame", nil, host)
    win:SetClipsChildren(true)
    win:SetFrameLevel(level)
    win:Hide()
    local kbar = CreateFrame("StatusBar", nil, win)
    kbar:SetStatusBarTexture(FLAT)
    kbar:SetStatusBarColor(0, 0, 0, 0)
    kbar:SetMinMaxValues(0, 1)
    kbar:SetValue(0)
    kbar:SetPoint("RIGHT", win, "RIGHT", 0, 0)
    return win, kbar
end

function W.SizeKillWindow(win, kbar, width, height)
    win:SetSize(width, height)
    kbar:SetSize(200 * width, height)
end

-- Callbacks of the consumers --------------------------------------------------------------------------------------------

local listeners = {}

function W.OnRestyle(fn)
    for i = 1, #listeners do
        if listeners[i] == fn then
            return
        end
    end
    listeners[#listeners + 1] = fn
end

-- Settings, module state or theme changed: displays re-evaluate "enabled", style and content.
function W.Restyle()
    W.version = W.version + 1
    for i = 1, #listeners do
        local ok, err = pcall(listeners[i])
        if not ok then
            C.LogFailure("dots.widget.restyle", err)
        end
    end
end

-- Creation --------------------------------------------------------------------------------------------------------------

local function newSegment(clip, bar, level, index)
    local s = CreateFrame("StatusBar", nil, clip)
    s:SetFrameLevel(level + MAX_SEG + 1 - index)
    s:SetStatusBarTexture(FLAT)
    if type(s.SetReverseFill) == "function" then
        s:SetReverseFill(true)
    end
    s:SetMinMaxValues(0, 1)
    s:SetValue(0)
    s:SetWidth(1)
    local fill = bar:GetStatusBarTexture()
    s:SetPoint("TOPRIGHT", fill, "TOPRIGHT", 0, 0)
    s:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
    -- a hairline at the left edge of the strip separates the dots from each other
    local own = s:GetStatusBarTexture()
    local line = s:CreateTexture(nil, "OVERLAY")
    line:SetColorTexture(0, 0, 0, 0.6)
    line:SetWidth(Pixel.px(1))
    line:SetPoint("TOPLEFT", own, "TOPLEFT", 0, 0)
    line:SetPoint("BOTTOMLEFT", own, "BOTTOMLEFT", 0, 0)
    s.line = line
    s:Hide()
    return s
end

local function config()
    local profile = ns.DB.profile
    local modules = profile and profile.modules
    return modules and modules.dots or nil
end

-- Settings and size of the kill mark. Cheap enough to run on every restyle; the caller checks the version.
local function applyStyle(w)
    local cfg = config()
    w.mode = Dots.Mode()
    local c = cfg and cfg.color
    if type(c) == "table" and type(c[1]) == "number" and type(c[2]) == "number" and type(c[3]) == "number" then
        w.r, w.g, w.b, w.a = c[1], c[2], c[3], type(c[4]) == "number" and c[4] or 1
    else
        w.r, w.g, w.b, w.a = 1, 1, 1, 0.55
    end
    w.skullOn = cfg == nil or cfg.skull ~= false
    w.glowOn = w.skullOn -- the glow follows the skull (the saved "highlight" is not read)
    w.numOn = cfg ~= nil and cfg.number == true
    w.numTotal = nil
    local s = Dots.KillSize()
    local pad = floor(s / 4)
    local size = s + 2 * pad
    local win, kbar = w.window, w.kbar
    W.SizeKillWindow(win, kbar, size, size)
    w.glow:SetSize(size, size)
    w.glow:SetShown(w.glowOn)
    w.skull:SetSize(s, s)
    w.skull:ClearAllPoints()
    w.skull:SetPoint("RIGHT", kbar:GetStatusBarTexture(), "RIGHT", -pad, 0)
    win:ClearAllPoints()
    if w.place == "right" then
        -- shiftX: the host has something right of the bar (an icon) and the window stands behind it
        win:SetPoint("LEFT", w.bar, "RIGHT", Pixel.px(2) + (w.shiftX or 0), 0)
    else
        win:SetPoint("CENTER", w.bar, "TOP", 0, 0)
    end
    -- the number: right of the window (default), inside the bar at its right end, or above the window. The host names the
    -- setting (opts.numKey) when it lets the player choose.
    local num = w.num
    local where = w.numKey and cfg and cfg[w.numKey]
    num:ClearAllPoints()
    if where == "inside" then
        -- insetX: the right end of the bar is cut (a shape of the bar)
        num:SetPoint("RIGHT", w.bar, "RIGHT", -Pixel.px(3) - (w.insetX or 0), 0)
        num:SetJustifyH("RIGHT")
    elseif where == "above" then
        num:SetPoint("BOTTOMLEFT", win, "TOPLEFT", 0, Pixel.px(1))
        num:SetJustifyH("LEFT")
    else
        num:SetPoint("LEFT", win, "RIGHT", 1, 0)
        num:SetJustifyH("LEFT")
    end
    w.ver = nil -- the content is drawn again with the next Show
    w.styleVer = W.version
    return true
end

local function create(host, bar, opts)
    opts = opts or {}
    local level = opts.level or (bar:GetFrameLevel() + 1)
    local iconLevel = opts.iconLevel or (level + 10)
    local keys = KEYS[opts.kind] or KEYS.unit
    local w = { host = host, bar = bar, keys = keys, place = opts.place == "right" and "right" or "top", seg = {}, segV = { 0, 0, 0, 0 },
        nSeg = 0, killOn = false, kv = 0, on = false, numKey = opts.numKey, shiftX = opts.shiftX }
    local clip = CreateFrame("Frame", nil, host)
    clip:SetAllPoints(bar)
    clip:SetClipsChildren(true)
    clip:SetFrameLevel(level)
    clip:Hide()
    w.clip = clip
    -- the smallest cumulative value lies on top: the segments are made from the back to the front
    for i = MAX_SEG, 1, -1 do
        w.seg[i] = newSegment(clip, bar, level, i)
    end

    local win, kbar = W.KillWindow(host, iconLevel)
    w.window, w.kbar = win, kbar
    local fill = kbar:GetStatusBarTexture()
    local glow = win:CreateTexture(nil, "BACKGROUND")
    glow:SetTexture(D.tex.Glow)
    local r, g, b = D.color("danger")
    glow:SetVertexColor(r, g, b, 0.9)
    glow:SetPoint("RIGHT", fill, "RIGHT", 0, 0)
    w.glow = glow
    local skull = win:CreateTexture(nil, "ARTWORK")
    D.setIcon(skull, "dead")
    skull:SetVertexColor(1, 1, 1, 1)
    w.skull = skull

    -- the number sits right of the window, which clips: it needs a frame of its own unless the caller has a text layer
    local numParent = opts.textParent
    if not numParent then
        numParent = CreateFrame("Frame", nil, host)
        numParent:SetFrameLevel(iconLevel)
        w.numHost = numParent
    end
    local num = D.text(numParent, "number", "tiny", "theme")
    num:SetJustifyH("LEFT")
    num:Hide()
    w.num = num

    applyStyle(w)
    return w
end

-- Returns the widget, or nil when it cannot be made (the display then stays off).
-- opts.kind: "unit" (default), "plate" or "stage" selects the breaker keys.
function W.New(host, bar, opts)
    local keys = KEYS[opts and opts.kind] or KEYS.unit
    local w
    if not broken[keys.create] then
        w = C.guard(keys.create, create, host, bar, opts)
    end
    if w then
        STATS.widgetCreated = STATS.widgetCreated + 1
    elseif not broken[keys.create] then
        STATS.widgetFailed = STATS.widgetFailed + 1
    end
    return w
end

-- The textures that lie on the bar (the strips and their hairlines), always the same table: a host whose bar is no rectangle puts its
-- mask on them.
function W.Textures(w)
    local list = w.textures
    if not list then
        list = {}
        for i = 1, MAX_SEG do
            list[#list + 1] = w.seg[i]:GetStatusBarTexture()
            list[#list + 1] = w.seg[i].line
        end
        w.textures = list
    end
    return list
end

-- Size and style ------------------------------------------------------------------------------------------------------

-- The strips are as wide as the bar; both vertical anchors follow the health fill, so the height needs no value.
function W.Size(w, barWidth, barHeight)
    w.height = barHeight
    if type(barWidth) ~= "number" or barWidth ~= barWidth or barWidth <= 0 or w.width == barWidth then
        return
    end
    w.width = barWidth
    local seg = w.seg
    for i = 1, MAX_SEG do
        seg[i]:SetWidth(barWidth)
    end
end

function W.Style(w)
    if w.styleVer == W.version then
        return
    end
    local key = w.keys.style
    if broken[key] then
        W.Hide(w)
        return
    end
    if C.guard(key, applyStyle, w) ~= true then
        STATS.widgetFailed = STATS.widgetFailed + 1
        W.Hide(w)
    end
end

-- Content -------------------------------------------------------------------------------------------------------------

local function hideAll(w)
    w.clip:Hide()
    w.window:Hide()
    w.num:Hide()
    for i = 1, MAX_SEG do
        w.seg[i]:Hide()
    end
    w.nSeg, w.killOn = 0, false
    w.on, w.entry, w.ver, w.numTotal = false, nil, nil, nil
end

function W.Hide(w)
    if not w.on then
        return
    end
    -- no breaker here: hiding is the fallback of every other failure
    local ok, err = pcall(hideAll, w)
    if not ok then
        C.LogFailure("dots.widget.hide", err)
        w.on = false
    end
end

-- A failure of style or fill: the display goes off.
local function failed(w)
    STATS.widgetFailed = STATS.widgetFailed + 1
    w.on = true
    W.Hide(w)
end

-- Limits and values of the strips and the kill bar. hp and hpMax may be secret. The value is set again with the limits: a
-- client that clamps the value when the limit shrinks does not bring it back when the limit grows.
local function setLimits(w, hp, hpMax)
    if w.killOn then
        local k = w.kbar
        k:SetMinMaxValues(0, hp)
        k:SetValue(w.kv)
    end
    local seg, segV = w.seg, w.segV
    for i = 1, w.nSeg do
        local s = seg[i]
        s:SetMinMaxValues(0, hpMax)
        s:SetValue(segV[i])
    end
    return true
end

local function showCore(w, hp, hpMax, entry)
    if w.on and w.entry == entry and w.ver == entry.ver then
        return setLimits(w, hp, hpMax)
    end
    w.on = true
    local seg, segV = w.seg, w.segV
    local mode, n = w.mode, 0
    if mode == "total" then
        n = 1
        segV[1] = entry.total
        seg[1]:SetStatusBarColor(w.r, w.g, w.b, w.a)
    elseif mode == "split" then
        n = entry.nParts
        if n > MAX_SEG then
            n = MAX_SEG
        end
        for i = 1, n do
            segV[i] = entry.parts[i]
            local c = schoolColor(entry.schools[i])
            if c then
                seg[i]:SetStatusBarColor(c[1], c[2], c[3], w.a)
            else
                seg[i]:SetStatusBarColor(w.r, w.g, w.b, w.a)
            end
        end
    end
    local kill = entry.kill
    w.nSeg, w.kv, w.killOn = n, kill, w.skullOn and kill > 0
    setLimits(w, hp, hpMax)
    for i = 1, MAX_SEG do
        seg[i]:SetShown(i <= n and segV[i] > 0)
    end
    w.window:SetShown(w.killOn)
    local total = entry.total
    if w.numOn and total > 0 then
        if w.numTotal ~= total then
            w.numTotal = total
            if AbbreviateNumbers then
                w.num:SetText(AbbreviateNumbers(total))
            else
                w.num:SetFormattedText("%d", total)
            end
        end
        w.num:Show()
    else
        w.num:Hide()
        w.numTotal = nil
    end
    w.clip:Show()
    w.entry, w.ver = entry, entry.ver
    return true
end

local function showUnit(w, unit, entry)
    return showCore(w, UnitHealth(unit), UnitHealthMax(unit), entry)
end

-- Fills everything from the entry and the (secret) health of the unit and shows it.
function W.Show(w, unit, entry)
    if not entry or broken[w.keys.fill] then
        W.Hide(w)
        return
    end
    if C.guard(w.keys.fill, showUnit, w, unit, entry) ~= true then
        failed(w)
    end
end

-- The same with plain numbers, for the layout editor and the settings page.
function W.Preview(w, health, maxHealth, entry)
    if not entry or broken[w.keys.fill] then
        W.Hide(w)
        return
    end
    if C.guard(w.keys.fill, showCore, w, health, maxHealth, entry) ~= true then
        failed(w)
    end
end

-- The hot path of every UNIT_HEALTH / UNIT_MAXHEALTH of a unit that shows a forecast: only the limits.
local function healthLimits(w, unit)
    return setLimits(w, UnitHealth(unit), UnitHealthMax(unit))
end

function W.Health(w, unit)
    if broken[w.keys.fill] then
        W.Hide(w)
        return
    end
    if C.guard(w.keys.fill, healthLimits, w, unit) ~= true then
        failed(w)
    end
end
