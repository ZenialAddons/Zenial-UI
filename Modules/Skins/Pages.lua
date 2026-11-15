local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local SK = ns.Skins

-- Settings page of the skins module. Every default under modules.skins has exactly one control.
Schema.Page({ id = "skins", order = 130, icon = "quest", module = "skins",
    title = L("Oberflächen-Stile", "Interface skins"),
    desc = L("Gestaltet Questtracker, Mikromenü, Beutefenster, Meldungen und Spiegel-Timer im ZENIAL-Stil.",
        "Restyles the quest tracker, micro menu, loot window, alerts and mirror timers in the ZENIAL style.") })

local function utilityLoaded()
    local _, loaded = C_AddOns.IsAddOnLoaded("ZenialUtility")
    return loaded == true
end

Schema.Add("skins", {
    { type = "text",
        text = function()
            return L("Diese Fenster bleiben an ihrem Platz: Position und Größe stellst du wie gewohnt im Bearbeitungsmodus von WoW ein, das Modul ändert nur das Aussehen.",
                "These windows stay where they are: set position and size as usual in WoW's Edit Mode, the module only changes the look.")
        end },
    { type = "header", label = SK.TITLES.tracker },
    { type = "toggle", path = "modules.skins.tracker",
        label = L("Questtracker gestalten", "Restyle the quest tracker"),
        desc = L("Gestaltet Überschriften, Questtitel, Ziele und Fortschrittsbalken des Questtrackers; die Gegenstandsschaltflächen bleiben unverändert.",
            "Restyles the headers, quest titles, objectives and progress bars of the quest tracker; the item buttons stay as they are.") },
    { type = "toggle", path = "modules.skins.trackerBackground",
        label = L("Hintergrundfläche", "Background panel"),
        desc = L("Legt eine ZENIAL-Fläche hinter den Questtracker und blendet dafür den Hintergrund des Clients aus.",
            "Puts a ZENIAL panel behind the quest tracker and hides the client's background for it.") },
    { type = "header", label = SK.TITLES.micromenu },
    { type = "toggle", path = "modules.skins.micromenu",
        label = L("Mikromenü gestalten", "Restyle the micro menu"),
        desc = L("Hebt die Schaltfläche unter dem Mauszeiger in der Akzentfarbe hervor; Reihenfolge und Position der Schaltflächen bleiben unverändert.",
            "Highlights the button under the mouse in the accent colour; the order and position of the buttons stay as they are.") },
    { type = "toggle", path = "modules.skins.micromenuPanel",
        label = L("Fläche hinter den Schaltflächen", "Panel behind the buttons"),
        desc = L("Zeichnet eine ZENIAL-Fläche hinter die Reihe der Schaltflächen und blendet die Grafik des Clients dahinter aus.",
            "Draws a ZENIAL panel behind the row of buttons and hides the client's art behind it.") },
    { type = "header", label = SK.TITLES.loot },
    { type = "text", hidden = function() return not utilityLoaded() end,
        text = function()
            return L("ZenialUtility ist geladen: Das Würfelfenster gehört ZenialUtility und bleibt von diesem Modul unverändert.",
                "ZenialUtility is loaded: the roll window belongs to ZenialUtility and stays untouched by this module.")
        end },
    { type = "toggle", path = "modules.skins.loot",
        label = L("Beutefenster gestalten", "Restyle the loot window"),
        desc = L("Gestaltet das Beutefenster mit schlanken Rahmen nach Qualität und der ZENIAL-Schrift; die Würfelfenster der Gruppe bleiben unverändert.",
            "Restyles the loot window with slim borders by quality and the ZENIAL font; the group roll windows stay as they are.") },
    { type = "header", label = SK.TITLES.alerts },
    { type = "toggle", path = "modules.skins.alerts",
        label = L("Meldungen gestalten", "Restyle the alerts"),
        desc = L("Gestaltet die Einblendungen für Beute, Erfolge und Ähnliches mit ZENIAL-Fläche und Schrift; Dauer, Reihenfolge und Position bleiben unverändert.",
            "Restyles the pop-ups for loot, achievements and the like with a ZENIAL panel and font; timing, order and position stay as they are.") },
    { type = "header", label = SK.TITLES.mirror },
    { type = "toggle", path = "modules.skins.mirror",
        label = L("Spiegel-Timer gestalten", "Restyle the mirror timers"),
        desc = L("Gestaltet die Leisten für Atem, Erschöpfung und Totstellen als schlanke ZENIAL-Leisten.",
            "Restyles the bars for breath, exhaustion and feign death as slim ZENIAL bars.") },
})
