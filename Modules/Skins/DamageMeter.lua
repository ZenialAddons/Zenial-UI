local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs, tostring = type, pairs, ipairs, tostring

-- Area "damagemeter": Blizzard's damage meter (Blizzard_DamageMeter, DamageMeter*.lua and .xml). DamageMeter is an Edit
-- Mode system with up to three session windows (DamageMeterSessionWindow1..3, created on demand by
-- DamageMeterMixin:SetupSessionWindow) and, inside every window, a source window with the spell entries. The meter is
-- restyled where it is: the bars get the bar texture of the theme (Blizzard keeps the bar colour, the area never sets one),
-- the entry texts the design font, the window a ZenialUI panel behind it with the client's art transparent and a hairline
-- under the header. The values of the entries are secret in combat: the area never reads, compares or formats them, it only
-- changes how the regions look after the client has filled them. Size, visibility and the number format stay the
-- client's (Edit Mode). The position and the scale of the meter (window 1 fills it) are a layout item of their own
-- ("damagemeter"), independent of the skin (see the end of this file); the windows 2 and 3 float free and stay Blizzard's.
--
-- Hook points: the window resolves self:InitEntry at call time for every entry it fills (also its LocalPlayerEntry), so a
-- post-hook on the window sees every entry after Blizzard filled it; the entries of the source window are filled by an
-- initializer that never goes through the window, so the ScrollBox event OnInitializedFrame covers them. New windows
-- come through a post-hook of DamageMeterMixin:SetupSessionWindow.
local AREA = "damagemeter"
local ADDON_NAME = "Blizzard_DamageMeter"
local WINDOWS = 3                                -- MAX_DAMAGE_METER_SESSION_WINDOWS
local BAR_ATLAS = "UI-HUD-CoolDownManager-Bar"   -- DamageMeterEntry.xml: the bar texture the client gives every entry
local ENTRY_FLAGS = "OUTLINE"                    -- the text sits on a coloured bar

local state = {
    hooked = setmetatable({}, { __mode = "k" }),
    entries = setmetatable({}, { __mode = "k" }),  -- entry -> { asset = what was set on its bar }
    windows = setmetatable({}, { __mode = "k" }),  -- session window -> own record
    owner = {},
}

local apply

-- Own frames are made out of combat; what is missing in combat is made after it.
local function defer()
    E.AfterCombat("zui_skins_damagemeter", function()
        SK.Run(AREA, apply)
    end)
end

local function option(key)
    local cfg = SK.Cfg()
    return cfg ~= nil and cfg[key] == true
end

-- Entries ---------------------------------------------------------------------------------------------------------------

local function barAsset()
    return D.tex[ns.Theme.barTexture] or D.tex.BarSoft
end

-- Gives the bar another texture and keeps the colour the client set: the colour lives on the fill texture and the client
-- only sets it again when it changes, so it must survive the swap whatever the client does with it.
local function setBarTexture(bar, asset)
    local fill = type(bar.GetStatusBarTexture) == "function" and bar:GetStatusBarTexture() or nil
    local r, g, b, a
    if type(fill) == "table" and type(fill.GetVertexColor) == "function" then
        r, g, b, a = fill:GetVertexColor()
    end
    bar:SetStatusBarTexture(asset)
    if type(r) == "number" and type(g) == "number" and type(b) == "number" and not C.secret(r) then
        local after = bar:GetStatusBarTexture()
        if type(after) == "table" then
            local r2, g2, b2 = after:GetVertexColor()
            if r2 ~= r or g2 ~= g or b2 ~= b then
                after:SetVertexColor(r, g, b, a or 1)
            end
        end
    end
end

local function readableSize(text)
    local _, size = text:GetFont()
    if type(size) == "number" and size >= D.type.body then
        return size
    end
    return D.type.body
end

local function entryFonts(bar)
    if type(bar.Name) == "table" then
        Kit.SetFont(bar.Name, "body", readableSize(bar.Name), ENTRY_FLAGS)
    end
    if type(bar.Value) == "table" then
        Kit.SetFont(bar.Value, "number", readableSize(bar.Value), ENTRY_FLAGS)
    end
end

local function styleEntry(entry)
    if type(entry) ~= "table" or type(entry.StatusBar) ~= "table" then
        return
    end
    local bar = entry.StatusBar
    local rec = state.entries[entry]
    if not rec then
        rec = {}
        state.entries[entry] = rec
    end
    if option("damagemeterBars") then
        local asset = barAsset()
        if rec.asset ~= asset then
            setBarTexture(bar, asset)
            rec.asset = asset
        end
    elseif rec.asset then
        setBarTexture(bar, BAR_ATLAS)
        rec.asset = nil
    end
    entryFonts(bar)
