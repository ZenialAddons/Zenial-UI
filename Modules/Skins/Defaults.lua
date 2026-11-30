local ADDON, ns = ...

local C, DB, L = ns.C, ns.DB, ns.L

local ipairs = ipairs

-- Shared base of the skins module (modules.skins): defaults, the registry of its areas and the helpers every area
-- uses. The module restyles Blizzard's quest tracker, micro menu, loot window, alerts, mirror timers, damage meter and
-- bag window. Rules for all
-- of them: restyle, never rebuild or move; post-hooks only (the one exception is the position of the quest tracker and
-- the damage meter: two layout items of Layout/Systems.lua, switched by trackerLayout and damagemeterLayout, independent
-- of the switches of the areas); no Blizzard function is called to change state; every
-- step is guarded. Each area has its own switch and its own circuit breaker (the guard key "skins.<area>"): when it
-- trips, only that area stops, and the failure log of the diagnostics page names it.
local SK = {
    AREAS = { "tracker", "micromenu", "loot", "alerts", "mirror", "damagemeter", "bags", "character", "spells", "professions",
        "trade", "social", "misc" },
    areas = {},
}
ns.Skins = SK

SK.defaults = {
    tracker = true,
    trackerBackground = false,
    trackerHeader = true,
    trackerLayout = true,
    trackerZoneFirst = true,
    trackerColors = false,
    trackerSoundObjective = false,
    trackerSoundObjectiveKey = "chime",
    trackerSoundQuest = false,
    trackerSoundQuestKey = "bell",
    trackerAuto = false,
    trackerAutoSkipDone = false,
    trackerAutoSkipLow = false,
    trackerAutoSkipRepeat = false,
    damagemeterLayout = true,
    micromenu = true,
    micromenuPanel = true,
    micromenuButtons = false,
    loot = true,
    alerts = true,
    mirror = true,
    damagemeter = true,
    damagemeterBars = true,
    damagemeterPanel = true,
    bags = true,
    bagbarButtons = false,
    character = false,
    spells = false,
    professions = false,
    trade = false,
    social = false,
    misc = false,
}

DB.RegisterDefaults("modules.skins", SK.defaults)

-- Which area a setting below modules.skins belongs to.
SK.SETTING_AREA = {
    tracker = "tracker", trackerBackground = "tracker", trackerHeader = "tracker",
    trackerZoneFirst = "tracker", trackerColors = "tracker", trackerSoundObjective = "tracker",
    trackerSoundObjectiveKey = "tracker", trackerSoundQuest = "tracker", trackerSoundQuestKey = "tracker",
    trackerAuto = "tracker", trackerAutoSkipDone = "tracker", trackerAutoSkipLow = "tracker",
    trackerAutoSkipRepeat = "tracker", micromenu = "micromenu", micromenuPanel = "micromenu",
    micromenuButtons = "micromenu", loot = "loot", alerts = "alerts", mirror = "mirror", damagemeter = "damagemeter", damagemeterBars = "damagemeter",
    damagemeterPanel = "damagemeter", bags = "bags", bagbarButtons = "bags",
    character = "character", spells = "spells", professions = "professions",
    trade = "trade", social = "social", misc = "misc",
}

SK.TITLES = {
    tracker = L("Questtracker", "Quest tracker"),
    micromenu = L("Mikromenü", "Micro menu"),
    loot = L("Beutefenster", "Loot window"),
    alerts = L("Meldungen", "Alerts"),
    mirror = L("Spiegel-Timer", "Mirror timers"),
    damagemeter = L("Schadensmesser", "Damage meter"),
    bags = L("Taschen", "Bags"),
    character = L("Charakterfenster", "Character window"),
    spells = L("Zauberbuch und Talente", "Spellbook and talents"),
    professions = L("Berufe und Lehrer", "Professions and trainers"),
    trade = L("Händler, Post und Handel", "Merchant, mail and trade"),
    social = L("Freunde, NPC-Dialoge und Quests", "Friends, NPC dialogs and quests"),
    misc = L("Weltkarte, Inspektion, Auktionshaus und Spielmenü", "World map, inspection, auction house and game menu"),
}

-- The settings of the module (nil while the profile is not loaded).
function SK.Cfg()
    local profile = DB.profile
    local modules = profile and profile.modules
    return modules and modules.skins
end

function SK.Key(area)
    return "skins." .. area
