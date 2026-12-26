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

-- The texts and frames of the quest info the client colours for the parchment (shared by the quest window in Social.lua and the
-- quest details of the world map in Map.lua; lifted only where they sit inside the window of the area).
SK.QUEST_TEXTS = { "QuestInfoTitleHeader", "QuestInfoDescriptionHeader", "QuestInfoObjectivesHeader", "QuestInfoDescriptionText",
    "QuestInfoObjectivesText", "QuestInfoGroupSize", "QuestInfoRewardText", "QuestInfoQuestType", "GreetingText",
    "CurrentQuestsText", "AvailableQuestsText", "QuestProgressTitleText", "QuestProgressText", "QuestProgressRequiredItemsText",
    "QuestProgressRequiredMoneyText", "QuestFrameNpcNameText" }
SK.QUEST_FRAMES = { "QuestInfoRewardsFrame", "QuestInfoObjectivesFrame", "QuestInfoSpellObjectiveFrame",
    "QuestInfoRequiredMoneyFrame" }

SK.defaults = {
    tracker = true,
    trackerBackground = false,
    trackerHeader = true,
    trackerCombatDim = false, -- dimmed in a fight while the step window of ZENIAL Quest is there
    trackerLayout = true,
    trackerZoneFirst = true,
    trackerColors = false,
    trackerSoundObjective = false,
    trackerSoundObjectiveKey = "none",
    trackerSoundQuest = false,
    trackerSoundQuestKey = "none",
    trackerAuto = true,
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
    trackerCombatDim = "tracker",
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

-- A window the client makes after ZenialUI loaded, for the areas that style a window themselves (spells, character, bags, damage
-- meter; the areas of SK.Windows search with S.discover). Until `find()` returns it, two signals look again: every ADDON_LOADED (the
-- name of one addon is not enough: the client makes some windows after its addon loaded, so the first opening stayed Blizzard's,
-- issues #42 and #62) and the client opening a panel (EventRegistry "UIParentPanelManager.ShowUIPanel", also through the secure panel
-- manager). The first signal that finds it starts the area once (SK.Refresh); later signals return at once. Called from the area's
-- Install, which runs on every start of the area: one wait per area (the listener is given again on every start, because the stop of
-- the module drops its listeners; E.On keeps one), no polling, no hook on a Blizzard frame.
local waits = {}

function SK.WhenMade(area, find)
    if find() then
        return
    end
    local rec = waits[area]
    if not rec or rec.done then
        rec = { owner = {} }
        waits[area] = rec
        rec.look = function()
            if rec.done or not find() then
                return
            end
            rec.done = true
            if SK.Active(area) then
                SK.Refresh(area)
            end
        end
        local registry = _G.EventRegistry
        if type(registry) == "table" and type(registry.RegisterCallback) == "function" then
            C.guard(SK.Key(area) .. ".panels", function()
                registry:RegisterCallback("UIParentPanelManager.ShowUIPanel", rec.look, rec.owner)
                return true
            end)
        end
    end
    ns.E.On("ADDON_LOADED", rec.look, "skins")
end

function SK.SetupAll()
    for _, area in ipairs(SK.AREAS) do
        SK.Setup(area)
    end
end

-- Windows engine of the areas that restyle whole windows (trade, social, misc) -------------------------------------------------
-- SK.Windows(area, windows, opts) registers the area and returns S, the set of tools its window styles use. `windows` is a list
-- of { name = <global name of the window>, style = function(S, frame) }. The engine installs one OnShow post-hook per window, styles
-- a window of a load-on-demand addon when the client has loaded it or opens it the first time, defers every step that needs a new
-- frame to the end of combat (only alpha, texture and font calls happen in combat), and remembers everything it changed, so that
-- restore takes all of it back (art, fonts, symbol crops, own frames). Blizzard's frames are never moved, resized, re-parented,
-- shown or hidden. opts.install(S) sets further hooks (once), opts.restore(S) takes back what the area made on its own.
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
        if not S.host(frame, { surface = "panel", family = "window" }) then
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
        local system = type(tab.GetParent) == "function" and tab:GetParent() or nil
        local selected = tab.isSelected == true
            or (type(system) == "table" and ((system.selectedTabID ~= nil and system.selectedTabID == tab.tabID)
                or (system.selectedTab ~= nil and type(tab.IsEnabled) == "function" and tab:IsEnabled() == false)))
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

    -- A window of a load-on-demand addon: styled as soon as one signal finds it made and not yet hooked. The signals are
    -- ADDON_LOADED, the client opening the window as a panel (below) and the area's own ones (S.discover, e.g. INSPECT_READY).
    -- ADDON_LOADED alone is not enough: a window made after it stayed Blizzard's until some other addon loaded (WS-INSPECT-01).
    function S.discover()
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

    local function onAddonLoaded()
        S.discover()
    end

    -- ShowUIPanel tells EventRegistry about every window it opened (also through the secure panel manager), the frame comes
    -- after the owner. Only a window of this area that is not hooked yet starts a search; the callback is registered once.
    local function onPanelShown(_, frame)
        if type(frame) ~= "table" or shownHooked(frame) then
            return
        end
        for _, def in ipairs(windows) do
            if S.frame(def.name) == frame then
                return S.discover()
            end
        end
    end

    local panelsWatched = false
    local function watchPanels()
        local registry = _G.EventRegistry
        if panelsWatched or type(registry) ~= "table" or type(registry.RegisterCallback) ~= "function" then
            return
        end
        panelsWatched = C.guard(SK.Key(area) .. ".panels", function()
            registry:RegisterCallback("UIParentPanelManager.ShowUIPanel", onPanelShown, S.owner)
            return true
        end) == true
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
            watchPanels()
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

-- Window skin engine (SK.Window) --------------------------------------------------------------------------------------------
-- The shared tools of the window skins: Shell (surface and slim title bar behind a window), Pane (surface behind an area host),
-- Fade / Discard / Texel / Move (take Blizzard's art away and remember it), Tabs, Button, Search, Dropdown, Scroll (flat
-- controls) and Restore (everything back as found). The register of every decorated frame is external (weak keys), nothing is
-- written onto a Blizzard frame. Blizzard's frames are only touched through SetAlpha, SetTexCoord and hooks (HookScript,
-- hooksecurefunc); own frames are children of the frame they decorate, made once per frame (pooled) and only out of combat.
-- Restore does not remove them, it hides them; a second pass shows the same ones again. The engine changes no window by itself:
-- the window files call it.
local Window = {}
SK.Window = Window

