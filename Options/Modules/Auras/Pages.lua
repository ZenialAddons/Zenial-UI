local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- Settings pages of the auras module: one page that shows where buffs and debuffs appear, and one child page per display.
-- Every default below modules.auras has exactly one control here (modules.auras.enabled is the module switch on
-- the modules page); the overview rows repeat a setting of its own row (`like`, `noSearch`), see Config/Schema.lua.

local DB = ns.DB

Schema.Page({ id = "auras", order = 200, icon = "auras", module = "auras",
    title = L("Auren", "Auras"),
    tabs = { { "_root", L("Übersicht", "Overview") }, { "displays", L("Anzeigen", "Displays") } },
    desc = L("Wo Buffs und Debuffs erscheinen.", "Where buffs and debuffs show.") })

-- One row of the overview: the setting at `path`, shown again with a link to the page of its own row. A setting of another
-- module (`module`) is locked while that module is off and the row disappears with its page. The row takes its values and
-- locks from the own row (Schema `like`), so both rows read and write alike.
local function moduleOff(module)
    return DB.Base("modules." .. module .. ".enabled") ~= true
end

local function overview(kind, path, label, link, module)
    local row = { type = kind, path = path, like = path, noSearch = true, label = label, link = link }
    if module then
        row.disabled = function()
            return moduleOff(module)
        end
        row.badge = function()
            if moduleOff(module) then
                return L("Modul aus", "Module off"), "muted"
            end
        end
        row.hidden = function()
            return not Schema.IsVisible(link.page)
        end
    end
    return row
end

Schema.Add("auras", {
    { type = "header", label = L("Überall", "Everywhere") },
    { type = "select", path = "modules.auras.expiry",
        label = L("Ablaufanzeige", "Expiry display"),
        desc = L("Gilt auch für Namensplaketten und Gruppenframes.",
            "Also applies to nameplates and group frames."),
        values = { { "clock", L("Uhr", "Clock") }, { "top", L("Von oben nach unten", "Top to bottom") },
            { "off", L("Aus", "Off") } } },
    { type = "toggle", path = "modules.auras.pvpEmphasis",
        label = L("Kontrolleffekte hervorheben", "Emphasise control effects"),
        desc = L("Zeigt Kontrolleffekte und wichtige Auren an Ziel und Fokus als zusätzliche größere Gruppe und hebt gegnerische Zauber an Ziel, Fokus und Namensplaketten hervor.",
            "Shows control effects and important auras on target and focus as an additional larger group and emphasises enemy casts on target, focus and nameplates.") },

    { type = "header", label = L("An dir", "On you") },
    overview("toggle", "modules.auras.buffs.enabled", L("Buffs", "Buffs"), { page = "auras.buffs" }),
    overview("toggle", "modules.auras.debuffs.enabled", L("Debuffs", "Debuffs"), { page = "auras.debuffs" }),

    { type = "header", label = L("An Ziel und Fokus", "On target and focus") },
    overview("toggle", "modules.auras.target.enabled", L("Debuffs am Ziel", "Debuffs on target"), { page = "auras.target" }),
    overview("toggle", "modules.auras.targetBuffs.enabled", L("Buffs am Ziel", "Buffs on target"),
        { page = "auras.targetBuffs" }),
    overview("toggle", "modules.auras.focus.enabled", L("Fokus", "Focus"), { page = "auras.focus" }),
    overview("toggle", "modules.auras.boss.enabled", L("Bosse", "Bosses"), { page = "auras.boss" }),

    { type = "header", label = L("In Gruppe und Raid", "In party and raid") },
    overview("toggle", "modules.groupframes.party.debuffs.enabled", L("Debuffs in der Gruppe", "Debuffs in party"),
        { page = "groupframes.party", path = "modules.groupframes.party.debuffs.enabled" }, "groupframes"),
    overview("toggle", "modules.groupframes.raid.debuffs.enabled", L("Debuffs im Raid", "Debuffs in raids"),
        { page = "groupframes.raid", path = "modules.groupframes.raid.debuffs.enabled" }, "groupframes"),
    overview("toggle", "modules.groupframes.party.dispel.enabled",
        L("Bannbarer Debuff in der Gruppe", "Dispellable debuff in party"),
        { page = "groupframes.party", path = "modules.groupframes.party.dispel.enabled" }, "groupframes"),
    overview("toggle", "modules.groupframes.raid.dispel.enabled",
        L("Bannbarer Debuff im Raid", "Dispellable debuff in raids"),
        { page = "groupframes.raid", path = "modules.groupframes.raid.dispel.enabled" }, "groupframes"),
})

local GROWTH = {
    { "RIGHT_DOWN", L("Rechts, nach unten", "Right, down") },
    { "LEFT_DOWN", L("Links, nach unten", "Left, down") },
    { "RIGHT_UP", L("Rechts, nach oben", "Right, up") },
    { "LEFT_UP", L("Links, nach oben", "Left, up") },
}

