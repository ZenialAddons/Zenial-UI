local ADDON, ns = ...

local C, E = ns.C, ns.E
local CT = ns.CombatText

local type, pcall, ipairs, math, table = type, pcall, ipairs, math, table
local GetTime = GetTime

-- The shared text engine of the crit, heal, kill and kill-streak texts. It is a library, not a module: the owners (Damage
-- Text texts, Kill streak) call CT.Acquire(owner) and CT.Release(owner); it runs while at least one owner holds it.
--
--   CT.Show(kind, opts) -> boolean (true when a text is shown)
--     kind      label of the text and default rank: "crit" 1, "heal" 1, "kill" 2, "proc" 3, "streak" 4
--     opts      text (string, required), font (style id, see CT.Fonts), color / color2 ({r,g,b}), gradient (bool),
--               size (final scale, default 1), sizeFactor (extra factor, e.g. the escalation of a kill streak),
--               anim (see CT.Animations), duration (s), intensity (animation strength), alpha, flash (bool),
--               mode "nameplate" | "fixed", guid / unit (nameplate mode), anchor (frame, fixed mode), x, y (fixed mode
--               offset), rank (overrides the kind rank), maxEffects (1 to 6, default 3), spacing (distance of stacked
--               lines at size 1), combine (merge crit / heal of the same place into "x2"), gap (min seconds between
--               crit / heal texts), preview (shows without Acquire and evicts others)
--   CT.Acquire(owner), CT.Release(owner), CT.IsRunning(), CT.Clear(), CT.Count()
-- Nameplate mode shows nothing when no plate is found. Nothing here reads a protected value.
-- The animation level (CT.Level) is read by the curves: below level 2 the texts stand still at fixed places beside each other
-- (CT.StackOffset) and the screen flash stays off; at level 0 a timer (E.Every) drives the texts instead of an OnUpdate, since
-- nothing is drawn between start and end. A level change takes effect at the next update of the running texts.

local MULTIPLY = "\195\151" -- UTF-8 multiplication sign
local FLASH_TIME = .3
local RANKS = { streak = 4, proc = 3, kill = 2, crit = 1, heal = 1 }
local KEY = "combattext"
local TICK_KEY, STATIC_TICK = "ZUI_combattext", 0.05

local owners, ownerCount = {}, 0
local pool, active = {}, {}
local driver, flashFrame, flashTexture, flashFailed
local ticking -- the timer of level 0 runs
local flash
local lastGraphicAt
local gradientCache, gradientCount = {}, 0

local function fail(where, err)
    pcall(C.LogFailure, KEY .. "." .. where, err)
end

local function now()
    return GetTime()
end

local function limitOf(opts)
    local value = opts.maxEffects
    if type(value) ~= "number" or value ~= value then
        value = 3
    end
    return math.max(1, math.min(6, math.floor(value)))
end

local function color(value)
    if type(value) == "table" and type(value[1]) == "number" and type(value[2]) == "number"
        and type(value[3]) == "number" then
        return value
    end
    return { 1, 1, 1 }
end

-- Gradient text is cached by text and colors; the cache is dropped at 64 entries.
local function displayText(effect, text)
    if effect.gradient ~= true then
        return text
    end
    local c1, c2 = effect.color, effect.color2
    local key = string.format("%s|%.3f|%.3f|%.3f|%.3f|%.3f|%.3f", text, c1[1], c1[2], c1[3], c2[1], c2[2], c2[3])
    local cached = gradientCache[key]
    if not cached then
        if gradientCount >= 64 then
            gradientCache, gradientCount = {}, 0
        end
        cached = CT.GradientText(text, c1, c2)
        gradientCache[key], gradientCount = cached, gradientCount + 1
    end
    return cached
end

-- Frames ----------------------------------------------------------------------------------------------------------------

local function freeFrame(limit)
    for _, frame in ipairs(pool) do
        if not frame:IsShown() then
            return frame
        end
    end
    if #pool >= limit then
        return nil
    end
    local frame = CreateFrame("Frame", nil, UIParent)
    pool[#pool + 1] = frame
    frame:Hide()
    frame:SetSize(430, 130)
    frame:SetFrameStrata("HIGH")
    frame:EnableMouse(false)
    frame.text = frame:CreateFontString(nil, "OVERLAY")
    frame.text:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 55, "OUTLINE")
    frame.text:SetPoint("CENTER")
    frame.text:SetShadowOffset(3, -3)
    return frame
end

local function hide(effect)
    if effect.frame then
        pcall(effect.frame.Hide, effect.frame)
        effect.frame = nil
    end
end

