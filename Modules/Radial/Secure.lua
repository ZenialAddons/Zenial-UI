local ADDON, ns = ...

-- Secure rings of the radial menu: "hold the key, point with the mouse, release to trigger", also in combat.
-- (Replaces the probe of Phase 7, which proved the mechanism on Forever.)
--
-- One hidden secure button per ring that has an entry (ZenialUIRadial<n>Button, header ...Header, Esc button ...Cancel).
-- Nothing exists for a ring without entries. The keys come from Blizzard's key binding window (Bindings.xml, command
-- ZENIALUI_RADIAL<n>) and are mirrored as override bindings that click the button.
--
-- How the choice works in combat. A key press reaches the button as a click with down = true, the release as a click with
-- down = false. Both run through a wrapped OnClick (SecureHandlerWrapScript), whose body is a snippet of the restricted
-- environment. Insecure code may not write the attributes of a protected button in combat, so the snippet decides:
--   press    it stores the mouse position (frame handle of UIParent, GetMousePosition: the only way the restricted
--            environment can see the cursor, and UIParent covers the whole screen) and claims ESCAPE for a cancel button.
--   release  it reads the mouse position again, turns the offset from the press point into an angle, picks the entry in that
--            direction and copies its type and attributes from the vault onto the button. The click that follows then
--            triggers it. The post body clears them again.
-- The vault (attributes zuiN, zuiT<i>, zuiK1<i>, zuiV1<i>, zuiK2<i>, zuiV2<i>) is written out of combat from the store and
-- Actions.Attributes; a change in combat waits for the end of the fight (RX.pending[n]).
-- The drawing of the ring is insecure and lives elsewhere: it hangs on RX.onPress / RX.onRelease / RX.onCancel and decides nothing.

local C, E, L = ns.C, ns.E, ns.L
local RS, RA = ns.RadialStore, ns.RadialActions

local type, tostring, tonumber = type, tostring, tonumber
local gsub = string.gsub
local deg, floor = math.deg, math.floor

local RX = {}
ns.RadialSecure = RX

RX.COMMAND = "ZENIALUI_RADIAL"
RX.enabled = true -- the module switch of the radial menu; false behaves like "no ring has an entry"
RX.shown = {}     -- [n] = { slots, entries } copy of what the vault holds (what the ring draws); nil when the vault is empty
RX.pending = {}   -- [n] = true while a change of ring n waits for the end of the fight
RX.onPress = function(n) end                -- insecure side, drawing only: the key went down
RX.onRelease = function(n, idx, why) end    -- the key went up: idx = entry picked (nil when nothing), why = "fire", "deadzone", ...
RX.onCancel = function(n) end               -- Esc while the key is held

local MIN_DIST = 20 -- UIParent units from the press point; closer counts as "centre" and cancels
local MAX_RINGS = RS.MAX_RINGS
local MAX_SLOTS = RS.MAX_SLOTS
local NAME = "ZenialUIRadial"

-- Binding names for Blizzard's key binding window (Bindings.xml).
BINDING_HEADER_ZENIALUI = "ZENIAL UI"
for n = 1, MAX_RINGS do
    _G["BINDING_NAME_" .. RX.COMMAND .. n] = L("Radialmenü ", "Radial menu ") .. n
end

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

-- Every attribute a triggered entry can leave on the button (Actions.Attributes: type plus up to two key/value pairs).
local CLEAR = [==[
self:SetAttribute("type", nil)
self:SetAttribute("spell", nil)
self:SetAttribute("item", nil)
self:SetAttribute("macro", nil)
self:SetAttribute("macrotext", nil)
self:SetAttribute("marker", nil)
self:SetAttribute("action", nil)
]==]

local PRE = [==[
local ui = self:GetFrameRef("ui")
local cancel = self:GetFrameRef("cancel")
__CLEAR__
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
local kind = self:GetAttribute("zuiT" .. idx)
if not kind then
    self:SetAttribute("zuiWhy", "emptyslot")
    return nil, 1
end
local k1 = self:GetAttribute("zuiK1" .. idx)
if k1 then
    self:SetAttribute(k1, self:GetAttribute("zuiV1" .. idx))
end
local k2 = self:GetAttribute("zuiK2" .. idx)
if k2 then
    self:SetAttribute(k2, self:GetAttribute("zuiV2" .. idx))
end
self:SetAttribute("type", kind)
self:SetAttribute("zuiIdx", idx)
self:SetAttribute("zuiWhy", "fire")
return nil, 1
]==]
PRE = (gsub(PRE, "__SELECT__", function() return SELECT end))
PRE = (gsub(PRE, "__CLEAR__", function() return CLEAR end))

-- After the click: nothing may stay set, the next press starts from an empty button.
local POST = CLEAR

-- ESCAPE while the key is held: raises the flag the release reads, and gives ESCAPE back.
local CANCEL = [==[
local radial = self:GetFrameRef("radial")
if radial then
    radial:SetAttribute("zuiCancel", 1)
end
self:ClearBindings()
]==]

RX.SELECT, RX.PRE, RX.POST, RX.CANCEL = SELECT, PRE, POST, CANCEL

-- The same choice as the snippet, for the highlight of the ring. Returns the entry number, or nil and the reason.
function RX.Pick(dx, dy, n)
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

-- Frames -------------------------------------------------------------------------------------------------------------

local rings = {} -- [n] = { header, button, cancel }

local function parkButton(b)
    b:EnableMouse(false)
    b:SetSize(1, 1)
    b:SetAlpha(0)
    b:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -400, 100)
    b:Show()
end

-- Insecure side of the clicks: drawing and reporting only, never an attribute.
local function preClick(n, down)
    if down == true then
        C.guard("radial.onPress", RX.onPress, n)
    end
