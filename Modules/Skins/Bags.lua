local ADDON, ns = ...

local C, E = ns.C, ns.E
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- Area "bags": Blizzard's bag window (Blizzard_UIPanels_Game, Mainline/ContainerFrame.lua and .xml, with the Camelot
-- override). The combined backpack (ContainerFrameCombinedBags) and the single bag windows (ContainerFrame1..N, the
-- parent array ContainerFrameContainer.ContainerFrames) are restyled where they are: the client's frame art (nine-slice,
-- background) is transparent and a ZenialUI panel is drawn behind, the title and the stack counts get the design font,
-- every item slot a flat dark field with a hairline and a cropped icon, the money row and the search box a flat field.
--
-- This is the most taint-sensitive area of the interface: item use runs through secure client code. So the area only
-- calls visual methods on regions (alpha, texture coordinates, fonts), never writes a field on a frame or a button, never
-- hooks a script of an item button, never moves, resizes, re-parents, shows or hides a client frame, and keeps what it
-- changed in its own weak tables. Own frames are children of the frame they decorate and are made out of combat.
--
-- Hook points: ContainerFrameMixin:UpdateItems runs after the client filled every slot of a window (and resets the icon
-- coordinates, so the crop is set again there); the window's OnShow covers a window that is shown for the first time.
-- Left as the client draws it: IconBorder (its texture and colour belong to the client, the quality edge stays), the
-- portrait with its bag menu, the close button, the sort button, the money digits.
-- While the module "bags" runs, Blizzard's bag windows are silenced and replaced: the area then styles nothing (the two
-- never style the same window); it stays the look of Blizzard's bags when the module is off.
local AREA = "bags"

local MAX_FRAMES = 13
local CROP = { 0.08, 0.92, 0.08, 0.92 }                      -- the crop of ZenialUI's action buttons
local FRAME_ART = { "NineSlice", "Bg" }                      -- PortraitFrameFlatTemplate
local FIELD_ART = { "Left", "Middle", "Right" }              -- InputBoxVisualTemplate and ContainerFrameCurrencyBorderTemplate

local state = {
    hooked = setmetatable({}, { __mode = "k" }),
    frames = setmetatable({}, { __mode = "k" }),   -- window -> { host }
    buttons = setmetatable({}, { __mode = "k" }),  -- item button -> { host, cropped }
    fields = setmetatable({}, { __mode = "k" }),   -- search box and money frame -> { host, parts }
}

local apply

local function replaced()
    return ns.Modules.IsActive("bags")
end

local function defer()
    E.AfterCombat("zui_skins_bags", function()
        SK.Run(AREA, apply)
    end)
end

local function usable(frame)
    return type(frame) == "table" and type(frame.SetAlpha) == "function"
end

