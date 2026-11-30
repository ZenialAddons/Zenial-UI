local ADDON, ns = ...

-- /zui radial <KEY>: a probe, not a feature. It answers one question for the owner: does a radial menu of the kind
-- "hold the key, point with the mouse, release to cast" work on Forever in combat?
--
-- Nothing exists until the command is typed (no frames, no events, no setting). The key is bound with an override
-- binding to a hidden secure button; /zui radial off (or /reload) gives it back.
--
-- How the choice works in combat. A key press reaches the button as a click with down = true, the release as a click with
-- down = false. Both run through a wrapped OnClick (SecureHandlerWrapScript), whose body is a snippet of the restricted
-- environment. Insecure code may not write the attributes of a protected button in combat, so the snippet decides:
--   press    it stores the mouse position (frame handle of UIParent, GetMousePosition: the only way the restricted
--            environment can see the cursor, and UIParent covers the whole screen) and claims ESCAPE for a cancel button.
--   release  it reads the mouse position again, turns the offset from the press point into an angle, picks the entry in that
--            direction and writes type and spell onto the button. The click that follows then casts it. The post body clears both.
-- The entries (spell names) were pushed as attributes while out of combat. The ring on screen is plain insecure drawing; it
-- uses the same maths (Radial.Pick) for the highlight but decides nothing.

local C, L, Print = ns.C, ns.L, ns.Print

local Radial = {}
ns.Radial = Radial

local MIN_DIST = 20 -- UIParent units from the press point; closer counts as "centre" and cancels
local MAX_ENTRIES = 4
local FIRST_SLOT, LAST_SLOT = 1, 12
local RADIUS, ICON = 70, 40
local NAME = "ZenialUIRadialProbe"

local type, pcall, tostring, tonumber = type, pcall, tostring, tonumber
local upper, lower, match, gsub, format = string.upper, string.lower, string.match, string.gsub, string.format
local sin, cos, rad, deg, floor = math.sin, math.cos, math.rad, math.deg, math.floor

local state = { entries = {} }
Radial.state = state

-- Snippets -----------------------------------------------------------------------------------------------------------
-- Restricted environment rules: no function keyword, no table constructors (also not in comments, the test checks the text).
-- Plain substitution (gsub with a function) because of the modulo operator in the bodies.

-- The choice by angle. Needs dx, dy (offset from the press point) and n (entries) in scope; ends with idx.
local SELECT = [==[
local dist = (dx * dx + dy * dy) ^ 0.5
if dist < __MIN__ then
    self:SetAttribute("zuiWhy", "deadzone")
    return nil, 1
end
local theta = atan2(dx, dy)
if theta < 0 then theta = theta + 360 end
local idx = floor(theta / (360 / n) + 0.5) % n + 1
]==]
SELECT = (gsub(SELECT, "__MIN__", tostring(MIN_DIST)))

local PRE = [==[
local ui = self:GetFrameRef("ui")
local cancel = self:GetFrameRef("cancel")
self:SetAttribute("type", nil)
self:SetAttribute("spell", nil)
if down then
    self:SetAttribute("zuiIdx", nil)
    self:SetAttribute("zuiCancel", nil)
    self:SetAttribute("zuiHeld", nil)
    if not ui then
        self:SetAttribute("zuiWhy", "nohandle")
        return nil, 1
    end
    local x, y = ui:GetMousePosition()
    if not x then
        self:SetAttribute("zuiWhy", "offscreen")
        return nil, 1
    end
    self:SetAttribute("zuiGX", x * ui:GetWidth())
    self:SetAttribute("zuiGY", y * ui:GetHeight())
    self:SetAttribute("zuiHeld", 1)
    self:SetAttribute("zuiWhy", "pressed")
    if cancel then
        cancel:SetBindingClick(true, "ESCAPE", cancel, "LeftButton")
    end
    return nil, 1
end
if cancel then
    cancel:ClearBindings()
end
if not self:GetAttribute("zuiHeld") then
    self:SetAttribute("zuiWhy", "notheld")
    return nil, 1
end
self:SetAttribute("zuiHeld", nil)
if self:GetAttribute("zuiCancel") then
    self:SetAttribute("zuiCancel", nil)
    self:SetAttribute("zuiWhy", "escaped")
    return nil, 1
end
local n = tonumber(self:GetAttribute("zuiN")) or 0
if n < 1 then
    self:SetAttribute("zuiWhy", "noslots")
    return nil, 1
end
if not ui then
    self:SetAttribute("zuiWhy", "nohandle")
    return nil, 1
end
local x, y = ui:GetMousePosition()
if not x then
    self:SetAttribute("zuiWhy", "offscreen")
    return nil, 1
end
local gx = tonumber(self:GetAttribute("zuiGX"))
local gy = tonumber(self:GetAttribute("zuiGY"))
if not gx or not gy then
    self:SetAttribute("zuiWhy", "noorigin")
    return nil, 1
end
local dx = x * ui:GetWidth() - gx
local dy = y * ui:GetHeight() - gy
__SELECT__
local spell = self:GetAttribute("zuiS" .. idx)
if not spell then
    self:SetAttribute("zuiWhy", "emptyslot")
    return nil, 1
end
self:SetAttribute("spell", spell)
self:SetAttribute("type", "spell")
self:SetAttribute("zuiIdx", idx)
self:SetAttribute("zuiWhy", "fire")
return nil, 1
]==]
PRE = (gsub(PRE, "__SELECT__", function() return SELECT end))

