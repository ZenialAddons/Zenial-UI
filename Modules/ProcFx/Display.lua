local ADDON, ns = ...

local C, D = ns.C, ns.D

local type, pcall, ipairs, tostring = type, pcall, ipairs, tostring

-- The proc effects around the figure: for every proc with a theme and a place one aura container of the client with one
-- button, an arc of light in the colour of the theme. The client shows and hides the button with the aura; Lua never reads an
-- aura or a stack count. Containers are made, filtered, moved and restyled out of combat only (in combat the change is
-- noted and made when the fight ends). No script is set on a button; the pulse is an animation group built in
-- initializeFrame.
local PF = ns.ProcFx or {}
ns.ProcFx = PF

-- The pulse (alpha 0.75 to 1, size 0.97 to 1.03, bouncing) waits for the in-game probe (/zui procfx probe): until it is
-- confirmed that a looping animation keeps running each time the client shows the button, the effect is a steady glow.
local ANIMATE = false
-- The theme textures are released by the owner; false would show the neutral arc for every theme.
local THEME_TEXTURES = true

local GROUP = "fx"
local MAX_TOTAL, MAX_SIDE = 8, 3
local PULSE_TIME = 0.8
local LATER = 0.5
-- Button size per step of the setting, for a side arc (width, height); the arc above and below is turned.
local SIZES = { { 70, 140 }, { 90, 180 }, { 110, 220 } }
local SIDES = { left = { "left" }, right = { "right" }, top = { "top" }, bottom = { "bottom" },
    sides = { "left", "right" }, topbottom = { "top", "bottom" } }

local running = false
local slots = {}                       -- one slot (container) per effect, by key "id:side"; it stays with its proc
local appliedSig = ""
PF.pending = false

local logged = {}