local function evict(index)
    local effect = table.remove(active, index)
    if effect then
        hide(effect)
    end
end

local function paint(effect, text)
    local frame = effect.frame
    local path, size, flags = CT.FontStyle(effect.font)
    local ok, applied = pcall(frame.text.SetFont, frame.text, path, size, flags)
    if not ok or applied == false then
        pcall(frame.text.SetFont, frame.text, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 55, "OUTLINE")
    end
    if effect.gradient == true then
        frame.text:SetTextColor(1, 1, 1, 1)
    else
        frame.text:SetTextColor(effect.color[1], effect.color[2], effect.color[3], 1)
    end
    frame.text:SetText(displayText(effect, text))
end

-- Where the effect sits: the plate (nameplate mode) or the anchor frame of the owner (fixed mode). `offset`: the stacking
-- offset upwards (effect.offset while texts move, effect.staticOffset while they stand still).
local function point(effect, dx, dy, size, offset)
    local frame = effect.frame
    frame:ClearAllPoints()
    if effect.mode == "nameplate" then
        frame:SetPoint("CENTER", effect.target, "TOP", dx / size, (45 + dy + offset) / size)
    else
        frame:SetPoint("CENTER", effect.target, "CENTER", (effect.x + dx) / size, (effect.y + dy + offset) / size)
    end
end

