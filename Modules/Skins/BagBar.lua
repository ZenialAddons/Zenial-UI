local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, ipairs, pairs, max = type, ipairs, pairs, math.max

-- Area "bags", option "own icons" of the bag bar (bagbarButtons, off by default): every button of Blizzard's bag bar (the
-- backpack, the four bag slots, the reagent bag and the key ring, Blizzard_MainMenuBarBagButtons) gets a flat face of its
-- own, a plate in the surface colour with a one-pixel border and a pictogram of Media/Textures/BagIcons.tga in the text
-- colour. It is the same technique as the own buttons of the micro menu (Skins/MicroMenu.lua): the face is a child frame of
-- the button without mouse input, so the button keeps every click, drag of an item, tooltip and the opening of the bags.
-- The button's own art (the four state textures, the bag's icon, its quality border, the open-bag highlight) goes to alpha 0
-- and is brought back when the option or the area goes off. The client sets some of those alphas again (UpdateTextures resets
-- the highlight), so the art is made transparent again one frame after the events that change a bag. Left as the client
-- draws it: the counts (the free slots of the backpack, the stack count), the fly-in of a new bag and the quick keybind
-- highlight. The own bag bar (ActionBars/BagBar.lua) draws its free-slot numbers above the buttons and so above the face.
-- The states come from the client and are only read: the open-bag highlight texture of the button (shown while a window
-- of that bag is open: accent border; EventRegistry "ContainerFrame.OpenBag" and "CloseBag" announce the change; while the
-- bags module's own window is open every button counts as open, SK.BagsWindowShown), the size of the
-- bag's container (an empty bag slot: the pictogram is dimmer) and the mouse scripts (accent highlight under the mouse).
--
-- The area file of "bags" (Skins/Bags.lua) owns the area definition; this file runs in front of its steps and leaves them
-- as they are, so a failure of the bag windows' restyle does not stop the faces.
local AREA = "bags"

local NAMES = { "MainMenuBarBackpackButton", "CharacterBag0Slot", "CharacterBag1Slot", "CharacterBag2Slot",
    "CharacterBag3Slot", "CharacterReagentBag0Slot", "KeyRingButton" }
local ICONS = { MainMenuBarBackpackButton = "backpack", CharacterBag0Slot = "bag", CharacterBag1Slot = "bag",
    CharacterBag2Slot = "bag", CharacterBag3Slot = "bag", CharacterReagentBag0Slot = "reagent", KeyRingButton = "key" }
-- The container ids of the bag slots (the backpack and the key ring are never empty).
local BAG_ID = { CharacterBag0Slot = 1, CharacterBag1Slot = 2, CharacterBag2Slot = 3, CharacterBag3Slot = 4,
    CharacterReagentBag0Slot = 5 }
local INSET = 2        -- the plate lies this far inside the button's frame
local ICON = 26
local EMPTY_ICON = 0.4 -- the pictogram of a bag slot without a bag

-- The state textures come from the button's own methods, the rest are parent keys; the ones a button does not have are
-- skipped
local GETTERS = { "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }
local ART_KEYS = { "icon", "IconBorder", "IconOverlay", "SlotHighlightTexture" }

local state = { hooked = setmetatable({}, { __mode = "k" }) }
local faces = setmetatable({}, { __mode = "k" }) -- button -> { button, frame, panel, icon, fill, line, name, key, hover }

-- The option, while the module runs and the area is on.
local function ownActive()
    local cfg = SK.Active(AREA)
    return cfg ~= nil and cfg.bagbarButtons == true
end

local function strip(button)
    for _, getter in ipairs(GETTERS) do
        if type(button[getter]) == "function" then
            Kit.HideArt(button[getter](button))
        end
    end
    for _, key in ipairs(ART_KEYS) do
        Kit.HideArt(button[key])
    end
end

local function unstrip(button)
    for _, getter in ipairs(GETTERS) do
        if type(button[getter]) == "function" then
            Kit.RestoreArt(button[getter](button))
        end
    end
    for _, key in ipairs(ART_KEYS) do
        Kit.RestoreArt(button[key])
    end
end

-- Whether a window of the bag is open: the client shows the highlight texture of the button then. The bags module's window
-- shows every bag (Blizzard's windows are silenced while it runs).
local function isOpen(button)
    if state.window then
        return true
    end
    local texture = button.SlotHighlightTexture
    return type(texture) == "table" and type(texture.IsShown) == "function" and texture:IsShown() == true
end

-- Whether the slot holds no bag: a container without slots.
local function isEmpty(rec)
    local id = BAG_ID[rec.name]
    local api = _G.C_Container
    if not id or type(api) ~= "table" or type(api.GetContainerNumSlots) ~= "function" then
        return false
    end
    local size = C.guard(SK.Key(AREA) .. ".size", api.GetContainerNumSlots, id)
    return type(size) == "number" and not C.secret(size) and size <= 0
end

-- The plate follows the button's frame through its anchors; the inset and the icon are the same size in units of the
-- button whatever scale the bar has.
local function layout(rec)
    local scale = Kit.Scale(rec.button)
    local inset = ns.Pixel.snap(INSET / scale)
    rec.frame:SetScale(scale)
    rec.frame:ClearAllPoints()
    rec.frame:SetPoint("TOPLEFT", rec.button, "TOPLEFT", inset, -inset)
    rec.frame:SetPoint("BOTTOMRIGHT", rec.button, "BOTTOMRIGHT", -inset, inset)
    rec.icon:SetSize(ns.Pixel.snap(ICON / scale), ns.Pixel.snap(ICON / scale))
    rec.line:SetHeight(Kit.Px(rec.frame, 2))
end

-- Border and pictogram from the client's state of the button. Skipped while nothing changed.
local function paint(rec)
    local open, empty = isOpen(rec.button), isEmpty(rec)
    local key = (open and 1 or 0) + (empty and 2 or 0)
    if rec.key == key then
        return
    end
    rec.key = key
    if open then
        local r, g, b = D.color("accent")
        rec.panel:SetBorderColor(r, g, b, 1)
    else
        rec.panel:SetBorderColor(nil)
    end
    rec.icon:SetAlpha(empty and EMPTY_ICON or 1)
end

local function restyle(rec)
    layout(rec)
    rec.icon:SetVertexColor(D.color("text"))
    local r, g, b = D.color("accent")
    rec.fill:SetColorTexture(r, g, b, 0.18)
    rec.line:SetColorTexture(r, g, b, 1)
    rec.key = nil
    paint(rec)
end

local function newFace(button, name)
    local frame = CreateFrame("Frame", nil, button)
    frame:EnableMouse(false)
    -- below the button's own regions: the counts stay above the plate
    frame:SetFrameLevel(max(button:GetFrameLevel() - 1, 0))
    local rec = { button = button, frame = frame, name = name }
    rec.panel = D.panel(frame, { surface = "raised", shadow = false })
    Kit.FamilyTrack(frame, { compact = true }) -- the compact plate of the visual design family (nothing under legacy and modern)
    rec.icon = frame:CreateTexture(nil, "ARTWORK")
    rec.icon:SetPoint("CENTER", frame, "CENTER", 0, 0)
    D.setBagIcon(rec.icon, ICONS[name])
    -- the highlight under the mouse: a fill and a line of the accent colour on the plate, above the pictogram
    rec.fill = frame:CreateTexture(nil, "OVERLAY")
    rec.fill:SetAllPoints(frame)
    rec.line = frame:CreateTexture(nil, "OVERLAY")
    rec.line:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    rec.line:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    rec.fill:Hide()
    rec.line:Hide()
    D.register(frame, function()
        restyle(rec)
    end)
    faces[button] = rec
    restyle(rec)
    return rec
end

-- After a client call or an event that sets the button's state or alphas.
local function refresh(button)
    local rec = faces[button]
    if rec then
        strip(button)
        paint(rec)
    end
end

local function refreshAll()
    if not ownActive() then
        return
    end
    for button in pairs(faces) do
        SK.Run(AREA, refresh, button)
    end
end

-- Many events come in a burst, and the client's own handlers of the buttons run in the same frame: one pass, a frame later.
local function changed()
    if ownActive() then
        E.NextFrame("zui_skins_bagbar", refreshAll)
    end
end

-- The bags module (Modules/Bags/Window.lua) tells when its window opens and closes; Blizzard's silenced bag windows no longer
-- show the client's highlight. Nothing changes while the bags module is off (it never calls this).
function SK.BagsWindowShown(shown)
    state.window = shown == true
    changed()
end

local function onEnter(button)
    local rec = faces[button]
    if rec then
        strip(button)
        rec.fill:Show()
        rec.line:Show()
    end
end

local function onLeave(button)
    local rec = faces[button]
    if rec then
        rec.fill:Hide()
        rec.line:Hide()
    end
end

-- Set once per button, when the option is first on. The hooks do nothing while it is off.
local function hookOwn(button)
    if not SK.Once(state.hooked, button) then
        return
    end
    C.guard(SK.Key(AREA) .. ".hook.bagbar", function()
        button:HookScript("OnEnter", function(self)
            if ownActive() then
                SK.Run(AREA, onEnter, self)
            end
        end)
        button:HookScript("OnLeave", function(self)
            if ownActive() then
                SK.Run(AREA, onLeave, self)
            end
        end)
        button:HookScript("OnShow", function(self)
            if ownActive() then
                SK.Run(AREA, refresh, self)
            end
        end)
        return true
    end)
end

-- The events that change what the faces show, once: the bags and the equipment change the bag slots (and the client then
-- resets some alphas); a window of a bag opens or closes.
local function hookEvents()
    if not state.events then
        state.events = true
        E.On("BAG_UPDATE_DELAYED", changed, "skins")
        E.On("PLAYER_EQUIPMENT_CHANGED", changed, "skins")
        E.On("PLAYER_ENTERING_WORLD", changed, "skins")
    end
    local registry = _G.EventRegistry
    if not state.registry and type(registry) == "table" and type(registry.RegisterCallback) == "function" then
        state.registry = C.guard(SK.Key(AREA) .. ".hook.registry", function()
            registry:RegisterCallback("ContainerFrame.OpenBag", changed, "ZenialUISkinsBagBar")
            registry:RegisterCallback("ContainerFrame.CloseBag", changed, "ZenialUISkinsBagBar")
            return true
        end) == true
    end
end

local function own(button, name)
    strip(button)
    local rec = faces[button] or newFace(button, name)
    hookOwn(button)
    rec.frame:Show()
    restyle(rec)
end

local function disown(button)
    unstrip(button)
    local rec = faces[button]
    if rec then
        rec.frame:Hide()
        rec.fill:Hide()
        rec.line:Hide()
    end
end

-- The faces follow the option and the area. Visual calls only, so it needs no wait for the end of combat.
local function skin(cfg)
    local on = type(cfg) == "table" and cfg.bagbarButtons == true and SK.Switch(AREA) ~= nil
    if on then
        -- only once the option is used: with it off nothing listens to bag events
        hookEvents()
    end
    for _, name in ipairs(NAMES) do
        local button = _G[name]
        if type(button) == "table" and type(button.HookScript) == "function" then
            if on then
                own(button, name)
            else
                disown(button)
            end
        end
    end
end

-- In front of the steps of the area (Skins/Bags.lua registers first): the faces run under the area's breaker, and a step of
-- the bag windows that fails afterwards does not take them along.
local def = SK.areas[AREA]
if def then
    local install, apply, restore = def.Install, def.Apply, def.Restore
    def.Install = function(...)
        SK.Run(AREA, skin, SK.Cfg())
        return install(...)
    end
    def.Apply = function(cfg, ...)
        SK.Run(AREA, skin, cfg)
        return apply(cfg, ...)
    end
    def.Restore = function(...)
        skin(nil)
        if restore then
            return restore(...)
        end
    end
end
