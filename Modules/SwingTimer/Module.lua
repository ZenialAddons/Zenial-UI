local ADDON, ns = ...

local C, DB, L, Swing = ns.C, ns.DB, ns.L, ns.Swing

-- The swing timer module: one layout item "Swing-Timer" with a row per hand. The rows are fed by the event PLAYER_SWING
-- (swing duration, hand), which the game sends for every own swing; nothing is read from the unit. A secret argument
-- starts nothing. Switched off, the module registers no event and runs no timer.
local M = ns.Modules.New("swingtimer", {
    title = L("Swing-Timer", "Swing timer"),
    desc = L("Balken für den Schlag von Haupthand, Nebenhand und Fernkampf.",
        "Bars for the swing of main hand, off hand and ranged weapon."),
    group = "combat",
    default = false,
})
ns.SwingTimer = M

local LAYOUT_ID = "swingtimer"
-- Just above the player cast bar (bottom edge 150, 22 high).
local PLACE = { point = "BOTTOM", anchor = "hud", x = 0, y = 176 }

local view, holder
local syncing = false

-- DB.Adjust must not change the size per role: it follows the layout item.
DB.Adjust.Deny("modules.swingtimer.width")
DB.Adjust.Deny("modules.swingtimer.height")

local function onHolderSize(w, h)
    local cfg = M.db
    if not cfg then
        return
    end
    syncing = true
    if math.abs(cfg.width - w) > 0.01 then
        DB.Set("modules.swingtimer.width", w)
    end
    if math.abs(cfg.height - h) > 0.01 then
        DB.Set("modules.swingtimer.height", h)
    end
    syncing = false
    if view then
        Swing.Layout(view)
    end
end

local function holderSpec(cfg)
    return {
        title = L("Swing-Timer", "Swing timer"), group = "combat",
        size = { cfg.width, cfg.height },
        default = { point = PLACE.point, anchor = PLACE.anchor, x = PLACE.x, y = PLACE.y },
        resizable = true,
        minSize = { 60, 4 }, maxSize = { 600, 40 },
        protected = false,
        onSize = onHolderSize,
    }
end

local function create()
    if view then
        return
    end
    holder = ns.Layout.Register(LAYOUT_ID, holderSpec(M.db))
    view = Swing.Create(holder, M.db)
    ns.Visibility.Attach(LAYOUT_ID, { frame = view.root, read = function()
        return M.db and M.db.visibility or "always"
    end })
    local item = ns.Layout.Item(LAYOUT_ID)
    if item and item.appliedW then
        onHolderSize(item.appliedW, item.appliedH)
    end
end

-- Events -------------------------------------------------------------------------------------------------------------------

local function onSwing(_, duration, hand)
    if not view or C.secret(duration) or C.secret(hand) then
        return
    end
    local key = Swing.HAND_KEY[hand]
    if key == nil or type(duration) ~= "number" or duration <= 0 then
        return
    end
    Swing.Start(view, key, duration)
end

local function onCombat(event)
    if view then
        Swing.SetCombat(view, event == "PLAYER_REGEN_DISABLED")
    end
end

local function onEnterWorld()
    if view then
        Swing.Reset(view)
    end
end

local function onEditor(_, open)
    if view then
        Swing.SetEditor(view, open)
    end
end

-- Module ------------------------------------------------------------------------------------------------------------------

function M:OnEnable()
    local missing = Swing.Missing()
    if missing then
        error(missing)
    end
    create()
    Swing.SetHidden(view, false)
    if not self:On("PLAYER_SWING", onSwing) then
        error(L("Dem Spiel fehlt das Ereignis für Schläge.", "The game lacks the swing event."))
    end
    self:On("PLAYER_REGEN_DISABLED", onCombat)
    self:On("PLAYER_REGEN_ENABLED", onCombat)
    self:On("PLAYER_ENTERING_WORLD", onEnterWorld)
    self:On("ZUI_EDITOR", onEditor)
    Swing.SetCombat(view, C.inCombat())
    Swing.SetEditor(view, ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true)
end

function M:OnDisable()
    if view then
        Swing.Reset(view)
        Swing.SetHidden(view, true)
    end
end

function M:OnSettings(path)
    if syncing or not view then
        return
    end
    if path == "modules.swingtimer.width" or path == "modules.swingtimer.height" then
        if ns.Layout.Set then
            ns.Layout.Set(LAYOUT_ID, { w = M.db.width, h = M.db.height })
        end
    end
    Swing.Style(view, M.db)
end

function M:OnTheme()
    if view then
        Swing.Style(view, M.db)
    end
end
