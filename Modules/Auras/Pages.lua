local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema

-- Settings pages of the auras module: one page with the shared options and one child page per display.
-- Every default below modules.auras has exactly one control here (modules.auras.enabled is the module switch on
-- the modules page).

Schema.Page({ id = "auras", order = 140, icon = "auras", module = "auras",
    title = L("Auren", "Auras"),
    desc = L("Buffs und Debuffs von Spieler, Ziel, Fokus und Bossen.",
        "Buffs and debuffs of player, target, focus and bosses.") })

Schema.Add("auras", {
    { type = "header", label = L("Darstellung", "Appearance") },
    { type = "select", path = "modules.auras.expiry",
        label = L("Ablaufanzeige", "Expiry display"),
        desc = L("Gilt auch für Namensplaketten und Gruppenframes.",
            "Also applies to nameplates and group frames."),
        values = { { "clock", L("Uhr", "Clock") }, { "top", L("Von oben nach unten", "Top to bottom") },
            { "off", L("Aus", "Off") } } },
    { type = "header", label = L("PvP", "PvP") },
    { type = "toggle", path = "modules.auras.pvpEmphasis",
        label = L("Kontrolleffekte hervorheben", "Emphasise control effects"),
        desc = L("Zeigt Kontrolleffekte und wichtige Auren an Ziel und Fokus als zusätzliche größere Gruppe.",
            "Shows control effects and important auras on target and focus as an additional larger group.") },
})

local GROWTH = {
    { "RIGHT_DOWN", L("Rechts, nach unten", "Right, down") },
    { "LEFT_DOWN", L("Links, nach unten", "Left, down") },
    { "RIGHT_UP", L("Rechts, nach oben", "Right, up") },
    { "LEFT_UP", L("Links, nach oben", "Left, up") },
}

-- Displays that are one row: the number of icons per row does not apply.
local SINGLE_ROW = { target = true, targetBuffs = true, focus = true }

-- Displays whose rows may grow by a text line: the time can sit below the icons.
local TIME_BELOW = { buffs = true, debuffs = true }

local function controls(name, ownOptions)
    local p = "modules.auras." .. name .. "."
    local list = {
        { type = "toggle", path = p .. "enabled",
            label = L("Anzeige aktiv", "Display enabled") },
        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = p .. "size", min = 12, max = 64, step = 1,
            label = L("Symbolgröße", "Icon size") },
        { type = "slider", path = p .. "spacing", min = 0, max = 16, step = 1,
            label = L("Abstand", "Spacing") },
        { type = "slider", path = p .. "max", min = 1, max = 40, step = 1,
            label = L("Höchstzahl", "Maximum"),
            desc = L("Das Leistungsprofil kann die Höchstzahl weiter begrenzen.",
                "The performance profile may limit the maximum further.") },
        { type = "select", path = p .. "growth", values = GROWTH,
            label = L("Wachstumsrichtung", "Growth direction") },
    }
    if not SINGLE_ROW[name] then
        table.insert(list, 5, { type = "slider", path = p .. "perRow", min = 1, max = 20, step = 1,
            label = L("Symbole pro Zeile", "Icons per row") })
    end
    if ownOptions then
        list[#list + 1] = { type = "header", label = L("Eigene Debuffs", "Own debuffs") }
        list[#list + 1] = { type = "toggle", path = p .. "ownFirst",
            label = L("Eigene zuerst", "Own first"),
            desc = L("Zeigt deine eigenen Debuffs in einer eigenen, größeren Gruppe vor allen anderen.",
                "Shows your own debuffs in a separate larger group ahead of all others.") }
        list[#list + 1] = { type = "slider", path = p .. "ownSize", min = 12, max = 64, step = 1,
            label = L("Größe eigener Debuffs", "Size of own debuffs") }
    end
    local show = {
        { type = "header", label = L("Inhalt", "Content") },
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
            list[#list + 1] = { type = "toggle", path = p .. "timeBelow",
                label = L("Restzeit unter dem Symbol", "Time below the icon"),
                desc = L("Aus: Die Zeit steht am unteren Rand im Symbol.",
                    "Off: the time sits at the bottom edge of the icon.") }
        end
    end
    return list
end

local PAGES = {
    { "buffs", 10, L("Spieler-Buffs", "Player buffs"),
        L("Deine Buffs, einschließlich Waffenverzauberungen.",
            "Your buffs, including weapon enchantments.") },
    { "debuffs", 20, L("Spieler-Debuffs", "Player debuffs") },
    { "target", 30, L("Ziel: Debuffs", "Target: debuffs"),
        L("Debuffs in einer Reihe über dem Zielframe, deine eigenen zuerst.", "Debuffs in one row above the target frame, yours first."), true },
    { "targetBuffs", 40, L("Ziel: Buffs", "Target: buffs"),
        L("Buffs in einer Reihe über den Debuffs des Zielframes.", "Buffs in one row above the debuffs of the target frame.") },
    { "focus", 50, L("Fokus", "Focus"),
        L("Debuffs über dem Fokusframe.", "Debuffs above the focus frame.") },
    { "boss", 60, L("Bosse", "Bosses"),
        L("Deine eigenen Debuffs an den Bossframes, klein.", "Your own debuffs on the boss frames, small.") },
}

for i = 1, #PAGES do
    local def = PAGES[i]
    Schema.Page({ id = "auras." .. def[1], parent = "auras", order = def[2], icon = "auras", module = "auras",
        title = def[3], desc = def[4] })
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
            }
        end, "auras." .. name)
    end
end