-- The combined backpack and every single bag window the client has made.
local function containers()
    local list, seen = {}, {}
    local function add(frame)
        if usable(frame) and not seen[frame] then
            seen[frame] = true
            list[#list + 1] = frame
        end
    end
    add(_G.ContainerFrameCombinedBags)
    local pool = type(_G.ContainerFrameContainer) == "table" and _G.ContainerFrameContainer.ContainerFrames or nil
    if type(pool) == "table" then
        for _, frame in ipairs(pool) do
            add(frame)
        end
    end
    for i = 1, MAX_FRAMES do
        add(_G["ContainerFrame" .. i])
    end
    return list
end

-- Item slots ------------------------------------------------------------------------------------------------------------

local function isTexture(region)
    return type(region) == "table" and type(region.GetObjectType) == "function" and region:GetObjectType() == "Texture"
end

local function hasItem(button)
    return type(button.HasItem) == "function" and button:HasItem() ~= nil
end

local function styleButton(button)
    if type(button) ~= "table" then
        return
    end
    local rec = state.buttons[button]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        rec.host = Kit.Host(button, { surface = "bg", pad = Kit.Px(button, 1) })
        state.buttons[button] = rec
    end
    rec.host:Show()
    local icon = button.icon or button.Icon
    if usable(icon) then
        if hasItem(button) then
            Kit.RestoreArt(icon)
            icon:SetTexCoord(CROP[1], CROP[2], CROP[3], CROP[4])
            rec.cropped = true
        else
            -- an empty slot shows the client's slot art as its icon: the flat field takes its place
            Kit.HideArt(icon)
        end
    end
    if type(button.Count) == "table" then
        Kit.SetFont(button.Count, "number")
    end
    if isTexture(button.NormalTexture) then
        Kit.HideArt(button.NormalTexture)
    end
end

local function styleItems(frame)
    local items = frame.Items
    if type(items) ~= "table" then
        return
    end
    for _, button in ipairs(items) do
        styleButton(button)
    end
end

local function restoreButton(button, rec)
    rec.host:Hide()
    local icon = button.icon or button.Icon
    if usable(icon) then
        Kit.RestoreArt(icon)
        if rec.cropped then
            icon:SetTexCoord(0, 1, 0, 1)
            rec.cropped = nil
        end
    end
    Kit.RestoreFont(button.Count)
    Kit.RestoreArt(button.NormalTexture)
end

-- Fields (search box, money row) ---------------------------------------------------------------------------------------------

-- A flat field behind `owner`: the client's three-part art of `art` (a table with Left, Middle, Right) is transparent.
local function styleField(owner, art, relative)
    if not usable(owner) or type(art) ~= "table" then
        return
    end
    local rec = state.fields[owner]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = { art = art }
        rec.host = Kit.Host(owner, { relative = relative or owner, surface = "bg" })
        state.fields[owner] = rec
    end
    rec.art = art
    rec.host:Show()
    for _, key in ipairs(FIELD_ART) do
        Kit.HideArt(art[key])
    end
end

local function restoreField(rec)
    rec.host:Hide()
    for _, key in ipairs(FIELD_ART) do
        Kit.RestoreArt(rec.art[key])
    end
end

local function styleSearch()
    local box = _G.BagItemSearchBox
    if type(box) == "table" then
        styleField(box, box)
    end
end

-- Windows ---------------------------------------------------------------------------------------------------------------

local function title(frame)
    local container = frame.TitleContainer
    return type(container) == "table" and container.TitleText or nil
end

local function styleFrame(frame)
    local rec = state.frames[frame]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        rec.host = Kit.Host(frame, { surface = "panel", family = true })
        state.frames[frame] = rec
    end
    rec.host:Show()
    for _, key in ipairs(FRAME_ART) do
        Kit.HideArt(frame[key])
    end
    if type(title(frame)) == "table" then
        Kit.SetFont(title(frame), "strong")
    end
    local money = frame.MoneyFrame
    if type(money) == "table" then
        styleField(money, money.Border, money.Border)
    end
    styleSearch()
end

local function onShow(frame)
    if replaced() then
        return
    end
    styleFrame(frame)
    styleItems(frame)
end

local function onItems(frame)
    if replaced() then
        return
    end
    styleItems(frame)
end

local function hookFrame(frame)
    if not SK.Once(state.hooked, frame) then
        return
    end
    if type(frame.UpdateItems) == "function" then
        SK.Hook(AREA, frame, "UpdateItems", onItems)
    end
    if type(frame.HookScript) == "function" then
        C.guard(SK.Key(AREA) .. ".hook.OnShow", function()
            frame:HookScript("OnShow", function(self)
                if SK.Active(AREA) then
                    SK.Run(AREA, onShow, self)
                end
            end)
            return true
        end)
    end
end

-- Area ------------------------------------------------------------------------------------------------------------------

local function onAddonLoaded(_, name)
    if name == "Blizzard_UIPanels_Game" and SK.Active(AREA) then
        SK.Refresh(AREA)
    end
end

local function install()
    local list = containers()
    if #list == 0 then
        -- the bag windows are not made yet: start when the client has loaded them
        E.On("ADDON_LOADED", onAddonLoaded, "skins")
        return
    end
    for _, frame in ipairs(list) do
        hookFrame(frame)
    end
end

function apply()
    if replaced() then
        return
    end
    for _, frame in ipairs(containers()) do
        hookFrame(frame)
        if type(frame.IsShown) == "function" and frame:IsShown() then
            styleFrame(frame)
            styleItems(frame)
        end
    end
end

local function restore()
    for frame, rec in pairs(state.frames) do
        rec.host:Hide()
        for _, key in ipairs(FRAME_ART) do
            Kit.RestoreArt(frame[key])
        end
        Kit.RestoreFont(title(frame))
    end
    for _, rec in pairs(state.fields) do
        restoreField(rec)
    end
    for button, rec in pairs(state.buttons) do
        restoreButton(button, rec)
    end
end

SK.Register(AREA, {
    Install = install,
    Apply = defer,
    Restore = restore,
})
