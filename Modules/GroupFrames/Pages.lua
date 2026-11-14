local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local GF = ns.GroupFrames

-- Settings pages of the group frames module: one parent page, one child page for the party and one for the raid.
-- Every default below modules.groupframes has exactly one control here (modules.groupframes.enabled is the module
-- switch on the modules page). Controls that change protected frames are marked: they take effect after combat.

local ROOT = "modules.groupframes."

Schema.Page({ id = "groupframes", order = 35, icon = "group", module = "groupframes",
    title = L("Gruppe und Raid", "Party and raid"),
    desc = L("Frames für Gruppe und Raid mit Rollen, Reichweite, Debuffs und eigenen Heilungseffekten.",
        "Frames for party and raid with roles, range, debuffs and your own healing effects.") })

Schema.Add("groupframes", {
    { type = "text", text = L("Die Gruppe und der Raid haben je eine Seite mit Größe, Anordnung, Anzeige und Auren. Wo die Frames stehen, legst du im Layout-Editor fest; Änderungen an Größe und Anordnung wirken im Kampf erst danach.",
        "The party and the raid each have a page with size, arrangement, display and auras. Where the frames sit is set in the layout editor; changes to size and arrangement only take effect after combat.") },
    { type = "header", label = L("Klickbelegung", "Click casting") },
    { type = "toggle", path = ROOT .. "clickcast.enabled", protected = true,
        label = L("Klickbelegung verwenden", "Use click bindings"),
        desc = L("Legt die Zauber und Aktionen der Seite Klickbelegung auf Mausklicks der Gruppen- und Raidframes; ausgeschaltet gelten nur die Standardklicks.",
            "Puts the spells and actions of the click casting page on mouse clicks of the party and raid frames; when off only the default clicks apply.") },
    { type = "toggle", path = ROOT .. "clickcast.unitFrames", protected = true,
        label = L("Auch auf den Einheitenframes", "Also on the unit frames"),
        desc = L("Legt dieselben Belegungen auch auf Spieler, Ziel, Fokus, Begleiter und die übrigen Einheitenframes.",
            "Puts the same bindings on the player, target, focus, pet and the other unit frames.") },
})

local GROWTH = {
    { "DOWN", L("Nach unten", "Down") }, { "UP", L("Nach oben", "Up") },
    { "RIGHT", L("Nach rechts", "Right") }, { "LEFT", L("Nach links", "Left") },
}

local function size(path, kindLabel, min, max)
    return { type = "slider", path = path, min = min, max = max, step = 1, unit = "px", protected = true,
        label = kindLabel[1], desc = kindLabel[2] }
end

-- Size and arrangement ------------------------------------------------------------------------------------------------

