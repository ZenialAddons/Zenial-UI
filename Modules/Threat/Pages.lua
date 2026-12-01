local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- The settings page of the threat module.

Schema.Page({ id = "threat", order = 230, icon = "threat", module = "threat",
    title = L("Bedrohung", "Threat"),
    desc = L("Zeigt, wie viel Bedrohung du und deine Gruppe auf dem Ziel haben, und warnt, bevor du Aggro ziehst.",
        "Shows how much threat you and your group have on the target, and warns before you pull aggro.") })

local function mod()
    return ns.Threat
end

local BASE = "modules.threat."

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

Schema.Add("threat", {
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
            return L("Die Liste erscheint im Kampf mit einem angreifbaren Ziel. Position und Größe stellst du im Layout-Editor ein.",
                "The list shows in combat with an attackable target. Set position and size in the layout editor.")
        end },
    { type = "header", label = L("Liste", "List") },
    { type = "slider", path = BASE .. "rows", min = 1, max = 10, step = 1,
        label = L("Zeilen", "Rows") },
    { type = "toggle", path = BASE .. "showValue", label = L("Prozentwert", "Percentage") },
    { type = "select", path = BASE .. "visibility", label = ns.Visibility.Label(),
        values = ns.Visibility.Values({ "always", "combat", "nocombat", "mouseover" }) },
    { type = "header", label = L("Größe", "Size") },
    { type = "slider", path = BASE .. "width", min = 80, max = 600, step = 1, unit = "px",
        label = L("Breite", "Width") },
    { type = "slider", path = BASE .. "height", min = 8, max = 40, step = 1, unit = "px",
        label = L("Höhe", "Height") },
    { type = "slider", path = BASE .. "spacing", min = 0, max = 20, step = 1, unit = "px",
        label = L("Abstand der Zeilen", "Row spacing") },
    { type = "header", label = L("Warnung", "Warning") },
    { type = "toggle", path = BASE .. "warn",
        label = L("Vor Aggro warnen", "Warn before aggro"),
        desc = L("Ein Hinweis mit Ton, wenn deine Bedrohung auf einem Ziel hoch wird. Nicht, solange du sie hältst.",
            "A notice with sound when your threat on a target gets high. Not while you hold it.") },
    { type = "slider", path = BASE .. "warnAt", min = 50, max = 100, step = 5, unit = "%",
        label = L("Warnen ab", "Warn at"),
        desc = L("Ist dein Anteil nicht lesbar, warnt stattdessen die Stufe „Aggro droht“.",
            "If your share cannot be read, the warning uses the \"aggro soon\" state instead."),
        hidden = warnOff },
    { type = "select", path = "notify.kinds.threat.sound", values = soundValues(),
        label = L("Ton bei Warnung", "Warning sound"),
        hidden = warnOff },
})

ns.Visibility.RegisterPanel("threat", "modules.threat.visibility", { "always", "combat", "nocombat", "mouseover" }, "threat")

-- The example band over the rows: the list in its real rows (List.ShowExample: class coloured bars, names, percentage) in the
-- size, spacing and row count of the settings. With the warning on, the own row stands at the "warn at" value and the whole
-- list carries the white flash the warning plays in the game (a still picture here, no sound). Module off: dimmed.
local DB, D = ns.DB, ns.D
local MARGIN, DIM_OFF, FLASH_ALPHA = 8, 0.35, 0.3

local function read(key)
    local value = DB.Get(BASE .. key)
    if value == nil and ns.TH then
        value = ns.TH.defaults[key]
    end
    return value
end

local function cfgNow()
    return { rows = read("rows"), width = read("width"), height = read("height"), spacing = read("spacing"),
        showValue = read("showValue") == true }
end

Schema.Preview("threat", {
    height = 130,
    build = function(stage)
        local List = ns.ThreatList
        stage.list = List.Create(stage.canvas, cfgNow())
        stage.flash = CreateFrame("Frame", nil, stage.list.root)
        stage.flash:SetAllPoints(stage.list.root)
        stage.flash:SetFrameLevel(stage.list.root:GetFrameLevel() + 20)
        stage.flash.tex = stage.flash:CreateTexture(nil, "OVERLAY")
        stage.flash.tex:SetAllPoints(stage.flash)
        stage.flash.tex:SetColorTexture(1, 1, 1, FLASH_ALPHA)
    end,
    update = function(stage)
        local List = ns.ThreatList
        local cfg = cfgNow()
        local view = stage.list
        List.Style(view, cfg)
        List.SetWanted(view, true)
        List.ShowExample(view)
        local warn = read("warn") == true
        if warn then
            -- the own row (the second one, or the only one) at the value the warning starts from
            local row = view.rows[math.min(2, math.max(1, math.min(cfg.rows, ns.TH.MAX_ROWS)))]
            local at = read("warnAt")
            D.setBar(row.bar, at, 100)
            if row.value:IsShown() then
                row.value:SetFormattedText("%.0f%%", at)
            end
        end
        stage.flash:SetShown(warn)
        local w, h = cfg.width, ns.ThreatList.Height(cfg)
        local canvas = stage:Fit(w + 2 * MARGIN, h + 2 * MARGIN)
        view.root:ClearAllPoints()
        view.root:SetPoint("TOPLEFT", canvas, "TOPLEFT", MARGIN, -MARGIN)
        canvas:SetAlpha(DB.Get("modules.threat.enabled") == true and 1 or DIM_OFF)
    end,
})
