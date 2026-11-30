local ADDON, ns = ...

local Schema = ns.Schema

-- The preview strip of the swing timer page: a view of its own with example rows (half full), never bound to events.

local MARGIN = 8
local ROW_GAP = 0

Schema.Preview("swingtimer", {
    height = 90,
    build = function(stage)
        local m = ns.SwingTimer
        assert(m and m.db, "swing timer settings are not loaded")
        stage.view = ns.Swing.Create(stage.canvas, m.db)
        stage.view.root:ClearAllPoints()
    end,
    update = function(stage)
        local m = ns.SwingTimer
        local view = stage.view
        if not (m and m.db and view) then
            return
        end
        local cfg = m.db
        local rows = (cfg.showMain and 1 or 0) + ((cfg.showOff and not (cfg.oneRow and cfg.showMain)) and 1 or 0) + (cfg.showRanged and 1 or 0)
        rows = math.max(rows, 1)
        local h = rows * cfg.height + (rows - 1) * cfg.spacing + ROW_GAP
        local canvas = stage:Fit(cfg.width + 2 * MARGIN, h + 2 * MARGIN)
        view.root:ClearAllPoints()
        view.root:SetPoint("TOPLEFT", canvas, "TOPLEFT", MARGIN, -MARGIN)
        view.preview = true
        ns.Swing.Style(view, cfg)
        ns.Swing.SetEditor(view, true)
    end,
})