-- Displays that are one row: the number of icons per row does not apply. (The two rows of the target wrap into more lines,
-- as many as the maximum needs.)
local SINGLE_ROW = { target = true, targetBuffs = true, focus = true }
local ONE_LINE = { focus = true }

-- Displays whose rows may grow by a text line: the time can sit below the icons.
local TIME_BELOW = { buffs = true, debuffs = true }

-- The two rows of the target hang above or below its frame (modules.auras.<name>.position).
local POSITIONED = { target = true, targetBuffs = true }

-- The select for the side. The note says so when the row stands on the other side than asked (the target's cast bar has a
-- place of its own that the row would meet); what is stored stays what the player chose.
local function positionControl(name, p)
    return { type = "select", path = p .. "position",
        label = L("Position am Zielframe", "Position on the target frame"),
        desc = L("Auf welcher Seite des Zielframes die Reihe steht. Liegen beide Reihen auf einer Seite, sitzen die Debuffs am Frame und die Buffs außen. Darunter steht die Reihe unter der Ziel-Castbar, darüber über dem Frame. Reihen wachsen vom Frame weg und werden bei Bedarf mehrzeilig.",
            "Which side of the target frame the row sits on. When both rows share a side, the debuffs sit at the frame and the buffs outside. Below, the row sits under the target cast bar, above, over the frame. Rows grow away from the frame and wrap into more lines when needed."),
        values = { { "above", L("Darüber", "Above") }, { "below", L("Darunter", "Below") } },
        watch = { "modules.castbars.target", "modules.unitframes.target" },
        badge = function()
            local used = ns.Auras.UsedSide and ns.Auras.UsedSide(name)
            if used and used ~= ns.Auras.SideOf(DB.Get("modules.auras." .. name)) then
                return used == "above" and L("Weicht der Castbar aus (oben)", "Avoids the cast bar (above)")
                    or L("Weicht der Castbar aus (unten)", "Avoids the cast bar (below)"), "muted"
            end
        end }
end

-- The unit frame whose width the row of a one-row display has.
local ROW_UNIT = { target = "target", targetBuffs = "target", focus = "focus" }

-- The "Maximum" slider of a one-row display offers only what fits in the row: the limit follows the width of the unit
-- frame, the icon size and the spacing (the control watches them). A larger stored value shows as the limit; the
-- stored value stays as it is, the display clamps it the same way.
local function rowMaximum(name, p)
    local ctl = { type = "slider", path = p .. "max", min = 1, max = 40, step = 1,
        label = L("Höchstzahl", "Maximum"),
        desc = L("Höchstens so viele, wie in die Reihe passen. Die Leistungsstufe kann die Höchstzahl weiter begrenzen.",
            "At most as many as fit in the row. The performance level may limit the maximum further."),
        watch = { p, "modules.auras.pvpEmphasis", "modules.unitframes." .. ROW_UNIT[name] .. ".width" } }
    ctl.get = function()
        local stored = ns.Controls.Value(ctl.path)
        local limit = ns.Auras.RowLimit(name)
        if type(limit) ~= "number" then
            return stored
        end
        -- a slider needs room between its ends: a row of one icon leaves the control without choice
        ctl.max = math.max(limit, ctl.min + 1)
        if type(stored) == "number" then
            return math.min(stored, limit)
        end
        return stored
    end
    ctl.disabled = function()
        local limit = ns.Auras.RowLimit(name)
        return type(limit) == "number" and limit <= ctl.min
    end
    return ctl
end