end

local function postClick(n, button, down)
    if down == false then
        local why = button:GetAttribute("zuiWhy")
        local idx = why == "fire" and tonumber(button:GetAttribute("zuiIdx")) or nil
        C.guard("radial.onRelease", RX.onRelease, n, idx, why)
    end
end

-- Out of combat only (protected frames and attributes).
local function ensureFrames(n)
    local r = rings[n]
    if r then
        return r
    end
    local prefix = NAME .. n
    local header = CreateFrame("Frame", prefix .. "Header", UIParent, "SecureHandlerBaseTemplate")
    local button = CreateFrame("Button", prefix .. "Button", UIParent, "SecureActionButtonTemplate")
    local cancel = CreateFrame("Button", prefix .. "Cancel", UIParent, "SecureActionButtonTemplate")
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
    button:SetScript("PreClick", function(_, _, down) preClick(n, down) end)
    button:SetScript("PostClick", function(self, name, down) postClick(n, self, down) end)
    cancel:SetScript("PostClick", function() C.guard("radial.onCancel", RX.onCancel, n) end)
    r = { header = header, button = button, cancel = cancel }
    rings[n] = r
    return r
end

function RX.Button(n)
    local r = rings[n]
    return r and r.button or nil
end

local function active(n)
    return RX.enabled and RS.Active(n)
end

-- Vault ----------------------------------------------------------------------------------------------------------------

local function writeVault(button, n)
    local ring = active(n) and RS.Ring(n) or nil
    button:SetAttribute("zuiN", ring and ring.slots or 0)
    if ring then
        local copy = {}
        for i = 1, ring.slots do
            copy[i] = ring.entries[i]
        end
        RX.shown[n] = { slots = ring.slots, entries = copy }
    else
        RX.shown[n] = nil
    end
    for i = 1, MAX_SLOTS do
        local kind, k1, v1, k2, v2
        if ring and i <= ring.slots then
            kind, k1, v1, k2, v2 = RA.Attributes(ring.entries[i])
        end
        button:SetAttribute("zuiT" .. i, kind)
        button:SetAttribute("zuiK1" .. i, kind and k1 or nil)
        button:SetAttribute("zuiV1" .. i, kind and v1 or nil)
        button:SetAttribute("zuiK2" .. i, kind and k2 or nil)
        button:SetAttribute("zuiV2" .. i, kind and v2 or nil)
    end
end

-- Writes the vault of ring n; creates the frames only when the ring has something to trigger.
function RX.Sync(n)
    if type(n) ~= "number" or n < 1 or n > MAX_RINGS then
        return
    end
    if C.inCombat() then
        if rings[n] or active(n) then
            RX.pending[n] = true
            E.AfterCombat("radial.sync" .. n, function()
                RX.pending[n] = nil
                RX.Sync(n)
            end)
        end
        return
    end
    RX.pending[n] = nil
    if not rings[n] and not active(n) then
        return
    end
    writeVault(ensureFrames(n).button, n)
end

function RX.SyncAll()
    for n = 1, MAX_RINGS do
        RX.Sync(n)
    end
    RX.UpdateEvents()
end

-- Keys -----------------------------------------------------------------------------------------------------------------

local function mirrorRing(n)
    local r = rings[n]
    if r then
        ClearOverrideBindings(r.header)
    end
    if not active(n) then
        return
    end
    r = ensureFrames(n)
    local keys = { GetBindingKey(RX.COMMAND .. n) }
    for i = 1, #keys do
        SetOverrideBindingClick(r.header, false, keys[i], r.button:GetName(), "LeftButton")
    end
end

-- Active rings get the keys of their binding command, every other ring gives its keys back. Out of combat only.
function RX.MirrorKeys()
    if C.inCombat() then
        E.AfterCombat("radial.keys", RX.MirrorKeys)
        return
    end
    for n = 1, MAX_RINGS do
        C.guard("radial.keys" .. n, mirrorRing, n)
    end
end

-- Gives all keys back and empties every vault (module switched off).
function RX.ClearAll()
    if C.inCombat() then
        E.AfterCombat("radial.clearall", RX.ClearAll)
        return
    end
    for n = 1, MAX_RINGS do
        local r = rings[n]
        if r then
            ClearOverrideBindings(r.header)
            r.button:SetAttribute("zuiN", 0)
            RX.shown[n] = nil
            for i = 1, MAX_SLOTS do
                r.button:SetAttribute("zuiT" .. i, nil)
            end
        end
    end
end

-- Events ---------------------------------------------------------------------------------------------------------------

local function onChange(n)
    RX.Sync(n)
    RX.MirrorKeys()
    RX.UpdateEvents()
end

-- RS.OnChange listeners are not protected; the guard keeps an error from reaching the store's caller.
RS.OnChange(function(n)
    C.guard("radial.change", onChange, n)
end)

local function refresh()
    C.guard("radial.sync", RX.SyncAll)
    RX.MirrorKeys()
    RX.UpdateEvents()
end

-- UPDATE_BINDINGS is only listened to while the module is on and a ring is active; without an entry nothing listens.
-- Called after every change of the store, of the module switch and at login (registering an event is not protected).
local listening = false
function RX.UpdateEvents()
    local want = false
    if RX.enabled then
        for n = 1, MAX_RINGS do
            if RS.Active(n) then
                want = true
                break
            end
        end
    end
    if want and not listening then
        listening = E.On("UPDATE_BINDINGS", RX.MirrorKeys, "radial") == true
    elseif not want and listening then
        E.Off("UPDATE_BINDINGS", RX.MirrorKeys)
        listening = false
    end
end

E.On("PLAYER_LOGIN", refresh, "radial")
