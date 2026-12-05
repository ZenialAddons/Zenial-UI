local ADDON, ns = ...

-- Capability probes P-65 to P-69 for the fixed action buttons of the group frames (GROUP-ACTIONS-VISUALS-A1.md section 8):
-- what the client does with a SecureActionButtonTemplate child of a member button. Counters and the words plain / secret / nil /
-- error / missing only, never a value, a name, an id or a GUID (privacy rule in ProbeChecks.lua); the only values kept are small
-- fixed tokens. Active only while /zui probe is on AND the action buttons exist (Actions.lua running): nothing is built, asked or
-- counted otherwise. Nothing is written to a protected frame in combat; the throwaway frames of P-66 are made once, out of combat.
-- Nothing here changes what the buttons do: the click observer of Actions.lua (SetClickProbe) only watches.
--
--   P-65  what exists (S1): secure functions, C_ClickBindings, SecureCmdOptionParse for "[combat]", the click CVars on / off / nil
--   P-66  throwaway chain member > holder > button (S2, S3): IsProtected as prot/explicit for member, holder, button, a plain
--         child and a plain anchor; the unit through useparent-unit (same | nil | other), a missing unit (nil), no inherited type,
--         the precedence of type1 / *type1 / shift-type1 per modifier prefix (the letter of the winner, or nil)
--   P-67  K-a: the unit a button resolves compared with the unit of its member, at combat start, combat end and a roster change
--   P-68  K-c: whether "[combat]" agrees with InCombatLockdown() at combat start and end
--   P-69  clicks: per physical click the number of casts the player started (0, 1, 2plus), the target changes, ActionButtonUseKeyDown
--   P-70  S4: a throwaway controller with the driver "[combat] 0; 1" and a snippet that hides a throwaway holder: did the snippet run
--         at combat start (ran / notRan), is the holder hidden 0.3 s later (hidden / visible)
--   P-71  K-b: the gate window of the real context holders (ActionContext.lua): the first holder that is on show at combat start and
--         whether it is hidden at once, one frame and 0.25 s later (hidden / visible); at combat end the first holder and whether it
--         stays hidden at once, one frame and 0.25 s later until the addon arms it again (the addon waits 0.4 s)

local C, E = ns.C, ns.E
local Checks = ns.ProbeChecks
local Notify = Checks.notify
local isSecret = Checks.kit.isSecret

local pcall, type, pairs, ipairs = pcall, type, pairs, ipairs

local Actions = {}
Checks.actions = Actions

local FUNCTIONS = { "SecureHandlerWrapScript", "SecureHandlerSetFrameRef", "SecureHandlerExecute", "RegisterStateDriver",
    "UnregisterStateDriver", "SecureButton_GetModifiedUnit", "SecureButton_GetModifiedAttribute", "SecureCmdOptionParse" }
local CVARS = { "ActionButtonUseKeyDown", "ActionButtonUseKeyHeldSpell", "autoSelfCast", "enableMouseoverCast" }
local PREFIXES = { "", "shift-", "ctrl-" }
local CLICK_WINDOW = 1 -- seconds in which casts and target changes belong to a click

local frame, running, scratchDone, staticDone
local pending -- the click that is being counted

local KEYS = {}
local function K(base, word)
    local row = KEYS[base]
    if not row then
        row = {}
        KEYS[base] = row
    end
    local key = row[word]
    if not key then
        key = base .. "." .. word
        row[word] = key
    end
    return key
end

local function counters()
    local c = Notify.counters(Notify.keyOf and Notify.keyOf() or nil)
    return c and c.n or nil
end

local function bump(n, base, word)
    Notify.bumpKey(n, K(base, word))
end

local function wordOf(value)
    if isSecret(value) then
        return "secret"
    end
    if value == nil then
        return "nil"
    end
    return "plain"
end

-- The buttons exist (Actions.lua keeps its events on exactly then).
local function active()
    local GF = ns.GroupFrames
    return running == true and GF ~= nil and GF.Actions ~= nil and GF.Actions.Running() == true
end

-- P-65 ---------------------------------------------------------------------------------------------------------------------------