-- After the click: nothing may stay set, the next press starts from an empty button.
local POST = [==[
self:SetAttribute("type", nil)
self:SetAttribute("spell", nil)
]==]

-- ESCAPE while the key is held: raises the flag the release reads, and gives ESCAPE back.
local CANCEL = [==[
local radial = self:GetFrameRef("radial")
if radial then
    radial:SetAttribute("zuiCancel", 1)
end
self:ClearBindings()
]==]

Radial.SELECT, Radial.PRE, Radial.POST, Radial.CANCEL = SELECT, PRE, POST, CANCEL

-- The same choice as the snippet, for the highlight of the ring. Returns the entry number, or nil and the reason.
function Radial.Pick(dx, dy, n)
    if not n or n < 1 then
        return nil, "noslots"
    end
    if (dx * dx + dy * dy) ^ 0.5 < MIN_DIST then
        return nil, "deadzone"
    end
    local atan2 = math.atan2 or math.atan
    local theta = deg(atan2(dx, dy))
    if theta < 0 then
        theta = theta + 360
    end
    return floor(theta / (360 / n) + 0.5) % n + 1
end

-- Entries ------------------------------------------------------------------------------------------------------------

local function spellName(id)
    if C_Spell and C_Spell.GetSpellName then
        local name = C_Spell.GetSpellName(id)
        if type(name) == "string" and name ~= "" then
            return name
        end
    end
    if GetSpellInfo then
        local name = GetSpellInfo(id)
        if type(name) == "string" and name ~= "" then
            return name
        end
    end
    return id
end

local function spellIcon(id, slot)
    if C_Spell and C_Spell.GetSpellTexture then
        local icon = C_Spell.GetSpellTexture(id)
        if icon then
            return icon
        end
    end
    if C_ActionBar and C_ActionBar.GetActionTexture then
        return C_ActionBar.GetActionTexture(slot)
    end
    if GetActionTexture then
        return GetActionTexture(slot)
    end
end

