local ADDON, ns = ...

local C, AB = ns.C, ns.AB

-- Everything that runs in the restricted environment, or configures it, lives in this file.
--
-- Technique (re-implemented from the public LibActionButton-1.0 and Blizzard's SecureTemplates.lua): the bar header
-- is a SecureHandlerStateTemplate frame; a state driver evaluates macro conditionals and writes `state-page`; the
-- header's `_onstate-page` snippet resolves the action page and stores it as attribute `actionpage` on every child
-- button. SecureActionButtonMixin:CalculateAction (SecureTemplates.lua:667) turns that attribute and the button id
-- into the action slot, so clicks resolve in secure code without any insecure hop.

-- Paging conditions in one place. The conditionals come from the client, not from the Blizzard UI source, so they
-- are unverified (API_CAPABILITIES B1, marker c): a probe result adjusts this table and nothing else.
-- A number is the page itself (bonus bar N is page 6 + N, the extra pages 2 to 6 are the player's bar pages); a
-- word is resolved in the snippet through the restricted API (verified in RestrictedEnvironment.lua).
AB.PAGE_CONDITIONS = {
    { "[overridebar]", "override" },
    { "[vehicleui]", "vehicle" },
    { "[shapeshift]", "temp" },
    { "[bonusbar:5]", 11 },
    { "[bar:2]", 2 }, { "[bar:3]", 3 }, { "[bar:4]", 4 }, { "[bar:5]", 5 }, { "[bar:6]", 6 },
    { "[bonusbar:1]", 7 }, { "[bonusbar:2]", 8 }, { "[bonusbar:3]", 9 }, { "[bonusbar:4]", 10 },
}

function AB.PageDriver(conditions)
    local parts = {}
    for i = 1, #conditions do
        parts[i] = conditions[i][1] .. " " .. conditions[i][2]
    end
    parts[#parts + 1] = "1"
    return table.concat(parts, "; ")
end

-- Snippets: no `function` keyword and no table constructors (RestrictedExecution.lua refuses both).
AB.PAGE_SNIPPET = [[
local page = newstate
if page == "override" then
    page = GetOverrideBarIndex()
elseif page == "vehicle" then
    page = GetVehicleBarIndex()
elseif page == "temp" then
    page = GetTempShapeshiftBarIndex()
end
page = tonumber(page) or 1
local kids = newtable(self:GetChildren())
for i, kid in ipairs(kids) do
    kid:SetAttribute("actionpage", page)
end
self:SetAttribute("zuipage", page)
]]

-- Drag and drop. The wrapped OnDragStart returns "action", slot to pick the action up (PickupAny in
-- SecureHandlers.lua:128) or false to ignore the drag. The lock mirrors Blizzard's
-- ActionBarActionButtonMixin:OnDragStart: a locked bar needs the PICKUPACTION modifier.
AB.DRAG_START = [[
if owner:GetAttribute("zuilocked") and not IsModifiedClick("PICKUPACTION") then
    return false
end
local page = self:GetAttribute("actionpage") or 1
return "action", (page - 1) * 12 + self:GetID()
]]

-- Dropping: with something on the cursor, PickupAction puts it into the slot and picks up what was there.
AB.DRAG_RECEIVE = [[
if not kind then
    return
end
local page = self:GetAttribute("actionpage") or 1
return "action", (page - 1) * 12 + self:GetID()
]]

-- Clicks. A key binding reaches the button as the virtual button "Keybind" (Bindings.lua) and is passed on as
-- "LeftButton", exactly as before. A real mouse press arrives under its own name: with the PICKUPACTION modifier
-- held it must not use the action, because the drag that picks the action up starts after the down press. The
-- down press is cancelled (returning false); the buttons that have this wrapper register for "AnyDown" (WrapClick),
-- so the down press of the virtual button reaches them, and the down press of the other mouse buttons (middle,
-- Button4 ...), which was never delivered before, is cancelled to keep that behaviour. The release of a left or right press acts exactly
-- when this wrapper cancelled the matching down press (the attribute "zuiheld" marks that), not when the modifier happens to be held
-- at the release: Shift pressed after the button, or let go before it, must neither use the action twice nor not at all. On such a
-- release the button is told to act on the release (useOnKeyDown = false) and the message "release" makes the post body reset the
-- attribute after the click. A drag that starts after the cancelled press never delivers the release; the next down press clears the mark.
AB.CLICK_PRE = [[
if button == "Keybind" then
    return "LeftButton"
end
if button == "LeftButton" or button == "RightButton" then
    if down then
        if IsModifiedClick("PICKUPACTION") then
            self:SetAttribute("zuiheld", true)
            return false
        end
        self:SetAttribute("zuiheld", nil)
        return
    end
    if self:GetAttribute("zuiheld") then
        self:SetAttribute("zuiheld", nil)
        self:SetAttribute("useOnKeyDown", false)
        return nil, "release"
    end
    return
end
if down then
    return false
end
if IsModifiedClick("PICKUPACTION") then
    self:SetAttribute("useOnKeyDown", false)
    return nil, "release"
end
]]

AB.CLICK_POST = [[
if message == "release" then
    self:SetAttribute("useOnKeyDown", nil)
end
]]

-- The attributes Blizzard's own action buttons carry (ActionBarActionButtonMixin:OnLoad): the secure click
-- resolves self cast, focus cast and mouse-over cast from the client's own modifier settings.
function AB.SecureButton(button, index, page)
    button:SetID(index)
    button:SetAttribute("type", "action")
    button:SetAttribute("typerelease", "actionrelease")
    button:SetAttribute("checkselfcast", true)
    button:SetAttribute("checkfocuscast", true)
    button:SetAttribute("checkmouseovercast", true)
    button:SetAttribute("actionpage", page)
    button:RegisterForDrag("LeftButton", "RightButton")
    -- useOnKeyDown is unset, except for the one release described at AB.CLICK_PRE: SecureActionButton_OnClick
    -- (SecureTemplates.lua:793) otherwise follows the ActionButtonUseKeyDown CVar. Both press types are registered,
    -- as on Blizzard's buttons; AB.WrapClick widens this to "AnyDown" when the click wrapper is installed.
    button:RegisterForClicks("AnyUp", "LeftButtonDown", "RightButtonDown")
end

local function wrap(button, script, header, body, post)
    SecureHandlerWrapScript(button, script, header, body, post)
    return true
end

-- Returns true when both wrappers were installed.
function AB.WrapDrag(header, button)
    local a = C.guard("actionbars.wrap.start", wrap, button, "OnDragStart", header, AB.DRAG_START)
    local b = C.guard("actionbars.wrap.receive", wrap, button, "OnReceiveDrag", header, AB.DRAG_RECEIVE)
    return a == true and b == true
end

local function wrapClick(button, header)
    wrap(button, "OnClick", header, AB.CLICK_PRE, AB.CLICK_POST)
    -- the down press of a virtual button ("Keybind") is delivered for sure only with "AnyDown"
    button:RegisterForClicks("AnyUp", "AnyDown")
    return true
end

-- Returns true when the click wrapper was installed (and the button registered for every down press).
function AB.WrapClick(header, button)
    return C.guard("actionbars.wrap.click", wrapClick, button, header) == true
end

local function drive(header, state, value)
    RegisterStateDriver(header, state, value)
    return true
end

-- Registers the paging driver of the main bar. Returns true on success.
function AB.RegisterPaging(header)
    header:SetAttribute("_onstate-page", AB.PAGE_SNIPPET)
    local driver = AB.PageDriver(AB.PAGE_CONDITIONS)
    -- The driver always resolves (the trailing "1" is the default), so a wrong condition cannot be seen here; the
    -- main bar compares itself with the client on UPDATE_BONUS_ACTIONBAR (Module.lua checkPaging).
    local ok = C.guard("actionbars.paging", drive, header, "page", driver) == true
    header.zuiPageDriver = ok and driver or nil
    return ok == true
end

-- Visibility of a bar header: a state driver, because showing and hiding protected frames is forbidden in combat
-- (SecureStateDriver.lua resolves the value and calls Show or Hide itself).
local VISIBILITY = {
    always = "show", mouseover = "show", hidden = "hide",
    combat = "[combat] show; hide", nocombat = "[combat] hide; show",
}
function AB.VisibilityDriver(mode)
    return VISIBILITY[mode] or "show"
end

function AB.SetVisibility(header, driver)
    if header.zuiVisibility == driver then
        return true
    end
    local ok = C.guard("actionbars.visibility", drive, header, "visibility", driver)
    if ok then
        header.zuiVisibility = driver
    end
    return ok == true
end