local function sampleStatic(n)
    for _, name in ipairs(FUNCTIONS) do
        bump(n, "P-65.fn." .. name, type(_G[name]) == "function" and "function" or "missing")
    end
    bump(n, "P-65.fn.C_ClickBindings", type(_G.C_ClickBindings) == "table" and "table" or "missing")
    if type(_G.SecureCmdOptionParse) == "function" then
        local ok, value = pcall(_G.SecureCmdOptionParse, "[combat] 0; 1")
        bump(n, "P-65.parse", (ok and not isSecret(value) and (value == "0" or value == "1")) and ("v" .. value) or (ok and "other" or "error"))
    end
    for _, name in ipairs(CVARS) do
        local read = _G.GetCVarBool
        local word = "missing"
        if type(read) == "function" then
            local ok, value = pcall(read, name)
            word = (ok and not isSecret(value) and type(value) == "boolean") and (value and "on" or "off") or (ok and "nil" or "error")
        end
        bump(n, "P-65.cvar." .. name, word)
    end
end

-- P-66: a throwaway chain, made once out of combat ---------------------------------------------------------------------------------

local function protWord(f)
    local ok, prot, explicit = pcall(f.IsProtected, f)
    if not ok or isSecret(prot) then
        return "error"
    end
    return (prot and "true" or "false") .. "/" .. (explicit and "true" or "false")
end

local function resolved(f, name, button, prefix, suffix)
    local read = _G.SecureButton_GetModifiedAttribute
    if type(read) ~= "function" then
        return "missing"
    end
    local ok, value = pcall(read, f, name, button, prefix, suffix)
    if not ok then
        return "error"
    end
    return value
end

local function sampleChain(n)
    local member = CreateFrame("Button", nil, UIParent, "SecureUnitButtonTemplate")
    local holder = CreateFrame("Frame", nil, member, "SecureHandlerBaseTemplate")
    local button = CreateFrame("Button", nil, holder, "SecureActionButtonTemplate")
    local plain = CreateFrame("Frame", nil, member)
    local anchor = CreateFrame("Frame", nil, UIParent)
    member:Hide()
    anchor:Hide()
    button:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)
    bump(n, "P-66.prot.member", protWord(member))
    bump(n, "P-66.prot.holder", protWord(holder))
    bump(n, "P-66.prot.button", protWord(button))
    bump(n, "P-66.prot.plain", protWord(plain))
    bump(n, "P-66.prot.anchor", protWord(anchor))
    -- the unit through two levels of useparent-unit
    holder:SetAttribute("useparent-unit", true)
    button:SetAttribute("useparent-unit", true)
    member:SetAttribute("unit", "player")
    local unitOf = _G.SecureButton_GetModifiedUnit
    if type(unitOf) == "function" then
        local ok, unit = pcall(unitOf, button, "LeftButton")
        bump(n, "P-66.chain", not ok and "error" or (unit == "player" and "same" or (unit == nil and "nil" or "other")))
        member:SetAttribute("unit", nil)
        local ok2, none = pcall(unitOf, button, "LeftButton")
        bump(n, "P-66.chainNoUnit", not ok2 and "error" or (none == nil and "nil" or "other"))
    else
        bump(n, "P-66.chain", "missing")
    end
    -- useparent-unit alone does not hand the action of the parent down
    member:SetAttribute("type1", "spell")
    local inherited = resolved(button, "type", "LeftButton", "", "1")
    bump(n, "P-66.typeInherited", inherited == nil and "nil" or (inherited == "missing" and "missing" or (inherited == "error" and "error" or "yes")))
    member:SetAttribute("type1", nil)
    -- the precedence of the three names, per modifier prefix: a, b or c wins, nil for none
    button:SetAttribute("type1", "a")
    button:SetAttribute("*type1", "b")
    button:SetAttribute("shift-type1", "c")
    for _, prefix in ipairs(PREFIXES) do
        local value = resolved(button, "type", "LeftButton", prefix, "1")
        local word = (value == "a" or value == "b" or value == "c") and value or (value == nil and "nil" or "other")
        bump(n, "P-66.precedence." .. (prefix == "" and "none" or prefix:sub(1, -2)), word)
    end
    button:SetAttribute("*type1", nil)
    button:SetAttribute("shift-type1", nil)
    local alone = resolved(button, "type", "LeftButton", "shift-", "1")
    bump(n, "P-66.type1Alone.shift", alone == nil and "nil" or "other")
    bump(n, "P-66.frameBar", rawget(button, "bar") == nil and "nil" or "set")
end

local function ensureStatic()
    if staticDone then
        return
    end
    local n = counters()
    if n then
        staticDone = true
        sampleStatic(n)
    end
end

local function ensureScratch()
    if scratchDone or ns.C.inCombat() then
        return
    end
    local n = counters()
    if not n then
        return
    end
    scratchDone = true
    local ok = pcall(sampleChain, n)
    if not ok then
        bump(n, "P-66.chain", "error")
    end
end

-- P-67, P-68 -----------------------------------------------------------------------------------------------------------------------

