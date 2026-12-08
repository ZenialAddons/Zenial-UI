local ADDON, ns = ...

local C, E, L = ns.C, ns.E, ns.L

-- Modules/Bags: the module "bags". OnEnable (out of combat) builds the bag window with one button per slot of the current
-- bags, then silences Blizzard's bag windows through ns.Blizz.Silence and hooks Blizzard's own open and close functions
-- after the fact (hooksecurefunc): the key bindings, the bag bar buttons, vendors, mail and trade keep running through
-- Blizzard's code, and the ZENIAL window follows from the hook. Blizzard's bag windows are hidden by re-parenting. When one
-- of them is open while the module starts, the take-over (hooks and silencing) waits until Blizzard has closed them; until
-- then Blizzard's bags work as before. Hide is called on a Blizzard bag window only through ns.Blizz.MarkHidden (silenced
-- and invisible, so no script runs) when the ZENIAL window closes outside Blizzard's flow (X, ESC).
-- The settings page is Pages.lua; the position of both windows is a layout item each (Window.lua).
-- The bank window is Bank.lua (its events are registered from OnEnable; it is made at the first bank visit).
-- There is no OnDisable: switching the module off takes a reload (like every module that silences Blizzard frames).
local Bags = ns.Bags
local Data, Window = Bags.Data, Bags.Window

local M = ns.Modules.New("bags", {
    title = L("Taschen", "Bags"),
    desc = L("Alle Taschen in einem Fenster im ZENIAL-Stil statt Blizzards Taschenfenster.",
        "All bags in one window in the ZENIAL style instead of Blizzard's bag window."),
    group = "interface",
    default = false,
    conflicts = { "BetterBags", "Baganator", "Bagnon", "AdiBags", "ArkInventory", "Sorted" },
    hints = { { addon = "ZenialUtility",
        text = L("Umschalt-Ziehen aus ZENIAL Utility verschiebt nur Blizzards Taschenfenster, das ZENIAL-Fenster verschiebst du im Layout-Editor.",
            "ZENIAL Utility's Shift-drag only moves Blizzard's bag window; move the ZENIAL window in the layout editor.") } },
})
Bags.Module = M

local win
local taken = false   -- hooks installed and Blizzard's bag windows silenced
local waiting = false -- a Blizzard bag window was open: the take-over waits for it to close
local blizzard = {}   -- Blizzard's bag windows that were silenced
local watched = {}    -- Blizzard's bag windows whose OnHide tells the waiting take-over

-- Opening and closing -----------------------------------------------------------------------------------------------------

-- Blizzard's functions call each other (ToggleAllBags opens or closes the backpack, OpenAllBags opens it); a post-hook of
-- the inner call runs before the one of the outer call. Every hook only records what it asks for, the last one (the
-- outermost call) wins, and one resolution per frame applies it.
local intent
local opener -- the frame that opened the window through OpenAllBags(frame); its CloseAllBags(frame) closes it again

local function allowed()
    local fn = _G.ContainerFrame_AllowedToOpenBags
    if type(fn) ~= "function" then
        return true
    end
    return C.call(fn) ~= false
end

local function resolve()
    local want = intent
    intent = nil
    if not (M.active and win) then
        return
    end
    if want == "toggle" then
        want = win:IsShown() and "close" or "open"
    end
    if want == "open" then
        if allowed() then
            win:Open()
        else
            opener = nil
        end
    elseif want == "close" then
        win:Close()
    end
    ns.Blizz.Retry()
end

local function wish(kind)
    if not (M.active and win) then
        return
    end
    intent = kind
    E.NextFrame("zui_bags_openclose", resolve)
end

local function onToggle()
    opener = nil
    wish("toggle")
end

local function onOpenFor(frame)
    if frame ~= nil and opener == nil and win and not win:IsShown() then
        opener = frame
    end
    wish("open")
end

local function onOpen()
    wish("open")
end

-- Blizzard closes only when the frame that opened the bags closes them (or without a frame).
local function onCloseFor(frame)
    if frame == nil or frame == opener then
        wish("close")
    end
end

-- Blizzard puts its bag windows under a full-screen frame and back (ContainerFrame_SetFullScreenFrame); the silenced ones go
-- back under the hidden parent.
local function reapply()
    ns.Blizz.Reapply()
    ns.Blizz.Retry()
end

