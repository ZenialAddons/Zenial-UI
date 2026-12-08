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
-- ("damagemeter"), independent of the skin (see the end of this file); the windows 2 and 3 float free and stay Blizzard's. While the meter
-- is in the smart column, window 1 shows the column's panel and opacity instead of the option and the window's own opacity.
--
-- Hook points: the window resolves self:InitEntry at call time for every entry it fills (also its LocalPlayerEntry), so a
-- post-hook on the window sees every entry after Blizzard filled it; the entries of the source window are filled by an
-- initializer that never goes through the window, so the ScrollBox event OnInitializedFrame covers them. New windows
-- come through a post-hook of DamageMeterMixin:SetupSessionWindow.
--
-- Compact rows: while window 1 is in the smart column and at most COMPACT_WIDTH root units wide, its main list (with the
-- LocalPlayerEntry) takes smaller fonts and the gap between name and value shrinks from Blizzard's -25 to -4 (only the
-- RIGHT point of the name, the native point is kept to put back). A post-hook of the entry's UpdateStyle covers the style
-- changes and recycled entries. The source window and the windows 2 and 3 keep the normal look. Texts and values are never
-- read: only the width of the window and the anchor points.
local AREA = "damagemeter"
local ADDON_NAME = "Blizzard_DamageMeter"
local WINDOWS = 3                                -- MAX_DAMAGE_METER_SESSION_WINDOWS
local BAR_ATLAS = "UI-HUD-CoolDownManager-Bar"   -- DamageMeterEntry.xml: the bar texture the client gives every entry
local ENTRY_FLAGS = "OUTLINE"                    -- the text sits on a coloured bar
local COMPACT_WIDTH = 260                        -- root units: up to this width window 1 in the column gets compact rows
local COMPACT_GAP = -4                           -- between name and value in compact rows (Blizzard: -25)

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
        if SK.Switch(AREA) then -- the area may have been switched off while the window waited
            SK.Run(AREA, apply)
        end
    end)
end

local function option(key)
    local cfg = SK.Cfg()
    return cfg ~= nil and cfg[key] == true
end

-- Entries ---------------------------------------------------------------------------------------------------------------

local function plainNumber(v)
    return type(v) == "number" and not C.secret(v)
end

-- The width of window 1 in root units: the column's width while the column sets it, else the window's own width with
-- its effective scale. nil while it cannot be told.
local function rootWidth(window)
    local Stack = ns.Stack
    local column = Stack and Stack.WidthOf("damagemeter")
    if plainNumber(column) then
        return column
    end
    local root = ns.Root
    if type(window.GetWidth) ~= "function" or type(window.GetEffectiveScale) ~= "function" or type(root) ~= "table" then
        return nil
    end
    local width, own, base = window:GetWidth(), window:GetEffectiveScale(), root:GetEffectiveScale()
    if not (plainNumber(width) and plainNumber(own) and plainNumber(base)) or width <= 0 or own <= 0 or base <= 0 then
        return nil
    end
    return width * own / base
end

-- True while window 1 shows compact rows.
local function compactWindow(window)
    if window == nil or window ~= _G.DamageMeterSessionWindow1 or not SK.MeterInColumn() then
        return false
    end
    local width = rootWidth(window)
    return width ~= nil and width <= COMPACT_WIDTH + 0.5
end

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
    if plainNumber(size) and size >= D.type.body then
        return size
    end
    return D.type.body
end

local function entryFonts(bar, compact)
    if type(bar.Name) == "table" then
        Kit.SetFont(bar.Name, "body", compact and D.type.small or readableSize(bar.Name), ENTRY_FLAGS)
    end
    if type(bar.Value) == "table" then
        Kit.SetFont(bar.Value, "number", compact and D.type.tiny or readableSize(bar.Value), ENTRY_FLAGS)
    end
end