local function sampleUnits(n, when)
    local GF = ns.GroupFrames
    local read = _G.SecureButton_GetModifiedUnit
    if type(read) ~= "function" then
        return bump(n, "P-67." .. when, "missing")
    end
    for _, kind in ipairs(GF.KINDS) do
        local members = GF.children[kind]
        for i = 1, #members do
            local member = members[i]
            local list = member.zuiActionSlots
            if list then
                for j = 1, #list do
                    local slot = list[j]
                    if slot and slot.zuiSpell and slot:IsVisible() then
                        local ok, unit = pcall(read, slot, "LeftButton")
                        local expect = member:GetAttribute("unit")
                        local word
                        if not ok then
                            word = "error"
                        elseif isSecret(unit) or isSecret(expect) then
                            word = "secret"
                        elseif unit == nil then
                            word = "nil"
                        else
                            word = unit == expect and "same" or "diff"
                        end
                        bump(n, "P-67." .. when, word)
                    end
                end
            end
        end
    end
end

local function sampleCombat(n, when)
    local parse = _G.SecureCmdOptionParse
    if type(parse) ~= "function" or type(_G.InCombatLockdown) ~= "function" then
        return bump(n, "P-68." .. when, "missing")
    end
    local ok, value = pcall(parse, "[combat] 1; 0")
    local lock = _G.InCombatLockdown()
    if not ok or isSecret(value) or isSecret(lock) then
        return bump(n, "P-68." .. when, ok and "secret" or "error")
    end
    bump(n, "P-68." .. when, ((value == "1") == (lock == true)) and "equal" or "differs")
end

-- P-69 -----------------------------------------------------------------------------------------------------------------------------

local function finish()
    local click = pending
    pending = nil
    if not click then
        return
    end
    local n = counters()
    if not n then
        return
    end
    bump(n, "P-69.sent", click.sent == 0 and "0" or (click.sent == 1 and "1" or "2plus"))
    bump(n, "P-69.targetChanged", click.target == 0 and "0" or "1plus")
    bump(n, "P-69.keyDown", click.keyDown)
end

local function onClick(_, _, down)
    if not active() then
        return
    end
    if not pending then
        local read, word = _G.GetCVarBool, "missing"
        if type(read) == "function" then
            local ok, value = pcall(read, "ActionButtonUseKeyDown")
            word = (ok and not isSecret(value) and type(value) == "boolean") and (value and "on" or "off") or "nil"
        end
        pending = { sent = 0, target = 0, keyDown = word }
        if C_Timer and C_Timer.After then
            C_Timer.After(CLICK_WINDOW, finish)
        end
    end
    local n = counters()
    if n then
        bump(n, "P-69.post", down and "down" or "up")
    end
end

-- P-70, P-71 -----------------------------------------------------------------------------------------------------------------------

local S4_SNIPPET = "if newstate ~= '0' then return end self:SetAttribute('zprobeRan', (self:GetAttribute('zprobeRan') or 0) + 1) "
    .. "local h = self:GetFrameRef('h1') if h then h:Hide() end"
local S4_WAIT, GATE_WAIT = 0.3, 0.25
local s4 -- { controller, holder, last }

local function shownWord(f)
    local ok, shown = pcall(f.IsShown, f)
    if not ok or isSecret(shown) then
        return "error"
    end
    return shown and "visible" or "hidden"
end

-- Out of combat, once: the throwaway controller, holder and driver of S4.
local function ensureS4()
    if s4 or ns.C.inCombat() then
        return
    end
    if type(_G.SecureHandlerSetFrameRef) ~= "function" or type(_G.RegisterStateDriver) ~= "function" then
        return
    end
    local ok = pcall(function()
        local controller = CreateFrame("Frame", nil, UIParent, "SecureHandlerStateTemplate")
        local holder = CreateFrame("Frame", nil, UIParent, "SecureHandlerBaseTemplate")
        holder:SetSize(1, 1)
        holder:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
        holder:Show()
        SecureHandlerSetFrameRef(controller, "h1", holder)
        controller:SetAttribute("_onstate-zprobe", S4_SNIPPET)
        RegisterStateDriver(controller, "zprobe", "[combat] 0; 1")
        s4 = { controller = controller, holder = holder, last = 0 }
    end)
    if not ok then
        local n = counters()
        if n then
            bump(n, "P-70.build", "error")
        end
    end
end

