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
        local h = ns.Swing.Height(cfg) + ROW_GAP
        local canvas = stage:Fit(cfg.width + 2 * MARGIN, h + 2 * MARGIN)
        view.root:ClearAllPoints()
        view.root:SetPoint("TOPLEFT", canvas, "TOPLEFT", MARGIN, -MARGIN)
        view.preview = true
        ns.Swing.Style(view, cfg)
        ns.Swing.SetEditor(view, true)
    end,
})