local function arrangement(kind)
    local base = ROOT .. kind .. "."
    local out = {
        { type = "toggle", path = base .. "enabled", protected = true,
            label = kind == "party" and L("Gruppenframes verwenden", "Use the party frames")
                or L("Raidframes verwenden", "Use the raid frames"),
            desc = kind == "party"
                and L("Schaltet die eigenen Gruppenframes ein oder aus; Blizzards Frames kehren erst nach einem Neustart zurück.",
                    "Turns the own party frames on or off; Blizzard's frames only return after a restart.")
                or L("Schaltet die eigenen Raidframes ein oder aus; Blizzards Frames kehren erst nach einem Neustart zurück.",
                    "Turns the own raid frames on or off; Blizzard's frames only return after a restart.") },
        { type = "header", label = L("Größe und Anordnung", "Size and arrangement") },
    }
    if kind == "party" then
        out[#out + 1] = size(base .. "width", { L("Breite", "Width"),
            L("Die Breite eines Gruppenframes.", "The width of one party frame.") }, 60, 400)
        out[#out + 1] = size(base .. "height", { L("Höhe", "Height"),
            L("Die Höhe eines Gruppenframes.", "The height of one party frame.") }, 20, 120)
    else
        local TEXT = {
            small = {
                { L("Breite (klein)", "Width (small)"), L("Die Breite eines Raidframes bei bis zu 10 Spielern.",
                    "The width of one raid frame with up to 10 players.") },
                { L("Höhe (klein)", "Height (small)"), L("Die Höhe eines Raidframes bei bis zu 10 Spielern.",
                    "The height of one raid frame with up to 10 players.") },
            },
            medium = {
                { L("Breite (mittel)", "Width (medium)"), L("Die Breite eines Raidframes bei bis zu 25 Spielern.",
                    "The width of one raid frame with up to 25 players.") },
                { L("Höhe (mittel)", "Height (medium)"), L("Die Höhe eines Raidframes bei bis zu 25 Spielern.",
                    "The height of one raid frame with up to 25 players.") },
            },
            large = {
                { L("Breite (groß)", "Width (large)"), L("Die Breite eines Raidframes bei bis zu 40 Spielern.",
                    "The width of one raid frame with up to 40 players.") },
                { L("Höhe (groß)", "Height (large)"), L("Die Höhe eines Raidframes bei bis zu 40 Spielern.",
                    "The height of one raid frame with up to 40 players.") },
            },
        }
        for _, bracket in ipairs(GF.BRACKETS) do
            out[#out + 1] = size(base .. "sizes." .. bracket .. ".width", TEXT[bracket][1], 40, 240)
            out[#out + 1] = size(base .. "sizes." .. bracket .. ".height", TEXT[bracket][2], 16, 120)
        end
    end
    out[#out + 1] = { type = "slider", path = base .. "spacing", min = 0, max = 20, step = 1, unit = "px",
        protected = true,
        label = L("Abstand", "Spacing"),
        desc = L("Der Abstand zwischen zwei Frames.", "The gap between two frames.") }
    out[#out + 1] = { type = "select", path = base .. "orientation", protected = true,
        label = L("Ausrichtung", "Orientation"),
        desc = kind == "party"
            and L("Senkrecht stapelt die Mitglieder, waagerecht stellt sie nebeneinander.",
                "Vertical stacks the members, horizontal puts them side by side.")
            or L("Senkrecht stapelt die Mitglieder einer Gruppe, waagerecht stellt sie nebeneinander.",
                "Vertical stacks the members of a group, horizontal puts them side by side."),
        values = { { "vertical", L("Senkrecht", "Vertical") }, { "horizontal", L("Waagerecht", "Horizontal") } } }
    out[#out + 1] = { type = "select", path = base .. "growth", protected = true, values = GROWTH,
        label = L("Wachstumsrichtung", "Growth direction"),
        desc = L("Die Richtung der Mitglieder; bei senkrechter Ausrichtung zählen oben und unten, bei waagerechter links und rechts.",
            "The direction of the members; vertical uses up and down, horizontal uses left and right.") }
    if kind == "raid" then
        out[#out + 1] = { type = "select", path = base .. "groupGrowth", protected = true, values = GROWTH,
            label = L("Richtung der Gruppen", "Group direction"),
            desc = L("Die Richtung, in der weitere Gruppen angefügt werden: quer zur Wachstumsrichtung der Mitglieder.",
                "The direction in which further groups are added: across the growth direction of the members.") }
        out[#out + 1] = { type = "select", path = base .. "sort", protected = true,
            label = L("Sortierung", "Sorting"),
            desc = L("Ordnet den Raid nach Raidgruppen, nach zugewiesener Rolle (Tanks, Heiler, Schaden) oder nach Klasse.",
                "Orders the raid by raid group, by assigned role (tanks, healers, damage) or by class."),
            values = { { "group", L("Raidgruppe", "Raid group") }, { "role", L("Rolle", "Role") },
                { "class", L("Klasse", "Class") } } }
        out[#out + 1] = { type = "select", path = base .. "layoutMode", protected = true,
            label = L("Anordnung der Raidgruppen", "Raid group arrangement"),
            desc = L("Je Gruppe stellt jede Raidgruppe in eine eigene Spalte, Fließend füllt Blöcke zu fünf; nach Rolle oder Klasse sortiert gilt immer Fließend.",
                "By group puts every raid group in a column of its own, flowing fills blocks of five; sorted by role or class it is always flowing."),
            values = { { "groups", L("Je Gruppe", "By group") }, { "flow", L("Fließend", "Flowing") } },
            disabled = function()
                return ns.DB.Get(base .. "sort") ~= "group"
            end }
        out[#out + 1] = { type = "toggle", path = base .. "hideEmptyGroups", protected = true,
            label = L("Leere Gruppen ausblenden", "Hide empty groups"),
            desc = L("Gruppen ohne Mitglieder nehmen keinen Platz ein und die übrigen rücken zusammen; ausgeschaltet behält jede Gruppe ihre feste Spalte.",
                "Groups without members take no room and the others close up; when off every group keeps its fixed column."),
            disabled = function()
                return ns.DB.Get(base .. "sort") ~= "group" or ns.DB.Get(base .. "layoutMode") ~= "groups"
            end }
    else
        out[#out + 1] = { type = "toggle", path = base .. "showPlayer", protected = true,
            label = L("Mich selbst anzeigen", "Show myself"),
            desc = L("Zeigt auch dein eigenes Frame in der Gruppe.", "Also shows your own frame in the party.") }
        out[#out + 1] = { type = "toggle", path = base .. "showSolo", protected = true,
            label = L("Auch allein anzeigen", "Also show when solo"),
            desc = L("Zeigt dein Frame auch dann, wenn du in keiner Gruppe bist.",
                "Shows your frame even when you are not in a group.") }
        out[#out + 1] = { type = "toggle", path = base .. "useRaidStyle", protected = true,
            label = L("Raid-Darstellung nutzen", "Use the raid style"),
            desc = L("Zeigt auch Gruppen mit fünf Spielern mit den Raidframes (Größen und Sortierung des Raids).",
                "Also shows groups of five players with the raid frames (sizes and sorting of the raid).") }
    end
    return out
end

-- Display --------------------------------------------------------------------------------------------------------------

local function display(kind)
    local base = ROOT .. kind .. "."
    return {
        { type = "header", label = L("Anzeige", "Display") },
        { type = "select", path = base .. "healthColor",
            label = L("Farbe der Lebensleiste", "Health bar colour"),
            desc = L("Färbt die Leiste nach der Klasse oder in einer einzigen Farbe.",
                "Colours the bar by class or in one single colour."),
            values = { { "class", L("Klassenfarbe", "Class colour") }, { "single", L("Eine Farbe", "Single colour") } } },
        { type = "color", path = base .. "healthSingle", alpha = false,
            label = L("Einzelne Farbe", "Single colour"),
            desc = L("Die Farbe der Leiste, wenn sie nicht nach der Klasse gefärbt wird.",
                "The bar colour when it is not coloured by class."),
            disabled = function()
                return ns.DB.Get(base .. "healthColor") ~= "single"
            end },
        { type = "select", path = base .. "text",
            label = L("Text", "Text"),
            desc = L("Was in der Mitte steht; der Fehlbetrag unter dem Namen braucht eine Höhe ab etwa 34.",
                "What the centre shows; the missing health under the name needs a height of about 34 or more."),
            values = {
                { "name", L("Name", "Name") },
                { "name-deficit", L("Name und Fehlbetrag", "Name and missing health") },
                { "deficit", L("Fehlbetrag", "Missing health") },
                { "percent", L("Prozent", "Percent") },
                { "none", L("Kein Text", "No text") },
            } },
        { type = "toggle", path = base .. "healPrediction",
            label = L("Eingehende Heilung", "Incoming heals"),
            desc = L("Zeigt die Heilung, die gerade gewirkt wird, als hellere Verlängerung der Leiste.",
                "Shows the healing being cast as a lighter extension of the bar.") },
        { type = "toggle", path = base .. "lowHealth",
            label = L("Warnung bei wenig Leben", "Low health warning"),
            desc = L("Färbt die Leiste rot, wenn das Leben unter 35 Prozent fällt.",
                "Tints the bar red when health falls below 35 percent.") },
        { type = "header", label = L("Ressource", "Resource") },
        { type = "select", path = base .. "power.mode",
            label = L("Ressourcenleiste", "Resource bar"),
            desc = L("Zeigt die dünne Leiste am unteren Rand für alle, nur für Heiler oder gar nicht.",
                "Shows the thin bar at the bottom for everyone, for healers only or not at all."),
            values = { { "all", L("Für alle", "For everyone") }, { "healers", L("Nur Heiler", "Healers only") },
                { "none", L("Keine", "None") } } },
        { type = "slider", path = base .. "power.height", min = 1, max = 12, step = 1, unit = "px",
            label = L("Höhe der Ressourcenleiste", "Resource bar height"),
            desc = L("Die Höhe der dünnen Leiste am unteren Rand.", "The height of the thin bar at the bottom.") },
        { type = "header", label = L("Reichweite", "Range") },
        { type = "toggle", path = base .. "range.enabled",
            label = L("Außer Reichweite ausblenden", "Fade out of range"),
            desc = L("Blendet Spieler außerhalb der Reichweite ab.", "Fades players that are out of range.") },
        { type = "slider", path = base .. "range.alpha", min = 0, max = 1, step = 0.05, format = "%.2f",
            label = L("Deckkraft außer Reichweite", "Opacity out of range"),
            desc = L("Wie deutlich ein Spieler außerhalb der Reichweite noch zu sehen ist.",
                "How clearly a player out of range is still visible.") },
        { type = "header", label = L("Symbole und Hervorhebungen", "Icons and highlights") },
        { type = "toggle", path = base .. "role",
            label = L("Rollensymbol", "Role icon"),
            desc = L("Zeigt das Symbol der zugewiesenen Rolle.", "Shows the icon of the assigned role.") },
        { type = "toggle", path = base .. "leader",
            label = L("Anführer und Assistenten", "Leader and assistants"),
            desc = L("Markiert den Gruppenleiter und die Assistenten.", "Marks the group leader and the assistants.") },
        { type = "toggle", path = base .. "raidTarget",
            label = L("Zielmarkierung", "Raid marker"),
            desc = L("Zeigt die Zielmarkierung des Spielers.", "Shows the raid marker of the player.") },
        { type = "toggle", path = base .. "threat",
            label = L("Bedrohungsrahmen", "Threat outline"),
            desc = L("Zeichnet einen Rahmen in der Bedrohungsfarbe um Spieler mit Aggro.",
                "Draws an outline in the threat colour around players with aggro.") },
        { type = "toggle", path = base .. "targetHighlight",
            label = L("Ziel hervorheben", "Highlight the target"),
            desc = L("Umrandet das Frame des Spielers, den du im Ziel hast.",
                "Outlines the frame of the player you have targeted.") },
        { type = "toggle", path = base .. "readyCheck",
            label = L("Bereitschaftscheck", "Ready check"),
            desc = L("Zeigt während eines Bereitschaftschecks, wer bereit ist.",
                "Shows who is ready during a ready check.") },
        { type = "toggle", path = base .. "resurrect",
            label = L("Eingehende Wiederbelebung", "Incoming resurrection"),
            desc = L("Zeigt ein Symbol, wenn für einen toten Spieler eine Wiederbelebung läuft.",
                "Shows an icon when a resurrection is on its way to a dead player.") },
        { type = "toggle", path = base .. "summon",
            label = L("Ausstehende Beschwörung", "Pending summon"),
            desc = L("Zeigt ein Symbol, wenn ein Spieler eine Beschwörung noch annehmen muss.",
                "Shows an icon while a player still has to accept a summon.") },
    }
end

-- Auras ------------------------------------------------------------------------------------------------------------------

local function auras(kind)
    local base = ROOT .. kind .. "."
    return {
        { type = "header", label = L("Auren", "Auras") },
        { type = "toggle", path = base .. "dispel.enabled",
            label = L("Bannbarer Debuff", "Dispellable debuff"),
            desc = L("Zeigt einen größeren Debuff, den du bannen kannst, mit Rahmen in der Farbe der Bannart.",
                "Shows a larger debuff you can dispel, with a border in the colour of its dispel type.") },
        { type = "slider", path = base .. "dispel.size", min = 8, max = 40, step = 1, unit = "px",
            label = L("Größe des bannbaren Debuffs", "Size of the dispellable debuff"),
            desc = L("Die Kantenlänge des Symbols.", "The edge length of the icon.") },
        { type = "toggle", path = base .. "debuffs.enabled",
            label = L("Debuffs", "Debuffs"),
            desc = L("Zeigt kleine Symbole der Debuffs, die für den Raid wichtig sind, unten links.",
                "Shows small icons of the debuffs that matter for the raid at the bottom left.") },
        { type = "slider", path = base .. "debuffs.max", min = 1, max = 6, step = 1,
            label = L("Anzahl der Debuffs", "Number of debuffs"),
            desc = L("Höchstzahl der Debuff-Symbole; das Leistungsprofil kann sie weiter begrenzen.",
                "Highest number of debuff icons; the performance profile may limit it further.") },
        { type = "slider", path = base .. "debuffs.size", min = 8, max = 32, step = 1, unit = "px",
            label = L("Größe der Debuffs", "Size of the debuffs"),
            desc = L("Die Kantenlänge eines Debuff-Symbols.", "The edge length of one debuff icon.") },
        { type = "toggle", path = base .. "ownBuffs.enabled",
            label = L("Eigene Heilungseffekte", "Own healing effects"),
            desc = L("Zeigt deine eigenen Buffs auf dem Spieler, zum Beispiel Heilung über Zeit, oben rechts.",
                "Shows your own buffs on the player, such as healing over time, at the top right.") },
        { type = "slider", path = base .. "ownBuffs.max", min = 1, max = 6, step = 1,
            label = L("Anzahl der eigenen Effekte", "Number of own effects"),
            desc = L("Höchstzahl der Symbole; das Leistungsprofil kann sie weiter begrenzen.",
                "Highest number of icons; the performance profile may limit it further.") },
        { type = "slider", path = base .. "ownBuffs.size", min = 8, max = 32, step = 1, unit = "px",
            label = L("Größe der eigenen Effekte", "Size of the own effects"),
            desc = L("Die Kantenlänge eines Symbols.", "The edge length of one icon.") },
    }
end

local function preview(kind)
    local start = kind == "party" and GF.StartPartyPreview or GF.StartRaidPreview
    return {
        { type = "header", label = L("Vorschau", "Preview") },
        { type = "action", button = L("Vorschau", "Preview"),
            label = L("Vorschau starten", "Start preview"),
            desc = kind == "party"
                and L("Zeigt eine simulierte Gruppe mit fünf Spielern.", "Shows a simulated group of five players.")
                or L("Zeigt einen simulierten Raid; jeder Druck wechselt von 10 über 25 zu 40 Spielern.",
                    "Shows a simulated raid; each press goes on from 10 to 25 to 40 players."),
            disabled = function()
                return ns.C.inCombat()
            end,
            run = function()
                start()
            end },
        { type = "action", button = L("Beenden", "End"),
            label = L("Vorschau beenden", "End preview"),
            desc = L("Blendet die simulierten Spieler aus und zeigt wieder die echte Gruppe.",
                "Hides the simulated players and shows the real group again."),
            run = function()
                GF.EndPreview()
            end },
    }
end

local PAGES = {
    { "party", 10, L("Gruppe", "Party"), L("Die Frames deiner Gruppe mit bis zu fünf Spielern.",
        "The frames of your group of up to five players.") },
    { "raid", 20, L("Raid", "Raid"), L("Die Frames deines Raids mit bis zu 40 Spielern.",
        "The frames of your raid with up to 40 players.") },
}

for _, def in ipairs(PAGES) do
    local id = "groupframes." .. def[1]
    Schema.Page({ id = id, parent = "groupframes", order = def[2], icon = "group", module = "groupframes",
        title = def[3], desc = def[4] })
    local controls = {}
    for _, part in ipairs({ arrangement(def[1]), display(def[1]), auras(def[1]), preview(def[1]) }) do
        for i = 1, #part do
            controls[#controls + 1] = part[i]
        end
    end
    Schema.Add(id, controls)
end
