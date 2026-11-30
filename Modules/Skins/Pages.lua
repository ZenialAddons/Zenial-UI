local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local SK = ns.Skins

-- Settings page of the skins module. Every default under modules.skins has exactly one control.
Schema.Page({ id = "skins", order = 340, icon = "windows", module = "skins",
    title = L("Oberflächen-Stile", "Interface skins"),
    desc = L("Questtracker, Mikromenü, Beutefenster, Meldungen, Spiegel-Timer, Schadensmesser, Taschen, Charakterfenster, Zauberbuch, Talente, Berufe und Lehrer im ZENIAL-Stil.",
        "Quest tracker, micro menu, loot window, alerts, mirror timers, damage meter, bags, character window, spellbook, talents, professions and trainers in the ZENIAL style.") })

local function soundValues()
    local list = ns.Sound and ns.Sound.LIST or {}
    local out = {}
    for i = 1, #list do
        out[i] = { list[i].key, list[i].label }
    end
    return out
end

-- Sets a sound choice and lets the player hear it.
local function setSound(path)
    return function(value)
        ns.DB.Set(path, value)
        if ns.Sound and ns.Sound.Test then
            ns.Sound.Test(value)
        end
    end
end

local function autoOff()
    return ns.DB.Get("modules.skins.trackerAuto") ~= true
end

local function utilityLoaded()
    local _, loaded = C_AddOns.IsAddOnLoaded("ZenialUtility")
    return loaded == true
end

-- Smart Layout sets the panel of the quest tracker while it is a member of the column
local function trackerInColumn()
    local Stack = ns.Stack
    return Stack ~= nil and Stack.IsMember("tracker")
end

-- Smart Layout sets the panel and the width of the damage meter while it is chosen for the column
local function meterInColumn()
    return SK.MeterInColumn()
end