-- The fixed place of a standing text, once: the lowest free one beside the other standing texts of its place.
local function settle(effect)
    if effect.staticOffset == nil then
        effect.staticOffset = CT.StackOffset(effect.staticHeight, effect.spacingStep, active, #active, effect.stackKey)
    end
    return effect.staticOffset
end

-- Nameplates -------------------------------------------------------------------------------------------------------------

local function unitToken(opts, guid)
    local unit = opts.unit
    if type(unit) == "string" and unit:find("^nameplate%d+$") then
        return unit
    end
    if guid == nil and type(unit) ~= "string" then
        return nil
    end
    for i = 1, 40 do
        local token = "nameplate" .. i
        if UnitExists and UnitExists(token) then
            if guid ~= nil then
                if C.plain(UnitGUID(token)) == guid then
                    return token
                end
            elseif UnitIsUnit and C.plain(UnitIsUnit(token, unit)) == true then
                return token
            end
        end
    end
    return nil
end

-- The frame to put a text on for the unit, through ZENIAL UI's own anchor logic (also for native Blizzard plates).
-- Returns frame, token, guid, or nil when the unit has no plate to show it on.
local function plateFor(opts)
    local guid = C.plain(opts.guid)
    if type(guid) ~= "string" or guid == "" then
        guid = nil
    end
    local token = unitToken(opts, guid)
    if token and guid == nil then
        -- found by unit: remember the plate unit's own GUID when it can be read
        local own = C.plain(UnitGUID(token))
        if type(own) == "string" and own ~= "" then
            guid = own
        end
    end
    if not token or not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then
        return nil
    end
    local ok, native = pcall(C_NamePlate.GetNamePlateForUnit, token)
    if not ok or type(native) ~= "table" then
        native = nil
    end
    local provider = ZenialUI and ZenialUI.NameplateAnchor
    local status, anchor = "native", nil
    if provider and provider.Get then
        status, anchor = provider.Get(token, native)
    end
    if status == "zenial" and anchor then
        -- the anchor is a 1 x 1 child at the right edge of the plate; the text hangs on the plate itself
        local pOk, parent = pcall(anchor.GetParent, anchor)
        return pOk and type(parent) == "table" and parent or anchor, token, guid
    elseif status == "native" and native then
        return native, token, guid
    end
    return nil
end

-- Does the effect still belong to its plate? A reused or removed plate stops the text at once.
local function plateValid(effect)
    if effect.mode ~= "nameplate" then
        return true
    end
    if effect.guid then
        if C.plain(UnitGUID(effect.token)) ~= effect.guid then
            return false
        end
    elseif effect.unit then
        -- no readable GUID: the plate must still belong to the unit it was found for
        if C.plain(UnitIsUnit(effect.token, effect.unit)) ~= true then
            return false
        end
    elseif C.plain(UnitExists(effect.token)) ~= true then
        return false
    end
    local ok, shown = pcall(effect.target.IsShown, effect.target)
    return ok and shown == true
end

-- Flash ------------------------------------------------------------------------------------------------------------------

local function hideFlash()
    flash = nil
    if flashFrame then
        pcall(flashFrame.Hide, flashFrame)
    end
end

-- Screen flash: one reused full-screen texture, linear fade in FLASH_TIME seconds.
local function startFlash(effect, t)
    if flashFailed then
        return false
    end
    if not flashFrame then
        local ok, frame, texture = pcall(function()
            local created = CreateFrame("Frame", nil, UIParent)
            created:SetAllPoints(UIParent)
            created:SetFrameStrata("BACKGROUND")
            created:EnableMouse(false)
            local layer = created:CreateTexture(nil, "BACKGROUND")
            layer:SetAllPoints(created)
            created:Hide()
            return created, layer
        end)
        if not ok or not frame then
            flashFailed = true
            return false
        end
        flashFrame, flashTexture = frame, texture
    end
    local peak = .06 + (type(effect.intensity) == "number" and effect.intensity or 2) * .08
    local c = effect.color
    local ok = pcall(function()
        flashTexture:SetColorTexture(c[1], c[2], c[3], peak)
        flashFrame:SetAlpha(1)
        flashFrame:Show()
    end)
    if not ok then
        flashFailed = true
        hideFlash()
        return false
    end
    flash = { started = t, peak = peak, r = c[1], g = c[2], b = c[3] }
    return true
end

-- Update loop ------------------------------------------------------------------------------------------------------------

local function step(effect, scale, alpha, dx, dy, static)
    if not plateValid(effect) then
        hide(effect)
        return
    end
    local size = effect.scale * scale
    effect.frame:SetScale(size)
    effect.frame:SetAlpha(alpha * effect.alpha)
    if static then
        -- a standing text keeps its point; it is set again only when the place changed (the start, a level change)
        if effect.pointed ~= effect.staticOffset then
            point(effect, 0, 0, size, effect.staticOffset)
            effect.pointed = effect.staticOffset
        end
    else
        point(effect, dx, dy, size, effect.offset)
        effect.pointed = nil
    end
end

local function stopTimer()
    if ticking then
        ticking = false
        E.Cancel(TICK_KEY)
    end
end

local function sleepIfIdle()
    if #active == 0 and flash == nil then
        if driver then
            driver:Hide()
        end
        stopTimer()
    end
end

function CT.Update(t)
    local level = CT.Level()
    local static = CT.Static(level)
    if static then
        -- texts that started while they moved get their fixed places, the oldest first
        for index = 1, #active do
            if active[index].frame then
                settle(active[index])
            end
        end
        if flash then
            hideFlash()
        end
    end
    for index = #active, 1, -1 do
        local effect = active[index]
        local scale, alpha, dx, dy, done = CT.Animation(effect.anim, t - effect.started, effect.duration, effect.intensity,
            level)
        if done then
            hide(effect)
            table.remove(active, index)
        elseif effect.frame then
            local ok, err = pcall(step, effect, scale, alpha, dx, dy, static)
            if not ok then
                fail("step", err)
                hide(effect)
            end
            -- an effect without a frame is invisible: it frees its place at once
            if not effect.frame then
                table.remove(active, index)
            end
        end
    end
    if flash then
        local progress = (t - flash.started) / FLASH_TIME
        if progress >= 1 or progress < 0 then
            hideFlash()
        else
            local ok = pcall(flashTexture.SetColorTexture, flashTexture, flash.r, flash.g, flash.b, flash.peak * (1 - progress))
            if not ok then
                flashFailed = true
                hideFlash()
            end
        end
    end
    sleepIfIdle()
end

local function tick()
    CT.Update(now())
end

-- Level 0: a timer (nothing moves, only the end and a lost plate are looked for); else the OnUpdate of the driver.
local function wake()
    if CT.Level() < 1 then
        if driver then
            driver:Hide()
        end
        if not ticking then
            ticking = true
            E.Every(TICK_KEY, STATIC_TICK, tick)
        end
        return
    end
    stopTimer()
    if not driver then
        driver = CreateFrame("Frame", nil, UIParent)
        driver:SetScript("OnUpdate", tick)
    end
    driver:Show()
end

-- A level change: running texts switch the driver and settle at their next update.
E.On("ZUI_PERF_CHANGED", function()
    if #active > 0 or flash ~= nil then
        wake()
    end
end, KEY)

-- Placing ----------------------------------------------------------------------------------------------------------------

local function place(kind, opts, t)
    local text = opts.text
    if type(text) ~= "string" or text == "" then
        return false
    end
    local preview = opts.preview == true
    local mode = opts.mode
    if mode ~= "nameplate" and mode ~= "fixed" then
        mode = opts.anchor and "fixed" or "nameplate"
    end
    local target, token, guid
    if mode == "nameplate" then
        target, token, guid = plateFor(opts)
    else
        target = opts.anchor
        if target == nil and preview then
            target = UIParent
        end
        if type(target) ~= "table" or not target.SetPoint then
            target = nil
        end
    end
    if not target then
        return false
    end
    local rank = type(opts.rank) == "number" and opts.rank or RANKS[kind] or 1
    local pair = kind == "crit" or kind == "heal"
    if opts.combine == true and pair then
        for index = #active, 1, -1 do
            local effect = active[index]
            if effect.kind == kind and effect.target == target and effect.frame then
                effect.count = (effect.count or 1) + 1
                effect.started = t
                paint(effect, effect.baseText .. " " .. MULTIPLY .. effect.count)
                if not preview then
                    lastGraphicAt = t
                end
                return true
            end
        end
    end
    local gap = opts.gap
    if pair and not preview and type(gap) == "number" and gap > 0 and lastGraphicAt and t - lastGraphicAt < gap then
        return false
    end
    local limit = limitOf(opts)
    while #active >= limit do
        local victim
        for index = 1, #active do
            local effect = active[index]
            if (preview or effect.rank < rank) and (not victim or effect.started < active[victim].started) then
                victim = index
            end
        end
        if not victim then
            return false
        end
        evict(victim)
    end
    local slot, taken = 0, true
    while taken do
        taken = false
        for index = 1, #active do
            local effect = active[index]
            if effect.frame and effect.target == target and effect.slot == slot then
                taken = true
                break
            end
        end
        if taken then
            slot = slot + 1
        end
    end
    local base = type(opts.size) == "number" and opts.size > 0 and opts.size or 1
    local factor = type(opts.sizeFactor) == "number" and opts.sizeFactor > 0 and opts.sizeFactor or 1
    local frame = freeFrame(limit)
    if not frame then
        return false
    end
    local effect = {
        frame = frame, kind = kind, rank = rank, mode = mode, target = target, token = token, guid = guid,
        unit = type(opts.unit) == "string" and not opts.unit:find("^nameplate%d+$") and opts.unit or nil,
        slot = slot, started = t, scale = base * factor, baseText = text, count = 1,
        font = opts.font, color = color(opts.color), color2 = color(opts.color2), gradient = opts.gradient == true,
        anim = opts.anim, duration = opts.duration, intensity = opts.intensity,
        alpha = type(opts.alpha) == "number" and opts.alpha or 1,
        x = type(opts.x) == "number" and opts.x or 0, y = type(opts.y) == "number" and opts.y or 0,
        stackKey = target,
    }
    -- spacing is given for size 1 and follows the base size, so lines keep their distance
    effect.spacingStep = (type(opts.spacing) == "number" and opts.spacing > 0 and opts.spacing or 0) * base
    effect.offset = slot * effect.spacingStep
    local _, fontSize = CT.FontStyle(effect.font)
    effect.staticHeight = fontSize * effect.scale
    local level = CT.Level()
    local static = CT.Static(level)
    if static then
        for index = 1, #active do
            if active[index].frame then
                settle(active[index])
            end
        end
    end
    paint(effect, text)
    frame:SetScale(effect.scale)
    frame:SetAlpha(level < 1 and effect.alpha or 1)
    point(effect, 0, 0, effect.scale, static and settle(effect) or effect.offset)
    effect.pointed = static and effect.staticOffset or nil
    frame:Show()
    active[#active + 1] = effect
    if not preview and pair then
        lastGraphicAt = t
    end
    -- the screen flash is decoration: only where things move (the setting stays as it is)
    if opts.flash == true and not static then
        startFlash(effect, t)
    end
    wake()
    return true
end

function CT.Show(kind, opts)
    if type(opts) ~= "table" or (ownerCount == 0 and opts.preview ~= true) then
        return false
    end
    local ok, result = pcall(place, kind, opts, now())
    if not ok then
        fail("place", result)
        return false
    end
    return result == true
end

-- Owners -----------------------------------------------------------------------------------------------------------------

function CT.Clear()
    for i = #active, 1, -1 do
        hide(active[i])
        active[i] = nil
    end
    hideFlash()
    lastGraphicAt = nil
    sleepIfIdle()
end

function CT.Acquire(owner)
    if owner == nil or owners[owner] then
        return false
    end
    owners[owner] = true
    ownerCount = ownerCount + 1
    return true
end

function CT.Release(owner)
    if owner == nil or not owners[owner] then
        return false
    end
    owners[owner] = nil
    ownerCount = ownerCount - 1
    if ownerCount == 0 then
        CT.Clear()
    end
    return true
end

function CT.IsRunning()
    return ownerCount > 0
end

function CT.Count()
    return #active
end