end

local function restoreEntry(entry, rec)
    local bar = entry.StatusBar
    if type(bar) ~= "table" then
        return
    end
    if rec.asset then
        setBarTexture(bar, BAR_ATLAS)
        rec.asset = nil
    end
    Kit.RestoreFont(bar.Name)
    Kit.RestoreFont(bar.Value)
end

-- Windows ---------------------------------------------------------------------------------------------------------------

local function container(window)
    return type(window.MinimizeContainer) == "table" and window.MinimizeContainer or nil
end

local function eachEntry(window, fn)
    local box = container(window)
    if not box then
        return
    end
    local function each(frame)
        fn(frame)
    end
    if type(box.ScrollBox) == "table" and type(box.ScrollBox.ForEachFrame) == "function" then
        box.ScrollBox:ForEachFrame(each)
    end
    if type(box.LocalPlayerEntry) == "table" then
        fn(box.LocalPlayerEntry)
    end
    local source = box.SourceWindow
    if type(source) == "table" and type(source.ScrollBox) == "table" and type(source.ScrollBox.ForEachFrame) == "function" then
        source.ScrollBox:ForEachFrame(each)
    end
end

-- The window's own background opacity (an Edit Mode setting) is the panel's.
local function syncAlpha(window, rec)
    if rec.host and type(window.GetBackgroundAlpha) == "function" then
        local alpha = window:GetBackgroundAlpha()
        if type(alpha) == "number" then
            rec.host:SetAlpha(alpha)
        end
    end
end

