local ADDON, ns = ...

local C, D, E, Perf, CD = ns.C, ns.D, ns.E, ns.Perf, ns.CD

local type, pairs, pcall = type, pairs, pcall

-- Tracked boosts in the alert row (N-05b). The glow events of the client never arrive on this client, so short-lived
-- stat boosts that the client's cooldown manager tracks for the class (CD.Watch.Tracked: categories TrackedBuff and
-- TrackedBar) are shown by the client's own aura container (CustomAuraContainerTemplate) instead, as a child of the row's
-- content: it filters the player's helpful auras by the spell ids of the boosts, draws the buttons with stack count and
-- remaining time, and shows and hides them itself, in combat too. Addon code never reads an aura in combat.
--
--   Candidates   every id of the entries that are not known to be lasting (Watch.TrackedKind ~= "long") and that the
--                player did not switch off on the "Procs" page, less what an enabled element of its own shows
--                (CD.TrackedEl: "Verfolgte Stärkungseffekte", "Verfolgte Leisten").
--   Lifecycle    created, re-filtered and resized out of combat only (E.AfterCombat), one frame later than the request,
--                never from inside the row's own reconcile.
--   Placement    the container starts half an icon left of the row's centre and grows to the right; while it holds
--                candidates the row's own icons grow to the left from there (CD.ProcsReconcile asks T.Place).
--   Buttons      built in the initializeFrame callback, step by step and each step on its own pcall. After the callback
--                the client flags a button as forbidden for addon code while auras are secret (see Auras/Container.lua), so
--                later restyling waits until Auras.Restricted() is false. No shared breaker key: a refusal concerns one
--                button.
--   Sound        none. Seen in the game: a script hooked on such a button (HookScript "OnShow") makes the client's own
--                Button:SetShown fail ("Cannot be called with secrets due to existing script handlers"), which broke
--                the whole container. So no script is ever set or hooked on these buttons, and a tracked boost shows
--                without a sound: nothing in Lua learns that it appeared.
--   Full stacks  with procs.maxStackGlow on, every candidate that stacks (C_Spell.GetSpellMaxCumulativeAuraApplications
--                above 1, read out of combat and kept per id: spell data does not change) moves into a group of its own
--                per maximum, with one place per boost, taken from the row's maximum. Their buttons carry a StatusBar the
--                client shows from that maximum on (SetApplicationBar, minApplications = maximum); the accent ring and the
--                glow hang under that bar, so the client decides when they show and Lua never reads the stack count. An
--                unreadable maximum is no stacking boost. When a bar cannot be bound every boost goes back to the shared
--                group.

local T = { buttons = setmetatable({}, { __mode = "k" }),
    on = false, sig = "", dirty = false, stacks = {}, stackPlaces = 0, stackSig = "" }
CD.Tracked = T

