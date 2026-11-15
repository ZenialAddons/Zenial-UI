local ADDON, ns = ...

local C, D, E, CD = ns.C, ns.D, ns.E, ns.CD

local type, pairs, pcall = type, pairs, pcall

-- Tracked boosts in the alert row (N-05b). The glow events of the client never arrive on this client, so short-lived
-- stat boosts that the client's cooldown manager tracks for the class (CD.Watch.Tracked: categories TrackedBuff and
-- TrackedBar) are shown by the client's own aura container (CustomAuraContainerTemplate) instead, as a child of the row's
-- content: it filters the player's helpful auras by the spell ids of the boosts, draws the buttons with stack count and
-- remaining time, and shows and hides them itself, in combat too. Addon code never reads an aura in combat.
--
--   Candidates   every id of the entries that are not known to be lasting (Watch.TrackedKind ~= "long") and that the
--                player did not switch off on the "Procs" page.
--   Lifecycle    created, re-filtered and resized out of combat only (E.AfterCombat), one frame later than the request,
--                never from inside the row's own reconcile.
--   Placement    the container starts half an icon left of the row's centre and grows to the right; while it holds
--                candidates the row's own icons grow to the left from there (CD.ProcsReconcile asks T.Place).
--   Buttons      built in the initializeFrame callback, step by step and each step on its own pcall. After the callback
--                the client flags a button as forbidden for addon code while auras are secret (see Auras/Container.lua), so
--                later restyling waits until Auras.Restricted() is false. No shared breaker key: a refusal concerns one
--                button.
--   Sound        an OnShow hook on every button plays the "proc" sound without a spell id (an attempt: whether the client
--                lets addons hook these buttons and shows them through Show/Hide is unconfirmed; T.stats counts it).

local T = { stats = { hookOk = 0, hookFailed = 0, shown = 0 }, buttons = setmetatable({}, { __mode = "k" }),
    on = false, sig = "", dirty = false }
CD.Tracked = T

local GROUP = "tracked"
local KEY, KEY_STYLE = "cooldowns.tracked", "cooldowns.tracked.style"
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

-- { [spellID] = true } of every id the container may show, and a signature of that set ("" when it is empty).
local function candidates()
    local set, ids = {}, {}
    local W = CD.Watch
    local list = type(W) == "table" and W.Tracked() or {}
    for i = 1, #list do
        local entry = list[i]
        if W.TrackedKind(entry.spellID) ~= "long" and not CD.NotifyDenies("proc", entry.spellID) then
            for j = 1, #entry.ids do
                local id = entry.ids[j]
                if not set[id] then
                    set[id] = true
                    ids[#ids + 1] = id
                end
            end
        end
    end
    table.sort(ids)
    return set, table.concat(ids, ",")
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
        local tex = btn:CreateTexture(nil, "ARTWORK")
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
            parts.lines[LINES[i]] = btn:CreateTexture(nil, "BORDER")
        end
    end
    parts.complete = true
    return true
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
    end
    parts.dirty = not (done and parts.bound)
    return not parts.dirty
end

local function onShow()
    local stats = T.stats
    stats.shown = stats.shown + 1
    CD.NotifyFire("proc", nil, nil, false)
end

-- initializeFrame callback: runs for every button the client creates, before it is flagged forbidden.
local function buildButton(btn)
    local parts = { btn = btn, lines = {} }
    T.buttons[btn] = parts
    local stats = T.stats
    if pcall(btn.HookScript, btn, "OnShow", onShow) then
        stats.hookOk = stats.hookOk + 1
    else
        stats.hookFailed = stats.hookFailed + 1
    end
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

local function create(cfg, set)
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
            candidateFilters = { includeSpellIDs = set },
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
    try(KEY, position, cfg)
    D.register(frame, restyleAll)
    return true
end

-- Brings the container in line with the candidates and the row's settings. Out of combat only.
local function apply()
    if not T.on or C.inCombat() or T.failed then
        return
    end
    local cfg, P = CD.Procs(), CD.ProcState
    if not cfg or not P.content then
        return
    end
    local set, sig = candidates()
    T.wantSig = sig
    local was = active()
    if not T.container then
        if sig == "" or not create(cfg, set) then
            return
        end
    else
        local frame = T.container
        if T.sig ~= sig then
            if sig ~= "" then
                try(KEY, frame.SetAuraGroupCandidateFilters, frame, GROUP, { includeSpellIDs = set })
            end
            if (T.sig == "") ~= (sig == "") then
                try(KEY, frame.SetAuraGroupEnabled, frame, GROUP, sig ~= "")
            end
        end
        if T.size ~= cfg.size or T.spacing ~= cfg.spacing or T.max ~= cfg.max then
            T.size, T.spacing, T.max = cfg.size, cfg.spacing, cfg.max
            try(KEY, frame.SetAuraGroupLayout, frame, GROUP, layoutOptions(cfg))
            try(KEY, frame.SetAuraGroupMaxFrameCount, frame, GROUP, cfg.max)
            try(KEY, position, cfg)
            restyleAll()
        end
    end
    T.sig = sig
    if active() ~= was and P.on then
        CD.ProcsReconcile()
    end
end

-- The candidates may have changed (or the row's settings): the container follows one frame later, out of combat.
local function sync()
    if not T.on then
        return
    end
    local _, sig = candidates()
    T.wantSig = sig
    E.AfterCombat(KEY_APPLY, apply)
end

local function requestSync()
    E.NextFrame(KEY_SYNC, sync)
end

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
    if type(path) == "string" and string.find(path, "^notify") then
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

local function onRestriction()
    complete()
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
    local _, sig = candidates()
    T.wantSig = sig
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