local function headerTexts(window, restore)
    local texts = { { window.SessionTimer, "strong" } }
    if type(window.SessionDropdown) == "table" then
        texts[#texts + 1] = { window.SessionDropdown.SessionName, "strong" }
    end
    if type(window.DamageMeterTypeDropdown) == "table" then
        texts[#texts + 1] = { window.DamageMeterTypeDropdown.TypeName, "strong" }
    end
    local box = container(window)
    if box then
        texts[#texts + 1] = { box.NotActive, "body" }
    end
    for _, item in ipairs(texts) do
        if type(item[1]) == "table" then
            if restore then
                Kit.RestoreFont(item[1])
            else
                Kit.SetFont(item[1], item[2])
            end
        end
    end
end

local function unpanel(window, rec)
    if rec.host then
        rec.host:Hide()
    end
    if rec.sourceHost then
        rec.sourceHost:Hide()
    end
    if rec.line then
        rec.line:Hide()
    end
    local box = container(window)
    Kit.RestoreArt(window.Header)
    if box then
        if Kit.RestoreArt(box.Background) and type(window.GetBackgroundAlpha) == "function" then
            local alpha = window:GetBackgroundAlpha()
            if type(alpha) == "number" then
                box.Background:SetAlpha(alpha)
            end
        end
        if type(box.SourceWindow) == "table" then
            Kit.RestoreArt(box.SourceWindow.Background)
        end
    end
end

local function onInitEntry(_, frame)
    styleEntry(frame)
end

local function onSourceEntry(_, frame)
    if SK.Active(AREA) then
        SK.Run(AREA, styleEntry, frame)
    end
end

-- After the client set the background opacity it fades the art by alpha again: the client's art stays transparent while
-- the panel is on, and the panel follows the opacity.
local function onBackground(window)
    local rec = state.windows[window]
    if rec and option("damagemeterPanel") then
        local box = container(window)
        if box then
            Kit.HideArt(box.Background)
        end
        syncAlpha(window, rec)
    end
end

local function hookWindow(window)
    if type(window) ~= "table" or not SK.Once(state.hooked, window) then
        return
    end
    if type(window.InitEntry) == "function" then
        SK.Hook(AREA, window, "InitEntry", onInitEntry)
    end
    if type(window.UpdateBackground) == "function" then
        SK.Hook(AREA, window, "UpdateBackground", onBackground)
    end
    local box = container(window)
    local source = box and box.SourceWindow
    local scrollBox = type(source) == "table" and source.ScrollBox or nil
    if type(scrollBox) == "table" and type(scrollBox.RegisterCallback) == "function" and SK.Once(state.hooked, scrollBox) then
        C.guard(SK.Key(AREA) .. ".hook.OnInitializedFrame", function()
            local events = _G.ScrollBoxListMixin and _G.ScrollBoxListMixin.Event
            scrollBox:RegisterCallback(events and events.OnInitializedFrame or "OnInitializedFrame", onSourceEntry, state.owner)
            return true
        end)
    end
end

local function styleWindow(window)
    hookWindow(window)
    local rec = state.windows[window]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        state.windows[window] = rec
    end
    local box = container(window)
    if option("damagemeterPanel") and window.Header ~= nil then
        if not rec.host then
            rec.host = Kit.Host(window, { surface = "panel" })
        end
        rec.host:Show()
        if not rec.line then
            local header = window.Header
            rec.line = Kit.Line(window, "ARTWORK", 1, function(texture, px)
                texture:ClearAllPoints()
                texture:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
                texture:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, 0)
                texture:SetHeight(px)
            end, "line")
        end
        rec.line:Show()
        Kit.HideArt(window.Header)
        if box then
            Kit.HideArt(box.Background)
            local source = box.SourceWindow
            if type(source) == "table" then
                if not rec.sourceHost then
                    rec.sourceHost = Kit.Host(source, { surface = "panel" })
                end
                rec.sourceHost:Show()
                Kit.HideArt(source.Background)
            end
        end
        syncAlpha(window, rec)
    else
        unpanel(window, rec)
    end
    headerTexts(window, false)
    eachEntry(window, styleEntry)
end

local function windows()
    local list = {}
    for i = 1, WINDOWS do
        local window = _G["DamageMeterSessionWindow" .. i]
        if type(window) == "table" then
            list[#list + 1] = window
        end
    end
    return list
end

-- Post-hook of DamageMeterMixin:SetupSessionWindow(windowDataIndex, windowData): the window exists and is set up.
local function onSetup(_, index)
    local window = _G["DamageMeterSessionWindow" .. tostring(index)]
    if type(window) == "table" then
        styleWindow(window)
    end
end

-- Area ------------------------------------------------------------------------------------------------------------------

local function onAddonLoaded(_, name)
    if name == ADDON_NAME and SK.Active(AREA) then
        SK.Refresh(AREA)
    end
end

local function install()
    local meter = _G.DamageMeter
    if type(meter) ~= "table" then
        -- the damage meter is not loaded (it is switched off or loads on demand): start when it appears
        E.On("ADDON_LOADED", onAddonLoaded, "skins")
        return
    end
    if type(meter.SetupSessionWindow) == "function" and SK.Once(state.hooked, meter) then
        SK.Hook(AREA, meter, "SetupSessionWindow", onSetup)
    end
    for _, window in ipairs(windows()) do
        hookWindow(window)
    end
end

function apply()
    if type(_G.DamageMeter) ~= "table" then
        return
    end
    for _, window in ipairs(windows()) do
        styleWindow(window)
    end
    for entry in pairs(state.entries) do
        styleEntry(entry)
    end
end

local function restore()
    for window, rec in pairs(state.windows) do
        unpanel(window, rec)
        headerTexts(window, true)
    end
    for entry, rec in pairs(state.entries) do
        restoreEntry(entry, rec)
    end
end

SK.Register(AREA, {
    Install = install,
    Apply = defer,
    Restore = restore,
})

-- Position -----------------------------------------------------------------------------------------------------------------

-- DamageMeter (the Edit Mode system, window 1 fills it: DamageMeterMixin:SetupSessionWindow anchors it to the meter) is a
-- layout item of its own: position and scale only. Edit Mode anchors the meter in ApplySystemAnchor only; a post-hook of
-- it puts the own anchor back (Layout/Systems.lua). Width, height and the other options stay in Edit Mode's settings; the
-- windows 2 and 3 are free-floating windows of Blizzard. The meter's addon loads on demand: the system tries again then.
SK.meterSystem = ns.Systems.New({
    id = "damagemeter", title = SK.TITLES.damagemeter, group = "interface",
    place = { point = "BOTTOMRIGHT", anchor = "screen", x = -264, y = 125 }, -- above the bag bar, left of the tooltip
    size = { 400, 200 }, measure = { w = true, h = true }, scalable = true, corner = "TOPLEFT",
    path = "modules.skins.damagemeterLayout",
    find = function() return _G.DamageMeter end,
    hooks = { { target = function() return _G.DamageMeter end, name = "ApplySystemAnchor" } },
})