local function controls(name, ownOptions)
    local p = "modules.auras." .. name .. "."
    local list = {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "toggle", path = p .. "enabled",
            label = L("Anzeigen", "Show") },
        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = p .. "size", min = 12, max = 64, step = 1,
            label = L("Symbolgröße", "Icon size") },
        { type = "slider", path = p .. "spacing", min = 0, max = 16, step = 1,
            label = L("Abstand", "Spacing") },
        ONE_LINE[name] and rowMaximum(name, p) or { type = "slider", path = p .. "max", min = 1, max = 40, step = 1,
            label = L("Höchstzahl", "Maximum"),
            desc = SINGLE_ROW[name] and L("Höchstens so viele Symbole, die in der Breite des Zielframes in weitere Zeilen umbrechen, wobei die Leistungsstufe die Höchstzahl weiter begrenzen kann.",
                "At most this many icons, which wrap into more lines in the width of the target frame, and the performance level may limit the maximum further.")
                or L("Die Leistungsstufe kann die Höchstzahl weiter begrenzen.",
                "The performance level may limit the maximum further.") },
        { type = "select", path = p .. "growth", values = GROWTH,
            label = L("Wachstumsrichtung", "Growth direction") },
    }
    if TIME_BELOW[name] then
        -- the two displays of the player's own auras are holders of their own: their alpha can follow the choice
        table.insert(list, 3, { type = "select", path = p .. "visibility",
            label = ns.Visibility.Label(), values = ns.Visibility.Values({ "always", "combat", "nocombat" }) })
    end
    if not SINGLE_ROW[name] then
        table.insert(list, TIME_BELOW[name] and 7 or 6, { type = "slider", path = p .. "perRow", min = 1, max = 20, step = 1,
            label = L("Symbole pro Zeile", "Icons per row") })
    end
    if POSITIONED[name] then
        table.insert(list, 5, positionControl(name, p))
    end
    local show = {
        { type = "header", label = L("Inhalt und Text", "Content and text") },
        { type = "toggle", path = p .. "showTime",
            label = L("Restzeit als Text", "Remaining time as text") },
        { type = "toggle", path = p .. "showStacks",
            label = L("Stapel anzeigen", "Show stacks") },
        { type = "toggle", path = p .. "dispelBorder",
            label = L("Rahmen nach Bannart", "Border by dispel type"),
            desc = L("Färbt den Rahmen nach Magie, Fluch, Krankheit, Gift oder Blutung.",
                "Colours the border by magic, curse, disease, poison or bleed.") },
        { type = "toggle", path = p .. "tooltips",
            label = L("Tooltips", "Tooltips"),
            desc = L("Zeigt beim Darüberfahren eine Beschreibung der Aura.",
                "Shows a description of the aura on mouse-over.") },
    }
    for i = 1, #show do
        list[#list + 1] = show[i]
        if TIME_BELOW[name] and show[i].path == p .. "showTime" then
            list[#list + 1] = { type = "toggle", menu = true, path = p .. "timeBelow",
                label = L("Restzeit unter dem Symbol", "Time below the icon"),
                desc = L("Aus: Die Zeit steht am unteren Rand im Symbol.",
                    "Off: the time sits at the bottom edge of the icon.") }
        end
    end
    if ownOptions then
        list[#list + 1] = { type = "header", label = L("Eigene Debuffs", "Own debuffs") }
        list[#list + 1] = { type = "toggle", path = p .. "ownFirst",
            label = L("Eigene zuerst", "Own first"),
            desc = L("Zeigt deine eigenen Debuffs in einer eigenen, größeren Gruppe vor allen anderen.",
                "Shows your own debuffs in a separate larger group ahead of all others.") }
        list[#list + 1] = { type = "slider", menu = true, path = p .. "ownSize", min = 12, max = 64, step = 1,
            label = L("Größe eigener Debuffs", "Size of own debuffs") }
    end
    return list
end

local PAGES = {
    { "buffs", 10, L("Spieler-Buffs", "Player buffs"),
        L("Deine Buffs, einschließlich Waffenverzauberungen.",
            "Your buffs, including weapon enchantments.") },
    { "debuffs", 20, L("Spieler-Debuffs", "Player debuffs") },
    { "target", 30, L("Ziel: Debuffs", "Target: debuffs"),
        L("Debuffs am Zielframe, deine eigenen zuerst.", "Debuffs on the target frame, yours first."), true },
    { "targetBuffs", 40, L("Ziel: Buffs", "Target: buffs"),
        L("Buffs am Zielframe.", "Buffs on the target frame.") },
    { "focus", 50, L("Fokus", "Focus"),
        L("Debuffs über dem Fokusframe.", "Debuffs above the focus frame.") },
    { "boss", 60, L("Bosse", "Bosses"),
        L("Deine eigenen Debuffs an den Bossframes, klein.", "Your own debuffs on the boss frames, small.") },
}

-- short labels for the pill row (the titles are too long for six chips side by side)
local PILL = {
    buffs = L("Buffs", "Buffs"), debuffs = L("Debuffs", "Debuffs"), target = L("Ziel-Debuffs", "Target debuffs"),
    targetBuffs = L("Ziel-Buffs", "Target buffs"), focus = L("Fokus", "Focus"), boss = L("Bosse", "Bosses"),
}

for i = 1, #PAGES do
    local def = PAGES[i]
    Schema.Page({ id = "auras." .. def[1], parent = "auras", order = def[2], icon = "auras", module = "auras",
        title = def[3], desc = def[4], tab = "displays", pill = PILL[def[1]], pillState = "modules.auras." .. def[1] .. ".enabled",
        copyGroup = "displays", copyBase = "modules.auras." .. def[1] .. "." })
    Schema.Add("auras." .. def[1], controls(def[1], def[5]))
end

-- The quick settings of the layout editor's properties panel (Layout/EditorPanelSettings.lua) for the two displays
-- that are layout items of their own.
do
    local Panel = ns.Editor and ns.Editor.Panel
    if not (Panel and Panel.RegisterSettings) then
        return
    end
    for _, name in ipairs({ "buffs", "debuffs" }) do
        local base = "modules.auras." .. name .. "."
        Panel.RegisterSettings(name, function()
            return {
                Panel.PathEntry("size", L("Symbolgröße", "Icon size"), base .. "size", 12, 64),
                Panel.PathEntry("perRow", L("Symbole pro Zeile", "Icons per row"), base .. "perRow", 1, 20),
                ns.Visibility.PanelEntry(base .. "visibility", { "always", "combat", "nocombat" }),
            }
        end, "auras." .. name)
    end
end