local function sampleS4Start()
    if not s4 then
        return
    end
    C_Timer.After(S4_WAIT, function()
        local n = counters()
        if not n or not s4 then
            return
        end
        local ok, ran = pcall(s4.controller.GetAttribute, s4.controller, "zprobeRan")
        local count = (ok and not isSecret(ran) and type(ran) == "number") and ran or 0
        bump(n, "P-70.snippetRan", count > s4.last and "ran" or "notRan")
        s4.last = count
        bump(n, "P-70.holderHidden", shownWord(s4.holder))
    end)
end

local function sampleGate(n, when, holder)
    bump(n, "P-71." .. when .. ".plus0", shownWord(holder))
    E.NextFrame("zui_probe_actions_gate_" .. when, function()
        local n2 = counters()
        if n2 then
            bump(n2, "P-71." .. when .. ".frame1", shownWord(holder))
        end
    end)
    C_Timer.After(GATE_WAIT, function()
        local n2 = counters()
        if n2 then
            bump(n2, "P-71." .. when .. ".q250", shownWord(holder))
        end
    end)
end

local function gateStart(n)
    local Cx = ns.GroupFrames and ns.GroupFrames.Context
    local list = Cx and Cx.Holders()
    if not list then
        return
    end
    for i = 1, #list do
        if list[i].holder:IsShown() then
            return sampleGate(n, "disabled", list[i].holder)
        end
    end
    bump(n, "P-71.disabled.sample", "noHolderShown")
end

local function gateEnd(n)
    local Cx = ns.GroupFrames and ns.GroupFrames.Context
    local list = Cx and Cx.Holders()
    if list and list[1] then
        sampleGate(n, "enabled", list[1].holder)
    end
end

-- Events ---------------------------------------------------------------------------------------------------------------------------

local function onEvent(_, event, unit)
    if not active() then
        return
    end
    local n = counters()
    if not n then
        return
    end
    ensureStatic()
    if event == "PLAYER_REGEN_DISABLED" then
        sampleUnits(n, "combatStart")
        sampleCombat(n, "start")
        gateStart(n)
        sampleS4Start()
    elseif event == "PLAYER_REGEN_ENABLED" then
        sampleUnits(n, "combatEnd")
        sampleCombat(n, "end")
        gateEnd(n)
        ensureScratch()
        ensureS4()
        if s4 and not ns.C.inCombat() then
            s4.holder:Show()
        end
    elseif event == "GROUP_ROSTER_UPDATE" then
        sampleUnits(n, C.inCombat() and "rosterInCombat" or "roster")
        ensureScratch()
    elseif event == "UNIT_SPELLCAST_SENT" then
        if pending and not isSecret(unit) and unit == "player" then
            pending.sent = pending.sent + 1
        end
    elseif event == "PLAYER_TARGET_CHANGED" then
        if pending then
            pending.target = pending.target + 1
        end
    end
end

local EVENTS = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "GROUP_ROSTER_UPDATE", "PLAYER_TARGET_CHANGED" }

function Actions.Start()
    if not frame then
        frame = CreateFrame("Frame", "ZenialUIProbeActions")
        frame:SetScript("OnEvent", onEvent)
    end
    for i = 1, #EVENTS do
        C.event(frame, EVENTS[i])
    end
    C.unitEvent(frame, "UNIT_SPELLCAST_SENT", "player")
    running = true
    local GF = ns.GroupFrames
    if GF and GF.Actions then
        GF.Actions.SetClickProbe(onClick)
    end
    if active() then
        ensureStatic()
        ensureScratch()
        ensureS4()
    end
end

function Actions.Stop()
    running = false
    staticDone = false -- the throwaway chain of P-66 and the controller of P-70 are made once per client session (frames are never destroyed)
    pending = nil
    if frame then
        frame:UnregisterAllEvents()
    end
    local GF = ns.GroupFrames
    if GF and GF.Actions then
        GF.Actions.SetClickProbe(nil)
    end
end

-- Result group ---------------------------------------------------------------------------------------------------------------------

local function isActionsId(id)
    local number = type(id) == "string" and tonumber(string.match(id, "^P%-(%d%d)%.")) or nil
    return number ~= nil and number >= 65 and number <= 71
end
Actions.IsId = isActionsId

local EMPTY = {}

-- Registered in Checks.NotifyContext (ProbeContext.lua) and written again on logout (Checks.FlushCatalogue).
function Checks.ActionsCatalogue(r)
    local c = Notify.byCtx[r.key]
    local n = c and c.n or EMPTY
    local any = false
    for key, value in pairs(n) do
        if isActionsId(key) and value > 0 then
            r:put(key, value)
            any = true
        end
    end
    r:put("P-65.state", running and (any and "on" or "idle") or "off")
end
