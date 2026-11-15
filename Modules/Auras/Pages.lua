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
    { type = "header", label = L("Darstellung", "Rendering") },
    { type = "select", path = "modules.auras.engine",
        label = L("Aura-Engine", "Aura engine"),
        desc = L("„Automatisch“ nutzt den Aura-Container des Clients, sobald er verfügbar ist, sonst eigene Symbole.",
            "\"Automatic\" uses the client's aura container when it is available, otherwise own icons."),
        values = {
            { "auto", L("Automatisch", "Automatic"),
                L("Container des Clients, wenn möglich.", "The client's container when possible.") },
            { "container", L("Aura-Container", "Aura container"),
                L("Erzwingt den Container des Clients.", "Forces the client's container.") },
            { "icons", L("Eigene Symbole", "Own icons"),
                L("Erzwingt die eigenen Symbole.", "Forces the own icons.") },
        } },
    { type = "header", label = L("PvP", "PvP") },
    { type = "toggle", path = "modules.auras.pvpEmphasis",
        label = L("Kontrolleffekte hervorheben", "Emphasize control effects"),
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

local function controls(name, ownOptions)
    local p = "modules.auras." .. name .. "."
    local list = {
        { type = "toggle", path = p .. "enabled",
            label = L("Anzeige aktiv", "Display enabled"),
            desc = L("Schaltet diese Aura-Anzeige ein oder aus.", "Turns this aura display on or off.") },
        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
        { type = "slider", path = p .. "size", min = 12, max = 64, step = 1,
            label = L("Symbolgröße", "Icon size"),
            desc = L("Kantenlänge eines Aura-Symbols.", "Edge length of one aura icon.") },
        { type = "slider", path = p .. "spacing", min = 0, max = 16, step = 1,
            label = L("Abstand", "Spacing"),
            desc = L("Abstand zwischen zwei Symbolen.", "Gap between two icons.") },
        { type = "slider", path = p .. "max", min = 1, max = 40, step = 1,
            label = L("Höchstzahl", "Maximum"),
            desc = L("Höchstzahl der Symbole; das Leistungsprofil kann sie weiter begrenzen.",
                "Highest number of icons; the performance profile may limit it further.") },
        { type = "select", path = p .. "growth", values = GROWTH,
            label = L("Wachstumsrichtung", "Growth direction"),
            desc = L("Legt fest, von welcher Ecke aus die Symbole wachsen.",
                "Sets the corner the icons grow from.") },
    }
    if not SINGLE_ROW[name] then
        table.insert(list, 5, { type = "slider", path = p .. "perRow", min = 1, max = 20, step = 1,
            label = L("Symbole pro Zeile", "Icons per row"),
            desc = L("Anzahl der Symbole, nach der eine neue Zeile beginnt.",
                "Number of icons after which a new row starts.") })
    end
    if ownOptions then
        list[#list + 1] = { type = "header", label = L("Eigene Debuffs", "Own debuffs") }
        list[#list + 1] = { type = "toggle", path = p .. "ownFirst",
            label = L("Eigene zuerst", "Own first"),
            desc = L("Zeigt deine eigenen Debuffs in einer eigenen, größeren Gruppe vor allen anderen.",
                "Shows your own debuffs in a separate larger group ahead of all others.") }
        list[#list + 1] = { type = "slider", path = p .. "ownSize", min = 12, max = 64, step = 1,
            label = L("Größe eigener Debuffs", "Size of own debuffs"),
            desc = L("Kantenlänge der Symbole deiner eigenen Debuffs.",
                "Edge length of the icons of your own debuffs.") }
    end
    local show = {
        { type = "header", label = L("Inhalt", "Content") },
        { type = "toggle", path = p .. "showDuration",
            label = L("Ablaufanzeige", "Duration swipe"),
            desc = L("Zeigt die verbleibende Zeit als Abdunklung auf dem Symbol.",
                "Shows the remaining time as a swipe over the icon.") },
        { type = "toggle", path = p .. "showTime",
            label = L("Restzeit als Text", "Remaining time as text"),
            desc = L("Schreibt die verbleibende Zeit als Zahl auf das Symbol.",
                "Writes the remaining time as a number on the icon.") },
        { type = "toggle", path = p .. "showStacks",
            label = L("Stapel anzeigen", "Show stacks"),
            desc = L("Zeigt die Anzahl der Stapel in der Ecke des Symbols.",
                "Shows the number of stacks in the corner of the icon.") },
        { type = "toggle", path = p .. "dispelBorder",
            label = L("Rahmen nach Bannart", "Border by dispel type"),
            desc = L("Färbt den Rahmen nach Magie, Fluch, Krankheit, Gift oder Blutung.",
                "Colors the border by magic, curse, disease, poison or bleed.") },
        { type = "toggle", path = p .. "tooltips",
            label = L("Tooltips", "Tooltips"),
            desc = L("Zeigt beim Darüberfahren eine Beschreibung der Aura, soweit der Client sie erlaubt.",
                "Shows a description of the aura on mouse-over where the client allows it.") },
    }
    for i = 1, #show do
        list[#list + 1] = show[i]
    end
    return list
end

local PAGES = {
    { "buffs", 10, L("Spieler-Buffs", "Player buffs"),
        L("Deine Buffs, einschließlich Waffenverzauberungen, wenn der Client sie liefert.",
            "Your buffs, including weapon enchantments when the client supplies them.") },
    { "debuffs", 20, L("Spieler-Debuffs", "Player debuffs"),
        L("Deine Debuffs mit Rahmen nach Bannart.", "Your debuffs with a border by dispel type.") },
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