local HOOKS = {
    { "ToggleAllBags", onToggle },
    { "ToggleBackpack", onToggle },
    { "ToggleBag", onToggle },
    { "OpenAllBags", onOpenFor },
    { "OpenAllBagsMatchingContext", onOpenFor },
    { "OpenBackpack", onOpen },
    { "OpenBag", onOpen },          -- a click on a loot alert
    { "CloseAllBags", onCloseFor },
    { "ContainerFrame_SetFullScreenFrame", reapply },
    { "ContainerFrame_ClearFullScreenFrame", reapply },
}

-- Each hook body runs under its own breaker: an error stays in the hook and never reaches Blizzard's caller.
local function hook()
    for i = 1, #HOOKS do
        local name, fn = HOOKS[i][1], HOOKS[i][2]
        if type(_G[name]) == "function" then
            local key = "bags.hook." .. name
            C.guard(key .. ".install", hooksecurefunc, name, function(...)
                C.guard(key, fn, ...)
            end)
        end
    end
end

-- Blizzard's combined backpack and the single bag windows (ContainerFrame1..N, the key ring is one of them).
local function bagFrames()
    local list = {}
    if type(_G.ContainerFrameCombinedBags) == "table" then
        list[1] = "ContainerFrameCombinedBags"
    end
    for i = 1, tonumber(_G.NUM_CONTAINER_FRAMES) or 13 do
        if type(_G["ContainerFrame" .. i]) == "table" then
            list[#list + 1] = "ContainerFrame" .. i
        end
    end
    return list
end

local function silence(names)
    for i = 1, #names do
        local frame = _G[names[i]]
        if ns.Blizz.Silence(frame, "bags.blizzard", { name = names[i], defer = true }) then
            blizzard[#blizzard + 1] = frame
        end
    end
end

-- The ZENIAL window closed: Blizzard's (invisible) bag windows are marked closed too, so Blizzard's bookkeeping
-- (IsAnyBagOpen, the ESC path through CloseAllBags) agrees. After Blizzard's own flow they are closed already.
local function markClosed()
    for i = 1, #blizzard do
        ns.Blizz.MarkHidden(blizzard[i])
    end
end

local takeOver

local function retake()
    E.AfterCombat("zui_bags_takeover", takeOver)
end

-- A Blizzard bag window closed while the take-over waits: try again in the next frame (after Blizzard's own code).
local function blizzardHidden()
    if waiting then
        E.NextFrame("zui_bags_takeover", retake)
    end
end

-- Hooks and silencing need Blizzard's bag code (Blizzard_UIPanels_Game); false when it is not there yet. While one of
-- Blizzard's bag windows is open nothing is taken over: its item buttons must not stay clickable behind the ZENIAL window.
function takeOver()
    if taken then
        return true
    end
    if type(_G.ContainerFrameCombinedBags) ~= "table" or type(_G.ToggleAllBags) ~= "function" then
        return false
    end
    if C.inCombat() then
        retake()
        return true
    end
    local names = bagFrames()
    local open = false
    for i = 1, #names do
        local frame = _G[names[i]]
        if type(frame.IsShown) == "function" and frame:IsShown() then
            open = true
        end
        if not watched[frame] and type(frame.HookScript) == "function" then
            watched[frame] = true
            C.guard("bags.watch", frame.HookScript, frame, "OnHide", blizzardHidden)
        end
    end
    if open then
        waiting = true
        return true
    end
    waiting = false
    taken = true
    hook()
    silence(names)
    return true
end

-- Events ------------------------------------------------------------------------------------------------------------------

-- The game flags the inventory it loads at login (and after /reload) as new. As Baganator does, what is in the bags then
-- counts as seen: its flags are removed at the start and for a few seconds after it, while the bags still arrive.
local SEEN_WINDOW = 5
local seenUntil = 0

local function forgetStartNew()
    local api = _G.C_NewItems
    if not (api and api.IsNewItem and api.RemoveNewItem) then
        return
    end
    local ids = Data.BagIDs()
    for i = 1, #ids do
        local bag = ids[i]
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            if api.IsNewItem(bag, slot) == true then
                api.RemoveNewItem(bag, slot)
            end
        end
    end
    Data.ForgetNew(ids)
end

local function starting()
    return GetTime() < seenUntil
end

local function enteringWorld(_, isLogin, isReload)
    if isLogin or isReload then
        seenUntil = GetTime() + SEEN_WINDOW
        forgetStartNew()
        win:MarkDirty(true)
    end
end

local function changed()
    if starting() then
        forgetStartNew()
    end
    win:MarkDirty()
end

local function containersChanged()
    if starting() then
        forgetStartNew()
    end
    win:MarkDirty(true)
end

local function bagChanged(_, bag)
    if starting() then
        forgetStartNew()
    end
    win:MarkBag(C.plain(bag))
end

local function lockChanged(_, bag, slot)
    win:UpdateSlot(C.plain(bag), C.plain(slot))
end

local function cooldowns()
    if win:IsShown() then
        E.NextFrame("zui_bags_cooldowns", win.updateCooldowns)
    end
end

local function money()
    if win:IsShown() then
        Bags.Bar.Money(win)
    end
end

-- The sort button is off in combat. At the start of a fight a closed window that still waits for its arrangement gets it now
-- (the last moment out of combat lockdown), so items that came in before the fight show when it opens in combat.
local function combat(event)
    if win:IsShown() then
        Bags.Bar.Paint(win)
    elseif event == "PLAYER_REGEN_DISABLED" then
        win:Prepare()
    end
end

-- The game blocked an action of ZenialUI while a bag window was being laid out in combat: from now on (this session) the
-- arrangement waits for the end of the fight again, as before. Logged for the diagnosis page.
local function blocked(_, addon, fn)
    if addon == ADDON and Bags.Window.inLayout then
        Bags.Window.inLayout = false
        if Bags.Window.combatLayout then
            Bags.Window.combatLayout = false
            C.LogFailure("bags.combatLayout", "blocked: " .. tostring(fn))
        end
    end
end

-- The data of an item arrived: a new sort only when it was asked for (Data caps the requests per item), in the bank too.
local function itemLoaded(_, itemID)
    if Data.Loaded(C.plain(itemID)) then
        win:MarkDirty(true)
        Bags.Bank.ItemLoaded()
    end
end

local function onAddonLoaded(_, name)
    if name == "Blizzard_UIPanels_Game" then
        takeOver()
    end
end

-- ESC closes the window like Blizzard's (the client hides every frame named in UISpecialFrames).
local function closeOnEscape(frame)
    local list = _G.UISpecialFrames
    if type(list) == "table" then
        list[#list + 1] = frame:GetName()
    end
end

-- The settings page (Pages.lua) and a profile change (path nil): size, item level and "new" mark apply at once out of combat,
-- after the fight in combat (the extras at once); the saved views of the new profile are read for both windows.
local APPLY = { columns = true, slotSize = true, showItemLevel = true, markNew = true }

function M:OnSettings(path)
    if not win then
        return
    end
    local key = path and string.match(path, "^modules%.bags%.([^%.]+)$")
    if path ~= nil and not APPLY[key] then
        return
    end
    for _, w in ipairs({ win, Bags.bank }) do
        if path == nil then
            w:LoadView()
        end
        w:ApplySettings()
    end
end

function M:OnEnable()
    Bags.Buttons.ReadSettings()
    win = Window.New("bags")
    Bags.win = win
    win:Refresh()
    win.frame:HookScript("OnHide", function()
        opener = nil
        markClosed()
    end)
    closeOnEscape(win.frame)
    self:On("PLAYER_ENTERING_WORLD", enteringWorld)
    self:On("BAG_UPDATE", bagChanged)
    self:On("BAG_UPDATE_DELAYED", changed)
    self:On("BAG_CONTAINER_UPDATE", containersChanged)
    self:On("ITEM_LOCK_CHANGED", lockChanged)
    self:On("BAG_UPDATE_COOLDOWN", cooldowns)
    self:On("ITEM_DATA_LOAD_RESULT", itemLoaded)
    self:On("GET_ITEM_INFO_RECEIVED", itemLoaded)
    self:On("PLAYER_MONEY", money)
    self:On("PLAYER_REGEN_DISABLED", combat)
    self:On("PLAYER_REGEN_ENABLED", combat)
    self:On("ADDON_ACTION_BLOCKED", blocked)
    Bags.Bank.Enable(self)
    -- last: an error above fails the module before Blizzard's bags are silenced
    if not takeOver() then
        self:On("ADDON_LOADED", onAddonLoaded)
    end
end
