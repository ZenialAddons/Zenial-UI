local ADDON, ns = ...

local C, D, E, CD, L = ns.C, ns.D, ns.E, ns.CD, ns.L

local type, pcall = type, pcall

-- Temporary probe for the proc effects (task 1): can an aura container button be tall and narrow, and does a looping
-- animation built in initializeFrame keep playing each time the client shows the button again? /zui procfx probe puts
-- one container with the first tracked boost in the middle of the screen, /zui procfx probe off removes it. No script
-- is set on the button; nothing is created or changed in combat.
local PF = ns.ProcFx or {}
ns.ProcFx = PF
PF.commands = PF.commands or {}

local WIDTH, HEIGHT = 90, 180
local GROUP = "probe"
local MEASURE_DELAY = 0.5

local probe = { frame = nil, on = false }
PF.probe = probe

local function flowDirection(name, fallback)
    local util = _G.AnchorUtil
    local enum = type(util) == "table" and util.FlowDirection
    if type(enum) == "table" and enum[name] ~= nil then
        return enum[name]
    end
    return fallback
end

local logged = {}

-- Runs fn; an error is logged (at most three times per key) and answers nil.
local function try(key, fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then
        return result == nil and true or result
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

-- White soft glow with a looping alpha and size animation, no scripts. Each step on its own pcall.
local function buildButton(btn)
    -- the button takes no mouse input and cancels nothing
    try("procfx.probe.mouse", btn.EnableMouse, btn, false)
    if type(btn.SetCancelAuraButtons) == "function" then
        try("procfx.probe.cancel", btn.SetCancelAuraButtons, btn, nil)
    end
    try("procfx.probe.size", btn.SetSize, btn, WIDTH, HEIGHT)
    try("procfx.probe.texture", function()
        local tex = btn:CreateTexture(nil, "ARTWORK")
        tex:SetAllPoints(btn)
        tex:SetTexture(D.tex.FxGlow)
        tex:SetVertexColor(1, 1, 1, 1)
    end)
    try("procfx.probe.anim", function()
        local group = btn:CreateAnimationGroup()
        local alpha = group:CreateAnimation("Alpha")
        alpha:SetFromAlpha(0.6)
        alpha:SetToAlpha(1)
        alpha:SetDuration(0.8)
        alpha:SetOrder(1)
        local scale = group:CreateAnimation("Scale")
        scale:SetScaleFrom(0.95, 0.95)
        scale:SetScaleTo(1.05, 1.05)
        scale:SetDuration(0.8)
        scale:SetOrder(1)
        group:SetLooping("BOUNCE")
        group:Play()
        btn.zuiProbeAnim = group
    end)
end

local function filterOf(entry)
    local set = {}
    for _, id in ipairs(entry.ids or {}) do
        set[id] = true
    end
    set[entry.spellID] = true
    return { includeSpellIDs = set }
end

local function report(name)
    local frame = probe.frame
    local ok, btn = pcall(frame.GetAuraGroupFrame, frame, GROUP, 1)
    local w, h
    if ok and type(btn) == "table" then
        local okW, bw = pcall(btn.GetWidth, btn)
        local okH, bh = pcall(btn.GetHeight, btn)
        if okW and okH then
            w, h = bw, bh
        end
    end
    if w and h then
        ns.Print(string.format(L("Probe: %s, Knopf %d × %d.", "Probe: %s, button %d × %d."), name, w, h))
    else
        ns.Print(string.format(L("Probe: %s, Knopfgröße nicht lesbar.", "Probe: %s, button size not readable."), name))
    end
end

local function start()
    if C.inCombat() or restricted() then
        ns.Print(L("Die Probe geht nur außerhalb des Kampfes.", "The probe only works out of combat."))
        return
    end
    if probe.on then
        ns.Print(L("Die Probe läuft schon. /zui procfx probe off beendet sie.", "The probe is already running. /zui procfx probe off ends it."))
        return
    end
    local list = CD.Watch and CD.Watch.Tracked() or {}
    local entry = list[1]
    if not entry then
        ns.Print(L("Kein verfolgter Proc gefunden.", "No tracked proc found."))
        return
    end
    local filter = filterOf(entry)
    local frame = probe.frame
    if not frame then
        frame = try("procfx.probe", CreateFrame, "AuraContainer", nil, UIParent, "CustomAuraContainerTemplate")
        if type(frame) ~= "table" then
            ns.Print(L("Die Probe konnte nicht angelegt werden.", "The probe could not be created."))
            return
        end
        probe.frame = frame
    end
    if type(frame.AddAuraGroup) ~= "function" or type(frame.SetUnit) ~= "function"
        or type(frame.SetEnabled) ~= "function" or type(frame.SetFlowLayoutAnchorPoint) ~= "function" then
        if type(frame.SetEnabled) == "function" then
            pcall(frame.SetEnabled, frame, false)
        end
        if type(frame.Hide) == "function" then
            pcall(frame.Hide, frame)
        end
        ns.Print(L("Die Probe konnte nicht angelegt werden.", "The probe could not be created."))
        return
    end
    local ok = try("procfx.probe", function()
        if not probe.grouped then
            frame:SetSize(WIDTH, HEIGHT)
            frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
            frame:SetUnit("player")
            frame:SetEnabled(true)
            if frame.SetEditModePreviewEnabled then
                pcall(frame.SetEditModePreviewEnabled, frame, false)
            end
            frame:SetFlowLayoutAnchorPoint("TOPLEFT")
            frame:SetFlowLayoutGrowthDirection(flowDirection("Right", 1), flowDirection("Down", -1))
            frame:SetFlowLayoutMaximumLineSize(nil)
            frame:AddAuraGroup(GROUP, "HELPFUL", {
                maxFrameCount = 1,
                candidateFilters = filter,
                layout = { elementSpacing = 0, lineSpacing = 0, groupSpacing = 0, forceNewLine = false,
                    elementWidth = WIDTH, elementHeight = HEIGHT },
                initializeFrame = buildButton,
            })
            probe.grouped = true
        else
            frame:SetEnabled(true)
            frame:SetAuraGroupCandidateFilters(GROUP, filter)
            frame:Show()
        end
        return true
    end)
    if ok ~= true then
        pcall(frame.SetEnabled, frame, false)
        pcall(frame.Hide, frame)
        ns.Print(L("Die Probe konnte nicht angelegt werden.", "The probe could not be created."))
        return
    end
    probe.on = true
    probe.generation = (probe.generation or 0) + 1
    local generation = probe.generation
    C_Timer.After(MEASURE_DELAY, function()
        if probe.on and probe.generation == generation then
            report(entry.name)
        end
    end)
end

local function stop()
    if not probe.on then
        ns.Print(L("Die Probe läuft nicht.", "The probe is not running."))
        return
    end
    if C.inCombat() or restricted() then
        ns.Print(L("Die Probe lässt sich nur außerhalb des Kampfes beenden.", "The probe can only be ended out of combat."))
        return
    end
    probe.on = false
    probe.generation = (probe.generation or 0) + 1
    pcall(probe.frame.SetEnabled, probe.frame, false)
    pcall(probe.frame.Hide, probe.frame)
    ns.Print(L("Probe beendet.", "Probe ended."))
end

PF.commands.probe = function(arg)
    if arg == "off" then
        stop()
    else
        start()
    end
end

-- /zui procfx <subcommand> [argument]; later tasks add their subcommands to PF.commands.
ns.Slash.Register("procfx", function(rest)
    local word, arg = string.match(rest or "", "^%s*(%S*)%s*(%S*)")
    local fn = PF.commands[string.lower(word or "")]
    if fn then
        fn(string.lower(arg or ""))
    else
        ns.Print(L("Proc-Effekte: /zui procfx probe (off), cards (clear), wproc (on/off/clear)", "Proc effects: /zui procfx probe (off), cards (clear), wproc (on/off/clear)"))
    end
end, "Proc-Effekte: probe, cards, wproc", "Proc effects: probe, cards, wproc")