local GROUP, STACK_GROUP = "tracked", "trackedStack"
local KEY, KEY_STYLE, KEY_STACK = "cooldowns.tracked", "cooldowns.tracked.style", "cooldowns.tracked.stack"
local SETTING_STACK = "modules.cooldowns.procs.maxStackGlow"
local KEY_APPLY, KEY_SYNC = "zui_tracked_apply", "zui_tracked_sync"
local SCAN_DELAY = 0.5
local EVENTS = { "ZUI_WATCH_CHANGED", "ZUI_SETTING_CHANGED", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED", "ADDON_RESTRICTION_STATE_CHANGED" }
local LINES = { "top", "bottom", "left", "right" }

local logged = {}

-- Runs fn; an error is logged (at most three times per key) and answers nil. Never a breaker.
local function try(key, fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then
        return result
    end
    logged[key] = (logged[key] or 0) + 1
    if logged[key] <= 3 then
        C.LogFailure(key, result)
    end
    return nil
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

local function flowDirection(name, fallback)
    local util = _G.AnchorUtil
    local enum = type(util) == "table" and util.FlowDirection
    if type(enum) == "table" and enum[name] ~= nil then
        return enum[name]
    end
    return fallback
end

-- Candidates -------------------------------------------------------------------------------------------------------------

local maxStacks = {}      -- spell id -> its maximum of stacks (above 1), or false: it does not stack

-- The maximum of stacks of an aura (nil: it does not stack, or it cannot be told; then the second value is true while
-- the answer was secret, so it is asked again when auras are readable).
local function stacksOf(id)
    local known = maxStacks[id]
    if known ~= nil then
        return known or nil
    end
    local api = type(C_Spell) == "table" and C_Spell.GetSpellMaxCumulativeAuraApplications
    if type(api) ~= "function" then
        return nil
    end
    local ok, value = pcall(api, id)
    value = ok and C.plain(value) or nil
    if type(value) ~= "number" then
        return nil, ok     -- secret while auras are restricted: asked again later
    end
    maxStacks[id] = value > 1 and value or false
    return value > 1 and value or nil
end

local function stacksWanted()
    local cfg = CD.Procs()
    return not T.stackFailed and cfg ~= nil and cfg.maxStackGlow == true
end

-- What the container may show: set (the shared group's { [spellID] = true }) with its signature general; stacks, one
-- { threshold, set, places, sig } per maximum of stacks (sorted, one place per boost, all of them together at most the
-- row's maximum), with stackPlaces and stackSig; sig, one signature of everything ("" when nothing may be shown).
local function candidates()
    local set, ids, byMax, order = {}, {}, {}, {}
    local W = CD.Watch
    local list = type(W) == "table" and W.Tracked() or {}
    local stacking, unknown = stacksWanted(), false
    for i = 1, #list do
        local entry = list[i]
        if W.TrackedKind(entry.spellID) ~= "long" and not CD.NotifyDenies("proc", entry.spellID)
            and not (CD.TrackedEl and CD.TrackedEl.Shown(entry.spellID)) then
            local counted = {}
            for j = 1, #entry.ids do
                local id = entry.ids[j]
                local max, secret
                if stacking then
                    max, secret = stacksOf(id)
                    unknown = unknown or secret == true
                end
                if max then
                    local group = byMax[max]
                    if not group then
                        group = { threshold = max, set = {}, ids = {}, entries = 0 }
                        byMax[max] = group
                        order[#order + 1] = max
                    end
                    if not group.set[id] then
                        group.set[id] = true
                        group.ids[#group.ids + 1] = id
                    end
                    if not counted[max] then
                        counted[max] = true
                        group.entries = group.entries + 1
                    end
                elseif not set[id] then
                    set[id] = true
                    ids[#ids + 1] = id
                end
            end
        end
    end
    table.sort(order)
    local cfg = CD.Procs()
    local free = cfg and cfg.max or 0
    local stacks, sigs, places = {}, {}, 0
    for i = 1, #order do
        local group = byMax[order[i]]
        local n = math.min(group.entries, free)
        if n > 0 then
            free, places = free - n, places + n
            table.sort(group.ids)
            group.places = n
            group.sig = group.threshold .. "x" .. n .. ":" .. table.concat(group.ids, ",")
            stacks[#stacks + 1] = group
            sigs[#sigs + 1] = group.sig
        else
            -- no place left in the row: these boosts stay in the shared group, without the ring
            for j = 1, #group.ids do
                local id = group.ids[j]
                if not set[id] then
                    set[id] = true
                    ids[#ids + 1] = id
                end
            end
        end
    end
    table.sort(ids)
    local plan = { set = set, general = table.concat(ids, ","), stacks = stacks, stackPlaces = places,
        stackSig = table.concat(sigs, ";"), unknown = unknown }
    plan.sig = plan.stackSig == "" and plan.general or (plan.general .. "|" .. plan.stackSig)
    return plan
end

-- Buttons ----------------------------------------------------------------------------------------------------------------

local function makeText(btn, justify)
    local A = ns.Auras
    if type(A) == "table" and type(A.ContainerText) == "function" then
        return A.ContainerText(btn, justify)
    end
    local fs = btn:CreateFontString(nil, "OVERLAY")
    pcall(fs.SetFontObject, fs, "GameFontHighlightSmall")
    fs:SetJustifyH(justify)
    return fs
end

-- Creates what a button is still missing; every piece is kept as soon as it exists, so a call that raises halfway is
-- continued by the next one.
local function ensureParts(parts)
    local btn = parts.btn
    if not parts.tex then
        -- BACKGROUND like D.icon: the cooldown shares the level of the button and must lie over the artwork
        local tex = btn:CreateTexture(nil, "BACKGROUND", nil, 3)
        tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        parts.tex = tex
    end
    if not parts.iconSet then
        btn:SetIcon(parts.tex)
        parts.iconSet = true
    end
    if not parts.count then
        parts.count = makeText(btn, "RIGHT")
    end
    if not parts.time then
        parts.time = makeText(btn, "CENTER")
    end
    if not parts.cd then
        local cd = CreateFrame("Cooldown", nil, btn, "CooldownFrameTemplate")
        cd:SetFrameLevel(btn:GetFrameLevel())
        if cd.SetDrawEdge then
            cd:SetDrawEdge(false)
        end
        if cd.SetHideCountdownNumbers then
            cd:SetHideCountdownNumbers(true)
        end
        parts.cd = cd
    end
    for i = 1, #LINES do
        if not parts.lines[LINES[i]] then
            parts.lines[LINES[i]] = btn:CreateTexture(nil, "BACKGROUND", nil, 1)
        end
    end
    if parts.threshold then
        if not parts.gate then
            local gate = CreateFrame("StatusBar", nil, btn)
            gate:SetAllPoints(btn)
            gate:EnableMouse(false)
            gate:Hide()
            parts.gate, parts.ring = gate, {}
        end
        for i = 1, #LINES do
            if not parts.ring[LINES[i]] then
                parts.ring[LINES[i]] = parts.gate:CreateTexture(nil, "OVERLAY")
            end
        end
    end
    parts.complete = true
    return true
end

-- The ring of the stack rule: just outside the button's frame, under the gate, so it shows with the gate. The glow is a
-- decoration of the performance profile, made once the profile has glow.
local function layoutRing(parts, size, r, g, b)
    local t, ring, btn = ns.Pixel.px(3), parts.ring, parts.btn
    ring.top:ClearAllPoints()
    ring.top:SetPoint("TOPLEFT", btn, "TOPLEFT", -t, t)
    ring.top:SetSize(size + 2 * t, t)
    ring.bottom:ClearAllPoints()
    ring.bottom:SetPoint("TOPLEFT", btn, "TOPLEFT", -t, -size)
    ring.bottom:SetSize(size + 2 * t, t)
    ring.left:ClearAllPoints()
    ring.left:SetPoint("TOPLEFT", btn, "TOPLEFT", -t, 0)
    ring.left:SetSize(t, size)
    ring.right:ClearAllPoints()
    ring.right:SetPoint("TOPLEFT", btn, "TOPLEFT", size, 0)
    ring.right:SetSize(t, size)
    for i = 1, #LINES do
        ring[LINES[i]]:SetColorTexture(r, g, b, 1)
    end
    if Perf.k.glow and not parts.glow then
        local glow = D.glow(parts.gate)
        glow:SetColor(r, g, b)
        glow:Show()
        parts.glow = glow
    elseif parts.glow then
        parts.glow:SetColor(r, g, b)
    end
end

-- Size, geometry and colours (the frame of a proc in the accent of the theme).
local function layout(parts)
    local btn, size = parts.btn, T.size or 44
    local t = ns.Pixel.px(2)
    btn:SetSize(size, size)
    parts.tex:ClearAllPoints()
    parts.tex:SetPoint("TOPLEFT", btn, "TOPLEFT", t, -t)
    parts.tex:SetSize(size - 2 * t, size - 2 * t)
    local lines = parts.lines
    lines.top:ClearAllPoints()
    lines.top:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    lines.top:SetSize(size, t)
    lines.bottom:ClearAllPoints()
    lines.bottom:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, -(size - t))
    lines.bottom:SetSize(size, t)
    lines.left:ClearAllPoints()
    lines.left:SetPoint("TOPLEFT", btn, "TOPLEFT", 0, 0)
    lines.left:SetSize(t, size)
    lines.right:ClearAllPoints()
    lines.right:SetPoint("TOPLEFT", btn, "TOPLEFT", size - t, 0)
    lines.right:SetSize(t, size)
    local r, g, b = D.color("accent")
    for i = 1, #LINES do
        lines[LINES[i]]:SetColorTexture(r, g, b, 1)
    end
    parts.cd:ClearAllPoints()
    parts.cd:SetAllPoints(parts.tex)
    local A = ns.Auras
    if type(A) == "table" and type(A.ContainerFont) == "function" and type(A.TimeFont) == "function" then
        local font = A.TimeFont(size)
        A.ContainerFont(parts.time, font)
        A.ContainerFont(parts.count, font)
    end
    local px = ns.Pixel.px
    parts.time:ClearAllPoints()
    parts.time:SetPoint("BOTTOM", btn, "TOPLEFT", size / 2, -(size - px(2)))
    parts.count:ClearAllPoints()
    parts.count:SetPoint("TOPRIGHT", btn, "TOPLEFT", size - px(2), -px(2))
    if parts.gate then
        layoutRing(parts, size, r, g, b)
    end
    return true
end

-- The client's own drawing: the clock, the stack count and the remaining time.
local function bind(parts)
    local btn, A = parts.btn, ns.Auras
    local has = type(A) == "table"
    if has and type(A.StyleCooldown) == "function" then
        A.StyleCooldown(parts.cd)
    end
    btn:SetDurationCooldown(parts.cd)
    btn:SetApplicationCount(parts.count, {})
    btn:SetDurationText(parts.time, has and type(A.TimeTextOptions) == "function" and A.TimeTextOptions() or {})
    btn:EnableMouse(false)
    parts.bound = true
    return true
end

-- The client shows the gate from the threshold on; Lua never reads the count.
local function bindStack(parts)
    parts.btn:SetApplicationBar(parts.gate, { minApplications = parts.threshold, maxApplications = parts.threshold })
    parts.stackBound = true
    return true
end

local function styleOne(parts)
    if not parts.complete then
        try(KEY_STYLE, ensureParts, parts)
    end
    local done = false
    if parts.complete then
        done = try(KEY_STYLE, layout, parts) == true
        if not parts.bound then
            try(KEY_STYLE, bind, parts)
        end
        if parts.threshold and parts.gate and not parts.stackBound then
            if type(parts.btn.SetApplicationBar) ~= "function" or try(KEY_STACK, bindStack, parts) ~= true then
                -- the ring cannot be had: the rule's auras go back to the shared group with the next apply
                T.stackFailed = true
                if T.Resync then
                    T.Resync()
                end
            end
        end
    end
    parts.dirty = not (done and parts.bound)
    return not parts.dirty
end

-- initializeFrame callback: runs for every button the client creates, before it is flagged forbidden.
local function buildButton(btn, threshold)
    local parts = { btn = btn, lines = {}, threshold = threshold }
    T.buttons[btn] = parts
    styleOne(parts)
end

local function restyleAll()
    if restricted() then
        T.dirty = true
        return
    end
    T.dirty = false
    for _, parts in pairs(T.buttons) do
        if not styleOne(parts) then
            T.dirty = true
        end
    end
end

-- Auras were secret and are not any more (or a combat ended): what had to wait is done now.
local function complete()
    if T.dirty and T.on and not restricted() then
        restyleAll()
    end
end

-- Container --------------------------------------------------------------------------------------------------------------

local function layoutOptions(cfg)
    return { elementSpacing = cfg.spacing, lineSpacing = cfg.spacing, groupSpacing = 0, forceNewLine = false,
        elementWidth = cfg.size, elementHeight = cfg.size }
end

-- The places of the shared group: the row's maximum, less the ones the stack groups hold.
local function sharedMax(cfg)
    return math.max(0, cfg.max - T.stackPlaces)
end

-- Half an icon left of the row's centre: a single boost sits exactly in the middle.
local function position(cfg)
    local frame = T.container
    local P = CD.ProcState
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", P.content, "CENTER", -cfg.size / 2, cfg.size / 2)
end

local function active()
    return T.container ~= nil and T.sig ~= ""
end

local apply

local function create(cfg, plan)
    local P = CD.ProcState
    local frame = try(KEY, CreateFrame, "AuraContainer", nil, P.content, "CustomAuraContainerTemplate")
    if type(frame) ~= "table" or type(frame.AddAuraGroup) ~= "function" or type(frame.SetUnit) ~= "function"
        or type(frame.SetEnabled) ~= "function" or type(frame.SetFlowLayoutAnchorPoint) ~= "function" then
        T.failed = true
        return false
    end
    T.size, T.spacing, T.max = cfg.size, cfg.spacing, cfg.max
    T.container = frame
    local ok = try(KEY, function()
        frame:SetUnit("player")
        frame:SetEnabled(true)
        if frame.SetEditModePreviewEnabled then
            pcall(frame.SetEditModePreviewEnabled, frame, false)
        end
        frame:SetFlowLayoutAnchorPoint("TOPLEFT")
        frame:SetFlowLayoutGrowthDirection(flowDirection("Right", 1), flowDirection("Down", -1))
        frame:SetFlowLayoutMaximumLineSize(nil)
        frame:AddAuraGroup(GROUP, "HELPFUL", {
            maxFrameCount = cfg.max,
            candidateFilters = { includeSpellIDs = plan.set },
            layout = layoutOptions(cfg),
            initializeFrame = function(btn)
                try(KEY_STYLE, buildButton, btn)
            end,
        })
        return true
    end)
    if ok ~= true then
        pcall(frame.SetEnabled, frame, false)
        frame:Hide()
        T.container, T.failed = nil, true
        return false
    end
    T.sig, T.general = plan.sig, plan.general
    if plan.general == "" then
        try(KEY, frame.SetAuraGroupEnabled, frame, GROUP, false)
    end
    try(KEY, position, cfg)
    D.register(frame, restyleAll)
    return true
end

local function hasGroup(frame, key)
    if type(frame.HasAuraGroup) ~= "function" then
        return false
    end
    local ok, has = pcall(frame.HasAuraGroup, frame, key)
    return ok and has == true
end

local function stackKey(threshold)
    return STACK_GROUP .. threshold
end

-- The group of one maximum of stacks: made the first time, then filtered, sized and switched on. Answers false when the
-- ring cannot be had (the group cannot be made or its first buttons cannot be bound).
local function stackGroup(cfg, stack)
    local frame, key = T.container, stackKey(stack.threshold)
    local rec = T.stacks[stack.threshold]
    if not rec then
        local threshold = stack.threshold
        local made = try(KEY_STACK, function()
            frame:AddAuraGroup(key, "HELPFUL", {
                maxFrameCount = stack.places,
                candidateFilters = { includeSpellIDs = stack.set },
                layout = layoutOptions(cfg),
                initializeFrame = function(btn)
                    try(KEY_STYLE, buildButton, btn, threshold)
                end,
            })
            return true
        end)
        if made ~= true and not hasGroup(frame, key) then
            T.stackFailed = true
            return false
        end
        T.stacks[stack.threshold] = { on = true, set = stack.set, sig = stack.sig, places = stack.places }
        return not T.stackFailed
    end
    if rec.sig ~= stack.sig then
        try(KEY_STACK, frame.SetAuraGroupCandidateFilters, frame, key, { includeSpellIDs = stack.set })
        if rec.places ~= stack.places then
            try(KEY_STACK, frame.SetAuraGroupMaxFrameCount, frame, key, stack.places)
        end
        rec.set, rec.sig, rec.places = stack.set, stack.sig, stack.places
    end
    if not rec.on then
        try(KEY_STACK, frame.SetAuraGroupEnabled, frame, key, true)
        rec.on = true
    end
    return not T.stackFailed
end

-- Brings every group in line with the plan and the row's settings.
local function applyGroups(cfg, plan)
    local frame = T.container
    for i = 1, #plan.stacks do
        if not stackGroup(cfg, plan.stacks[i]) then
            plan = candidates()          -- a ring failed: every boost goes back to the shared group
            break
        end
    end
    local wanted = {}
    for i = 1, #plan.stacks do
        wanted[plan.stacks[i].threshold] = true
    end
    for threshold, rec in pairs(T.stacks) do
        if rec.on and not wanted[threshold] then
            try(KEY_STACK, frame.SetAuraGroupEnabled, frame, stackKey(threshold), false)
            rec.on = false
        end
    end
    local placesChanged = T.stackPlaces ~= plan.stackPlaces
    T.stackPlaces, T.stackSig = plan.stackPlaces, plan.stackSig
    if T.general ~= plan.general then
        if plan.general ~= "" then
            try(KEY, frame.SetAuraGroupCandidateFilters, frame, GROUP, { includeSpellIDs = plan.set })
        end
        if (T.general == "") ~= (plan.general == "") then
            try(KEY, frame.SetAuraGroupEnabled, frame, GROUP, plan.general ~= "")
        end
        T.general = plan.general
    end
    local resized = T.size ~= cfg.size or T.spacing ~= cfg.spacing or T.max ~= cfg.max
    if resized then
        T.size, T.spacing, T.max = cfg.size, cfg.spacing, cfg.max
        try(KEY, frame.SetAuraGroupLayout, frame, GROUP, layoutOptions(cfg))
        for threshold in pairs(T.stacks) do
            try(KEY_STACK, frame.SetAuraGroupLayout, frame, stackKey(threshold), layoutOptions(cfg))
        end
        try(KEY, position, cfg)
    end
    if resized or placesChanged then
        try(KEY, frame.SetAuraGroupMaxFrameCount, frame, GROUP, sharedMax(cfg))
    end
    if resized then
        restyleAll()
    end
    return plan
end

-- Brings the container in line with the candidates and the row's settings. Out of combat only.
function apply()
    if not T.on or C.inCombat() or T.failed then
        return
    end
    local cfg, P = CD.Procs(), CD.ProcState
    if not cfg or not P.content then
        return
    end
    local plan = candidates()
    T.wantSig = plan.sig
    local was = active()
    if not T.container then
        if plan.sig == "" or not create(cfg, plan) then
            return
        end
    end
    plan = applyGroups(cfg, plan)
    T.stackUnknown = plan.unknown
    T.sig, T.wantSig = plan.sig, plan.sig
    if active() ~= was and P.on then
        CD.ProcsReconcile()
    end
end

-- The candidates may have changed (or the row's settings): the container follows one frame later, out of combat.
local function sync()
    if not T.on then
        return
    end
    T.wantSig = candidates().sig
    E.AfterCombat(KEY_APPLY, apply)
end

local function requestSync()
    E.NextFrame(KEY_SYNC, sync)
end
T.Resync = requestSync

-- Asked by CD.ProcsReconcile: true while the container holds candidates, so the row's own icons grow to the left of it.
-- Never touches the container itself; a needed change is queued.
function T.Place(cfg)
    if not T.on then
        return false
    end
    if not T.failed and (T.wantSig ~= T.sig or (T.container and (T.size ~= cfg.size or T.spacing ~= cfg.spacing
        or T.max ~= cfg.max))) then
        E.NextFrame(KEY_APPLY, function()
            E.AfterCombat(KEY_APPLY, apply)
        end)
    end
    return active()
end

function T.Active()
    return T.on and active()
end

-- For the probe: true when the container of the client was created.
function T.Created()
    return T.container ~= nil
end

-- Classification scan ----------------------------------------------------------------------------------------------------

local scanQueued = false

local function runScan()
    scanQueued = false
    if T.on and not C.fighting() and type(CD.Watch) == "table" then
        try(KEY, CD.Watch.ScanTracked)
    end
end

-- At most one scan per SCAN_DELAY, out of combat only.
local function queueScan()
    if scanQueued or not T.on or C.fighting() then
        return
    end
    scanQueued = true
    C_Timer.After(SCAN_DELAY, runScan)
end

local function bindAuraEvent()
    if not T.frame then
        T.frame = CreateFrame("Frame")
    end
    if not C.fighting() then
        E.UnitEvents(T.frame, T.owner, "player", { "UNIT_AURA" }, queueScan)
    end
end

-- Events -----------------------------------------------------------------------------------------------------------------

local function onWatch()
    requestSync()
end

local function onSetting(_, path)
    if type(path) == "string" and (string.find(path, "^notify") or path == SETTING_STACK) then
        requestSync()
    end
end

local function onWorld()
    queueScan()
end

-- Aura updates of the player are not listened to in combat at all.
local function onCombatStart()
    if T.frame then
        E.ReleaseUnitFrame(T.frame)
    end
end

local function onCombatEnd()
    if not T.on then
        return
    end
    bindAuraEvent()
    queueScan()
    complete()
    requestSync()
end

-- Auras are readable again: what had to wait is done, and a maximum of stacks that was secret is asked again.
local function onRestriction()
    complete()
    if T.stackUnknown and not restricted() then
        requestSync()
    end
end

local HANDLERS = { ZUI_WATCH_CHANGED = onWatch, ZUI_SETTING_CHANGED = onSetting, PLAYER_ENTERING_WORLD = onWorld,
    PLAYER_REGEN_DISABLED = onCombatStart, PLAYER_REGEN_ENABLED = onCombatEnd,
    ADDON_RESTRICTION_STATE_CHANGED = onRestriction }

-- Start and stop with the row (CD.ProcsStart / CD.ProcsStop). Nothing is created here: that happens in apply.
function T.Start()
    if T.on then
        return
    end
    T.on = true
    T.owner = ns.Cooldowns and ns.Cooldowns.id or "cooldowns"
    for i = 1, #EVENTS do
        E.On(EVENTS[i], HANDLERS[EVENTS[i]], T.owner)
    end
    bindAuraEvent()
    if T.container then
        try(KEY, T.container.SetEnabled, T.container, true)
    end
    T.wantSig = candidates().sig
    requestSync()
    queueScan()
end

function T.Stop()
    if not T.on then
        return
    end
    T.on = false
    for i = 1, #EVENTS do
        E.Off(EVENTS[i], HANDLERS[EVENTS[i]])
    end
    if T.frame then
        E.ReleaseUnitFrame(T.frame)
    end
    if T.container then
        try(KEY, T.container.SetEnabled, T.container, false)
    end
end