-- The first spells on slots 1 to 12 of action bar 1: { { slot, spell (name, else id), label, icon } }.
function Radial.Entries()
    local out = {}
    for slot = FIRST_SLOT, LAST_SLOT do
        local kind, id = GetActionInfo(slot)
        if kind == "spell" and id then
            local spell = spellName(id)
            out[#out + 1] = { slot = slot, spell = spell, label = tostring(spell), icon = spellIcon(id, slot) }
            if #out >= MAX_ENTRIES then
                break
            end
        end
    end
    return out
end

-- Screen ---------------------------------------------------------------------------------------------------------------

local function cursorPosition()
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    return x / scale, y / scale
end

local function entryFrame(ring, i)
    local frames = ring.entries
    local f = frames[i]
    if not f then
        f = CreateFrame("Frame", nil, ring)
        f:SetSize(ICON, ICON)
        f.panel = ns.D.panel(f, { surface = "raised" })
        f.tex = f:CreateTexture(nil, "ARTWORK")
        f.tex:SetPoint("TOPLEFT", f, "TOPLEFT", 3, -3)
        f.tex:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
        f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        frames[i] = f
    end
    return f
end

local function highlight(ring, idx)
    if ring.selected == idx then
        return
    end
    ring.selected = idx
    local r, g, b = ns.D.color("accent")
    for i = 1, #ring.entries do
        local f = ring.entries[i]
        if i == idx then
            f.panel:SetBorderColor(r, g, b, 1)
            f:SetAlpha(1)
        else
            f.panel:SetBorderColor(nil)
            f:SetAlpha(0.6)
        end
    end
end

local function onUpdate(ring)
    local x, y = cursorPosition()
    highlight(ring, (Radial.Pick(x - state.ox, y - state.oy, #state.entries)))
end

local function buildRing()
    local ring = CreateFrame("Frame", NAME .. "Ring", UIParent)
    ring:SetFrameStrata("FULLSCREEN_DIALOG")
    ring:EnableMouse(false)
    ring:SetSize(RADIUS * 2 + ICON, RADIUS * 2 + ICON)
    ring.entries = {}
    ring:SetScript("OnUpdate", onUpdate)
    ring:Hide()
    return ring
end

function Radial.HideRing()
    local ring = state.ring
    if ring then
        ring:Hide()
        ring.selected = nil
    end
end

-- Press: the ring appears at the pointer. Plain frames, so this is allowed in combat.
function Radial.ShowRing()
    local ring = state.ring
    local list = state.entries
    if not ring or #list == 0 then
        return
    end
    local x, y = cursorPosition()
    state.ox, state.oy = x, y
    ring:ClearAllPoints()
    ring:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
    local n = #list
    for i = 1, #ring.entries do
        ring.entries[i]:Hide()
    end
    for i = 1, n do
        local f = entryFrame(ring, i)
        local angle = rad((i - 1) * 360 / n)
        f:ClearAllPoints()
        f:SetPoint("CENTER", ring, "CENTER", RADIUS * sin(angle), RADIUS * cos(angle))
        f.tex:SetTexture(list[i].icon)
        f:Show()
    end
    ring.selected = nil
    highlight(ring, nil)
    ring:Show()
end

-- Evaluation for the owner ------------------------------------------------------------------------------------------

local REASONS = {
    deadzone = { "in der Mitte losgelassen", "released in the centre" },
    escaped = { "mit Esc abgebrochen", "cancelled with Esc" },
}
local FAILURES = {
    pressed = { "Die Auswahl lief nicht (Schnipsel-Fehler?)", "The choice did not run (snippet error?)" },
    nohandle = { "UIParent ist im Schnipsel nicht erreichbar", "UIParent is not reachable in the snippet" },
    offscreen = { "Mausposition im Schnipsel nicht lesbar", "mouse position not readable in the snippet" },
    noorigin = { "Startpunkt fehlt", "start point missing" },
    noslots = { "keine Einträge", "no entries" },
    emptyslot = { "Eintrag ohne Zauber", "entry without a spell" },
    notheld = { "Loslassen ohne Drücken", "release without a press" },
}

local function report(button)
    local why = button:GetAttribute("zuiWhy")
    local idx = tonumber(button:GetAttribute("zuiIdx"))
    if why == "fire" and idx and state.entries[idx] then
        Print(format(L("Radial-Probe: %s ausgelöst (im Kampf: %s)", "Radial probe: %s triggered (in combat: %s)"),
            state.entries[idx].label, C.inCombat() and L("ja", "yes") or L("nein", "no")))
        return
    end
    local ok = REASONS[why]
    if ok then
        Print(format(L("Radial-Probe: nichts ausgelöst, %s", "Radial probe: nothing triggered, %s"), L(ok[1], ok[2])))
        return
    end
    local bad = FAILURES[why] or { tostring(why), tostring(why) }
    Print(format(L("Radial-Probe: Fehler, %s (%s)", "Radial probe: error, %s (%s)"), L(bad[1], bad[2]), tostring(why)))
end

-- Insecure side of the clicks: drawing and reporting only, never an attribute.
local function preClick(_, _, down)
    if down == true then
        Radial.ShowRing()
    end
end

local function postClick(button, _, down)
    if down == false then
        Radial.HideRing()
        report(button)
    end
end

local function cancelPostClick()
    Radial.HideRing()
end

-- Setup and removal ----------------------------------------------------------------------------------------------------

-- Fails loudly: an error becomes a chat line, never a silent skip.
local function try(label, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        Print(format(L("Radial-Probe: Fehler bei %s: %s", "Radial probe: error at %s: %s"), label, tostring(err)))
    end
    return ok
end

local NEEDED = { "CreateFrame", "SecureHandlerWrapScript", "SecureHandlerSetFrameRef", "SetOverrideBindingClick",
    "ClearOverrideBindings", "GetActionInfo", "GetCursorPosition" }

local function missingApis()
    local list = {}
    for i = 1, #NEEDED do
        if type(_G[NEEDED[i]]) ~= "function" then
            list[#list + 1] = NEEDED[i]
        end
    end
    return list
end

local function parkButton(b)
    b:EnableMouse(false)
    b:SetSize(1, 1)
    b:SetAlpha(0)
    b:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -400, 100)
    b:Show()
end

local function ensureFrames()
    if state.button then
        return
    end
    local header = CreateFrame("Frame", NAME .. "Header", UIParent, "SecureHandlerBaseTemplate")
    local button = CreateFrame("Button", NAME .. "Button", UIParent, "SecureActionButtonTemplate")
    local cancel = CreateFrame("Button", NAME .. "Cancel", UIParent, "SecureActionButtonTemplate")
    button:RegisterForClicks("AnyDown", "AnyUp")
    button:SetAttribute("useOnKeyDown", false) -- the action belongs to the release
    cancel:RegisterForClicks("AnyDown")
    parkButton(button)
    parkButton(cancel)
    SecureHandlerSetFrameRef(button, "ui", UIParent)
    SecureHandlerSetFrameRef(button, "cancel", cancel)
    SecureHandlerSetFrameRef(cancel, "radial", button)
    SecureHandlerWrapScript(button, "OnClick", header, PRE, POST)
    SecureHandlerWrapScript(cancel, "OnClick", header, CANCEL)
    button:SetScript("PreClick", preClick)
    button:SetScript("PostClick", postClick)
    cancel:SetScript("PostClick", cancelPostClick)
    state.ring = buildRing()
    state.header, state.button, state.cancel = header, button, cancel
end

local function pushEntries(button, list)
    button:SetAttribute("zuiN", #list)
    for i = 1, LAST_SLOT do
        button:SetAttribute("zuiS" .. i, list[i] and list[i].spell or nil)
    end
end

local function bind(header, button, key)
    ClearOverrideBindings(header)
    SetOverrideBindingClick(header, true, key, button:GetName(), "LeftButton")
end

function Radial.On(key)
    if C.inCombat() then
        Print(L("Radial-Probe: im Kampf nicht möglich.", "Radial probe: not possible in combat."))
        return
    end
    key = upper(key or "")
    if not match(key, "^[%u%d%-]+$") then
        Print(L("Radial-Probe: ungültige Taste. Beispiel: /zui radial F", "Radial probe: invalid key. Example: /zui radial F"))
        return
    end
    local missing = missingApis()
    if #missing > 0 then
        Print(format(L("Radial-Probe: nicht möglich, im Client fehlt: %s", "Radial probe: not possible, the client lacks: %s"),
            table.concat(missing, ", ")))
        return
    end
    local list
    if not try("Zauberleiste", function() list = Radial.Entries() end) then
        return
    end
    if #list == 0 then
        Print(L("Radial-Probe: keine Zauber auf Leiste 1 (Plätze 1 bis 12).", "Radial probe: no spells on bar 1 (slots 1 to 12)."))
        return
    end
    if not try("Aufbau", ensureFrames) then
        return
    end
    if not try("Einträge", pushEntries, state.button, list) then
        return
    end
    state.entries = list
    if not try("Tastenbelegung", bind, state.header, state.button, key) then
        return
    end
    state.key = key
    local names = {}
    for i = 1, #list do
        names[i] = list[i].label
    end
    Print(format(L("Radial-Probe: Taste %s halten, zeigen, loslassen. Einträge: %s. Aus mit /zui radial off (oder /reload).",
        "Radial probe: hold %s, point, release. Entries: %s. Off with /zui radial off (or /reload)."), key,
        table.concat(names, ", ")))
end

function Radial.Off()
    if C.inCombat() then
        Print(L("Radial-Probe: im Kampf nicht möglich.", "Radial probe: not possible in combat."))
        return
    end
    if not state.button then
        Print(L("Radial-Probe: war nicht eingerichtet.", "Radial probe: was not set up."))
        return
    end
    try("Tastenbelegung", ClearOverrideBindings, state.header)
    try("Aufräumen", function()
        state.button:SetAttribute("type", nil)
        state.button:SetAttribute("spell", nil)
        state.button:SetAttribute("zuiN", 0)
    end)
    Radial.HideRing()
    state.key, state.entries = nil, {}
    Print(L("Radial-Probe: aus.", "Radial probe: off."))
end

local function handle(arg)
    arg = match(arg or "", "^%s*(.-)%s*$")
    if arg == "" then
        Print(L("Verwendung: /zui radial <Taste> | off", "Usage: /zui radial <key> | off"))
    elseif lower(arg) == "off" then
        Radial.Off()
    else
        Radial.On(arg)
    end
end

ns.Slash.Register("radial", handle, "Probe Radialmenü: radial <Taste> | off",
    "Radial menu probe: radial <key> | off")
