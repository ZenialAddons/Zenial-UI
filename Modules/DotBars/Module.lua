local ADDON, ns = ...

local DB, E, L, View = ns.DB, ns.E, ns.L, ns.DotBarsView

local GetTime = GetTime

-- The DoT bars: one layout item with the own DoTs of every enemy (Modules/DotBars/View.lua). It reads the DoT forecast and
-- follows its message ZUI_DOTS and the target. The bars run on one ticker that exists only while bars show. Switched off, the
-- module registers no event and runs no timer.
local TITLE = L("DoT-Leisten", "DoT bars")
local M = ns.Modules.New("dotbars", {
    title = TITLE,
    desc = L("Zeigt die Restzeit deiner DoTs je Gegner als Leisten.", "Shows the remaining time of your DoTs per enemy as bars."),
    group = "combat",
    default = false,
})
ns.DotBars = M

local LAYOUT_ID = "dotbars"
local PLACE = { point = "LEFT", anchor = "hud", x = 40, y = -40 }
local KEY_TICK, KEY_DRAW = "dotbars.tick", "dotbars.draw"
local TICK, CHECK = 0.05, 0.2 -- seconds between two steps of the bars, and between two looks at casts and health
local PREFIX = "modules.dotbars."
local SIZE = { width = true, height = true, spacing = true, lines = true }

local view, holder
local on, editor, syncing, ticking = false, false, false, false
local nextCheck = 0

DB.Adjust.Deny(PREFIX .. "width")
DB.Adjust.Deny(PREFIX .. "height")

-- Layout -------------------------------------------------------------------------------------------------------------------

local function onHolderSize(w, h)
    local cfg = M.db
    if not cfg then
        return
    end
    local n = View.Lines(cfg)
    local height = math.max(10, math.min(40, math.floor((h - (n - 1) * cfg.spacing) / n + 0.5)))
    syncing = true
    if math.abs(cfg.width - w) > 0.01 then
        DB.Set(PREFIX .. "width", w)
    end
    if cfg.height ~= height then
        DB.Set(PREFIX .. "height", height)
    end
    syncing = false
    if view then
        View.Style(view, cfg)
    end
end

-- Drawing ------------------------------------------------------------------------------------------------------------------

local function stopTicker()
    if ticking then
        ticking = false
        E.Cancel(KEY_TICK)
    end
end

local function tick()
    local now = GetTime()
    View.Tick(view, now)
    if now >= nextCheck then
        nextCheck = now + CHECK
        View.Check(view, now)
    end
end

local function draw()
    if not on or not view then
        return
    end
    if editor then
        stopTicker()
        View.ShowExample(view)
        View.SetWanted(view, true)
        return
    end
    local now = GetTime()
    local entries, count, target = View.Collect(M.db)
    local rows = View.Show(view, entries, count, target, now)
    View.SetWanted(view, rows > 0)
    if rows == 0 then
        stopTicker()
    elseif not ticking then
        ticking = true
        nextCheck = now + CHECK
        E.Every(KEY_TICK, TICK, tick)
    end
end

-- A new target counts from the next frame on: the forecast lets go of the old one on the same event.
local function request()
    if on then
        E.NextFrame(KEY_DRAW, draw)
    end
end

local function onEditor(_, open)
    editor = open == true
    request()
end

local function create()
    if view then
        return
    end
    local cfg = M.db
    holder = ns.Layout.Register(LAYOUT_ID, {
        title = TITLE, group = "combat",
        size = { cfg.width, View.Height(cfg) },
        default = { point = PLACE.point, anchor = PLACE.anchor, x = PLACE.x, y = PLACE.y },
        resizable = true,
        minSize = { 100, 20 }, maxSize = { 500, 900 },
        protected = false,
        onSize = onHolderSize,
    })
    view = View.Create(holder, cfg)
    View.Style(view, cfg)
    -- Alpha of the root only; the content (no DoT runs) hides through View.SetWanted, independent of it.
    ns.Visibility.Attach(LAYOUT_ID, { frame = view.root, read = function()
        return M.db and M.db.visibility or "always"
    end })
    M.view = view
    local item = ns.Layout.Item(LAYOUT_ID)
    if item and item.appliedW then
        onHolderSize(item.appliedW, item.appliedH)
    end
end

-- Module -------------------------------------------------------------------------------------------------------------------

function M:OnEnable()
    create()
    on = true
    View.SetHidden(view, false)
    self:On("ZUI_DOTS", draw) -- comes at most once per frame
    self:On("PLAYER_TARGET_CHANGED", request)
    self:On("ZUI_EDITOR", onEditor)
    editor = ns.Editor and ns.Editor.IsOpen and ns.Editor.IsOpen() == true
    request()
end

function M:OnDisable()
    on, editor = false, false
    stopTicker()
    if view then
        View.SetWanted(view, false)
        View.SetHidden(view, true)
    end
end

function M:OnSettings(path)
    if syncing or not view then
        return
    end
    local cfg = M.db
    if type(path) == "string" and SIZE[path:sub(#PREFIX + 1)] and ns.Layout.Set then
        ns.Layout.Set(LAYOUT_ID, { w = cfg.width, h = View.Height(cfg) })
    end
    View.Style(view, cfg)
    request()
end

function M:OnTheme()
    if view then
        View.Style(view, M.db)
        request()
    end
end

-- For the tests: whether the ticker of the bars runs.
function M.Ticking()
    return ticking
end