end

-- The settings while the area is switched on and its breaker is closed, nil otherwise.
function SK.Switch(area)
    if C.broken[SK.Key(area)] then
        return nil
    end
    local cfg = SK.Cfg()
    if cfg and cfg[area] == true then
        return cfg
    end
end

-- The same while the module runs (the registry sets that only after OnEnable returned): every hook of every area
-- starts with this.
function SK.Active(area)
    local M = ns.SkinsMod
    if M and M.active == true then
        return SK.Switch(area)
    end
end

-- The area's own breaker. When this very call opens it, what the area did so far is given back (SK.Restore, below), so a
-- broken area leaves no half-styled windows behind.
local function guard(area, fn, ...)
    local key = SK.Key(area)
    local was = C.broken[key]
    local a, b, c, d, e, f = C.guard(key, fn, ...)
    if not was and C.broken[key] then
        SK.Restore(area)
    end
    return a, b, c, d, e, f
end

-- Runs fn under the area's own breaker.
function SK.Run(area, fn, ...)
    return guard(area, fn, ...)
end

-- Installs one post-hook for an area: hooksecurefunc(target, name, fn) or, without a target, of the global function.
-- The hook does nothing while the area is off or broken, and its errors stay inside the area's breaker.
function SK.Hook(area, target, name, fn)
    C.guard(SK.Key(area) .. ".hook." .. name, function()
        local function hook(...)
            if SK.Active(area) then
                guard(area, fn, ...)
            end
        end
        if target then
            _G.hooksecurefunc(target, name, hook)
        else
            _G.hooksecurefunc(name, hook)
        end
        return true
    end)
end

-- A hook that has to be set once per object: the set of what was done lives with the area.
function SK.Once(set, object)
    if set[object] then
        return false
    end
    set[object] = true
    return true
end

-- area definition: { Install = fn() (hooks, once), Apply = fn(cfg) (styles what exists), Restore = fn() (takes back what
-- can be taken back) }. Registered by the area files, run by the module.
function SK.Register(area, def)
    SK.areas[area] = def
end

-- Installs and applies one area; the client's frames it needs are looked up here, so a missing one is a failure of
-- this area alone.
function SK.Setup(area)
    local def = SK.areas[area]
    local cfg = SK.Switch(area)
    if not def or not cfg then
        return false
    end
    return SK.Run(area, function()
        def.Install()
        def.Apply(cfg)
        return true
    end) == true
end

function SK.Restore(area)
    local def = SK.areas[area]
    if def and def.Restore then
        C.guard(SK.Key(area) .. ".restore", def.Restore)
    end
end

-- The area follows its switch: on starts it, off takes back what can be taken back.
function SK.Refresh(area)
    if SK.Switch(area) then
        SK.Setup(area)
    else
        SK.Restore(area)
    end
end

function SK.SetupAll()
    for _, area in ipairs(SK.AREAS) do
        SK.Setup(area)
    end
end

-- Windows engine of the areas that restyle whole windows (trade, social, misc) -------------------------------------------------
-- SK.Windows(area, windows, opts) registers the area and returns S, the set of tools its window styles use. `windows` is a list
-- of { name = <global name of the window>, style = function(S, frame) }. The engine installs one OnShow post-hook per window, styles
-- a window of a load-on-demand addon when the client has loaded it, defers every step that needs a new frame to the end of combat
-- (only alpha, texture and font calls happen in combat), and remembers everything it changed, so that restore takes all of it back
-- (art, fonts, symbol crops, own frames). Blizzard's frames are never moved, resized, re-parented, shown or hidden.
-- opts.install(S) sets further hooks (once), opts.restore(S) takes back what the area made on its own.
local CROP = { 0.08, 0.92, 0.08, 0.92 }                  -- the crop of ZenialUI's action buttons
local TAB_ART = { "Left", "Middle", "Right", "LeftActive", "MiddleActive", "RightActive", "ActiveLeft", "ActiveMiddle",
    "ActiveRight", "LeftHighlight", "MiddleHighlight", "RightHighlight", "LeftDisabled", "MiddleDisabled", "RightDisabled" }
local BUTTON_ART = { "Left", "Middle", "Right" }
local FRAME_ART = { "NineSlice", "Bg" }