do
    local Kit, D, E = ns.Kit, ns.D, ns.E
    local type, pairs, ipairs, unpack, tostring, select = type, pairs, ipairs, unpack, tostring, select
    local TAB_KEYS = { "Left", "Middle", "Right", "LeftActive", "MiddleActive", "RightActive", "ActiveLeft", "ActiveMiddle",
        "ActiveRight", "LeftHighlight", "MiddleHighlight", "RightHighlight", "LeftDisabled", "MiddleDisabled", "RightDisabled",
        "HighlightLeft", "HighlightMiddle", "HighlightRight", "Background", "Highlight", "Selected" }
    local SHELL_KEYS = { "NineSlice", "Bg", "Background", "Inset", "InsetBg", "PortraitContainer", "portrait", "Portrait",
        "PortraitFrame", "TitleBg", "TopTileStreaks", "TitleBgFrame" }
    local CLOSE_KEYS = { "CloseButton", "ClosePanelButton" }
    local STATE_GETTERS = { "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }
    local TITLE_H = Kit.HEAD.height -- the head measure every window shares (Kit.HEAD, issue #62)
    local TEXEL = { 0, 0.001, 0, 0.001 }
    local CROP = { 0.08, 0.92, 0.08, 0.92 } -- the crop of ZenialUI's action buttons (slots, tiles)

    -- The measures every window design shares, in root units (as Kit.Px). gap: the groove between two wells; foot: the lower edge
    -- of a window (a Shell option `foot` is kept and given back by Window.Foot); pad / padWide: the inner spacing of a well;
    -- rowHover / rowSelect: opacity of the list row tint; scrollbar, scrollInset: width of the narrow scroll bar and its gap to the
    -- ends; check, checkGlyph: the check box and its tick; modelButton, modelGlyph: the small tool tile and its symbol; head and the
    -- following (mark .. ruleY, rule): the identity head (Window.Head); accentEdge: width of the accent edge of a chosen entry;
    -- glyph: the fold symbol of a rubric; emptyGlyph, emptyAlpha, emptyGap: the symbol of an empty list; tileRest: opacity of an
    -- icon tile at rest; lockedAlpha: a disabled control; gloss: opacity of the bar gloss; track: opacity of the black of a bar's
    -- track; rowIndent, subIndent: line inset of a rubric and the extra inset of a sub rubric; detailIcon: the symbol in the head of
    -- a detail pane.
    Window.METRICS = { gap = 6, foot = 8, pad = 8, padWide = 12, rowHover = 0.5, rowSelect = 0.8, scrollbar = 4, scrollInset = 6,
        check = 14, checkGlyph = 12, modelButton = 22, modelGlyph = 14, head = 48, mark = 30, markX = 12, markY = 5, markInset = 4,
        nameX = 50, nameY = 14, subY = 31, ruleY = 46, rule = 2, accentEdge = 2, glyph = 10, emptyGlyph = 32, emptyAlpha = 0.12,
        emptyGap = 8, tileRest = 0.65, lockedAlpha = 0.45, gloss = 0.25, track = 0.45, rowIndent = 8, subIndent = 12, detailIcon = 22 }
    local M = Window.METRICS

    -- The type roles of the window designs: part -> design font role and size (root units; Window.Font multiplies the size by
    -- Kit.Scale of the frame the text lies on).
    Window.TYPE = {
        title = { role = "strong", size = 16 }, sub = { role = "body", size = 11 }, section = { role = "strong", size = 12 },
        subsection = { role = "strong", size = 11 }, row = { role = "body", size = 12 }, value = { role = "strong", size = 12 },
        bar = { role = "number", size = 11 }, detailTitle = { role = "strong", size = 13 }, detailSub = { role = "body", size = 11 },
        detailText = { role = "body", size = 12 }, check = { role = "body", size = 12 }, empty = { role = "body", size = 12 },
    }
    local T = Window.TYPE

    local weak = { __mode = "k" }
    local state = setmetatable({}, weak)   -- frame -> record (see rec)
    local tabsOf = setmetatable({}, weak)  -- tab -> record of the window it belongs to
    local navOf = setmetatable({}, weak)   -- tab -> navigation options (Window.Tabs, third argument)
    local hooked = setmetatable({}, weak)  -- object -> { name = true }
    local globals = {}
    local serial = 0

    local function isFrame(object)
        return type(object) == "table" and type(object.SetAlpha) == "function"
    end

    local function isTexture(object)
        return isFrame(object) and type(object.GetObjectType) == "function" and object:GetObjectType() == "Texture"
    end

    -- The record of a frame: `own` (own frames, pooled, they stay), `on` (the skin is applied), the undo lists (Restore empties them);
    -- `undos` are functions the building blocks register (key -> fn) for what the lists do not cover: Restore runs them once.
    local function rec(frame)
        local r = state[frame]
        if not r then
            serial = serial + 1
            r = { frame = frame, id = serial, own = {}, on = false, arts = {}, coords = {}, points = {}, fonts = {}, discarded = {}, alphas = {},
                undos = {} }
            state[frame] = r
        end
        return r
    end

    local function turnOn(r)
        r.on = true
        r.restored = nil
    end

    local function once(object, name)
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

    local function guarded(key, fn, ...)
        return C.guard("skins.window." .. key, fn, ...)
    end

    -- A running hook is guarded per object (and per method): a failing window switches off its own hook, not the hooks of all others.
    local ids = setmetatable({}, weak)
    local function idOf(object)
        local id = ids[object]
        if not id then
            serial = serial + 1
            id = serial
            ids[object] = id
        end
        return id
    end

    -- The hooks run under the engine's breaker; the callbacks decide whether they still have work (the record's `on`).
    local function hookMethod(object, name, fn)
        if type(object) == "table" and type(object[name]) == "function" and once(object, "method." .. name) then
            guarded("hook." .. name, function()
                local runKey = "run." .. name .. "." .. idOf(object)
                _G.hooksecurefunc(object, name, function(...)
                    guarded(runKey, fn, ...)
                end)
                return true
            end)
        end
    end

    local function hookGlobal(name, fn)
        if not globals[name] and type(_G[name]) == "function" then
            globals[name] = true
            guarded("hook." .. name, function()
                _G.hooksecurefunc(name, function(...)
                    guarded("run." .. name, fn, ...)
                end)
                return true
            end)
        end
    end

    local function hookScript(frame, name, fn)
        if isFrame(frame) and type(frame.HookScript) == "function" and once(frame, "script." .. name) then
            guarded("hook." .. name, function()
                local runKey = "run." .. name .. "." .. idOf(frame)
                frame:HookScript(name, function(...)
                    guarded(runKey, fn, ...)
                end)
                return true
            end)
        end
    end

    -- Art ---------------------------------------------------------------------------------------------------------------------

    local function track(r, region, strong)
        if Kit.HideArt(region, strong) then
            r.arts[region] = true
            return true
        end
        return false
    end

    local function textureRegions(frame, fn)
        if type(frame) == "table" and type(frame.GetRegions) == "function" then
            for _, region in ipairs({ frame:GetRegions() }) do
                if isTexture(region) then
                    fn(region)
                end
            end
        end
    end

    local function childrenOf(frame)
        if type(frame) == "table" and type(frame.GetChildren) == "function" then
            return { frame:GetChildren() }
        end
        return {}
    end

    -- A texture goes by alpha; a frame gives up its texture regions and the art frames inside it (NineSlice, Bg), `deep` also
    -- those of its child frames. The frame's own alpha stays: its children are content.
    local function fade(r, target, deep, seen)
        if not isFrame(target) then
            return
        end
        if isTexture(target) then
            track(r, target)
            return
        end
        seen = seen or {}
        if seen[target] then
            return
        end
        seen[target] = true
        textureRegions(target, function(region)
            track(r, region)
        end)
        for _, key in ipairs({ "NineSlice", "Bg" }) do
            if isFrame(target[key]) then
                fade(r, target[key], true, seen)
            end
        end
        if deep then
            for _, child in ipairs(childrenOf(target)) do
                fade(r, child, true, seen)
            end
        end
    end

    local function ownerOf(target, owner)
        if owner then
            return owner
        end
        if isTexture(target) and type(target.GetParent) == "function" then
            return target:GetParent() or target
        end
        return target
    end

    -- Takes the art of a texture region, or the texture regions of a frame (`deep`: of its child frames too), away by alpha. The
    -- alpha it had is remembered; Restore(owner) gives it back. `owner` is the window the art belongs to (a frame target owns
    -- itself, a texture region its parent by default).
    function Window.Fade(target, deep, owner)
        if not isFrame(target) then
            return false
        end
        local frame = ownerOf(target, owner)
        if not isFrame(frame) then
            return false
        end
        local r = rec(frame)
        turnOn(r)
        fade(r, target, deep)
        return true
    end

    -- Takes a region away for good: the vertex colour alpha goes too, and a later SetAlpha of the client is answered by alpha 0.
    local function discard(r, region)
        track(r, region, true)
        r.discarded[region] = true
        hookMethod(region, "SetAlpha", function(self, alpha)
            if r.discarded[self] and alpha ~= 0 then
                self:SetAlpha(0)
            end
        end)
    end

    function Window.Discard(region, owner)
        if not isTexture(region) then
            return false
        end
        local r = rec(ownerOf(region, owner))
        turnOn(r)
        discard(r, region)
        return true
    end

    -- Sets the texture coordinates of a region; the ones it had are remembered once (Restore gives them back).
    local function coords(r, region, c)
        if not r.coords[region] then
            if type(region.GetTexCoord) == "function" then
                r.coords[region] = { n = select("#", region:GetTexCoord()), region:GetTexCoord() }
            else
                r.coords[region] = { n = 4, 0, 1, 0, 1 }
            end
        end
        region:SetTexCoord(c[1], c[2], c[3], c[4])
    end

    -- Does a region show its whole file (the coordinates the client gave it, before any crop of the engine)? A symbol the client
    -- cuts out of a sheet or an atlas does not: it keeps its cut, a crop would show the sheet around it.
    local WHOLE = 0.05
    local function wholeFile(r, region)
        local c = r.coords[region]
        if not c then
            if type(region.GetTexCoord) ~= "function" then
                return true
            end
            c = { n = select("#", region:GetTexCoord()), region:GetTexCoord() }
        end
        local left, right, top, bottom = c[1], c[2], c[3], c[4]
        if c.n >= 8 then -- the eight corner values: upper left, lower left, upper right, lower right
            left, top, right, bottom = c[1], c[2], c[7], c[8]
        end
        if type(left) ~= "number" or type(right) ~= "number" or type(top) ~= "number" or type(bottom) ~= "number" then
            return true
        end
        return left <= WHOLE and top <= WHOLE and right >= 1 - WHOLE and bottom >= 1 - WHOLE
    end

    -- Folds the texture coordinates of a region to one texel (the quality ring of a slot: the client shows it again, a texel shows
    -- nothing). The coordinates it had come back with Restore.
    function Window.Texel(region, owner)
        if not isTexture(region) or type(region.SetTexCoord) ~= "function" then
            return false
        end
        local r = rec(ownerOf(region, owner))
        turnOn(r)
        coords(r, region, TEXEL)
        return true
    end

    -- Moves a region (art, never a protected frame): place(region) sets the new anchors, Restore gives the old ones back.
    function Window.Move(region, owner, place)
        if not isFrame(region) or type(region.SetPoint) ~= "function" or type(region.GetNumPoints) ~= "function"
            or (type(region.IsProtected) == "function" and region:IsProtected()) then
            return false
        end
        local r = rec(ownerOf(region, owner))
        turnOn(r)
        if not r.points[region] then
            local list = {}
            for i = 1, region:GetNumPoints() do
                local point, relative, relPoint, x, y = region:GetPoint(i)
                list[i] = { point, relative, relPoint, x, y }
            end
            r.points[region] = list
        end
        place(region)
        return true
    end

    local function font(r, object, role, size)
        if type(object) == "table" and Kit.SetFont(object, role, size) then
            r.fonts[object] = true
        end
    end

    -- A region at another alpha than the client gave it (nil: the alpha it had); the first one is remembered, Restore gives it back.
    local function tint(r, region, alpha)
        if not isFrame(region) then
            return
        end
        if r.alphas[region] == nil then
            if alpha == nil then
                return
            end
            r.alphas[region] = type(region.GetAlpha) == "function" and region:GetAlpha() or 1
        end
        region:SetAlpha(alpha or r.alphas[region])
    end

    -- Own frames ----------------------------------------------------------------------------------------------------------------

    -- A pooled own frame behind `frame`, made once and only out of combat; nil while it cannot be made.
    local function behind(r, key, frame, o)
        local own = r.own[key]
        if not own then
            if C.inCombat() then
                return nil
            end
            own = {}
            own.host, own.panel = Kit.Host(frame, o)
            r.own[key] = own
        end
        own.host:Show()
        return own
    end

    local function later(r, what, fn)
        E.AfterCombat("zui_window_" .. r.id .. ":" .. what, function()
            if r.on then
                guarded("later." .. r.id .. "." .. what, fn)
            end
        end)
    end

    -- Shared pieces of the building blocks -------------------------------------------------------------------------------------

    local function scaleOf(frame)
        return type(frame) == "table" and type(frame.GetEffectiveScale) == "function" and Kit.Scale(frame) or 1
    end

    -- Sets the font of a part of Window.TYPE (design font role and size) on a font string; the size is in root units (multiplied by
    -- Kit.Scale of `owner`, the frame the text lies on by default). `flags`: "OUTLINE" and the like (Kit.Flags). The font it had is
    -- remembered once; Restore gives it back. Returns true when the font was set.
    function Window.Font(object, part, owner, flags)
        local spec = T[part]
        if type(object) ~= "table" or not spec then
            return false
        end
        local frame = owner
        if not frame and type(object.GetParent) == "function" then
            frame = object:GetParent()
        end
        frame = isFrame(frame) and frame or object
        local r = rec(frame)
        turnOn(r)
        if Kit.SetFont(object, spec.role, spec.size * scaleOf(frame), flags) then
            r.fonts[object] = true
            return true
        end
        return false
    end

    -- The look of the visual design family: its parameters (nil without a view: legacy, raid), the groove colours (light, dark)
    -- and the colour of its rule.
    local function params()
        local view = Kit.FamilyView()
        return view and view.params or nil
    end

    local function groove()
        local p = params()
        local d = p and p.divider
        local light = d and type(d.color) == "table" and d.color
        local dark = d and type(d.color2) == "table" and d.color2
        if not light then
            local r, g, b = D.color("line")
            light = { r, g, b, 1 }
        end
        if not dark then
            local r, g, b = D.color("black")
            dark = { r, g, b, 0.5 }
        end
        return light, dark
    end

    local function ruleColor()
        local p = params()
        local c = p and p.header and p.header.color
        if type(c) ~= "table" then
            local r, g, b = D.color("accent")
            return { r, g, b, 1 }
        end
        return c
    end

    -- Four one-pixel lines along the edges of a frame (top, bottom, left, right textures of `frame`); a set of calls: Color(side,
    -- { r, g, b, a }) and Show(on). They keep their width through a scale change.
    local SIDES = { "top", "bottom", "left", "right" }

    local function edgeLines(frame, layer, sublevel)
        local set = {}
        for _, side in ipairs(SIDES) do
            set[side] = frame:CreateTexture(nil, layer or "BORDER", nil, sublevel)
        end
        local function layout()
            local px = Kit.Px(frame, 1)
            for _, side in ipairs(SIDES) do
                local t = set[side]
                t:ClearAllPoints()
                if side == "top" or side == "bottom" then
                    local edge = side == "top" and "TOP" or "BOTTOM"
                    t:SetPoint(edge .. "LEFT", frame, edge .. "LEFT", 0, 0)
                    t:SetPoint(edge .. "RIGHT", frame, edge .. "RIGHT", 0, 0)
                    t:SetHeight(px)
                else
                    local edge = side == "left" and "LEFT" or "RIGHT"
                    t:SetPoint("TOP" .. edge, frame, "TOP" .. edge, 0, 0)
                    t:SetPoint("BOTTOM" .. edge, frame, "BOTTOM" .. edge, 0, 0)
                    t:SetWidth(px)
                end
            end
        end
        layout()
        D.register(set.top, layout)
        function set.Color(side, c)
            set[side]:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
        end
        function set.Show(on)
            for _, side in ipairs(SIDES) do
                set[side]:SetShown(on == true)
            end
        end
        return set
    end

    -- An anchor of a block: { relative, point, x, y }, the relative frame (or region) and the point on it.
    local function anchorOk(a)
        return type(a) == "table" and isFrame(a[1])
    end

    local function anchorAt(object, point, a, dx, dy)
        object:SetPoint(point, a[1], a[2] or point, (a[3] or 0) + (dx or 0), (a[4] or 0) + (dy or 0))
    end

    -- An own frame without a mouse, the corners on two anchors (top left, bottom right), `level` frame levels from its parent, in
    -- the units of the root.
    local function rectFrame(parent, tl, br, level)
        local f = CreateFrame("Frame", nil, parent)
        f:EnableMouse(false)
        anchorAt(f, "TOPLEFT", tl)
        anchorAt(f, "BOTTOMRIGHT", br)
        f:SetFrameLevel(math.max(parent:GetFrameLevel() + (level or 0), 0))
        Kit.Follow(f, parent)
        return f
    end

    -- Holds the colour of a font string of the client (design colour key `key`): set now and after every SetTextColor of the client,
    -- which is remembered as the colour Restore gives back. A second call changes the key only.
    local held = setmetatable({}, weak) -- text -> { r, key, orig, active, busy }

    local function paintHeld(text)
        local h = held[text]
        if h and h.active and h.r.on then
            local cr, cg, cb = D.color(h.key)
            h.busy = true
            text:SetTextColor(cr, cg, cb, 1)
            h.busy = false
        end
    end

    local function holdColor(r, text, key)
        if type(text) ~= "table" or type(text.SetTextColor) ~= "function" then
            return false
        end
        local h = held[text]
        if not h then
            h = {}
            held[text] = h
            hookMethod(text, "SetTextColor", function(self, cr, cg, cb, ca)
                local hh = held[self]
                if hh and hh.active and hh.r.on and not hh.busy then
                    cr, cg, cb = C.plain(cr), C.plain(cg), C.plain(cb)
                    if type(cr) == "number" and type(cg) == "number" and type(cb) == "number" then
                        hh.orig = { cr, cg, cb, C.plain(ca) or 1 }
                    end
                    paintHeld(self)
                end
            end)
        end
        if not h.active or h.r ~= r then
            h.orig = nil
            if type(text.GetTextColor) == "function" then
                local cr, cg, cb, ca = text:GetTextColor()
                cr, cg, cb = C.plain(cr), C.plain(cg), C.plain(cb)
                if type(cr) == "number" and type(cg) == "number" and type(cb) == "number" then
                    h.orig = { cr, cg, cb, C.plain(ca) or 1 }
                end
            end
        end
        h.r, h.key, h.active = r, key, true
        r.undos["hold:" .. tostring(text)] = function()
            local hh = held[text]
            if hh and hh.active then
                hh.active = false
                if hh.orig then
                    text:SetTextColor(hh.orig[1], hh.orig[2], hh.orig[3], hh.orig[4])
                end
            end
        end
        paintHeld(text)
        return true
    end

    -- The art of a button: its state textures and three-part pieces.
    local function flat(r, button)
        -- the three slices are set again by the client with every state change (three-slice buttons): they stay away
        for _, key in ipairs({ "Left", "Center", "Middle", "Right" }) do
            if isTexture(button[key]) then
                discard(r, button[key])
            end
        end
        for _, key in ipairs({ "Background", "Bg", "Border", "NormalTexture" }) do
            if isTexture(button[key]) then
                track(r, button[key])
            end
        end
        for _, getter in ipairs(STATE_GETTERS) do
            if type(button[getter]) == "function" then
                track(r, button[getter](button))
            end
        end
    end

    -- The shell ----------------------------------------------------------------------------------------------------------------

    -- The close symbol sits in a fixed square at the corner of the title bar (equal distance to the top and right edge), whatever
    -- size or offset the client's button has: the symbol and the hover plate never leave the window.
    local CLOSE_SQUARE, CLOSE_INSET, CLOSE_ICON = Kit.HEAD.plate, Kit.HEAD.inset, Kit.HEAD.symbol

    -- At rest only the symbol shows, muted; hovered: bright and a plate of exactly the square. `c.ink` is the dark ink of a light
    -- head material (the title's colour), nil: the theme colours.
    local function paintClose(c, hot)
        local ink = c.ink
        if ink then
            c.icon:SetVertexColor(ink[1], ink[2], ink[3], hot and 1 or 0.7)
            c.bg:SetColorTexture(ink[1], ink[2], ink[3], 0.14)
        else
            c.icon:SetVertexColor(D.color(hot and "text" or "muted"))
            c.bg:SetColorTexture(D.color("raised"))
        end
        c.bg:SetShown(hot == true)
    end

    local closeOf = setmetatable({}, weak) -- client button -> own close symbol (a button gets one symbol, however often it is skinned)

    -- Every piece of the client's art of the button stays away: its regions, the state textures (also highlight, pushed and
    -- disabled) and the regions of its other child frames. Texture swaps of the client (state changes) are answered again.
    local function stripClose(r, button, own)
        for _, key in ipairs(STATE_GETTERS) do
            if type(button[key]) == "function" then
                local tex = button[key](button)
                if isTexture(tex) then
                    discard(r, tex)
                end
            end
        end
        flat(r, button)
        textureRegions(button, function(region)
            discard(r, region)
        end)
        for _, child in ipairs(childrenOf(button)) do
            if not own or child ~= own.frame then
                textureRegions(child, function(region)
                    track(r, region)
                end)
            end
        end
    end

    local SWAPS = { "SetNormalTexture", "SetPushedTexture", "SetDisabledTexture", "SetHighlightTexture", "SetNormalAtlas",
        "SetPushedAtlas", "SetDisabledAtlas", "SetHighlightAtlas", "Enable", "Disable" }

    -- The client's button under the symbol: its centre on the centre of the square (out of combat only, the old anchors come back
    -- with Restore); the size stays, so the click area is never smaller than the symbol.
    local function pinClose(r, button, own)
        local bar = r.own.bar
        if not (bar and own and r.on) or C.inCombat() then
            return false
        end
        -- a protected button stays where it is (anchoring it to the bar would make the bar protected in combat too); the symbol
        -- lies over it anyway
        if type(button.ClearAllPoints) ~= "function" or (type(button.IsProtected) == "function" and button:IsProtected()) then
            return true
        end
        if not r.points[button] and type(button.GetNumPoints) == "function" then
            local list = {}
            for i = 1, button:GetNumPoints() do
                local point, relative, relPoint, x, y = button:GetPoint(i)
                list[i] = { point, relative, relPoint, x, y }
            end
            r.points[button] = list
        end
        local half = CLOSE_INSET + CLOSE_SQUARE / 2
        button:ClearAllPoints()
        button:SetPoint("CENTER", bar.host, "TOPRIGHT", -half, -half)
        return true
    end

    -- The flat close button of the design system: the client's art gone, an own symbol over the button that follows it, tinted by
    -- hovering (the button's scripts are not replaced, only hooked).
    local skinClose
    function skinClose(r, button)
        if not isFrame(button) then
            return
        end
        local own = r.own.close or closeOf[button]
        if not own then
            if C.inCombat() then
                stripClose(r, button)
                later(r, "close", function()
                    skinClose(r, button)
                end)
                return
            end
            local over = CreateFrame("Frame", nil, button)
            over:EnableMouse(false)
            over:SetFrameLevel(button:GetFrameLevel() + 1)
            -- in the units of the root, as the own windows' close symbol (the client's button lives in the scale of the interface)
            Kit.Follow(over, button)
            over:SetSize(CLOSE_SQUARE, CLOSE_SQUARE)
            own = { frame = over }
            own.bg = over:CreateTexture(nil, "BACKGROUND")
            own.bg:SetAllPoints(over)
            own.icon = over:CreateTexture(nil, "OVERLAY")
            D.setIcon(own.icon, "close")
            own.icon:SetSize(CLOSE_ICON, CLOSE_ICON)
            own.icon:SetPoint("CENTER", over, "CENTER", 0, 0)
            D.register(over, function()
                paintClose(own, own.hot)
            end)
            closeOf[button] = own
        end
        r.own.close = own
        own.ink = r.closeInk
        stripClose(r, button, own)
        local bar = r.own.bar
        own.frame:ClearAllPoints()
        if bar then
            own.frame:SetPoint("TOPRIGHT", bar.host, "TOPRIGHT", -CLOSE_INSET, -CLOSE_INSET)
        else
            own.frame:SetPoint("CENTER", button, "CENTER", 0, 0)
        end
        own.frame:Show()
        paintClose(own, own.hot)
        if not pinClose(r, button, own) and C.inCombat() then
            later(r, "closepin", function()
                pinClose(r, button, own)
            end)
        end
        for _, method in ipairs(SWAPS) do
            hookMethod(button, method, function()
                if r.on and r.own.close then
                    stripClose(r, button, r.own.close)
                end
            end)
        end
        hookScript(button, "OnShow", function()
            if r.on and r.own.close then
                stripClose(r, button, r.own.close)
                if not pinClose(r, button, r.own.close) and C.inCombat() then
                    later(r, "closepin", function()
                        pinClose(r, button, r.own.close)
                    end)
                end
            end
        end)
        hookScript(button, "OnEnter", function()
            if r.on and r.own.close then
                r.own.close.hot = true
                paintClose(r.own.close, true)
            end
        end)
        hookScript(button, "OnLeave", function()
            if r.on and r.own.close then
                r.own.close.hot = false
                paintClose(r.own.close, false)
            end
        end)
    end

    -- The collapse arrow of a window (the character window's right column): the client's art of the button gone, an own arrow symbol
    -- over it that points the way the column goes (the column is on the right: open it closes to the left), tinted like the close symbol by hovering. The button stays where it is and keeps
    -- its scripts (only hooked). o.owner: the window, o.collapsed(): true while the column is collapsed, o.update: the window's method
    -- the client calls when the state changes (hooked, the arrow turns with it).
    local arrowOf = setmetatable({}, weak) -- client button -> own arrow (a button gets one, however often it is skinned)

    local function turnArrow(r)
        local own = r.own.arrow
        if own and r.on then
            local ok, collapsed = pcall(own.collapsed)
            D.setIcon(own.icon, ok and collapsed == true and "right" or "left")
        end
    end

    function Window.Arrow(button, o)
        if not isFrame(button) or type(o) ~= "table" or not isFrame(o.owner) or type(o.collapsed) ~= "function" then
            return false
        end
        local r = rec(o.owner)
        turnOn(r)
        local own = r.own.arrow or arrowOf[button]
        if not own then
            if C.inCombat() then
                stripClose(r, button)
                later(r, "arrow", function()
                    Window.Arrow(button, o)
                end)
                return false
            end
            local over = CreateFrame("Frame", nil, button)
            over:EnableMouse(false)
            over:SetFrameLevel(button:GetFrameLevel() + 1)
            Kit.Follow(over, button)
            over:SetSize(CLOSE_SQUARE, CLOSE_SQUARE)
            over:SetPoint("CENTER", button, "CENTER", 0, 0)
            own = { frame = over }
            own.bg = over:CreateTexture(nil, "BACKGROUND")
            own.bg:SetAllPoints(over)
            own.icon = over:CreateTexture(nil, "OVERLAY")
            D.setIcon(own.icon, "right")
            own.icon:SetSize(CLOSE_ICON, CLOSE_ICON)
            own.icon:SetPoint("CENTER", over, "CENTER", 0, 0)
            D.register(over, function()
                paintClose(own, own.hot)
            end)
            arrowOf[button] = own
        end
        own.collapsed = o.collapsed
        r.own.arrow = own
        stripClose(r, button, own)
        own.frame:Show()
        paintClose(own, own.hot)
        turnArrow(r)
        if type(o.update) == "string" then
            hookMethod(o.owner, o.update, function()
                turnArrow(r)
            end)
        end
        for _, method in ipairs(SWAPS) do
            hookMethod(button, method, function()
                if r.on and r.own.arrow then
                    stripClose(r, button, r.own.arrow)
                end
            end)
        end
        hookScript(button, "OnShow", function()
            if r.on and r.own.arrow then
                stripClose(r, button, r.own.arrow)
                turnArrow(r)
            end
        end)
        hookScript(button, "OnEnter", function()
            if r.on and r.own.arrow then
                r.own.arrow.hot = true
                paintClose(r.own.arrow, true)
            end
        end)
        hookScript(button, "OnLeave", function()
            if r.on and r.own.arrow then
                r.own.arrow.hot = false
                paintClose(r.own.arrow, false)
            end
        end)
        return true
    end

    local function closeButtonOf(frame)
        for _, owner in ipairs({ frame, frame.BorderFrame }) do
            if type(owner) == "table" then
                for _, key in ipairs(CLOSE_KEYS) do
                    if isFrame(owner[key]) then
                        return owner[key]
                    end
                end
            end
        end
        local name = type(frame.GetName) == "function" and frame:GetName() or nil
        if name and isFrame(_G[name .. "CloseButton"]) then
            return _G[name .. "CloseButton"]
        end
    end

    -- How far the title row reaches below the top of the window: the controls the client puts beside the title (close and
    -- maximise buttons, a search box) sit lower or are taller in some windows than TITLE_H. A shown frame counts when its top is
    -- within ROW_REACH of the window's top and it is no taller than ROW_MAX_H (a pane below the title is not); 0 while the window
    -- has no position yet. In the window's units.
    local ROW_REACH, ROW_MAX_H, ROW_PAD = 24, 44, 4

    local function num(object, method)
        local fn = type(object) == "table" and object[method]
        if type(fn) ~= "function" then
            return nil
        end
        local ok, v = pcall(fn, object)
        v = ok and C.plain(v) or nil
        return type(v) == "number" and v or nil
    end

    local function titleReach(frame)
        local top, scale = num(frame, "GetTop"), num(frame, "GetEffectiveScale") or 1
        if not top or scale <= 0 then
            return 0
        end
        local reach = 0
        local function look(object)
            if not isFrame(object) or type(object.IsShown) ~= "function" or not object:IsShown() then
                return
            end
            local f = (num(object, "GetEffectiveScale") or scale) / scale
            local t, b = num(object, "GetTop"), num(object, "GetBottom")
            if t and b then
                t, b = t * f, b * f
                if top - t <= ROW_REACH and t - b <= ROW_MAX_H and b < top then
                    reach = math.max(reach, top - b + ROW_PAD)
                end
            end
        end
        for _, holder in ipairs({ frame, frame.BorderFrame, frame.TitleContainer }) do
            for _, child in ipairs(childrenOf(holder)) do
                look(child)
            end
        end
        return reach
    end

    -- The skin of a window: the frame art gone (NineSlice, Bg, Inset, portrait, title art and every texture region of the frame), a
    -- ZENIAL surface behind it, a slim title bar, the title in the design font, the close button flat.
    -- opts: art (more keys of the frame), globals (global names of more art), titleHeight, title (font string), close (button),
    -- noClose, titleInBar (centre the title in the bar), noReach (the bar keeps its own height: no controls beside the title).
    -- head = "compact" (default: the title bar over the full width) | "plate" (no bar body and no head line of the family: the
    -- window is a plate, the identity head is Window.Head; the close symbol stays in the corner square). shadow = true: the drop
    -- shadow of the plate. foot = n: the height of the lower edge the wells of the window keep free (kept, Window.Foot gives it
    -- back). Returns true (or false while the frames wait for the end of combat), then the foot.
    function Window.Shell(frame, opts)
        if not isFrame(frame) then
            return false
        end
        opts = opts or {}
        local r = rec(frame)
        turnOn(r)
        for _, key in ipairs(SHELL_KEYS) do
            fade(r, frame[key], true)
        end
        for _, key in ipairs(opts.art or {}) do
            fade(r, frame[key], true)
        end
        for _, name in ipairs(opts.globals or {}) do
            fade(r, _G[name], true)
        end
        -- only Blizzard's own regions of the window: named after the frame, or reachable through a key of the frame; a loose
        -- texture of another addon placed on the window stays
        local frameName = type(frame.GetName) == "function" and frame:GetName() or nil
        local keyed = {}
        for _, value in pairs(frame) do
            if isTexture(value) then
                keyed[value] = true
            end
        end
        textureRegions(frame, function(region)
            local name = type(region.GetName) == "function" and region:GetName() or nil
            if keyed[region] or (frameName and type(name) == "string" and name:sub(1, #frameName) == frameName) then
                track(r, region)
            end
        end)
        local border = isFrame(frame.BorderFrame) and frame.BorderFrame or nil
        if border then
            fade(r, border, false) -- its own regions, NineSlice and Bg; its other children (foreign buttons) stay
        end
        local titleOwner = (isFrame(frame.TitleContainer) and frame.TitleContainer) or (border and border.TitleContainer) or nil
        local title = opts.title or (titleOwner and titleOwner.TitleText) or frame.TitleText
        textureRegions(titleOwner, function(region)
            track(r, region)
        end)
        local plate = opts.head == "plate"
        r.foot = type(opts.foot) == "number" and opts.foot or nil
        -- a plate lies two levels below the window, so that the wells (one level below it) and the client's regions come after it
        local face = behind(r, "shell", frame, { surface = "panel", family = "window", shadow = opts.shadow == true,
            level = plate and -3 or nil })
        if face and (face.shadow or false) ~= (opts.shadow == true) then
            face.shadow = opts.shadow == true
            face.panel:SetShadowShown(face.shadow)
        end
        if not face then
            later(r, "shell", function()
                Window.Shell(frame, opts)
            end)
            return false
        end
        if not r.own.bar then
            local bar = CreateFrame("Frame", nil, face.host)
            bar:EnableMouse(false)
            bar:SetPoint("TOPLEFT", face.host, "TOPLEFT", 0, 0)
            bar:SetPoint("TOPRIGHT", face.host, "TOPRIGHT", 0, 0)
            r.own.bar = { host = bar, panel = D.panel(bar, { surface = "raised", border = false, shadow = false }) }
        end
        -- at least TITLE_H (or the window's own height), lower when a control of the title row reaches further down
        r.own.bar.host:SetHeight(math.max(opts.titleHeight or TITLE_H, (opts.noReach or plate) and 0 or titleReach(frame)))
        r.own.bar.host:Show()
        -- every window title in the one size of the heads (Kit.HEAD.title in the units of the root, as the own windows' titles),
        -- whatever font object the client gave it
        font(r, title, "strong", Kit.HEAD.title * (isFrame(title) and Kit.Scale(frame) or 1))
        -- titleInBar: the title hangs on a plaque of the client that sits on the window's edge, not on the bar. It is centred in the
        -- bar (our anchor only, Restore gives the client's back; in combat after it) so band and title are one unit.
        local seated = opts.titleInBar == true and isFrame(title) and not plate
        if seated then
            local host = r.own.bar.host
            local function seat()
                Window.Move(title, frame, function(text)
                    text:ClearAllPoints()
                    text:SetPoint("CENTER", host, "CENTER", 0, 0)
                end)
            end
            if C.inCombat() then
                later(r, "titleseat", seat)
            else
                seat()
            end
        end
        if not opts.noClose then
            skinClose(r, opts.close or closeButtonOf(frame))
        end
        -- visual design family: the head material of the family on the title bar (the same drawing as the quest tracker's headers:
        -- parchment, book, caption, head bar, hem line, only the title for minimal). On a light material the title is dark; the
        -- client's colour of the title comes back with another design. The raised surface of the bar gives way to a material.
        local bar = r.own.bar
        if plate then
            -- a plate has no bar body and no head line; the bar stays as the anchor of the close symbol
            if bar.head then
                Kit.FamilyHeadOff(bar.host, true)
                bar.head = nil
            end
            bar.panel:SetBodyShown(false)
            r.closeInk = nil
            if r.own.close then
                r.own.close.ink = nil
                paintClose(r.own.close, r.own.close.hot)
            end
        elseif not bar.head then
            bar.head = true
            local tr, tg, tb
            if type(title) == "table" and type(title.GetTextColor) == "function" then
                tr, tg, tb = title:GetTextColor()
            end
            -- the title has the size of the heads in the units of the bar (a root unit host), whatever scale the window has
            Kit.FamilyHeadTrack(bar.host, { text = title, clearRight = Kit.HEAD.clear, lift = seated and 0 or nil, seated = seated,
                size = r.fonts[title] and Kit.HEAD.title or nil,
                reset = function(text)
                    if type(tr) == "number" and type(tg) == "number" and type(tb) == "number" then
                        text:SetTextColor(tr, tg, tb)
                    end
                end,
                after = function(kind, ink)
                    bar.panel:SetBodyShown(kind ~= "material")
                    -- the close symbol takes the dark ink of a light material, like the title
                    r.closeInk = kind == "material" and ink or nil
                    local close = r.own.close
                    if close then
                        close.ink = r.closeInk
                        paintClose(close, close.hot)
                    end
                end })
        end
        return true, r.foot
    end

    -- The foot a window was given by Window.Shell (opts.foot), 0 without one: the height the wells keep above its lower edge.
    function Window.Foot(frame)
        local r = state[frame]
        return r and r.foot or 0
    end

    local ORNAMENT_SKIP = { Button = true, CheckButton = true, EditBox = true, Slider = true, ScrollFrame = true, StatusBar = true }

    local function hasText(frame)
        local found = false
        if type(frame.GetRegions) == "function" then
            for _, region in ipairs({ frame:GetRegions() }) do
                if type(region) == "table" and type(region.GetObjectType) == "function" and region:GetObjectType() == "FontString" then
                    found = true
                end
            end
        end
        return found
    end

    -- The decoration of a host: the frames it carries under a key (a divider bar, a head stone) give up their texture regions. A
    -- list (it has a scroll box or bar), a button, a frame with text and every frame in `keep` stay, as does anything that is not
    -- a child of the host; a child without a key is not looked at.
    local function ornament(r, host, keep)
        for _, value in pairs(host) do
            if isFrame(value) and value ~= host and not (keep and keep[value]) and type(value.GetObjectType) == "function"
                and not ORNAMENT_SKIP[value:GetObjectType()] and type(value.GetParent) == "function" and value:GetParent() == host
                and value.ScrollBox == nil and value.ScrollBar == nil and value.ScrollTarget == nil and not hasText(value) then
                fade(r, value, false)
            end
        end
    end

    -- A soft dark edge inside a host (four gradient strips on its own frame, behind the content). Without gradients in the client
    -- nothing is drawn.
    local VIGNETTE_SIZE, VIGNETTE_ALPHA = 28, 0.5
    local VIGNETTE_EDGES = {
        { "HORIZONTAL", "TOPLEFT", "BOTTOMLEFT", true, true },
        { "HORIZONTAL", "TOPRIGHT", "BOTTOMRIGHT", true, false },
        { "VERTICAL", "TOPLEFT", "TOPRIGHT", false, false },
        { "VERTICAL", "BOTTOMLEFT", "BOTTOMRIGHT", false, true },
    }

    local function vignette(own, relative)
        if not own.vignette then
            if type(_G.CreateColor) ~= "function" then
                return
            end
            local parts = {}
            local size = Kit.Px(own.host, VIGNETTE_SIZE)
            for _, e in ipairs(VIGNETTE_EDGES) do
                local t = own.host:CreateTexture(nil, "ARTWORK")
                if type(t.SetGradient) ~= "function" then
                    return
                end
                t:SetPoint(e[2], relative, e[2], 0, 0)
                t:SetPoint(e[3], relative, e[3], 0, 0)
                if e[1] == "HORIZONTAL" then
                    t:SetWidth(size)
                else
                    t:SetHeight(size)
                end
                t:SetColorTexture(1, 1, 1, 1)
                local dark, clear = _G.CreateColor(0, 0, 0, VIGNETTE_ALPHA), _G.CreateColor(0, 0, 0, 0)
                if e[5] then
                    t:SetGradient(e[1], dark, clear)
                else
                    t:SetGradient(e[1], clear, dark)
                end
                parts[#parts + 1] = t
            end
            own.vignette = parts
        end
        for _, t in ipairs(own.vignette) do
            t:Show()
        end
    end

    -- An area host of a window: its art gone, an own surface on it (`inset` units inside its edges, `surface` "bg" by default).
    -- opts: inset, surface, deep (the art of its child frames too), art (more keys), level, relative (the frame whose edges the
    -- surface lies on, the host by default: a host larger than the window it sits in), ornament (the frames it carries under a key
    -- give up their decoration; keep: a set of frames that stay), vignette (a dark soft edge on the surface).
    function Window.Pane(host, opts)
        if not isFrame(host) then
            return false
        end
        opts = opts or {}
        local r = rec(host)
        turnOn(r)
        fade(r, host, opts.deep)
        for _, key in ipairs(opts.art or {}) do
            fade(r, host[key], true)
        end
        if opts.ornament then
            ornament(r, host, opts.keep)
        end
        local face = behind(r, "pane", host, { surface = opts.surface or "bg", pad = -(opts.inset or 0), level = opts.level,
            relative = opts.relative })
        if not face then
            later(r, "pane", function()
                Window.Pane(host, opts)
            end)
            return false
        end
        if opts.vignette then
            vignette(face, opts.relative or host)
        end
        return true
    end

    -- Tabs ----------------------------------------------------------------------------------------------------------------------

    local function selected(tab)
        local nav = navOf[tab]
        if nav and nav.checked and type(tab.GetChecked) == "function" then
            return tab:GetChecked() == true -- check buttons: the client's SetChecked is the choice
        end
        local mark = nav and nav.texture and tab[nav.texture]
        if type(mark) == "table" and type(mark.IsShown) == "function" then
            return mark:IsShown() == true -- the client's own mark of the chosen tab (side tabs)
        end
        if tab.isSelected == true then
            return true
        end
        local system = type(tab.GetParent) == "function" and tab:GetParent() or nil
        if type(system) == "table" and system.selectedTabID ~= nil and system.selectedTabID == tab.tabID then
            return true
        end
        -- the disabled tab marks the shown page only on the client's PanelTemplates frames (they carry selectedTab)
        return type(system) == "table" and system.selectedTab ~= nil and type(tab.IsEnabled) == "function"
            and tab:IsEnabled() == false
    end

    -- The corner mark of a family (params.activeNotch: a file, or { texture, area = "right" }) on `frame`: the quarter at `corner`
    -- ("BOTTOMRIGHT", the way the art is drawn, by default; the other corners mirror it), or the right half for `area = "right"`.
    local function placeNotch(tex, frame, spec, corner)
        local file, right
        if type(spec) == "table" then
            file, right = spec.texture, spec.area == "right"
        else
            file = spec
        end
        if type(file) ~= "string" then
            tex:Hide()
            return
        end
        corner = corner or "BOTTOMRIGHT"
        local top, left = corner:find("TOP", 1, true) ~= nil, corner:find("LEFT", 1, true) ~= nil
        tex:ClearAllPoints()
        if right then
            tex:SetPoint("TOPLEFT", frame, "TOP", 0, 0)
            tex:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
            tex:SetTexCoord(0, 1, 0, 1)
        else
            tex:SetPoint("TOPLEFT", frame, top and (left and "TOPLEFT" or "TOP") or (left and "LEFT" or "CENTER"), 0, 0)
            tex:SetPoint("BOTTOMRIGHT", frame, top and (left and "CENTER" or "RIGHT") or (left and "BOTTOM" or "BOTTOMRIGHT"), 0, 0)
            tex:SetTexCoord(left and 1 or 0, left and 0 or 1, top and 1 or 0, top and 0 or 1)
        end
        tex:SetTexture(file)
        tex:Show()
    end

    -- The tile of a tab (nav.tile): the icon dim at rest, bright under the mouse and when chosen, the edge in the accent while
    -- hovered, the form of the family over it (the action buttons' ns.AB.ShapeSpec / PaintShape) and the gold corner of the family
    -- on the chosen one.
    local function paintTile(tab, r, own, on)
        local lit = on or own.hot == true
        local icon = tab[own.tile.icon or "Icon"]
        if isFrame(icon) then
            tint(r, icon, lit and 1 or M.tileRest)
        end
        local ar, ag, ab = D.color("accent")
        for _, side in ipairs(SIDES) do
            own.edges.Color(side, { ar, ag, ab, 1 })
        end
        own.edges.Show(own.hot == true)
        local AB = ns.AB
        local view = Kit.FamilyView()
        if type(AB) == "table" and type(AB.PaintShape) == "function" and type(AB.ShapeSpec) == "function" then
            local size = C.plain(own.over:GetWidth())
            AB.PaintShape(own.shape, own.over, AB.ShapeSpec(view), type(size) == "number" and size or 0)
        end
        placeNotch(own.notch, own.over, on and view and view.params and view.params.activeNotch or nil, own.tile.notch)
    end

    local function paintTab(tab)
        local r = tabsOf[tab]
        local own = r and r.on and r.own["tab" .. tostring(tab)]
        if not own then
            return
        end
        font(r, type(tab.GetFontString) == "function" and tab:GetFontString() or tab.Text, "strong")
        local on = selected(tab)
        local ar, ag, ab = D.color("accent")
        own.line:SetColorTexture(ar, ag, ab, 1)
        own.line:SetShown(on)
        local nav = navOf[tab]
        if nav then
            -- one navigation: the chosen tab a little lighter with the accent edge, a disabled one dimmed
            local edge = type(nav.edge) == "function" and nav.edge(tab) or nav.edge
            if own.edge ~= (edge or "BOTTOM") then
                own.edge = edge or "BOTTOM"
                local px = Kit.Px(own.host, 2)
                own.line:ClearAllPoints()
                if own.edge == "LEFT" or own.edge == "RIGHT" then
                    own.line:SetPoint("TOP" .. own.edge, own.host, "TOP" .. own.edge, 0, 0)
                    own.line:SetPoint("BOTTOM" .. own.edge, own.host, "BOTTOM" .. own.edge, 0, 0)
                    own.line:SetWidth(px)
                else
                    own.line:SetPoint("BOTTOMLEFT", own.host, "BOTTOMLEFT", 0, 0)
                    own.line:SetPoint("BOTTOMRIGHT", own.host, "BOTTOMRIGHT", 0, 0)
                    own.line:SetHeight(px)
                end
            end
            if on then
                own.panel:SetColor(D.color("raised"))
            else
                own.panel:SetColor(nil, nil, nil)
            end
            local off = not on and type(tab.IsEnabled) == "function" and tab:IsEnabled() == false
            if not nav.checked then -- check tabs: the client dims a disabled one itself
                tint(r, nav.dim and tab[nav.dim] or (type(tab.GetFontString) == "function" and tab:GetFontString() or tab.Text),
                    off and 0.45 or nil)
            end
        end
        if own.tile then
            paintTile(tab, r, own, on)
        end
    end

    -- The tabs of one window (the argument of the client's call: the window, or one tab); all of them without an argument.
    local function repaintTabs(subject)
        if type(subject) ~= "table" then
            subject = nil
        end
        local only = subject and tabsOf[subject]
        for tab, r in pairs(tabsOf) do
            if not subject or tab == subject or (only and r == only) or r.frame == subject
                or (type(tab.GetParent) == "function" and tab:GetParent() == subject) then
                paintTab(tab)
            end
        end
    end

    local hover   -- defined with the flat controls below; the tabs use it too

    local function tabList(source)
        if isFrame(source) and type(source.GetChildren) == "function" then
            local list = {}
            for _, child in ipairs(childrenOf(source)) do
                if type(child.GetObjectType) == "function" and child:GetObjectType() == "Button" then
                    list[#list + 1] = child
                end
            end
            return list
        end
        return type(source) == "table" and source or {}
    end

    -- Flat tabs: the client's tab art gone, a flat block, the label Blizzard's own, the accent line under the selected one. `source`
    -- is a list of tab buttons or a TabSystem frame (its tabs are looked up again when the client sets or adds a tab); the
    -- selection is followed through PanelTemplates_SetTab / SelectTab / DeselectTab, TabSystem:SetTab / SetTabVisuallySelected and
    -- the tab's SetTabSelected. `owner` is the window the tabs belong to (the parent of the first tab by default).
    -- `nav` (optional, set by the character window only) makes the tabs one navigation: the chosen tab lighter, the accent edge on the
    -- side `nav.edge` ("BOTTOM" by default, or a function of the tab), a disabled tab dimmed. nav.texture: key of the client's mark of
    -- the chosen tab (it is shown for that tab), nav.art: more keys of art that go, nav.dim: key of the part that is dimmed (the label
    -- by default), nav.sweep = false: only the keys go, no region sweep (the tab carries its own symbol and effects), nav.follow: a list
    -- of { object, method } the client calls when the choice changes, nav.globals: a list of global function names it calls for that.
    -- nav.checked: the tabs are check buttons, the chosen one is the one that is checked (tab:GetChecked, followed through SetChecked);
    -- the client dims a disabled one itself, so no dimming here and its checked texture goes with the art.
    -- nav.tile (true, or { icon = key of the symbol ("Icon"), mask = key of its mask ("IconMask"), notch = corner of the gold mark
    -- ("BOTTOMRIGHT") }, with nav): a tile instead of the box with an edge: the symbol cropped like an action button's (without a
    -- mask), dim at rest, bright when hovered (edge in the accent) or chosen (accent edge on the side nav.edge and the gold corner of
    -- the family), and the form of the family over it where the action buttons have one. Only a symbol that shows its whole file is
    -- cropped; one the client cuts out of a sheet or an atlas (the equipment and title tabs above the stats) keeps its cut.
    function Window.Tabs(source, owner, nav)
        for _, tab in ipairs(tabList(source)) do
            if isFrame(tab) then
                local frame = owner or (isFrame(source) and source) or tab:GetParent() or tab
                local r = rec(frame)
                turnOn(r)
                tabsOf[tab] = r
                navOf[tab] = nav
                flat(r, tab)
                for _, key in ipairs(TAB_KEYS) do
                    track(r, tab[key])
                end
                for _, key in ipairs(nav and nav.art or {}) do
                    track(r, tab[key])
                end
                if nav and nav.checked and type(tab.GetCheckedTexture) == "function" then
                    track(r, tab:GetCheckedTexture())
                end
                local tile = nav and nav.tile and (type(nav.tile) == "table" and nav.tile or {}) or nil
                local tileIcon = tile and tab[tile.icon or "Icon"] or nil
                -- an icon tab (WoW Forever's spell book categories) shows its symbol: Icon and its mask stay
                if not (nav and nav.sweep == false) then
                    textureRegions(tab, function(region)
                        if region ~= tab.Icon and region ~= tab.IconMask and region ~= tileIcon then
                            track(r, region)
                        end
                    end)
                end
                if tile and isTexture(tileIcon) and not tab[tile.mask or "IconMask"] and wholeFile(r, tileIcon) then
                    coords(r, tileIcon, CROP)
                end
                local key = "tab" .. tostring(tab)
                local own = r.own[key]
                if not own then
                    if C.inCombat() then
                        later(r, "tabs:" .. tostring(source), function()
                            Window.Tabs(source, owner, nav)
                        end)
                    else
                        own = { frame = tab }
                        if tile then
                            -- no box with an edge; the edge, the form and the corner lie over the symbol (a frame above the tab)
                            own.host, own.panel = Kit.Host(tab, { surface = "bg", border = false })
                            own.tile = tile
                            own.over = Kit.Overlay(tab, { level = 1 })
                            own.edges = edgeLines(own.over, "OVERLAY")
                            own.shape = own.over:CreateTexture(nil, "ARTWORK", nil, 7)
                            own.notch = own.over:CreateTexture(nil, "OVERLAY", nil, 6)
                            own.line = own.over:CreateTexture(nil, "OVERLAY", nil, 2)
                            own.repaint = function()
                                paintTab(tab)
                            end
                        else
                            own.host, own.panel = Kit.Host(tab, { surface = "bg" })
                            own.line = own.host:CreateTexture(nil, "OVERLAY")
                        end
                        own.line:SetPoint("BOTTOMLEFT", own.host, "BOTTOMLEFT", 0, 0)
                        own.line:SetPoint("BOTTOMRIGHT", own.host, "BOTTOMRIGHT", 0, 0)
                        own.line:SetHeight(Kit.Px(own.host, 2))
                        D.register(own.line, function()
                            paintTab(tab)
                        end)
                        r.own[key] = own
                    end
                end
                if own then
                    own.host:Show()
                    if own.over then
                        own.over:Show()
                    end
                    hover(r, tab, own)
                    hookMethod(tab, "SetTabSelected", repaintTabs)
                    if nav then
                        local mark = nav.texture and tab[nav.texture]
                        for _, name in ipairs({ "Show", "Hide", "SetShown" }) do
                            hookMethod(mark, name, function()
                                paintTab(tab)
                            end)
                        end
                        for _, name in ipairs({ "UpdateSelectedTexture", "SetSelected", "Enable", "Disable", "SetEnabled" }) do
                            hookMethod(tab, name, function()
                                paintTab(tab)
                            end)
                        end
                        if nav.checked then
                            hookMethod(tab, "SetChecked", function()
                                paintTab(tab)
                            end)
                        end
                        for _, follow in ipairs(nav.follow or {}) do
                            hookMethod(follow[1], follow[2], function()
                                repaintTabs()
                            end)
                        end
                        for _, name in ipairs(nav.globals or {}) do
                            hookGlobal(name, function()
                                repaintTabs()
                            end)
                        end
                    end
                    paintTab(tab)
                end
            end
        end
        if isFrame(source) then
            local r = rec(owner or source)
            for _, name in ipairs({ "SetTab", "SetTabVisuallySelected", "AddTab" }) do
                hookMethod(source, name, function()
                    if r.on then
                        Window.Tabs(source, owner, nav)
                    end
                end)
            end
        end
        hookGlobal("PanelTemplates_SetTab", repaintTabs)
        hookGlobal("PanelTemplates_SelectTab", repaintTabs)
        hookGlobal("PanelTemplates_DeselectTab", repaintTabs)
        return true
    end

    -- Flat controls -------------------------------------------------------------------------------------------------------------

    local function paintHover(own, hot)
        if own.tile then
            own.hot = hot == true -- a tile shows the hover itself (paintTile)
            if own.repaint then
                own.repaint()
            end
            return
        end
        if hot then
            own.panel:SetBorderColor(D.color("accent"))
        else
            own.panel:SetBorderColor(nil)
        end
    end

    -- A control: its art gone (art(r)), an own flat surface behind it. nil while the surface cannot be made (combat): `again` then
    -- runs after combat.
    local function control(object, key, o, art, again)
        local r = rec(object)
        turnOn(r)
        art(r)
        local own = behind(r, key, object, o)
        if not own then
            later(r, "control:" .. key, again) -- the whole public call runs again, so what follows the surface is made too
            return nil
        end
        return r, own
    end

    hover = function(r, object, own)
        hookScript(object, "OnEnter", function()
            if r.on then
                paintHover(own, true)
            end
        end)
        hookScript(object, "OnLeave", function()
            if r.on then
                paintHover(own, false)
            end
        end)
    end

    -- A push button: the three-part art gone, a flat field, the label in the design font, the edge in the accent while hovered.
    function Window.Button(button)
        if not isFrame(button) then
            return false
        end
        local r, own = control(button, "button", { surface = "bg" }, function(rr)
            flat(rr, button)
        end, function()
            Window.Button(button)
        end)
        if not r then
            return false
        end
        font(r, type(button.GetFontString) == "function" and button:GetFontString() or button.Text, "strong")
        hover(r, button, own)
        return true
    end

    -- A search box: its frame art gone, a flat field, the typed text and the hint in the design font.
    function Window.Search(box)
        if not isFrame(box) then
            return false
        end
        local r = control(box, "search", { surface = "bg" }, function(rr)
            flat(rr, box)
            textureRegions(box, function(region)
                track(rr, region)
            end)
        end, function()
            Window.Search(box)
        end)
        if not r then
            return false
        end
        font(r, box, "body")
        font(r, box.Instructions, "body")
        return true
    end

    -- A drop-down: the frame and name art gone (its arrow stays), a flat field, the text in the design font.
    function Window.Dropdown(dd)
        if not isFrame(dd) then
            return false
        end
        local r, own = control(dd, "dropdown", { surface = "bg" }, function(rr)
            flat(rr, dd)
            local name = type(dd.GetName) == "function" and dd:GetName() or nil
            if name then
                for _, suffix in ipairs({ "Left", "Middle", "Right" }) do
                    track(rr, _G[name .. suffix])
                end
            end
            textureRegions(dd, function(region)
                if region ~= dd.Arrow and region ~= dd.Icon then
                    track(rr, region)
                end
            end)
        end, function()
            Window.Dropdown(dd)
        end)
        if not r then
            return false
        end
        font(r, dd.Text or (type(dd.GetFontString) == "function" and dd:GetFontString()), "strong")
        hover(r, dd, own)
        return true
    end

    local function paintNarrowThumb(own)
        local c = own.hot and "accent" or "lineStrong"
        local r, g, b = D.color(c)
        own.thumbFill:SetColorTexture(r, g, b, 1)
    end

    -- The narrow scroll bar (Window.Scroll, opts.narrow): a track of M.scrollbar in the middle of the client's bar, M.scrollInset
    -- from its ends, no edge; the thumb as wide, in the accent under the mouse.
    local function narrowScroll(r, bar, thumb, opts)
        local own = r.own.scrollN
        if not own then
            if C.inCombat() then
                later(r, "scrollN", function()
                    Window.Scroll(bar, opts)
                end)
                return false
            end
            own = {}
            own.host = CreateFrame("Frame", nil, bar)
            own.host:EnableMouse(false)
            own.host:SetFrameLevel(bar:GetFrameLevel() + 1)
            Kit.Follow(own.host, bar)
            own.host:SetPoint("TOP", bar, "TOP", 0, -M.scrollInset)
            own.host:SetPoint("BOTTOM", bar, "BOTTOM", 0, M.scrollInset)
            own.host:SetWidth(M.scrollbar)
            own.fill = own.host:CreateTexture(nil, "BACKGROUND")
            own.fill:SetAllPoints(own.host)
            D.register(own.fill, function()
                local lr, lg, lb = D.color("line")
                own.fill:SetColorTexture(lr, lg, lb, D.surfaceAlpha(0.6))
            end)
            r.own.scrollN = own
        end
        local lr, lg, lb = D.color("line")
        own.fill:SetColorTexture(lr, lg, lb, D.surfaceAlpha(0.6))
        own.host:Show()
        if isFrame(thumb) then
            local mark = r.own.thumbN
            if not mark then
                if C.inCombat() then
                    later(r, "thumbN", function()
                        Window.Scroll(bar, opts)
                    end)
                    return false
                end
                mark = {}
                mark.host = CreateFrame("Frame", nil, thumb)
                mark.host:EnableMouse(false)
                mark.host:SetFrameLevel(thumb:GetFrameLevel() + 1)
                Kit.Follow(mark.host, thumb)
                mark.host:SetPoint("TOP", thumb, "TOP", 0, 0)
                mark.host:SetPoint("BOTTOM", thumb, "BOTTOM", 0, 0)
                mark.host:SetWidth(M.scrollbar)
                mark.thumbFill = mark.host:CreateTexture(nil, "ARTWORK")
                mark.thumbFill:SetAllPoints(mark.host)
                D.register(mark.thumbFill, function()
                    paintNarrowThumb(mark)
                end)
                r.own.thumbN = mark
            end
            mark.host:Show()
            paintNarrowThumb(mark)
            hookScript(thumb, "OnEnter", function()
                if r.on and r.own.thumbN then
                    r.own.thumbN.hot = true
                    paintNarrowThumb(r.own.thumbN)
                end
            end)
            hookScript(thumb, "OnLeave", function()
                if r.on and r.own.thumbN then
                    r.own.thumbN.hot = false
                    paintNarrowThumb(r.own.thumbN)
                end
            end)
        end
        return true
    end

    -- A scroll bar: the track and thumb art gone, a thin track and a flat thumb that follow the client's frames. The arrow buttons
    -- keep working, only their art goes. opts.narrow = true: the narrow form (M.scrollbar wide, in the middle of the client's bar,
    -- `line` at 0.6 without an edge, M.scrollInset from the ends; the thumb `lineStrong`, `accent` under the mouse).
    function Window.Scroll(bar, opts)
        if not isFrame(bar) then
            return false
        end
        local trackFrame = bar.Track
        local thumb = isFrame(trackFrame) and trackFrame.Thumb or bar.Thumb
        local function art(rr)
            fade(rr, bar, false)
            fade(rr, trackFrame, false)
            fade(rr, thumb, true)
            for _, key in ipairs({ "Back", "Forward" }) do
                if isFrame(bar[key]) then
                    flat(rr, bar[key])
                    fade(rr, bar[key], true)
                end
            end
        end
        if type(opts) == "table" and opts.narrow == true then
            local nr = rec(bar)
            turnOn(nr)
            art(nr)
            return narrowScroll(nr, bar, thumb, opts)
        end
        local r = control(bar, "scroll", { surface = "bg", alpha = 0.5, level = 0 }, art, function()
            Window.Scroll(bar)
        end)
        if not r then
            return false
        end
        if isFrame(thumb) and not behind(r, "thumb", thumb, { surface = "raised", level = 0 }) then
            later(r, "thumb", function()
                Window.Scroll(bar)
            end)
            return false
        end
        return true
    end

    -- Item slots ----------------------------------------------------------------------------------------------------------------

    local MIN_TINT = 2                       -- Enum.ItemQuality.Uncommon: grey and white keep the line colour
    local readers = setmetatable({}, weak)   -- slot -> read(slot)
    local noLevel = setmetatable({}, weak)   -- slot -> true (shows no item level)
    local quiet = setmetatable({}, weak)     -- slot -> true (an empty slot shows its symbol muted)
    local QUIET_ALPHA = 0.45

    -- Paints one slot from what it holds now (never from an old state): the item level as the bags show it and the edge in the
    -- quality colour. Text, colour and alpha only (combat-safe).
    function Window.PaintSlot(slot)
        local r, read = state[slot], readers[slot]
        local own = r and r.on and r.own.slot
        if not own or not read then
            return false
        end
        local itemID, link, quality = read(slot)
        local level = not noLevel[slot] and C.ItemLevelOf(itemID, link) or nil
        if own.label then
            own.label:SetText(level and tostring(level) or "")
        end
        if own.shade then
            own.shade:SetShown(level ~= nil)
        end
        if quiet[slot] then
            tint(r, slot.icon or slot.Icon, itemID == nil and QUIET_ALPHA or nil)
        end
        local items = _G.C_Item
        if itemID ~= nil and type(quality) == "number" and quality >= MIN_TINT and type(items) == "table"
            and type(items.GetItemQualityColor) == "function" then
            local red, green, blue = items.GetItemQualityColor(quality)
            if type(red) == "number" and type(green) == "number" and type(blue) == "number" then
                own.panel:SetBorderColor(red, green, blue, 1)
                return true
            end
        end
        own.panel:SetBorderColor(nil)
        return true
    end

    local function paintSlotShape(own)
        local AB = ns.AB
        if own.shapeOver and own.shapeTex and type(AB) == "table" and type(AB.ShapeSpec) == "function"
            and type(AB.PaintShape) == "function" then
            local size = C.plain(own.shapeOver:GetWidth())
            AB.PaintShape(own.shapeTex, own.shapeOver, AB.ShapeSpec(Kit.FamilyView()), type(size) == "number" and size or 0)
        end
    end

    local function slotShape(r, slot, own, wanted)
        if wanted and not own.shapeOver then
            if C.inCombat() then
                return false
            end
            own.shapeOver = Kit.Overlay(slot, { level = 3 })
            own.shapeTex = own.shapeOver:CreateTexture(nil, "ARTWORK", nil, 7)
            D.register(own.shapeTex, function()
                paintSlotShape(own)
            end)
        end
        if own.shapeOver then
            own.shapeOver:SetShown(wanted)
            if wanted then
                paintSlotShape(own)
            end
            r.undos.shape = function()
                own.shapeOver:Hide()
            end
        end
        return true
    end

    -- An equipment slot (character window, inspection): the bronze frame, the button art and the quality ring gone (the client
    -- shows the ring again, so it is folded to a texel as well), the symbol cropped, a dark square behind it, an edge in the quality
    -- colour and the item level of the piece. `read(slot)` gives item id, link and quality of what the slot holds. Call it again
    -- after the client's own update of the slot.
    -- opts.level = false: no item level on this slot (the edge in the quality colour only). opts.normalIcon = true: the client
    -- shows the item as the button's normal texture (the send attachments of the mail), so that texture stays. opts.quiet = true: an
    -- empty slot shows its symbol muted. opts.contrast = true: the item level stands on a small dark field (only while it shows).
    -- opts.shape = true: the form of the design family over the slot, the one of the action buttons (ns.AB.ShapeSpec / PaintShape).
    function Window.Slot(slot, read, opts)
        if not isFrame(slot) or type(slot.GetID) ~= "function" or type(read) ~= "function" then
            return false
        end
        local r = rec(slot)
        turnOn(r)
        readers[slot] = read
        noLevel[slot] = type(opts) == "table" and opts.level == false or nil
        quiet[slot] = type(opts) == "table" and opts.quiet == true or nil
        fade(r, slot.BorderFrame, true)
        local normal = slot.NormalTexture
        if not isTexture(normal) and type(slot.GetNormalTexture) == "function" then
            normal = slot:GetNormalTexture()
        end
        if not (type(opts) == "table" and opts.normalIcon) and isTexture(normal) then
            Window.Discard(normal, slot)
        end
        if isTexture(slot.IconBorder) then
            Window.Discard(slot.IconBorder, slot)
        end
        if isTexture(slot.IconBorder) then
            Window.Texel(slot.IconBorder, slot)
        end
        local icon = slot.icon or slot.Icon
        if isTexture(icon) then
            coords(r, icon, CROP)
        end
        local own = behind(r, "slot", slot, { surface = "bg", pad = Kit.Px(slot, 1) })
        if not own then
            later(r, "slot", function()
                Window.Slot(slot, read, opts)
            end)
            return false
        end
        if not own.over and not noLevel[slot] then
            own.over, own.label = D.itemLevel(slot)
        end
        if type(opts) == "table" and opts.contrast and own.over and own.label and not own.shade then
            own.shade = own.over:CreateTexture(nil, "BACKGROUND")
            own.shade:SetPoint("TOPLEFT", own.label, "TOPLEFT", -2, 1)
            own.shade:SetPoint("BOTTOMRIGHT", own.label, "BOTTOMRIGHT", 2, -1)
            local function paintShade(t)
                local br, bg, bb = D.color("bg")
                t:SetColorTexture(br, bg, bb, 0.78)
            end
            D.register(own.shade, paintShade)
            paintShade(own.shade)
            own.shade:Hide()
        end
        if own.over then
            own.over:Show()
        end
        local wanted = type(opts) == "table" and opts.shape == true
        if not slotShape(r, slot, own, wanted) then
            later(r, "slotshape", function()
                Window.Slot(slot, read, opts)
            end)
        end
        Window.PaintSlot(slot)
        return true
    end

    -- Building blocks of the window designs ---------------------------------------------------------------------------------------
    -- Every block hands back its handle (or true) and gives everything back with Restore (own frames are hidden, the client's art, fonts,
    -- anchors and colours come back); it does nothing when a frame or region is missing; its own frames are made out of combat only
    -- (in combat the block waits for the end of it; showing, hiding, colours and text work in combat); it paints itself again when the
    -- design changes. Measures and fonts: Window.METRICS and Window.TYPE.

    -- Window.Well(owner, spec) -> handle | false
    -- A sunk surface of the window: `bg` without an edge, a bevel inside (top and left the dark groove colour of the family, bottom
    -- and right the light one; the family's params.divider, else black at 0.5 and `line`). It lies under the client's contents.
    --   spec.variants   { name = { tl = anchor, br = anchor } }: prepared surfaces, only one shows (an anchor is { relative, point,
    --                   x, y }: the corner of the surface on a point of an existing frame, in root units). Without it: spec.tl, spec.br
    --                   make the one variant "main".
    --   spec.use        the variant that shows first (the only one by default)
    --   spec.parent     the frame the surfaces are children of (the owner by default)
    --   spec.key        the name of the well on the owner (several wells: different keys)
    --   spec.surface    colour of the surface ("bg"), spec.level frame levels from the parent (-2: above a plate, under the contents)
    -- handle.Use(name | nil): shows that variant and hides the others (only Show / Hide: works in combat); handle.Frame(name): the
    -- surface frame; handle.Current(). A second call with the same key keeps the frames and shows the variant in use again.
    local function paintWellItem(item)
        local light, dark = groove()
        item.bevel.Color("top", dark)
        item.bevel.Color("left", dark)
        item.bevel.Color("bottom", light)
        item.bevel.Color("right", light)
    end

    function Window.Well(owner, spec)
        if not isFrame(owner) or type(spec) ~= "table" then
            return false
        end
        local variants = spec.variants or { main = { tl = spec.tl, br = spec.br } }
        local count = 0
        for _, v in pairs(variants) do
            count = count + 1
            if type(v) ~= "table" or not anchorOk(v.tl) or not anchorOk(v.br) then
                return false
            end
        end
        if count == 0 then
            return false
        end
        local parent = isFrame(spec.parent) and spec.parent or owner
        local r = rec(owner)
        turnOn(r)
        local key = "well:" .. tostring(spec.key or "well")
        local own = r.own[key]
        local missing = false
        for name in pairs(variants) do
            if not (own and own.frames[name]) then
                missing = true
            end
        end
        if missing and C.inCombat() then
            later(r, key, function()
                Window.Well(owner, spec)
            end)
            return false
        end
        if not own then
            own = { frames = {} }
            function own.Use(name)
                own.current = name
                for n, item in pairs(own.frames) do
                    item.host:SetShown(r.on and n == name)
                end
            end
            own.handle = { Use = own.Use, Frame = function(name)
                local item = own.frames[name]
                return item and item.host or nil
            end, Current = function()
                return own.current
            end }
            r.own[key] = own
        end
        for name, v in pairs(variants) do
            if not own.frames[name] then
                local f = rectFrame(parent, v.tl, v.br, spec.level or -2)
                local item = { host = f }
                item.panel = D.panel(f, { surface = spec.surface or "bg", border = false, shadow = false })
                item.bevel = edgeLines(f, "BORDER")
                D.register(f, function()
                    paintWellItem(item)
                end)
                paintWellItem(item)
                own.frames[name] = item
            end
        end
        r.undos[key] = function()
            for _, item in pairs(own.frames) do
                item.host:Hide()
            end
        end
        local use = spec.use
        if use == nil and own.current == nil and count == 1 then
            use = next(variants)
        end
        own.Use(use ~= nil and use or own.current)
        return own.handle
    end

    -- Window.Rule(owner, spec) -> frame | false
    -- A line of the window: kind "line" (1 px `line`), "groove" (2 px: the dark and the light groove colour of the family) or
    -- "accent" (2 px in the head colour of the family, params.header.color; the accent without one).
    --   spec.from, spec.to   anchors { relative, point, x, y }: the start (left / top) and the end (right / bottom) of the line
    --   spec.vertical        true: a vertical line (from top to bottom)
    --   spec.inset           shortens the line at both ends
    --   spec.key, spec.parent, spec.level (-1): as Window.Well
    local function paintRule(own)
        local px = Kit.Px(own.host, 1)
        local n = own.kind == "line" and 1 or 2
        local host, a, b = own.host, own.a, own.b
        if own.vertical then
            host:SetWidth(px * n)
        else
            host:SetHeight(px * n)
        end
        a:ClearAllPoints()
        b:ClearAllPoints()
        if own.kind == "groove" then
            local light, dark = groove()
            if own.vertical then
                a:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
                a:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", 0, 0)
                a:SetWidth(px)
                b:SetPoint("TOPRIGHT", host, "TOPRIGHT", 0, 0)
                b:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
                b:SetWidth(px)
            else
                a:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
                a:SetPoint("TOPRIGHT", host, "TOPRIGHT", 0, 0)
                a:SetHeight(px)
                b:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", 0, 0)
                b:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
                b:SetHeight(px)
            end
            a:SetColorTexture(dark[1], dark[2], dark[3], dark[4] or 1)
            b:SetColorTexture(light[1], light[2], light[3], light[4] or 1)
            b:Show()
        else
            a:SetAllPoints(host)
            if own.kind == "accent" then
                local c = ruleColor()
                a:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
            else
                local lr, lg, lb = D.color("line")
                a:SetColorTexture(lr, lg, lb, 1)
            end
            b:Hide()
        end
    end

    function Window.Rule(owner, spec)
        if not isFrame(owner) or type(spec) ~= "table" or not anchorOk(spec.from) or not anchorOk(spec.to) then
            return false
        end
        local parent = isFrame(spec.parent) and spec.parent or owner
        local r = rec(owner)
        turnOn(r)
        local key = "rule:" .. tostring(spec.key or "rule")
        local own = r.own[key]
        if not own then
            if C.inCombat() then
                later(r, key, function()
                    Window.Rule(owner, spec)
                end)
                return false
            end
            own = {}
            own.host = CreateFrame("Frame", nil, parent)
            own.host:EnableMouse(false)
            own.host:SetFrameLevel(math.max(parent:GetFrameLevel() + (spec.level or -1), 0))
            Kit.Follow(own.host, parent)
            own.a = own.host:CreateTexture(nil, "ARTWORK")
            own.b = own.host:CreateTexture(nil, "ARTWORK")
            D.register(own.host, function()
                paintRule(own)
            end)
            r.own[key] = own
        end
        own.kind = (spec.kind == "groove" or spec.kind == "accent") and spec.kind or "line"
        own.vertical = spec.vertical == true
        if not C.inCombat() then
            local inset = spec.inset or 0
            own.host:ClearAllPoints()
            if own.vertical then
                anchorAt(own.host, "TOPLEFT", spec.from, 0, -inset)
                anchorAt(own.host, "BOTTOMLEFT", spec.to, 0, inset)
            else
                anchorAt(own.host, "TOPLEFT", spec.from, inset, 0)
                anchorAt(own.host, "TOPRIGHT", spec.to, -inset, 0)
            end
        end
        own.host:Show()
        paintRule(own)
        return own.host
    end

    -- Window.Head(frame, spec) -> handle | false
    -- The identity head over the left column of a window of head = "plate": a mark, the client's title moved beside it, an own
    -- sub line and a rule. Everything at the measures of Window.METRICS from the top left of `frame`.
    --   spec.title    the client's title font string: moved (not in combat), set in TYPE.title and held in the text colour (the client
    --                 changes it per page; Restore gives back anchor, font and the colour it last set)
    --   spec.mark     { icon = name of the icon atlas } | { atlas = name } | { texture = file, coords = { l, r, t, b } } (a symbol);
    --                 its frame is a plain surface with an edge, the metal frame of the family where it has one (D.FamilyIconFrame)
    --   spec.rule     "full" (default: from the mark to the right edge, inset M.markX) | "column" (to spec.right) | false
    --   spec.right    anchor { relative, point, x, y } of the right end of the rule for "column" (y is -M.ruleY if left out: the
    --                 point must lie on the top edge of the window)
    --   spec.level    frame levels from `frame` (-1)
    -- handle.SetSub(text, r, g, b): the sub line (the muted colour without r, g, b); handle.SetMark(mark); handle.host, markHost,
    -- symbol, sub, rule: the frames and regions.
    local function paintHead(own, r)
        if not r.on then
            return
        end
        if type(D.FamilyIconFrame) == "function" then
            D.FamilyIconFrame(own.markHost)
        end
        local c = ruleColor()
        own.rule:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
        own.rule:SetHeight(Kit.Px(own.host, M.rule))
        local sc = own.subColor
        if sc then
            own.sub:SetTextColor(sc[1], sc[2], sc[3], 1)
        else
            own.sub:SetTextColor(D.color("muted"))
        end
        if own.title then
            paintHeld(own.title)
        end
    end

    local function setMark(own, m)
        if type(m) ~= "table" then
            own.symbol:Hide()
            return
        end
        own.symbol:SetVertexColor(1, 1, 1, 1)
        if m.icon and D.setIcon(own.symbol, m.icon) then
            own.symbol:Show()
        elseif m.atlas then
            own.symbol:SetAtlas(m.atlas)
            own.symbol:SetTexCoord(0, 1, 0, 1)
            own.symbol:Show()
        elseif m.texture then
            local c = m.coords or { 0, 1, 0, 1 }
            own.symbol:SetTexture(m.texture)
            own.symbol:SetTexCoord(c[1], c[2], c[3], c[4])
            own.symbol:Show()
        else
            own.symbol:Hide()
        end
    end

    function Window.Head(frame, spec)
        if not isFrame(frame) then
            return false
        end
        spec = spec or {}
        local r = rec(frame)
        turnOn(r)
        local own = r.own.head
        if not own then
            if C.inCombat() then
                later(r, "head", function()
                    Window.Head(frame, spec)
                end)
                return false
            end
            own = {}
            own.host = CreateFrame("Frame", nil, frame)
            own.host:EnableMouse(false)
            own.host:SetFrameLevel(math.max(frame:GetFrameLevel() + (spec.level or -1), 0))
            Kit.Follow(own.host, frame)
            own.host:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
            own.host:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
            own.host:SetHeight(M.head)
            own.markHost = CreateFrame("Frame", nil, own.host)
            own.markHost:EnableMouse(false)
            own.markHost:SetSize(M.mark, M.mark)
            own.markHost:SetPoint("TOPLEFT", own.host, "TOPLEFT", M.markX, -M.markY)
            own.panel = D.panel(own.markHost, { surface = "bg", shadow = false })
            own.symbol = own.markHost:CreateTexture(nil, "OVERLAY")
            own.symbol:SetPoint("TOPLEFT", own.markHost, "TOPLEFT", M.markInset, -M.markInset)
            own.symbol:SetPoint("BOTTOMRIGHT", own.markHost, "BOTTOMRIGHT", -M.markInset, M.markInset)
            own.sub = own.host:CreateFontString(nil, "OVERLAY")
            own.sub:SetPoint("LEFT", own.host, "TOPLEFT", M.nameX, -M.subY)
            own.sub:SetJustifyH("LEFT")
            own.rule = own.host:CreateTexture(nil, "ARTWORK")
            Window.Font(own.sub, "sub", frame)
            own.handle = { host = own.host, markHost = own.markHost, symbol = own.symbol, sub = own.sub, rule = own.rule,
                SetMark = function(m)
                    setMark(own, m)
                end,
                SetSub = function(text, cr, cg, cb)
                    own.subColor = type(cr) == "number" and type(cg) == "number" and type(cb) == "number" and { cr, cg, cb } or nil
                    own.sub:SetText(text or "")
                    paintHead(own, r)
                end }
            D.register(own.host, function()
                paintHead(own, r)
            end)
            r.own.head = own
        end
        own.host:Show()
        if type(spec.mark) == "table" then
            setMark(own, spec.mark)
        end
        local rule = spec.rule == nil and "full" or spec.rule
        own.rule:SetShown(rule ~= false)
        if not C.inCombat() then
            own.rule:ClearAllPoints()
            own.rule:SetPoint("TOPLEFT", own.host, "TOPLEFT", M.markX, -M.ruleY)
            if rule == "column" and anchorOk(spec.right) then
                local a = spec.right
                own.rule:SetPoint("TOPRIGHT", a[1], a[2] or "TOPRIGHT", a[3] or 0, a[4] or -M.ruleY)
            else
                own.rule:SetPoint("TOPRIGHT", own.host, "TOPRIGHT", -M.markX, -M.ruleY)
            end
        end
        local title = spec.title
        if isFrame(title) then
            own.title = title
            Window.Font(title, "title", frame)
            local function seat()
                Window.Move(title, frame, function(text)
                    text:ClearAllPoints()
                    text:SetPoint("LEFT", own.host, "TOPLEFT", M.nameX, -M.nameY)
                end)
            end
            if C.inCombat() then
                later(r, "headtitle", seat)
            else
                seat()
            end
            holdColor(r, title, "text")
        end
        paintHead(own, r)
        return own.handle
    end

    -- Window.Section(button, spec) / Window.Row(button, spec) -> handle | false
    -- A rubric head (Section) and a list row (Row) of a list the client builds from pooled frames (a ScrollBox): made once per
    -- frame (the same call for the same frame finds the same handle), then on every refill only handle.Paint(state) is called.
    --   spec.owner     the window the row belongs to (the button itself by default)
    --   spec.text      Section: the font string of the title (TYPE.section, TYPE.subsection for a sub rubric)
    --   spec.icon      Section: the client's fold symbol; it goes (alpha 0, Restore gives it back) while the state says collapsed or not
    --   spec.name, spec.value   Row: the font strings of the name (TYPE.row) and of the value (TYPE.value); the colours stay the client's
    --   spec.highlight false: no tint under the mouse of its own (the caller gives state.hover); else raised at 0.5 in the highlight layer
    -- handle.Paint(state), state = { selected = bool (raised at 0.8 and a 2 px accent edge at the left), hover = bool (the tint, for
    -- callers without the highlight layer), collapsed = true | false | nil (Section: the glyph `right` | `down`; nil: the client's own
    -- symbol stays), sub = bool (Section: TYPE.subsection and the line inset by M.subIndent) }. Paint without a state repaints the last
    -- one; before the parts exist (combat) or after Restore it only remembers the state and returns false.
    local rowsOf = setmetatable({}, weak) -- button -> handle

    local function rowKey(button)
        return "row:" .. tostring(button)
    end

    local function paintRow(h, st)
        if type(st) == "table" then
            h.state = st
        end
        local r, p, s = h.r, h.parts, h.state
        if not (r and r.on and p) then
            return false
        end
        r.undos[rowKey(h.button)] = h.undo
        local mode = s.selected and "selected" or (s.hover and "hover" or nil)
        p.tint:SetShown(mode ~= nil)
        p.edge:SetShown(mode == "selected")
        if mode then
            local cr, cg, cb = D.color("raised")
            p.tint:SetColorTexture(cr, cg, cb, mode == "selected" and M.rowSelect or M.rowHover)
        end
        if mode == "selected" then
            local ar, ag, ab = D.color("accent")
            p.edge:SetColorTexture(ar, ag, ab, 1)
            p.edge:SetWidth(Kit.Px(h.button, M.accentEdge))
        end
        if p.hover then
            local cr, cg, cb = D.color("raised")
            p.hover:SetColorTexture(cr, cg, cb, M.rowHover)
        end
        if h.kind == "section" then
            local sub = s.sub == true
            Window.Font(h.spec.text, sub and "subsection" or "section", h.owner)
            local inset = (M.rowIndent + (sub and M.subIndent or 0)) * Kit.Scale(h.button)
            p.line:ClearAllPoints()
            p.line:SetPoint("BOTTOMLEFT", h.button, "BOTTOMLEFT", inset, 0)
            p.line:SetPoint("BOTTOMRIGHT", h.button, "BOTTOMRIGHT", -M.rowIndent * Kit.Scale(h.button), 0)
            p.line:SetHeight(Kit.Px(h.button, 1))
            local lr, lg, lb = D.color("line")
            p.line:SetColorTexture(lr, lg, lb, 1)
            local known = type(s.collapsed) == "boolean"
            local icon = h.spec.icon
            if isFrame(icon) then
                tint(r, icon, known and 0 or nil)
            end
            p.glyph:SetShown(known)
            if known then
                D.setIcon(p.glyph, s.collapsed and "right" or "down")
                local gs = M.glyph * Kit.Scale(h.button)
                p.glyph:SetSize(gs, gs)
                p.glyph:SetVertexColor(D.color(h.hot and "text" or "muted"))
            end
        end
        return true
    end

    local function listRow(kind, button, spec)
        if not isFrame(button) or type(button.CreateTexture) ~= "function" then
            return false
        end
        spec = spec or {}
        local owner = isFrame(spec.owner) and spec.owner or button
        local r = rec(owner)
        turnOn(r)
        local h = rowsOf[button]
        if not h then
            h = { button = button, kind = kind, state = {} }
            h.Paint = function(st)
                return paintRow(h, st)
            end
            h.undo = function()
                local p = h.parts
                if p then
                    for _, t in pairs(p) do
                        t:Hide()
                    end
                end
            end
            rowsOf[button] = h
        end
        h.r, h.spec, h.owner = r, spec, owner
        if kind == "row" then
            Window.Font(spec.name, "row", owner)
            Window.Font(spec.value, "value", owner)
        end
        if not h.parts then
            if C.inCombat() then
                later(r, rowKey(button), function()
                    listRow(kind, button, spec)
                end)
                return h
            end
            local p = {}
            p.tint = button:CreateTexture(nil, "BACKGROUND")
            p.tint:SetAllPoints(button)
            p.edge = button:CreateTexture(nil, "BACKGROUND", nil, 1)
            p.edge:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)
            p.edge:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
            if spec.highlight ~= false then
                p.hover = button:CreateTexture(nil, "HIGHLIGHT")
                p.hover:SetAllPoints(button)
            end
            if kind == "section" then
                p.line = button:CreateTexture(nil, "ARTWORK")
                p.glyph = button:CreateTexture(nil, "OVERLAY")
                if isFrame(spec.icon) then
                    p.glyph:SetPoint("CENTER", spec.icon, "CENTER", 0, 0)
                else
                    p.glyph:SetPoint("RIGHT", button, "RIGHT", -M.rowIndent, 0)
                end
                hookScript(button, "OnEnter", function()
                    local hh = rowsOf[button]
                    if hh then
                        hh.hot = true
                        paintRow(hh)
                    end
                end)
                hookScript(button, "OnLeave", function()
                    local hh = rowsOf[button]
                    if hh then
                        hh.hot = false
                        paintRow(hh)
                    end
                end)
            end
            D.register(p.tint, function()
                paintRow(h)
            end)
            h.parts = p
        end
        r.undos[rowKey(button)] = h.undo
        paintRow(h)
        return h
    end

    function Window.Section(button, spec)
        return listRow("section", button, spec)
    end

    function Window.Row(button, spec)
        return listRow("row", button, spec)
    end

    -- Window.Bar(statusbar, spec) -> handle | false
    -- A progress bar: its track as wide as the fill area and as high as the fill, darker than the surface under it (black at M.track)
    -- with an edge `lineStrong`, so the end of the bar shows at every value; a one pixel bevel (black at 0.5) inside at the top, a gloss
    -- over the fill, the text in TYPE.bar with a thin outline. The fill's colour and texture stay the client's.
    --   spec.owner   the window (the bar by default)     spec.text   the text font string (bar.Text)
    --   spec.fill    the fill texture (bar.Fill, else the status bar texture): the gloss lies on it, the track takes its height
    --   spec.area    the frame the track lies on (bar.FillArea, else the bar)     spec.art   regions of the client's track art that go
    -- handle.host: the track, handle.gloss: the gloss texture.

    -- The client's fill area is as high as the whole bar, the fill is a band in its middle: the track takes the height of the fill.
    -- Without a measured fill it keeps the corners of the area. An own frame; out of combat only.
    local function seatBar(own)
        local fill, host = own.fill, own.host
        if C.inCombat() or not isFrame(fill) or type(fill.GetHeight) ~= "function" then
            return
        end
        local height, scale = C.plain(fill:GetHeight()), host:GetScale()
        if type(height) ~= "number" or height <= 0 or type(scale) ~= "number" or scale <= 0 then
            return
        end
        host:ClearAllPoints()
        host:SetPoint("LEFT", own.area, "LEFT", 0, 0)
        host:SetPoint("RIGHT", own.area, "RIGHT", 0, 0)
        host:SetHeight(height / scale)
    end

    local function paintBar(own)
        local br, bg, bb = D.color("black")
        local px = Kit.Px(own.host, 1)
        own.panel:SetColor(br, bg, bb, M.track)
        own.panel:SetBorderColor(D.color("lineStrong"))
        own.bevel:SetColorTexture(br, bg, bb, 0.5)
        own.bevel:ClearAllPoints()
        own.bevel:SetPoint("TOPLEFT", own.host, "TOPLEFT", px, -px)
        own.bevel:SetPoint("TOPRIGHT", own.host, "TOPRIGHT", -px, -px)
        own.bevel:SetHeight(px)
        if own.gloss then
            own.gloss:SetVertexColor(1, 1, 1, M.gloss)
        end
        seatBar(own)
    end

    function Window.Bar(bar, spec)
        if not isFrame(bar) then
            return false
        end
        spec = spec or {}
        local owner = isFrame(spec.owner) and spec.owner or bar
        local r = rec(owner)
        turnOn(r)
        for _, region in ipairs(spec.art or {}) do
            fade(r, region, false)
        end
        local text = spec.text or bar.Text
        if type(text) == "table" then
            Window.Font(text, "bar", owner, Kit.Flags("thin"))
        end
        local key = "bar:" .. tostring(bar)
        local own = r.own[key]
        if not own then
            if C.inCombat() then
                later(r, key, function()
                    Window.Bar(bar, spec)
                end)
                return false
            end
            own = {}
            local area = isFrame(spec.area) and spec.area or (isFrame(bar.FillArea) and bar.FillArea or bar)
            own.host, own.panel = Kit.Host(bar, { surface = "bg", level = -1, relative = area })
            own.bevel = own.host:CreateTexture(nil, "BORDER", nil, 1)
            local fill = spec.fill or bar.Fill
            if not isFrame(fill) and type(bar.GetStatusBarTexture) == "function" then
                fill = bar:GetStatusBarTexture()
            end
            own.area, own.fill = area, isFrame(fill) and fill or nil
            if isFrame(fill) then
                own.gloss = bar:CreateTexture(nil, "OVERLAY", nil, 1)
                own.gloss:SetPoint("TOPLEFT", fill, "TOPLEFT", 0, 0)
                own.gloss:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", 0, 0)
                own.gloss:SetTexture(D.tex.BarSoft)
                if type(own.gloss.SetBlendMode) == "function" then
                    own.gloss:SetBlendMode("ADD")
                end
            end
            D.register(own.host, function()
                paintBar(own)
            end)
            r.own[key] = own
        end
        own.host:Show()
        if own.gloss then
            own.gloss:Show()
        end
        paintBar(own)
        r.undos[key] = function()
            if own.gloss then
                own.gloss:Hide()
            end
        end
        return own
    end

    -- Window.Check(checkbutton, spec) -> true | false
    -- A check box: the client's box art and check mark gone, a field M.check square (`bg`, edge `line`) over the box and the tick
    -- `check` in the accent; disabled at 0.45; the label in TYPE.check. The state follows the client's box (GetChecked, SetChecked,
    -- Enable / Disable, a click); nothing is written into the client's tables.
    --   spec.box     the region the field is centred on (the normal texture, else the button)
    --   spec.label   the label font string (button.Text, GetFontString, the global "<name>Text")     spec.owner   the window
    local checksOf = setmetatable({}, weak) -- button -> { r, own, label }

    local function paintCheck(h)
        local button, own, r = h.button, h.own, h.r
        if not (r.on and own) then
            return
        end
        local checked = type(button.GetChecked) == "function" and button:GetChecked() == true
        own.glyph:SetShown(checked)
        local ar, ag, ab = D.color("accent")
        own.glyph:SetVertexColor(ar, ag, ab, 1)
        local enabled = type(button.IsEnabled) ~= "function" or button:IsEnabled() ~= false
        own.frame:SetAlpha(enabled and 1 or M.lockedAlpha)
        if isFrame(h.label) then
            tint(r, h.label, (not enabled) and M.lockedAlpha or nil)
        end
    end

    local function labelOf(button, spec)
        if type(spec.label) == "table" then
            return spec.label
        end
        if type(button.GetFontString) == "function" then
            local fs = button:GetFontString()
            if fs then
                return fs
            end
        end
        if type(button.Text) == "table" then
            return button.Text
        end
        local name = type(button.GetName) == "function" and button:GetName() or nil
        return name and _G[name .. "Text"] or nil
    end

    function Window.Check(button, spec)
        if not isFrame(button) or type(button.GetChecked) ~= "function" then
            return false
        end
        spec = spec or {}
        local owner = isFrame(spec.owner) and spec.owner or button
        local r = rec(owner)
        turnOn(r)
        flat(r, button)
        for _, getter in ipairs({ "GetCheckedTexture", "GetDisabledCheckedTexture" }) do
            if type(button[getter]) == "function" then
                track(r, button[getter](button))
            end
        end
        local label = labelOf(button, spec)
        if isFrame(label) then
            Window.Font(label, "check", owner)
        end
        local key = "check:" .. tostring(button)
        local own = r.own[key]
        if not own then
            if C.inCombat() then
                later(r, key, function()
                    Window.Check(button, spec)
                end)
                return false
            end
            local box = isFrame(spec.box) and spec.box or nil
            if not box and type(button.GetNormalTexture) == "function" then
                box = button:GetNormalTexture()
            end
            own = {}
            own.frame = CreateFrame("Frame", nil, button)
            own.host = own.frame
            own.frame:EnableMouse(false)
            own.frame:SetFrameLevel(button:GetFrameLevel() + 1)
            Kit.Follow(own.frame, button)
            own.frame:SetSize(M.check, M.check)
            own.frame:SetPoint("CENTER", isFrame(box) and box or button, "CENTER", 0, 0)
            own.panel = D.panel(own.frame, { surface = "bg", shadow = false })
            own.glyph = own.frame:CreateTexture(nil, "OVERLAY")
            D.setIcon(own.glyph, "check")
            own.glyph:SetSize(M.checkGlyph, M.checkGlyph)
            own.glyph:SetPoint("CENTER", own.frame, "CENTER", 0, 0)
            r.own[key] = own
        end
        local h = checksOf[button]
        if not h then
            h = { button = button }
            checksOf[button] = h
            D.register(own.frame, function()
                paintCheck(h)
            end)
            for _, method in ipairs({ "SetChecked", "Enable", "Disable", "SetEnabled" }) do
                hookMethod(button, method, function()
                    paintCheck(h)
                end)
            end
            for _, script in ipairs({ "OnClick", "OnShow" }) do
                hookScript(button, script, function()
                    paintCheck(h)
                end)
            end
        end
        h.r, h.own, h.label = r, own, label
        own.frame:Show()
        paintCheck(h)
        return true
    end

    -- Window.Empty(owner, spec) -> true | false
    -- The empty state of a list: the client's own text (spec.text, a font string; no text of ours) in TYPE.empty and `muted` (held
    -- against the client's colour changes), a symbol M.emptyGlyph large at M.emptyAlpha above it. The symbol shows while the text does.
    --   spec.icon   name in the icon atlas ("zenial")
    local function paintEmpty(own, r)
        if r.on and own then
            own.over:SetShown(type(own.text.IsShown) ~= "function" or own.text:IsShown() == true)
            own.glyph:SetVertexColor(D.color("text"))
            own.glyph:SetAlpha(M.emptyAlpha)
        end
    end

    function Window.Empty(owner, spec)
        if not isFrame(owner) or type(spec) ~= "table" or not isFrame(spec.text) then
            return false
        end
        local r = rec(owner)
        turnOn(r)
        Window.Font(spec.text, "empty", owner)
        holdColor(r, spec.text, "muted")
        local key = "empty:" .. tostring(spec.text)
        local own = r.own[key]
        if not own then
            if C.inCombat() then
                later(r, key, function()
                    Window.Empty(owner, spec)
                end)
                return false
            end
            own = { text = spec.text }
            own.over = Kit.Overlay(owner, { level = 1 })
            own.host = own.over
            own.glyph = own.over:CreateTexture(nil, "ARTWORK")
            own.glyph:SetSize(M.emptyGlyph, M.emptyGlyph)
            own.glyph:SetPoint("BOTTOM", spec.text, "TOP", 0, M.emptyGap)
            D.register(own.over, function()
                paintEmpty(own, r)
            end)
            for _, method in ipairs({ "Show", "Hide", "SetShown" }) do
                hookMethod(spec.text, method, function()
                    paintEmpty(own, r)
                end)
            end
            r.own[key] = own
        end
        D.setIcon(own.glyph, spec.icon or "zenial")
        own.over:Show()
        paintEmpty(own, r)
        return true
    end

    -- Window.IconButton(button, spec) -> true | false
    -- A small tool button: the client's art of the button gone, a tile M.modelButton square (`bg` at 0.6, no edge; the edge in the
    -- accent under the mouse) with the symbol `spec.icon` (icon atlas) over the middle of the button, `muted`, `text` under the mouse.
    -- Click, scripts and tooltip stay the client's.   spec.owner: the window (the button by default)
    local function paintIconButton(own)
        if own.hot then
            own.panel:SetBorderColor(D.color("accent"))
        else
            own.panel:SetBorderColor(0, 0, 0, 0)
        end
        own.glyph:SetVertexColor(D.color(own.hot and "text" or "muted"))
    end

    function Window.IconButton(button, spec)
        if not isFrame(button) or type(spec) ~= "table" then
            return false
        end
        local owner = isFrame(spec.owner) and spec.owner or button
        local r = rec(owner)
        turnOn(r)
        local key = "iconbutton:" .. tostring(button)
        local own = r.own[key]
        if not own then
            stripClose(r, button)
            if C.inCombat() then
                later(r, key, function()
                    Window.IconButton(button, spec)
                end)
                return false
            end
            own = {}
            own.frame = CreateFrame("Frame", nil, button)
            own.host = own.frame
            own.frame:EnableMouse(false)
            own.frame:SetFrameLevel(button:GetFrameLevel() + 1)
            Kit.Follow(own.frame, button)
            own.frame:SetSize(M.modelButton, M.modelButton)
            own.frame:SetPoint("CENTER", button, "CENTER", 0, 0)
            own.panel = D.panel(own.frame, { surface = "bg", alpha = 0.6, shadow = false })
            own.glyph = own.frame:CreateTexture(nil, "OVERLAY")
            own.glyph:SetSize(M.modelGlyph, M.modelGlyph)
            own.glyph:SetPoint("CENTER", own.frame, "CENTER", 0, 0)
            D.register(own.frame, function()
                paintIconButton(own)
            end)
            r.own[key] = own
        end
        stripClose(r, button, own)
        own.glyph:SetShown(D.setIcon(own.glyph, spec.icon) ~= false)
        own.frame:Show()
        paintIconButton(own)
        for _, method in ipairs(SWAPS) do
            hookMethod(button, method, function()
                local o = r.on and r.own[key]
                if o then
                    stripClose(r, button, o)
                end
            end)
        end
        hookScript(button, "OnEnter", function()
            local o = r.on and r.own[key]
            if o then
                o.hot = true
                paintIconButton(o)
            end
        end)
        hookScript(button, "OnLeave", function()
            local o = r.on and r.own[key]
            if o then
                o.hot = false
                paintIconButton(o)
            end
        end)
        return true
    end

    -- Text colour ---------------------------------------------------------------------------------------------------------------

    local DARK = 0.4                          -- a text whose brightest channel is below this was made for the parchment
    local lifts = {}                          -- owner -> { colors = text -> colour it had, lifted = text -> design colour given }

    local function near(a, b)
        return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 0.002
    end

    local function liftSet(owner)
        local set = lifts[owner]
        if not set then
            set = { colors = setmetatable({}, weak), lifted = setmetatable({}, weak) }
            lifts[owner] = set
        end
        return set
    end

    -- A text the client colours for the parchment (dark) is lifted to the design text colour; gold, red and the like stay. The colour
    -- it had is remembered once per owner (an area name). A secret colour leaves the text alone.
    function Window.Lift(text, owner)
        if type(text) ~= "table" or type(text.GetTextColor) ~= "function" or type(text.SetTextColor) ~= "function" then
            return false
        end
        local set = liftSet(owner)
        local r, g, b, a = text:GetTextColor()
        r, g, b = C.plain(r), C.plain(g), C.plain(b)
        if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
            return false
        end
        if math.max(r, g, b) < DARK then
            if not set.colors[text] then
                set.colors[text] = { r, g, b, C.plain(a) or 1 }
            end
            local tr, tg, tb = D.color("text")
            set.lifted[text] = { tr, tg, tb }
            text:SetTextColor(tr, tg, tb, 1)
            return true
        end
        local mine = set.lifted[text]
        if not (mine and near(r, mine[1]) and near(g, mine[2]) and near(b, mine[3])) then
            set.colors[text] = nil               -- the client coloured it itself since (gold, red): nothing to give back
            set.lifted[text] = nil
        end
        return false
    end

    -- Gives the colours back, only to the texts that still wear the design colour the owner set.
    function Window.Unlift(owner)
        local set = lifts[owner]
        if not set then
            return
        end
        for text, c in pairs(set.colors) do
            local mine = set.lifted[text]
            local r, g, b
            if mine and type(text.GetTextColor) == "function" then
                r, g, b = text:GetTextColor()
                r, g, b = C.plain(r), C.plain(g), C.plain(b)
            end
            if mine and near(r, mine[1]) and near(g, mine[2]) and near(b, mine[3]) then
                text:SetTextColor(c[1], c[2], c[3], c[4])
            end
        end
        lifts[owner] = nil
    end

    -- Lifts every font string of a frame and of the frames inside it (`depth` levels; 3 by default).
    function Window.LiftIn(frame, owner, depth)
        if type(frame) ~= "table" then
            return
        end
        if type(frame.GetRegions) == "function" then
            for _, region in ipairs({ frame:GetRegions() }) do
                if type(region) == "table" and type(region.GetObjectType) == "function" and region:GetObjectType() == "FontString" then
                    Window.Lift(region, owner)
                end
            end
        end
        local left = (depth or 3) - 1
        if left >= 0 and type(frame.GetChildren) == "function" then
            for _, child in ipairs({ frame:GetChildren() }) do
                Window.LiftIn(child, owner, left)
            end
        end
    end

    -- Restore, rehook -----------------------------------------------------------------------------------------------------------

    local function within(r, frame)
        local node = r.frame
        for _ = 1, 40 do
            if node == frame then
                return true
            end
            node = type(node) == "table" and type(node.GetParent) == "function" and node:GetParent() or nil
            if not node then
                return false
            end
        end
        return false
    end

    local function undo(r)
        r.on, r.restored = false, true
        r.discarded = {} -- first: the guard of Discard must not answer the restored alpha
        for region in pairs(r.arts) do
            Kit.RestoreArt(region)
        end
        for region, c in pairs(r.coords) do
            region:SetTexCoord(unpack(c, 1, c.n))
        end
        for region, list in pairs(r.points) do
            region:ClearAllPoints()
            for _, p in ipairs(list) do
                region:SetPoint(p[1], p[2], p[3], p[4], p[5])
            end
        end
        for object in pairs(r.fonts) do
            Kit.RestoreFont(object)
        end
        for _, own in pairs(r.own) do
            local shown = own.host or own.frame
            if own.host and own.head then
                Kit.FamilyHeadOff(own.host, true) -- the title gets its colour back, the head leaves the design
                own.head = nil
            end
            if own.host or own.icon then
                shown:Hide()
            end
            if own.over then
                own.over:Hide()
            end
            if own.label then
                own.label:SetText("")
            end
            if own.vignette then
                for _, t in ipairs(own.vignette) do
                    t:Hide()
                end
            end
            if own.panel then
                own.panel:SetBorderColor(nil)
                if tabsOf[own.frame] then
                    own.panel:SetColor(nil, nil, nil)
                end
            end
        end
        for region, a in pairs(r.alphas) do
            region:SetAlpha(a)
        end
        for _, fn in pairs(r.undos) do
            pcall(fn)
        end
        r.arts, r.coords, r.points, r.fonts, r.discarded, r.alphas, r.undos = {}, {}, {}, {}, {}, {}, {}
    end

    -- Gives back everything the engine did to the frame and to the frames below it (alpha, texture coordinates, anchors, fonts)
    -- and hides its own frames; they stay for the next pass.
    function Window.Restore(frame)
        for _, r in pairs(state) do
            if r.on and within(r, frame) then
                undo(r)
            end
        end
        return true
    end

    -- Runs fn when the window shows (OnShow, hooked once) and one frame later, one run per frame however often it is asked. A second
    -- call replaces fn. The pass stops with Restore.
    function Window.Rehook(frame, fn)
        if not isFrame(frame) or type(fn) ~= "function" then
            return false
        end
        local r = rec(frame)
        turnOn(r)
        r.rehook = fn
        local function schedule()
            if r.rehook and not r.restored then
                E.NextFrame("zui_window_rehook_" .. r.id, function()
                    if r.rehook and not r.restored then
                        guarded("rehook", r.rehook, frame)
                    end
                end)
            end
        end
        hookScript(frame, "OnShow", schedule)
        if type(frame.IsShown) == "function" and frame:IsShown() then
            schedule()
        end
        return true
    end
end
