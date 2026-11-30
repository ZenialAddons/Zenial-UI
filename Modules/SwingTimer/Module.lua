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
local retuning = false -- the limits of the element are being replaced: sizes seen meanwhile are no editor resize
local fresh = true -- no size was taken over from the layout yet (the stored height may be the old one-row height)

-- DB.Adjust must not change the size per role: it follows the layout item.
DB.Adjust.Deny("modules.swingtimer.width")
DB.Adjust.Deny("modules.swingtimer.height")

-- Limits of the element for the current number of rows and spacing: a row is 4 to 40 high.
local function limits(cfg)
    local n, gaps = Swing.Rows(cfg), (Swing.Rows(cfg) - 1) * cfg.spacing
    return { 60, n * 4 + gaps }, { 600, n * 40 + gaps }
end

local function onHolderSize(w, h)
    local cfg = M.db
    if not cfg or retuning then
        return
    end
    syncing = true
    if math.abs(cfg.width - w) > 0.01 then
        DB.Set("modules.swingtimer.width", w)
    end
    if fresh then
        -- the first size after loading may be a stored one-row height of an older version: the setting is the truth
        fresh = false
        M.restore = true
    else
        -- the element is as high as all rows; the setting stays the height of one row. The size the layout derived from
        -- the setting (snapped to whole pixels) is no resize: the setting stays untouched then.
        local K = ns.Pixel and ns.Pixel.K and ns.Pixel.K() or 1
        local snap = ns.Pixel and ns.Pixel.snap or function(v) return v end
        local minTotal = Swing.Rows(cfg) * 4 + (Swing.Rows(cfg) - 1) * cfg.spacing
        if Swing.Rows(cfg) > 1 and (math.abs(h - snap(cfg.height)) < 0.5 / K
            or (cfg.height < minTotal and math.abs(h - snap(minTotal)) < 0.5 / K)) then
            -- a layout (another layout, a profile) that still stores the one-row height of an older version (a value
            -- below the element minimum arrives clamped to it)
            M.restore = true
        elseif math.abs(h - snap(Swing.Height(cfg))) >= 0.5 / K then
            local rowHeight = math.max(4, math.min(40, Swing.RowHeight(cfg, h)))
            if math.abs(cfg.height - rowHeight) > 0.01 then
                DB.Set("modules.swingtimer.height", rowHeight)
            end
        end
    end
    syncing = false
    if view then
        Swing.Layout(view)
        if M.restore and ns.E and ns.E.NextFrame then -- the layout came after create(): fix the stored height next frame
            ns.E.NextFrame("zui_swing_restore", function()
                if M.restore and ns.Layout.Set and M.db then
                    M.restore = false
                    ns.Layout.Set(LAYOUT_ID, { w = M.db.width, h = Swing.Height(M.db) })
                end
            end)
        end
    end
end

local function holderSpec(cfg)
    local minSize, maxSize = limits(cfg)
    return {
        title = L("Swing-Timer", "Swing timer"), group = "combat",
        size = { cfg.width, Swing.Height(cfg) },
        default = { point = PLACE.point, anchor = PLACE.anchor, x = PLACE.x, y = PLACE.y },
        resizable = true,
        minSize = minSize, maxSize = maxSize,
        protected = false,
        onSize = onHolderSize,
    }
end

local function create()
    if view then
        return
    end
    fresh = true
    M.restore = false
    holder = ns.Layout.Register(LAYOUT_ID, holderSpec(M.db))
    view = Swing.Create(holder, M.db)
    ns.Visibility.Attach(LAYOUT_ID, { frame = view.root, read = function()
        return M.db and M.db.visibility or "always"
    end })
    local item = ns.Layout.Item(LAYOUT_ID)
    if item and item.appliedW and fresh then
        onHolderSize(item.appliedW, item.appliedH)
    end
    if M.restore and ns.Layout.Set then
        -- replace a stale stored height by the one the settings give (it drops out when equal to the default)
        M.restore = false
        ns.Layout.Set(LAYOUT_ID, { w = M.db.width, h = Swing.Height(M.db) })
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
local function resizeElement(st)
    local cfg = M.db
    local fields = { w = cfg.width, h = Swing.Height(cfg) }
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
            local before = ns.Layout.State(LAYOUT_ID) -- the place before the limits (and the default size) change
            retuning = true
            ns.Layout.Register(LAYOUT_ID, holderSpec(M.db)) -- limits follow rows and spacing
            retuning = false
            resizeElement(before)
        end
    end
    Swing.Style(view, M.db)
end

function M:OnTheme()
    if view then
        Swing.Style(view, M.db)
    end
end