-- The RIGHT point of the name as Blizzard set it (SetupDefaultStyle / SetupThinStyle: RIGHT to Value LEFT).
local function nativeRight(name)
    if type(name.GetNumPoints) ~= "function" or type(name.GetPoint) ~= "function" then
        return nil
    end
    for i = 1, name:GetNumPoints() do
        local point, relativeTo, relativePoint, x, y = name:GetPoint(i)
        -- in combat Blizzard's points can be secret: such a point is skipped, never compared or stored
        if not C.secret(point) and point == "RIGHT" and not C.secret(relativeTo) and not C.secret(relativePoint)
            and plainNumber(x) and plainNumber(y) then
            return { relativeTo = relativeTo, relativePoint = relativePoint, x = x, y = y }
        end
    end
    return nil
end

-- The gap between name and value: shrunk in compact rows, Blizzard's point back otherwise.
local function entryGap(bar, rec, compact)
    local name = bar.Name
    if type(name) ~= "table" or type(name.SetPoint) ~= "function" then
        return
    end
    if compact then
        if not rec.shifted then
            rec.native = nativeRight(name)
        end
        local native = rec.native
        if native and native.relativeTo == bar.Value and plainNumber(native.y) and plainNumber(native.x) then
            name:SetPoint("RIGHT", native.relativeTo, native.relativePoint, COMPACT_GAP, native.y)
            rec.shifted = true
        end
    elseif rec.shifted then
        local native = rec.native
        if native then
            name:SetPoint("RIGHT", native.relativeTo, native.relativePoint, native.x, native.y)
        end
        rec.shifted = false
    end
end

local styleEntry

-- Post-hook of the entry's UpdateStyle: Blizzard anchored the texts again, so its points are the native ones now.
local function onEntryStyle(entry)
    local rec = state.entries[entry]
    if rec then
        rec.shifted = false
        styleEntry(entry)
    end
end

-- window: the session window whose main list (or LocalPlayerEntry) holds the entry, false for a source window entry,
-- nil to keep what the entry was seen as before.
function styleEntry(entry, window)
    if type(entry) ~= "table" or type(entry.StatusBar) ~= "table" then
        return
    end
    local bar = entry.StatusBar
    local rec = state.entries[entry]
    if not rec then
        rec = {}
        state.entries[entry] = rec
        if type(entry.UpdateStyle) == "function" then
            SK.Hook(AREA, entry, "UpdateStyle", onEntryStyle)
        end
    end
    if window ~= nil then
        rec.window = window or nil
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
    local compact = compactWindow(rec.window)
    if rec.compact and not compact then
        -- the sizes before the compact rows, then the normal look
        Kit.RestoreFont(bar.Name)
        Kit.RestoreFont(bar.Value)
    end
    rec.compact = compact
    entryFonts(bar, compact)
    entryGap(bar, rec, compact)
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
    entryGap(bar, rec, false)
    rec.compact = nil
    Kit.RestoreFont(bar.Name)
    Kit.RestoreFont(bar.Value)
end

-- Windows ---------------------------------------------------------------------------------------------------------------

local function container(window)
    return type(window.MinimizeContainer) == "table" and window.MinimizeContainer or nil
end

-- fn(entry, window) for the main list and the LocalPlayerEntry, fn(entry, false) for the source window.
local function eachEntry(window, fn)
    local box = container(window)
    if not box then
        return
    end
    if type(box.ScrollBox) == "table" and type(box.ScrollBox.ForEachFrame) == "function" then
        box.ScrollBox:ForEachFrame(function(frame)
            fn(frame, window)
        end)
    end
    if type(box.LocalPlayerEntry) == "table" then
        fn(box.LocalPlayerEntry, window)
    end
    local source = box.SourceWindow
    if type(source) == "table" and type(source.ScrollBox) == "table" and type(source.ScrollBox.ForEachFrame) == "function" then
        source.ScrollBox:ForEachFrame(function(frame)
            fn(frame, false)
        end)
    end
end

-- Which panel a window shows: the client's art ("client"), an own panel ("own", with the opacity of the column for window 1
-- while the meter is in the smart column, else nil: the window's own background opacity, an Edit Mode setting) or none
-- ("none": the column's opacity is 0, the client's art stays away too; the source window of window 1 keeps an own panel then,
-- the spell list needs one). Windows 2 and 3 follow the option as ever.
local function panelPlan(window)
    if window == _G.DamageMeterSessionWindow1 and SK.MeterInColumn() then
        local smart = ns.Stack.Cfg()
        local opacity = smart and smart.opacity
        opacity = type(opacity) == "number" and not C.secret(opacity) and math.max(0, math.min(100, opacity)) or 100
        if opacity <= 0 then
            return "none"
        end
        return "own", opacity / 100
    end
    if option("damagemeterPanel") then
        return "own"
    end
    return "client"