function SK.Windows(area, windows, opts)
    opts = opts or {}
    local Kit, D, E = ns.Kit, ns.D, ns.E
    local weak = { __mode = "k" }
    local S = { area = area, owner = {} }
    local frames = setmetatable({}, weak)        -- decorated frame -> { host, panel }
    local arts = setmetatable({}, weak)          -- region -> true
    local texts = setmetatable({}, weak)         -- font string or font object -> true
    local crops = setmetatable({}, weak)         -- symbol -> true
    local tabs = setmetatable({}, weak)          -- tab -> true
    local items = setmetatable({}, weak)         -- item button -> function(button) -> r, g, b or nil
    local lists = setmetatable({}, weak)         -- scroll box -> { registered, fn }
    local hooked = setmetatable({}, weak)        -- window / object -> { name = true } (hooks are set once)
    local globals = {}                           -- global function name -> true (hooked)
    local listening = false

    local function isFrame(object)
        return type(object) == "table" and type(object.SetAlpha) == "function"
    end

    function S.frame(name)
        local frame = _G[name]
        return isFrame(frame) and frame or nil
    end

    function S.defer()
        E.AfterCombat("zui_skins_" .. area, function()
            if SK.Switch(area) then -- switched off while it waited
                SK.Run(area, S.apply)
            end
        end)
    end

    -- Art -------------------------------------------------------------------------------------------------------------------

    function S.hide(region)
        if Kit.HideArt(region) then
            arts[region] = true
        end
    end

    function S.hideKeys(owner, keys)
        if type(owner) == "table" then
            for _, key in ipairs(keys) do
                S.hide(owner[key])
            end
        end
    end

    -- every texture region of a frame (parchment, name plates, slot art); frames inside it stay as they are
    function S.hideRegions(frame)
        if type(frame) ~= "table" or type(frame.GetRegions) ~= "function" then
            return
        end
        for _, region in ipairs({ frame:GetRegions() }) do
            if type(region) == "table" and type(region.GetObjectType) == "function" and region:GetObjectType() == "Texture" then
                S.hide(region)
            end
        end
    end

    -- the art of a frame that only carries art (a money well, an inset)
    function S.clear(frame)
        if isFrame(frame) then
            S.hideKeys(frame, FRAME_ART)
            S.hideRegions(frame)
        end
    end

    function S.font(object, role, size)
        if type(object) == "table" and Kit.SetFont(object, role, size) then
            texts[object] = true
        end
    end

    function S.crop(icon)
        if type(icon) == "table" and type(icon.SetTexCoord) == "function"
            and pcall(icon.SetTexCoord, icon, CROP[1], CROP[2], CROP[3], CROP[4]) then
            crops[icon] = true
        end
    end

    -- Own frames -------------------------------------------------------------------------------------------------------------

    -- The panel behind a frame: made once, out of combat (nil while it cannot be made: the area runs again after combat).
    function S.host(frame, hostOpts)
        local rec = frames[frame]
        if not rec then
            if C.inCombat() then
                S.defer()
                return nil
            end
            rec = {}
            rec.host, rec.panel = Kit.Host(frame, hostOpts)
            frames[frame] = rec
        end
        rec.host:Show()
        return rec
    end

    -- A window: a panel behind it instead of the frame art, the title in the design font. o.owner: the frame that holds the art
    -- (the panel stays on `frame`), o.art: more keys of the art owner, o.globals: art that is a global of its own, o.insets:
    -- globals of insets, o.title: globals of the title text.
    function S.window(frame, o)
        o = o or {}
        if not S.host(frame, { surface = "panel" }) then
            return false
        end
        local owner = o.owner or frame
        S.hideKeys(owner, FRAME_ART)
        S.hide(owner.PortraitContainer)
        S.hideKeys(owner, o.art or {})
        S.clear(owner.Inset)
        for _, name in ipairs(o.globals or {}) do
            S.hide(_G[name])
        end
        for _, name in ipairs(o.insets or {}) do
            S.clear(_G[name])
        end
        local title = type(owner.TitleContainer) == "table" and owner.TitleContainer.TitleText or nil
        for _, name in ipairs(o.title or {}) do
            title = title or _G[name]
        end
        S.font(title, "strong")
        return true
    end

    -- Tabs ---------------------------------------------------------------------------------------------------------------------

    local function tabText(tab)
        if type(tab.GetFontString) == "function" then
            return tab:GetFontString()
        end
        return tab.Text
    end

    -- The client disables the tab of the shown page (PanelTemplates_SelectTab) and the tab systems mark it (isSelected).
    local function paintTab(tab)
        local rec = frames[tab]
        if not rec or not tabs[tab] then
            return
        end
        S.font(tabText(tab), "strong")
        local selected = tab.isSelected == true or (type(tab.IsEnabled) == "function" and tab:IsEnabled() == false)
        if selected then
            local r, g, b = D.color("accent")
            rec.panel:SetBorderColor(r, g, b, 1)
        else
            rec.panel:SetBorderColor(nil)
        end
    end

    -- true the first time for this object and name
    function S.once(object, name)
        local set = hooked[object]
        if not set then
            set = {}
            hooked[object] = set
        end
        if set[name] then
            return false
        end
        set[name] = true
        return true
    end

    function S.tab(tab)
        if not isFrame(tab) then
            return
        end
        if not S.host(tab, { surface = "bg" }) then
            return
        end
        tabs[tab] = true
        S.hideKeys(tab, TAB_ART)
        if type(tab.SetTabSelected) == "function" and S.once(tab, "SetTabSelected") then
            SK.Hook(area, tab, "SetTabSelected", paintTab)
        end
        paintTab(tab)
    end

    -- the buttons of a tab system (TabSystem frame of the client)
    function S.tabSystem(system)
        if type(system) ~= "table" or type(system.GetChildren) ~= "function" then
            return
        end
        for _, child in ipairs({ system:GetChildren() }) do
            if type(child) == "table" and type(child.GetObjectType) == "function" and child:GetObjectType() == "Button" then
                S.tab(child)
            end
        end
        if S.once(system, "tabs") then
            for _, name in ipairs({ "SetTab", "AddTab" }) do
                if type(system[name]) == "function" then
                    SK.Hook(area, system, name, S.tabSystem)
                end
            end
        end
    end

    -- Item buttons, buttons, lists -------------------------------------------------------------------------------------------

    local function ringColor(button)
        local ring = button.IconBorder
        if type(ring) ~= "table" or type(ring.GetVertexColor) ~= "function" or ring:IsShown() ~= true then
            return nil
        end
        local r, g, b = ring:GetVertexColor()
        r, g, b = C.plain(r), C.plain(g), C.plain(b)
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then
            return r, g, b
        end
        return nil
    end

    local function paintItem(button)
        local rec = frames[button]
        local colorFn = items[button]
        if not rec or not colorFn then
            return
        end
        local r, g, b = colorFn(button)
        if r then
            rec.panel:SetBorderColor(r, g, b, 1)
        else
            rec.panel:SetBorderColor(nil)
        end
    end

    -- A flat field behind an item button with an edge in the quality colour (colorFn(button) gives it; the colour of the client's
    -- quality ring by default), the ring and button art gone, the symbol cropped.
    function S.item(button, colorFn)
        if not isFrame(button) then
            return
        end
        if not S.host(button, { surface = "bg", pad = Kit.Px(button, 1) }) then
            return
        end
        items[button] = colorFn or ringColor
        local name = type(button.GetName) == "function" and button:GetName() or nil
        local normal = button.NormalTexture
        if type(normal) ~= "table" and type(button.GetNormalTexture) == "function" then
            normal = button:GetNormalTexture()
        end
        if type(normal) ~= "table" and name then
            normal = _G[name .. "NormalTexture"]
        end
        S.hide(normal)
        S.hide(button.IconBorder)
        S.hide(button.Border)
        S.crop(button.icon or button.Icon or (name and _G[name .. "IconTexture"]))
        paintItem(button)
    end

    -- A vendor or trade tile: art gone, a flat card, the item button as a flat field, the name in the design font (its colour
    -- stays the client's).
    function S.tile(tile)
        if not isFrame(tile) then
            return
        end
        local name = type(tile.GetName) == "function" and tile:GetName() or nil
        S.hideRegions(tile)
        S.host(tile, { surface = "bg" })
        S.item(tile.ItemButton or (name and _G[name .. "ItemButton"]))
        S.font(tile.Name or (name and _G[name .. "Name"]), "body")
    end

    -- A push button: the three-part art gone, a flat field, the label in the design font.
    function S.button(button)
        if not isFrame(button) then
            return
        end
        if not S.host(button, { surface = "bg" }) then
            return
        end
        S.hideKeys(button, BUTTON_ART)
        for _, getter in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture" }) do
            if type(button[getter]) == "function" then
                S.hide(button[getter](button))
            end
        end
        if type(button.GetFontString) == "function" then
            S.font(button:GetFontString(), "strong")
        end
    end

    -- A list gets its rows through the ScrollBox (OnInitializedFrame): rows that exist are styled now, later and reused ones when
    -- the ScrollBox initialises them.
    function S.list(box, fn)
        if type(box) ~= "table" then
            return
        end
        local rec = lists[box]
        if not rec then
            rec = {}
            lists[box] = rec
        end
        rec.fn = fn
        if type(box.RegisterCallback) == "function" and not rec.registered then
            rec.registered = true
            local events = _G.ScrollBoxListMixin and _G.ScrollBoxListMixin.Event
            box:RegisterCallback(events and events.OnInitializedFrame or "OnInitializedFrame", function(_, row)
                if SK.Active(area) then
                    SK.Run(area, rec.fn, row)
                end
            end, S.owner)
        end
        if type(box.ForEachFrame) == "function" then
            box:ForEachFrame(fn)
        end
    end

    function S.repaint()
        for tab in pairs(tabs) do
            paintTab(tab)
        end
        for button in pairs(items) do
            paintItem(button)
        end
    end

    -- Hooks ---------------------------------------------------------------------------------------------------------------------

    function S.hookGlobal(name, fn)
        if not globals[name] and type(_G[name]) == "function" then
            globals[name] = true
            SK.Hook(area, nil, name, fn)
        end
    end

    function S.hookMethod(object, name, fn)
        if type(object) == "table" and type(object[name]) == "function" and S.once(object, name) then
            SK.Hook(area, object, name, fn)
        end
    end

    -- Area ----------------------------------------------------------------------------------------------------------------------

    function S.apply()
        for _, def in ipairs(windows) do
            local frame = S.frame(def.name)
            if frame then
                -- one window's error does not stop the others (its own breaker key)
                C.guard(SK.Key(area) .. "." .. def.name, def.style, S, frame)
            end
        end
        S.repaint()
    end

    local function onShow()
        if SK.Active(area) then
            S.defer()
        end
    end

    local function shownHooked(frame)
        return hooked[frame] ~= nil and hooked[frame].OnShow == true
    end

    local function missing()
        for _, def in ipairs(windows) do
            local frame = S.frame(def.name)
            if not frame or not shownHooked(frame) then
                return true
            end
        end
        return false
    end

    -- A window of a load-on-demand addon: styled when the client has loaded that addon.
    local function onAddonLoaded()
        if not SK.Active(area) then
            return
        end
        for _, def in ipairs(windows) do
            local frame = S.frame(def.name)
            if frame and not shownHooked(frame) then
                return SK.Refresh(area)
            end
        end
    end

    local function install()
        for _, def in ipairs(windows) do
            local frame = S.frame(def.name)
            if frame and type(frame.HookScript) == "function" and S.once(frame, "OnShow") then
                C.guard(SK.Key(area) .. ".hook.OnShow." .. def.name, function()
                    frame:HookScript("OnShow", onShow)
                    return true
                end)
            end
        end
        for _, name in ipairs({ "PanelTemplates_SelectTab", "PanelTemplates_DeselectTab" }) do
            S.hookGlobal(name, S.repaint)
        end
        S.hookGlobal("SetItemButtonQuality", paintItem)
        if opts.install then
            opts.install(S)
        end
        if missing() and not listening then
            listening = true
            E.On("ADDON_LOADED", onAddonLoaded, "skins")
        end
    end

    local function restore()
        if listening then
            listening = false
            E.Off("ADDON_LOADED", onAddonLoaded)
        end
        for _, rec in pairs(frames) do
            rec.host:Hide()
            rec.panel:SetBorderColor(nil)
        end
        for region in pairs(arts) do
            Kit.RestoreArt(region)
        end
        for object in pairs(texts) do
            Kit.RestoreFont(object)
        end
        for icon in pairs(crops) do
            icon:SetTexCoord(0, 1, 0, 1)
        end
        arts, texts, crops = setmetatable({}, weak), setmetatable({}, weak), setmetatable({}, weak)
        if opts.restore then
            opts.restore(S)
        end
    end

    SK.Register(area, { Install = install, Apply = S.defer, Restore = restore })
    return S
end
