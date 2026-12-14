local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- The settings page of the tank module.

Schema.Page({ id = "tank", order = 235, icon = "tank", module = "tank",
    title = L("Aggro-Übersicht", "Aggro overview"),
    desc = L("Zeigt, wie viele Gegner auf dir sind und wer die übrigen hält; warnt bei Aggroverlust.",
        "Shows how many enemies are on you and who holds the rest; warns when you lose aggro.") })

local function mod()
    return ns.Tank
end

local BASE = "modules.tank."

local function soundValues()
    local list = ns.Sound and ns.Sound.LIST or {}
    local out = {}
    for i = 1, #list do
        out[i] = { list[i].key, list[i].label }
    end
    return out
end

local function warnOff()
    return ns.Controls.Value(BASE .. "warn") ~= true
end

Schema.Add("tank", {
    { type = "text",
        hidden = function()
            local m = mod()
            return not (m and m.reason and m.enabled)
        end,
        text = function()
            local m = mod()
            return (m and m.reason) or ""
        end },
    { type = "text",
        text = function()
            return L("Zählt die Gegner mit Plakette im Kampf. Position und Größe stellst du im Layout-Editor ein.",
                "Counts the enemies with a plate in combat. Set position and size in the layout editor.")
        end },
    { type = "header", label = L("Übersicht", "Overview") },
    { type = "slider", path = BASE .. "names", min = 0, max = 5, step = 1,
        label = L("Namenszeilen", "Name lines") },
    { type = "select", path = BASE .. "visibility", label = ns.Visibility.Label(),
        values = ns.Visibility.Values({ "always", "combat", "nocombat", "mouseover" }) },
    { type = "header", label = L("Größe", "Size") },
    { type = "slider", path = BASE .. "width", min = 80, max = 400, step = 1, unit = "px",
        label = L("Breite", "Width") },
    { type = "slider", path = BASE .. "height", min = 10, max = 30, step = 1, unit = "px",
        label = L("Höhe der Zeilen", "Line height") },
    { type = "header", label = L("Warnung", "Warning") },
    { type = "toggle", path = BASE .. "warn",
        label = L("Bei Aggroverlust warnen", "Warn when aggro is lost"),
        desc = L("Ein Hinweis mit Ton, wenn ein weiterer Gegner von dir weggeht. Nur als Tank in einer Gruppe, nicht in den ersten Sekunden eines Zugs.",
            "A notice with sound when another enemy leaves you. Only as a tank in a group, not in the first seconds of a pull.") },
    { type = "select", path = "notify.kinds.aggroLost.sound", values = soundValues(),
        label = L("Ton bei Warnung", "Warning sound"),
        hidden = warnOff },
})

ns.Visibility.RegisterPanel("tank", "modules.tank.visibility", { "always", "combat", "nocombat", "mouseover" }, "tank")

-- The example band over the overview: the view with example values in the width, line height and number of lines of the
-- settings (View.ShowExample). With the warning on, the whole view carries the white flash the warning plays in the game (a
-- still picture here, no sound). Module off: dimmed.
local DB = ns.DB
local MARGIN, DIM_OFF, FLASH_ALPHA = 8, 0.35, 0.3

local function read(key)
    local value = DB.Get(BASE .. key)
    if value == nil and ns.TK then
        value = ns.TK.defaults[key]
    end
    return value
end

local function cfgNow()
    return { width = read("width"), height = read("height"), names = read("names") }
end

Schema.Preview("tank", {
    height = 130,
    build = function(stage)
        stage.view = ns.TankView.Create(stage.canvas, cfgNow())
        stage.flash = CreateFrame("Frame", nil, stage.view.root)
        stage.flash:SetAllPoints(stage.view.root)
        stage.flash:SetFrameLevel(stage.view.root:GetFrameLevel() + 20)
        stage.flash.tex = stage.flash:CreateTexture(nil, "OVERLAY")
        stage.flash.tex:SetAllPoints(stage.flash)
        stage.flash.tex:SetColorTexture(1, 1, 1, FLASH_ALPHA)
    end,
    update = function(stage)
        local View = ns.TankView
        local cfg = cfgNow()
        local view = stage.view
        View.Style(view, cfg)
        View.SetWanted(view, true)
        View.ShowExample(view)
        stage.flash:SetShown(read("warn") == true)
        local canvas = stage:Fit(cfg.width + 2 * MARGIN, View.Height(cfg) + 2 * MARGIN)
        view.root:ClearAllPoints()
        view.root:SetPoint("TOPLEFT", canvas, "TOPLEFT", MARGIN, -MARGIN)
        canvas:SetAlpha(DB.Get("modules.tank.enabled") == true and 1 or DIM_OFF)
    end,
})
