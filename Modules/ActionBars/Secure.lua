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

-- The minimal driver used when the full one is refused: only the bonus bars the client itself reports.
AB.PAGE_CONDITIONS_MINIMAL = {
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
    -- useOnKeyDown is left unset: SecureActionButton_OnClick (SecureTemplates.lua:793) then follows the
    -- ActionButtonUseKeyDown CVar. Both press types are registered, as on Blizzard's buttons.
    button:RegisterForClicks("AnyUp", "LeftButtonDown", "RightButtonDown")
end

local function wrap(button, script, header, body)
    SecureHandlerWrapScript(button, script, header, body)
    return true
end

-- Returns true when both wrappers were installed.
function AB.WrapDrag(header, button)
    local a = C.guard("actionbars.wrap.start", wrap, button, "OnDragStart", header, AB.DRAG_START)
    local b = C.guard("actionbars.wrap.receive", wrap, button, "OnReceiveDrag", header, AB.DRAG_RECEIVE)
    return a == true and b == true
end

local function drive(header, state, value)
    RegisterStateDriver(header, state, value)
    return true
end

-- The state driver manager resolves a driver at once (SecureStateDriver.lua: setstate -> resolveDriver), so a
-- driver the client cannot parse shows as a missing `state-page` attribute.
local function resolved(header)
    return header:GetAttribute("state-page") ~= nil
end

-- Registers the paging driver of the main bar. Returns true on success.
function AB.RegisterPaging(header)
    header:SetAttribute("_onstate-page", AB.PAGE_SNIPPET)
    local driver = AB.PageDriver(AB.PAGE_CONDITIONS)
    local ok = C.guard("actionbars.paging", drive, header, "page", driver) == true and resolved(header)
    if not ok then
        driver = AB.PageDriver(AB.PAGE_CONDITIONS_MINIMAL)
        ok = C.guard("actionbars.paging.minimal", drive, header, "page", driver) == true and resolved(header)
    end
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