-- Runs fn; an error is logged (at most three times per key) and answers false. Never a breaker.
local function try(key, fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then
        return true, result
    end
    logged[key] = (logged[key] or 0) + 1
    if logged[key] <= 3 then
        C.LogFailure(key, result)
    end
    return false
end

local function restricted()
    local A = ns.Auras
    if type(A) == "table" and type(A.Restricted) == "function" then
        local ok, value = pcall(A.Restricted)
        if ok then
            return value == true
        end
    end
    return C.inCombat()
end

-- The pulse moves (alpha and size): below the animation level "Standard" the arc is a steady glow.
local function animated()
    local on = ANIMATE
    if PF.testAnimate ~= nil then
        on = PF.testAnimate == true
    end
    local k = ns.Perf and ns.Perf.k
    return on and not (k and type(k.animLevel) == "number" and k.animLevel < 2)
end
PF.Animated = animated

local function flowDirection(name, fallback)
    local util = _G.AnchorUtil
    local enum = type(util) == "table" and util.FlowDirection
    if type(enum) == "table" and enum[name] ~= nil then
        return enum[name]
    end
    return fallback
end

-- Plan --------------------------------------------------------------------------------------------------------------------

local function setting(name, fallback, low, high)
    local v = ns.DB.Get("modules.procfx." .. name)
    if type(v) ~= "number" or v ~= v then
        v = fallback
    end
    return math.max(low, math.min(high, v))
end

-- The effects to build: one item per side. Procs go in the order of the list; a proc that does not fit (three on a side, eight
-- in all, a double place counting two) gets nothing. count holds the effects per side, total all of them, status per spell
-- id "shown", "full" (a side already holds three) or "limit" (the cap of eight).
local function compute()
    local items, count, total, status = {}, { left = 0, right = 0, top = 0, bottom = 0 }, 0, {}
    for _, e in ipairs(PF.Assigned()) do
        local sides = SIDES[e.place]
        if sides then
            local full = false
            for _, side in ipairs(sides) do
                if count[side] >= MAX_SIDE then
                    full = true
                end
            end
            if not full and total + #sides <= MAX_TOTAL then
                for _, side in ipairs(sides) do
                    count[side] = count[side] + 1
                    total = total + 1
                    items[#items + 1] = { entry = e, side = side, index = count[side] - 1 }
                end
                status[e.id] = "shown"
            else
                status[e.id] = full and "full" or "limit"
            end
        end
    end
    return { items = items, count = count, total = total, status = status }
end

-- The plan is computed once and kept until the assignments or the list change (Sync, the events, PF.Set; a page that shows
-- the hints calls PF.Invalidate() when it opens), so asking Full, AtLimit or Status never reads the viewer again.
local cached

function PF.Invalidate()
    cached = nil
end

local function plan()
    if not cached then
        cached = compute()
    end
    return cached
end

-- Everything a button needs: size, centre relative to the layout item, texture and its mirroring, the stacks of "full".
local function specOf(item, step, distance)
    local e, side = item.entry, item.side
    local sideArt = side == "left" or side == "right"
    local base = SIZES[step]
    local w, h = base[1], base[2]
    if not sideArt then
        w, h = h, w
    end
    local extent = sideArt and w or h
    -- the distance is measured from the centre to the inner edge, so the centre stays free
    local offset = distance + extent / 2 + item.index * extent
    local dx, dy = 0, 0
    if side == "left" then
        dx = -offset
    elseif side == "right" then
        dx = offset
    elseif side == "top" then
        dy = offset
    else
        dy = -offset
    end
    local theme = THEME_TEXTURES and e.theme or "neutral"
    local art = D.tex.Proc and D.tex.Proc[theme] or nil
    local spec = { id = e.id, ids = e.ids or { e.id }, side = side, w = w, h = h, dx = dx, dy = dy,
        path = art and (sideArt and art.side or art.top) or nil,
        mirrorH = side == "right", mirrorV = side == "bottom",
        threshold = e.full and type(e.stacks) == "number" and e.stacks > 1 and e.stacks or nil }
    spec.sig = table.concat({ spec.id, side, w, h, dx, dy, theme, spec.threshold or 0, table.concat(spec.ids, ",") }, ":")
    return spec
end

-- Report -------------------------------------------------------------------------------------------------------------------

-- No room left at a place (three effects on one of its sides).
function PF.Full(place)
    local sides = SIDES[place]
    if not sides then
        return false
    end
    local count = plan().count
    for _, side in ipairs(sides) do
        if count[side] >= MAX_SIDE then
            return true
        end
    end
    return false
end

-- No room left for another effect (eight in all).
function PF.AtLimit()
    return plan().total >= MAX_TOTAL
end

-- What became of the proc with this spell id: "shown" (it has its containers), "full" (a side of its place already holds
-- three procs), "limit" (the cap of eight is reached, a double place needing two); nil: not assigned.
function PF.Status(id)
    return plan().status[id]
end

-- Buttons ------------------------------------------------------------------------------------------------------------------

local function keyOf(spec)
    return "procfx.effect." .. tostring(spec.id)
end

local function paint(key, tex, spec)
    if spec.path then
        try(key, tex.SetTexture, tex, spec.path)
    end
    try(key, tex.SetTexCoord, tex, spec.mirrorH and 1 or 0, spec.mirrorH and 0 or 1, spec.mirrorV and 1 or 0,
        spec.mirrorV and 0 or 1)
    if type(tex.SetBlendMode) == "function" then
        try(key, tex.SetBlendMode, tex, "ADD")
    end
end

-- The looping pulse, built once with the button; no script.
local function pulse(key, btn)
    local ok, group = try(key, function()
        local g = btn:CreateAnimationGroup()
        local alpha = g:CreateAnimation("Alpha")
        alpha:SetFromAlpha(0.75)
        alpha:SetToAlpha(1)
        alpha:SetDuration(PULSE_TIME)
        alpha:SetOrder(1)
        local scale = g:CreateAnimation("Scale")
        scale:SetScaleFrom(0.97, 0.97)
        scale:SetScaleTo(1.03, 1.03)
        scale:SetDuration(PULSE_TIME)
        scale:SetOrder(1)
        g:SetLooping("BOUNCE")
        g:Play()
        return g
    end)
    return ok and group or nil
end

-- Makes the button what the effect asks for. Every step on its own pcall; pieces are kept as soon as they exist.
local function style(parts, spec)
    local btn, key = parts.btn, keyOf(spec)
    try(key, btn.SetSize, btn, spec.w, spec.h)
    if not parts.art then
        local ok, tex = try(key, function()
            local t = btn:CreateTexture(nil, "ARTWORK")
            t:SetAllPoints(btn)
            return t
        end)
        parts.art = ok and tex or nil
    end
    if parts.art then
        paint(key, parts.art, spec)
    end
    local gated = false
    if spec.threshold then
        if not parts.gate then
            local ok, gate = try(key, function()
                local g = CreateFrame("StatusBar", nil, btn)
                g:SetAllPoints(btn)
                g:EnableMouse(false)
                g:Hide()
                return g
            end)
            parts.gate = ok and gate or nil
        end
        if parts.gate and not parts.gateArt then
            local ok, tex = try(key, function()
                local t = parts.gate:CreateTexture(nil, "ARTWORK")
                t:SetAllPoints(parts.gate)
                return t
            end)
            parts.gateArt = ok and tex or nil
        end
        if parts.gateArt then
            paint(key, parts.gateArt, spec)
        end
        if parts.gate and parts.gateArt and parts.bound ~= spec.threshold then
            -- the client shows the gate from the maximum of stacks on; Lua never reads the count
            local ok = type(btn.SetApplicationBar) == "function"
                and try(key, btn.SetApplicationBar, btn, parts.gate,
                    { minApplications = spec.threshold, maxApplications = spec.threshold })
            if ok then
                parts.bound = spec.threshold
            end
        end
        gated = parts.bound == spec.threshold
    end
    -- full stacks: the art hangs under the gate; when it cannot be bound the effect stays off instead of showing at once
    if parts.art then
        parts.art:SetShown(not spec.threshold)
    end
    if parts.gateArt then
        parts.gateArt:SetShown(gated)
    end
    return spec.threshold == nil or gated
end

-- initializeFrame: runs for every button the client creates.
local function build(slot, btn)
    local parts = { btn = btn }
    slot.parts[#slot.parts + 1] = parts
    local spec = slot.spec
    -- the button takes no mouse input and cancels nothing
    try(keyOf(spec), btn.EnableMouse, btn, false)
    if type(btn.SetCancelAuraButtons) == "function" then
        try(keyOf(spec), btn.SetCancelAuraButtons, btn, nil)
    end
    style(parts, spec)
    if animated() then
        parts.pulse = pulse(keyOf(spec), btn)
    end
end

-- Containers ---------------------------------------------------------------------------------------------------------------

local function layoutOptions(spec)
    return { elementSpacing = 0, lineSpacing = 0, groupSpacing = 0, forceNewLine = false,
        elementWidth = spec.w, elementHeight = spec.h }
end

local function filterOf(spec)
    local set = {}
    for _, id in ipairs(spec.ids) do
        set[id] = true
    end
    return { includeSpellIDs = set }
end

local function holderFrame()
    local item = ns.Layout and ns.Layout.Item("procfx")
    return item and item.holder or nil
end

local function switchOff(slot)
    local frame = slot.frame
    if frame then
        if slot.grouped and type(frame.SetAuraGroupEnabled) == "function" then
            pcall(frame.SetAuraGroupEnabled, frame, GROUP, false)
        end
        if type(frame.SetEnabled) == "function" then
            pcall(frame.SetEnabled, frame, false)
        end
        if type(frame.Hide) == "function" then
            pcall(frame.Hide, frame)
        end
    end
    slot.sig, slot.on = nil, false
end

-- Makes the container and its group once; true when it is ready.
local function ready(slot, spec, holder)
    if slot.grouped then
        return true
    end
    local key = keyOf(spec)
    if not slot.frame then
        local ok, frame = try(key, CreateFrame, "AuraContainer", nil, holder, "CustomAuraContainerTemplate")
        if not ok or type(frame) ~= "table" then
            return false
        end
        slot.frame = frame
    end
    local frame = slot.frame
    if type(frame.AddAuraGroup) ~= "function" or type(frame.SetUnit) ~= "function" or type(frame.SetEnabled) ~= "function"
        or type(frame.SetFlowLayoutAnchorPoint) ~= "function" or type(frame.SetAuraGroupCandidateFilters) ~= "function"
        or type(frame.SetAuraGroupLayout) ~= "function" or type(frame.SetAuraGroupEnabled) ~= "function" then
        switchOff(slot)
        return false
    end
    slot.spec = spec
    local ok = try(key, function()
        frame:SetSize(spec.w, spec.h)
        frame:SetUnit("player")
        frame:SetEnabled(true)
        if frame.SetEditModePreviewEnabled then
            pcall(frame.SetEditModePreviewEnabled, frame, false)
        end
        frame:SetFlowLayoutAnchorPoint("TOPLEFT")
        frame:SetFlowLayoutGrowthDirection(flowDirection("Right", 1), flowDirection("Down", -1))
        frame:SetFlowLayoutMaximumLineSize(nil)
        -- a retry after a half done first run: the group may already be there
        local has = false
        if type(frame.HasAuraGroup) == "function" then
            local okHas, found = pcall(frame.HasAuraGroup, frame, GROUP)
            has = okHas and found == true
        end
        if not has then
            frame:AddAuraGroup(GROUP, "HELPFUL", {
                maxFrameCount = 1,
                candidateFilters = filterOf(spec),
                layout = layoutOptions(spec),
                initializeFrame = function(btn)
                    try(keyOf(slot.spec or spec), build, slot, btn)
                end,
            })
        end
    end)
    if not ok then
        switchOff(slot)
        return false
    end
    slot.grouped = true
    return true
end

-- Brings one container to the effect: filter, size, place, look.
local function place(slot, spec, holder)
    slot.parts = slot.parts or {}
    if not ready(slot, spec, holder) then
        return false
    end
    if slot.sig == spec.sig and slot.on then
        return true
    end
    slot.spec = spec
    local frame, key = slot.frame, keyOf(spec)
    local good = true
    local function step(fn, ...)
        if not try(key, fn, ...) then
            good = false
        end
    end
    step(frame.SetSize, frame, spec.w, spec.h)
    step(frame.ClearAllPoints, frame)
    step(frame.SetPoint, frame, "CENTER", holder, "CENTER", spec.dx, spec.dy)
    step(frame.SetAuraGroupCandidateFilters, frame, GROUP, filterOf(spec))
    step(frame.SetAuraGroupLayout, frame, GROUP, layoutOptions(spec))
    step(frame.SetAuraGroupEnabled, frame, GROUP, true)
    step(frame.SetEnabled, frame, true)
    step(frame.Show, frame)
    for _, parts in ipairs(slot.parts) do
        local ok, done = try(key, style, parts, spec)
        if not ok or done ~= true then
            good = false
        end
    end
    if good then
        slot.sig, slot.on = spec.sig, true
    else
        -- no stale proc stays at the new place; the next sync tries again
        switchOff(slot)
    end
    return good
end

-- Sync ---------------------------------------------------------------------------------------------------------------------

local function desired()
    local items = plan().items
    local step, distance = setting("size", 2, 1, 3), setting("distance", 110, 50, 300)
    step = math.floor(step + 0.5)
    local specs, sigs = {}, {}
    for i, item in ipairs(items) do
        specs[i] = specOf(item, step, distance)
        sigs[i] = specs[i].sig
    end
    return specs, table.concat(sigs, "|")
end

-- Makes the containers match the assignments. In combat only the fact that something waits is noted.
function PF.Sync()
    if not running then
        return
    end
    if C.inCombat() or restricted() then
        -- the cached plan stays; PF.Set and the events already dropped it when something changed
        local _, waiting = desired()
        PF.pending = waiting ~= appliedSig
        return
    end
    cached = nil
    local specs, sig = desired()
    local holder = holderFrame()
    if not holder then
        return
    end
    local used = {}
    for _, spec in ipairs(specs) do
        local key = spec.id .. ":" .. spec.side
        used[key] = true
        slots[key] = slots[key] or {}
        try(keyOf(spec), place, slots[key], spec, holder)
    end
    for key, slot in pairs(slots) do
        if not used[key] then
            switchOff(slot)
        end
    end
    appliedSig = sig
    PF.pending = false
end

local scheduled = false
-- The cooldown viewer follows a change of talents a moment later.
local function later()
    cached = nil
    if scheduled then
        return
    end
    scheduled = true
    C_Timer.After(LATER, function()
        scheduled = false
        PF.Sync()
    end)
end

local function sync()
    PF.Sync()
end

-- Called by the module when it is switched on: the events (they are removed with the module) and the first sync.
function PF.Start(m)
    running = true
    m:On("PLAYER_ENTERING_WORLD", sync)
    -- always a sync, not only when something waits: a change made under restriction (a /reload in combat) is not marked
    m:On("PLAYER_REGEN_ENABLED", sync)
    m:On("ADDON_RESTRICTION_STATE_CHANGED", sync)
    m:On("SPELLS_CHANGED", later)
    m:On("PLAYER_TALENT_UPDATE", later)
    m:On("ACTIVE_TALENT_GROUP_CHANGED", later)
    m:On("TRAIT_CONFIG_UPDATED", later)
    m:On("COOLDOWN_VIEWER_DATA_LOADED", later)
    PF.Sync()
end

-- Called by the module when it is switched off (out of combat): every container off and hidden.
function PF.Stop()
    running = false
    PF.pending = false
    appliedSig = ""
    for _, slot in pairs(slots) do
        switchOff(slot)
    end
end

-- Preview ------------------------------------------------------------------------------------------------------------------

-- What the settings page draws on its stage with the same parts as the real buttons: the specs of the effects of the plan (a
-- neutral pair left and right when no proc has a place yet), the art painter and the pulse. Nothing here touches a container.
function PF.PreviewSpecs()
    local step = math.floor(setting("size", 2, 1, 3) + 0.5)
    local distance = setting("distance", 110, 50, 300)
    local specs, sample = {}, false
    for i, item in ipairs(plan().items) do
        specs[i] = specOf(item, step, distance)
    end
    if #specs == 0 then
        sample = true
        for i, side in ipairs({ "left", "right" }) do
            specs[i] = specOf({ entry = { id = 0, theme = "neutral" }, side = side, index = 0 }, step, distance)
        end
    end
    return specs, sample
end

function PF.PaintArt(tex, spec)
    paint("procfx.preview", tex, spec)
end

function PF.Pulse(btn)
    if animated() then
        return pulse("procfx.preview", btn)
    end
    return nil
end

-- A level change: the pulses that exist stop below "Standard" (the arc stays a steady glow) and run again from it on.
if ns.E and ns.E.On then
    ns.E.On("ZUI_PERF_CHANGED", function()
        local on = animated()
        for _, slot in pairs(slots) do
            for _, parts in ipairs(slot.parts or {}) do
                local group = parts.pulse
                if group then
                    if on then
                        if not group:IsPlaying() then
                            group:Play()
                        end
                    else
                        group:Stop()
                    end
                end
            end
        end
    end, "procfx.pulse") -- not the module id: switching the module off (E.OffAll) must not cut this
end
