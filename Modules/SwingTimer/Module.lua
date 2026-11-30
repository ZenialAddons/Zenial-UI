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
    -- the element is as high as all rows; the setting stays the height of one row
    local rowHeight = math.max(4, math.min(40, Swing.RowHeight(cfg, h)))
    syncing = true
    if math.abs(cfg.width - w) > 0.01 then
        DB.Set("modules.swingtimer.width", w)
    end
    if math.abs(cfg.height - rowHeight) > 0.01 then
        DB.Set("modules.swingtimer.height", rowHeight)
    end
    syncing = false
    if view then
        Swing.Layout(view)
    end
end

local function holderSpec(cfg)
    return {
        title = L("Swing-Timer", "Swing timer"), group = "combat",
        size = { cfg.width, Swing.Height(cfg) },
        default = { point = PLACE.point, anchor = PLACE.anchor, x = PLACE.x, y = PLACE.y },
        resizable = true,
        minSize = { 60, 4 }, maxSize = { 600, 3 * 40 + 2 * cfg.spacing },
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

-- Gives the element its new size and keeps the chosen edge in place: the top edge (grow "down") or the bottom edge (grow
-- "up"). The offset of the stored position moves by the height difference, by the share the anchor point of the element has
-- in that edge, so repeated changes do not drift (the same rows give the same offset again).
local function resizeElement()
    local cfg = M.db
    local fields = { w = cfg.width, h = Swing.Height(cfg) }
    local st = ns.Layout.State(LAYOUT_ID)
    if st and not st.attached and not st.follow and st.h and st.y and st.point then
        local dh = (fields.h - st.h) * (st.scale or 1)
        local top, bottom = st.point:find("TOP", 1, true), st.point:find("BOTTOM", 1, true)
        local share -- how much of dh moves the anchor point
        if cfg.grow == "up" then
            share = top and 1 or (bottom and 0 or 0.5)
        else
            share = bottom and -1 or (top and 0 or -0.5)
        end
        if dh ~= 0 and share ~= 0 then
            fields.y = st.y + share * dh
        end
    end
    ns.Layout.Set(LAYOUT_ID, fields)
end

function M:OnSettings(path)
    if syncing or not view then
        return
    end
    -- the element follows the width, the row height and everything that changes the number of rows
    if path == "modules.swingtimer.width" or path == "modules.swingtimer.height" or path == "modules.swingtimer.spacing"
        or path == "modules.swingtimer.showMain" or path == "modules.swingtimer.showOff"
        or path == "modules.swingtimer.showRanged" or path == "modules.swingtimer.oneRow" then
        if ns.Layout.Set then
            resizeElement()
        end
    end
    Swing.Style(view, M.db)
end

function M:OnTheme()
    if view then
        Swing.Style(view, M.db)
    end
end
