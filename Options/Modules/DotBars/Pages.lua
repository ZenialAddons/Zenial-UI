local ADDON, ns = ...

local L, DB, Schema = ns.L, ns.DB, ns.Schema

-- The settings page of the DoT bars.

Schema.Page({ id = "dotbars", order = 212, icon = "bleed", module = "dotbars",
    title = L("DoT-Leisten", "DoT bars"),
    desc = L("Zeigt die Restzeit deiner DoTs je Gegner als Leisten.", "Shows the remaining time of your DoTs per enemy as bars.") })

local BASE = "modules.dotbars."
local MODES = { "always", "combat", "mouseover" }

Schema.Add("dotbars", {
    { type = "text",
        hidden = function()
            local m = ns.DotBars
            return not (m and m.reason and m.enabled)
        end,
        text = function()
            local m = ns.DotBars
            return (m and m.reason) or ""
        end },
    { type = "text",
        hidden = function()
            return DB.Get("modules.dots.enabled") == true
        end,
        text = function()
            return L("Die Leisten brauchen das Modul „DoT-Prognose“. Es ist ausgeschaltet.",
                "The bars need the module \"DoT forecast\". It is switched off.")
        end },
    { type = "text",
        text = function()
            return L("Zeigt nur DoTs, die du selbst wirkst, keine Procs und Gifte. Ein blauer Rahmen heißt: Erneuern verschenkt jetzt keine Zeit.",
                "Shows only DoTs you cast yourself, no procs or poisons. A blue frame means: renewing now wastes no time.")
        end },
    { type = "header", label = L("Gegner", "Enemies") },
    { type = "toggle", path = BASE .. "targetOnly", label = L("Nur das aktuelle Ziel", "Only the current target") },
    { type = "slider", path = BASE .. "enemies", min = 1, max = 8, step = 1, label = L("Max. Gegner", "Max. enemies"),
        hidden = function()
            return DB.Get(BASE .. "targetOnly") == true
        end },
    { type = "toggle", path = BASE .. "skull", label = L("Anzeigen, wenn die DoTs reichen", "Show when the DoTs are enough"),
        desc = L("Totenkopf neben dem Namen, wenn deine laufenden DoTs den Gegner voraussichtlich töten. Nur für Ziel, Fokus und Gegner mit sichtbarer Plakette.",
            "Skull next to the name when your running DoTs will probably kill the enemy. Only for target, focus and enemies with a visible nameplate.") },
    { type = "select", path = BASE .. "visibility", label = ns.Visibility.Label(), values = ns.Visibility.Values(MODES) },
    { type = "header", label = L("Größe", "Size") },
    { type = "slider", path = BASE .. "lines", min = 2, max = 30, step = 1, label = L("Max. Zeilen", "Max. lines") },
    { type = "slider", path = BASE .. "width", min = 100, max = 500, step = 1, unit = "px", label = L("Breite", "Width") },
    { type = "slider", path = BASE .. "height", min = 10, max = 40, step = 1, unit = "px", label = L("Höhe der Zeilen", "Line height") },
    { type = "slider", path = BASE .. "spacing", min = 0, max = 10, step = 1, unit = "px", label = L("Abstand", "Spacing") },
})

ns.Visibility.RegisterPanel("dotbars", BASE .. "visibility", MODES, "dotbars")

-- The example band over the page: the list with example values in the size of the settings. Module off: dimmed.
local MARGIN, DIM_OFF = 8, 0.35

local function cfgNow()
    local cfg = {}
    for key, default in pairs(ns.DotBarsCfg.defaults) do
        local value = DB.Get(BASE .. key)
        if value == nil then
            value = default
        end
        cfg[key] = value
    end
    return cfg
end

Schema.Preview("dotbars", {
    height = 130,
    build = function(stage)
        stage.view = ns.DotBarsView.Create(stage.canvas, cfgNow())
    end,
    update = function(stage)
        local View = ns.DotBarsView
        local cfg = cfgNow()
        local view = stage.view
        View.Style(view, cfg)
        View.ShowExample(view)
        View.SetWanted(view, true)
        local lines = view.nHeads + view.nRows
        local canvas = stage:Fit(cfg.width + 2 * MARGIN, lines * cfg.height + (lines - 1) * cfg.spacing + 2 * MARGIN)
        view.root:ClearAllPoints()
        view.root:SetPoint("TOPLEFT", canvas, "TOPLEFT", MARGIN, -MARGIN)
        canvas:SetAlpha(DB.Get(BASE .. "enabled") == true and 1 or DIM_OFF)
    end,
})