end

-- The panel's opacity: the column's, else the window's own background opacity.
local function syncAlpha(window, rec, columnAlpha)
    if not rec.host then
        return
    end
    local alpha = columnAlpha
    if alpha == nil and type(window.GetBackgroundAlpha) == "function" then
        alpha = window:GetBackgroundAlpha()
    end
    if type(alpha) == "number" then
        rec.host:SetAlpha(alpha)
    end
end

-- compact: the smaller header of window 1 in compact rows (room for the three controls of the header).
local function headerTexts(window, restore, compact)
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
    local rec = state.windows[window]
    local wasCompact = rec and rec.compactHeader
    for _, item in ipairs(texts) do
        if type(item[1]) == "table" then
            if restore or (wasCompact and not compact) then
                Kit.RestoreFont(item[1])
            end
            if not restore then
                Kit.SetFont(item[1], item[2], compact and D.type.small or nil)
            end
        end
    end
    if rec then
        rec.compactHeader = not restore and compact or nil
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

local function onInitEntry(window, frame)
    styleEntry(frame, window)
end

local function onSourceEntry(_, frame)
    if SK.Active(AREA) then
        SK.Run(AREA, styleEntry, frame, false)
    end
end

-- After the client set the background opacity it fades the art by alpha again: the client's art stays transparent while
-- the panel is on, and the panel follows the opacity (the column's for window 1 in the smart column).
local function onBackground(window)
    local rec = state.windows[window]
    if not rec then
        return
    end
    local plan, alpha = panelPlan(window)
    if plan ~= "client" then
        local box = container(window)
        if box then
            Kit.HideArt(box.Background)
        end
        if plan == "own" then
            syncAlpha(window, rec, alpha)
        end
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
    local plan, columnAlpha = panelPlan(window)
    if plan ~= "client" and window.Header ~= nil then
        if plan == "own" then
            if not rec.host then
                rec.host = Kit.Host(window, { surface = "panel", family = true })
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
        else
            -- the column's opacity is 0: no panel behind the window; the spell list below keeps its own to stay readable
            if rec.host then
                rec.host:Hide()
            end
            if rec.line then
                rec.line:Hide()
            end
        end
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
        if plan == "own" then
            syncAlpha(window, rec, columnAlpha)
        end
    else
        unpanel(window, rec)
    end
    headerTexts(window, false, compactWindow(window))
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
-- layout item of its own: position and scale, and the width while it is in the smart column. Edit Mode anchors the meter in
-- ApplySystemAnchor only; a post-hook of it puts the own anchor back (Layout/Systems.lua). Height and the other options stay
-- in Edit Mode's settings; the windows 2 and 3 are free-floating windows of Blizzard. The meter's addon loads on demand: the
-- system tries again then.
-- Width: while the meter is chosen for the column (Stack.WidthOf) it gets the column's width, the only thing written on the
-- frame (SetWidth, never a function of Blizzard that changes state). EditModeDamageMeterSystemMixin:UpdateSystemSettingFrame-
-- Width and ...Height set the size again, so their post-hooks run fit (resize = true), which puts the column's width back and
-- remembers the width Edit Mode gave, to give it back when the meter leaves the column. The holder follows the frame (Systems).
-- Presence (spec.extent): the meter counts for the column unless it cannot appear at all: the CVar damageMeterEnabled is off, the
-- game says it is unavailable (C_DamageMeter), or the visibility setting is "hidden". DamageMeterMixin:UpdateShownState (CVar,
-- visibility setting, combat, level, group) is hooked to report it. Whether the frame is shown does NOT count: with the
-- visibility "in combat" the place stays reserved, because the holder may only move out of combat.
local applied      -- the width fit gave the frame last (nil while the frame has the width of Edit Mode)
local clientWidth  -- the width Edit Mode gave the frame

local function plain(v)
    return type(v) == "number" and not C.secret(v)
end

-- The column does not set the width (any more): gives Edit Mode's width back while the frame still has the column's.
local function giveWidthBack(frame)
    if applied == nil then
        return
    end
    local now = frame:GetWidth()
    if clientWidth ~= nil and plain(now) and math.abs(now - applied) <= 0.01 then
        frame:SetWidth(clientWidth)
    end
    applied, clientWidth = nil, nil
end

local function fitWidth(frame, holder)
    local Stack = ns.Stack
    local column = Stack and Stack.WidthOf("damagemeter")
    if column == nil then
        return giveWidthBack(frame)
    end
    local scale, own, base, now = holder:GetScale(), holder:GetEffectiveScale(), frame:GetEffectiveScale(), frame:GetWidth()
    if not (plain(column) and plain(scale) and plain(own) and plain(base) and plain(now) and scale > 0 and own > 0 and base > 0) then
        return
    end
    -- the column's width is in units of the screen: over the scale of the holder, then in units of the frame
    local wanted = column / scale * own / base
    if applied == nil or math.abs(now - applied) > 0.01 then
        clientWidth = now -- Blizzard set a width since: that is the one to give back
    end
    if math.abs(now - wanted) > 0.01 then
        frame:SetWidth(wanted)
    end
    applied = wanted
end

local function cvarOn()
    local cvar = type(_G.C_CVar) == "table" and _G.C_CVar.GetCVarBool or _G.GetCVarBool
    if type(cvar) ~= "function" then
        return true
    end
    return C.guard("skins.damagemeter.cvar", cvar, "damageMeterEnabled") ~= false -- unreadable counts as on
end

local function available()
    local api = _G.C_DamageMeter
    if type(api) ~= "table" or type(api.IsDamageMeterAvailable) ~= "function" then
        return true
    end
    return C.guard("skins.damagemeter.available", api.IsDamageMeterAvailable) ~= false
end

local function hiddenBySetting(frame)
    local enum = type(_G.Enum) == "table" and _G.Enum.DamageMeterVisibility
    return type(enum) == "table" and enum.Hidden ~= nil and frame.visibility == enum.Hidden
end

local function present(frame)
    return cvarOn() and available() and not hiddenBySetting(frame)
end

SK.meterSystem = ns.Systems.New({
    id = "damagemeter", title = SK.TITLES.damagemeter, group = "interface",
    place = { point = "BOTTOMRIGHT", anchor = "screen", x = -264, y = 125 }, -- above the bag bar, left of the tooltip
    size = { 400, 200 }, measure = { w = true, h = true }, scalable = true, corner = "TOPLEFT",
    path = "modules.skins.damagemeterLayout",
    blocked = function() return ns.DM ~= nil and ns.DM.holding == true end, -- the own damage meter holds the layout id
    find = function() return _G.DamageMeter end,
    fit = fitWidth,
    after = function(frame, owned)
        if not owned then
            giveWidthBack(frame)
        end
        -- the width may have changed (Edit Mode, the column): the compact rows follow in the bundled pass
        SK.MeterPanel()
    end,
    extent = function(frame)
        return nil, nil, present(frame)
    end,
    hooks = {
        { target = function() return _G.DamageMeter end, name = "ApplySystemAnchor" },
        { target = function() return _G.DamageMeter end, name = "UpdateSystemSettingFrameWidth", resize = true },
        { target = function() return _G.DamageMeter end, name = "UpdateSystemSettingFrameHeight", resize = true },
        { target = function() return _G.DamageMeter end, name = "UpdateShownState", resize = true },
    },
})

-- True while window 1 shows the column's panel: the system owns the meter and it is chosen for the smart column.
function SK.MeterInColumn()
    local Stack = ns.Stack
    return Stack ~= nil and SK.meterSystem.active == true and Stack.Chosen("damagemeter")
end

-- Whether the meter belongs to the column changed (the layout, Smart Layout, the setting of the layout item): one pass in the
-- next frame, after the layout item has reported what the meter occupies.
function SK.MeterPanel()
    E.NextFrame("zui_skins_damagemeter_panel", function()
        if SK.Active(AREA) then
            defer()
        end
    end)
end