Schema.Add("skins", {
    { type = "text",
        text = function()
            return L("Die Größe dieser Fenster stellst du im Bearbeitungsmodus von WoW ein, die Position von Questtracker "
                .. "und Schadensmesser im Layout-Editor von ZENIAL UI. Schriftgröße und Deckkraft des Questtrackers "
                .. "stellst du ebenfalls im Bearbeitungsmodus ein.",
                "Set the size of these windows in WoW's Edit Mode, the position of the quest tracker and the damage meter "
                .. "in ZENIAL UI's layout editor. Set the text size and opacity of the quest tracker in Edit Mode as well.")
        end },
    { type = "header", label = SK.TITLES.tracker },
    { type = "toggle", path = "modules.skins.tracker",
        label = L("Questtracker gestalten", "Restyle the quest tracker"),
        desc = L("Die Gegenstandsschaltflächen bleiben unverändert.", "The item buttons stay as they are.") },
    { type = "toggle", more = true, path = "modules.skins.trackerLayout", protected = true,
        label = L("Position über ZENIAL UI", "Position through ZENIAL UI"),
        desc = L("Verschieben im Layout-Editor von ZENIAL UI, nicht im Bearbeitungsmodus von Blizzard.",
            "Move it in ZENIAL UI's layout editor, not in Blizzard's Edit Mode.") },
    { type = "toggle", more = true, path = "modules.skins.trackerBackground",
        label = L("Hintergrundfläche", "Background panel"),
        desc = function()
            if trackerInColumn() then
                return L("Smart Layout bestimmt die Fläche.", "Smart Layout sets the panel.")
            end
            return L("Ersetzt den Hintergrund von Blizzard.", "Replaces Blizzard's background.")
        end,
        disabled = trackerInColumn },
    { type = "toggle", more = true, path = "modules.skins.trackerHeader",
        label = L("Kopfzeile „Alle Ziele“", "“All Objectives” header"),
        desc = L("Bei eingeklapptem Questtracker bleibt sie immer sichtbar.",
            "It always stays visible while the quest tracker is collapsed.") },
    { type = "toggle", more = true, path = "modules.skins.trackerZoneFirst",
        label = L("Quests im Gebiet zuerst", "Quests in this zone first"),
        desc = L("Ändert nur die Reihenfolge, nicht welche Quests verfolgt werden.",
            "Changes only the order, not which quests are tracked.") },
    { type = "toggle", more = true, path = "modules.skins.trackerColors",
        label = L("Fortschritt in Farbe", "Progress in colour"),
        desc = L("Ziele mit Zähler färben sich von Rot über Gelb nach Grün, erledigte werden abgedunkelt.",
            "Objectives with a counter go from red through yellow to green, finished ones are dimmed.") },
    { type = "toggle", more = true, path = "modules.skins.trackerSoundObjective",
        label = L("Ton bei erledigtem Ziel", "Sound for a finished objective") },
    { type = "select", more = true, path = "modules.skins.trackerSoundObjectiveKey", values = soundValues,
        set = setSound("modules.skins.trackerSoundObjectiveKey"),
        label = L("Ton für Ziel", "Objective sound"),
        disabled = function() return ns.DB.Get("modules.skins.trackerSoundObjective") ~= true end },
    { type = "toggle", more = true, path = "modules.skins.trackerSoundQuest",
        label = L("Ton bei erledigter Quest", "Sound for a finished quest") },
    { type = "select", more = true, path = "modules.skins.trackerSoundQuestKey", values = soundValues,
        set = setSound("modules.skins.trackerSoundQuestKey"),
        label = L("Ton für Quest", "Quest sound"),
        disabled = function() return ns.DB.Get("modules.skins.trackerSoundQuest") ~= true end },
    { type = "toggle", more = true, path = "modules.skins.trackerAuto",
        label = L("Quests des Gebiets automatisch verfolgen", "Track the quests of the area automatically"),
        desc = L("Beim Verlassen des Gebiets werden sie wieder gelöst, was du selbst verfolgst, bleibt unberührt.",
            "They are untracked when you leave the area, what you track yourself is left alone.") },
    { type = "toggle", more = true, path = "modules.skins.trackerAutoSkipDone", disabled = autoOff,
        label = L("Erledigte Quests auslassen", "Skip finished quests") },
    { type = "toggle", more = true, path = "modules.skins.trackerAutoSkipLow", disabled = autoOff,
        label = L("Zu niedrige Quests auslassen", "Skip quests that are too low") },
    { type = "toggle", more = true, path = "modules.skins.trackerAutoSkipRepeat", disabled = autoOff,
        label = L("Wiederholbare Quests auslassen", "Skip repeatable quests") },
    { type = "header", label = SK.TITLES.micromenu },
    { type = "toggle", path = "modules.skins.micromenu",
        label = L("Mikromenü gestalten", "Restyle the micro menu"),
        desc = L("Hebt die Schaltfläche unter dem Mauszeiger in der Akzentfarbe hervor.",
            "Highlights the button under the mouse in the accent colour.") },
    { type = "toggle", more = true, path = "modules.skins.micromenuPanel",
        label = L("Fläche hinter den Schaltflächen", "Panel behind the buttons"),
        desc = L("Ersetzt die Grafik von Blizzard hinter den Schaltflächen.",
            "Replaces Blizzard's art behind the buttons.") },
    { type = "toggle", more = true, path = "modules.skins.micromenuButtons",
        label = L("Eigene Symbole", "Own icons"),
        desc = L("Flache Tasten mit eigenen Symbolen statt der Grafik von Blizzard.",
            "Flat buttons with own icons instead of Blizzard's art.") },
    { type = "header", label = SK.TITLES.loot },
    { type = "text", hidden = function() return not utilityLoaded() end,
        text = function()
            return L("Das Würfelfenster gehört ZenialUtility und bleibt unverändert.",
                "The roll window belongs to ZenialUtility and stays unchanged.")
        end },
    { type = "toggle", path = "modules.skins.loot",
        label = L("Beutefenster gestalten", "Restyle the loot window"),
        desc = L("Die Würfelfenster der Gruppe bleiben unverändert.", "The group roll windows stay as they are.") },
    { type = "header", label = SK.TITLES.alerts },
    { type = "toggle", path = "modules.skins.alerts",
        label = L("Meldungen gestalten", "Restyle the alerts"),
        desc = L("Betrifft die Einblendungen für Beute, Erfolge und Ähnliches.",
            "Affects the pop-ups for loot, achievements and the like.") },
    { type = "header", label = SK.TITLES.mirror },
    { type = "toggle", path = "modules.skins.mirror",
        label = L("Spiegel-Timer gestalten", "Restyle the mirror timers"),
        desc = L("Betrifft die Leisten für Atem, Erschöpfung und Totstellen.",
            "Affects the bars for breath, exhaustion and feign death.") },
    { type = "header", label = SK.TITLES.damagemeter },
    { type = "toggle", path = "modules.skins.damagemeter",
        label = L("Schadensmesser gestalten", "Restyle the damage meter"),
        desc = function()
            if meterInColumn() and ns.Stack.WidthOf("damagemeter") then
                return L("Zahlen, Farben und Höhe bleiben bei Blizzard, die Breite bestimmt Smart Layout. Nur den Hauptwert zeigt die knappste Zahlenanzeige im Bearbeitungsmodus von Blizzard.",
                    "Numbers, colours and height stay with Blizzard, Smart Layout sets the width. Only the main value shows with the shortest number display in Blizzard's Edit Mode.")
            end
            return L("Zahlen, Farben und Größe bleiben bei Blizzard.", "Numbers, colours and size stay with Blizzard.")
        end },
    { type = "toggle", more = true, path = "modules.skins.damagemeterLayout", protected = true,
        label = L("Position über ZENIAL UI", "Position through ZENIAL UI"),
        desc = L("Verschieben im Layout-Editor von ZENIAL UI, nicht im Bearbeitungsmodus von Blizzard.",
            "Move it in ZENIAL UI's layout editor, not in Blizzard's Edit Mode.") },
    { type = "toggle", more = true, path = "modules.skins.damagemeterBars",
        label = L("Leistenstil", "Bar style"),
        desc = L("Die Farben der Leisten bleiben bei Blizzard.", "The bar colours stay with Blizzard.") },
    { type = "toggle", more = true, path = "modules.skins.damagemeterPanel",
        label = L("Hintergrundfläche", "Background panel"),
        desc = function()
            if meterInColumn() then
                return L("Smart Layout bestimmt die Fläche.", "Smart Layout sets the panel.")
            end
            return L("Ersetzt den Hintergrund von Blizzard.", "Replaces Blizzard's background.")
        end,
        disabled = meterInColumn },
    { type = "header", label = SK.TITLES.bags },
    { type = "toggle", path = "modules.skins.bags",
        label = L("Taschen gestalten", "Restyle the bags"),
        desc = L("Aufbau, Größe und Position der Taschen bleiben bei Blizzard.",
            "Layout, size and position of the bags stay with Blizzard.") },
    { type = "toggle", more = true, path = "modules.skins.bagbarButtons",
        label = L("Eigene Symbole", "Own icons"),
        desc = L("Flache Tasten mit eigenen Symbolen statt der Grafik von Blizzard.",
            "Flat buttons with own icons instead of Blizzard's art.") },
    { type = "header", label = SK.TITLES.character },
    { type = "toggle", path = "modules.skins.character",
        label = L("Charakterfenster gestalten", "Restyle the character window"),
        desc = L("Zeigt die Gegenstandsstufe an jedem Ausrüstungsplatz, die Werte bleiben von Blizzard.",
            "Shows the item level on every equipment slot, the stats stay Blizzard's.") },
    { type = "header", label = SK.TITLES.spells },
    { type = "toggle", path = "modules.skins.spells",
        label = L("Zauberbuch und Talente gestalten", "Restyle the spellbook and talents"),
        desc = L("Zauber, Ränge und Talente bleiben von Blizzard.",
            "Spells, ranks and talents stay Blizzard's.") },
    { type = "header", label = SK.TITLES.professions },
    { type = "toggle", path = "modules.skins.professions",
        label = L("Berufe und Lehrer gestalten", "Restyle professions and trainers"),
        desc = L("Rezepte, Fertigkeiten und Preise bleiben von Blizzard.",
            "Recipes, skills and prices stay Blizzard's.") },
    { type = "header", label = SK.TITLES.trade },
    { type = "toggle", more = true, path = "modules.skins.trade",
        label = L("Händler, Post und Handel gestalten", "Restyle merchant, mail and trade"),
        desc = L("Preise, Geld und Anhänge bleiben von Blizzard.",
            "Prices, money and attachments stay Blizzard's.") },
    { type = "header", label = SK.TITLES.social },
    { type = "toggle", more = true, path = "modules.skins.social",
        label = L("Freunde, NPC-Dialoge und Quests gestalten", "Restyle friends, NPC dialogs and quests"),
        desc = L("Listen, Questtexte und ihr Pergament bleiben von Blizzard.",
            "Lists, quest texts and their parchment stay Blizzard's.") },
    { type = "header", label = SK.TITLES.misc },
    { type = "toggle", more = true, path = "modules.skins.misc",
        label = L("Weltkarte, Inspektion, Auktionshaus und Spielmenü gestalten", "Restyle world map, inspection, auction house and game menu"),
        desc = L("Die Karte und der Inhalt des Auktionshauses bleiben von Blizzard.",
            "The map and the auction house panels stay Blizzard's.") },
})
