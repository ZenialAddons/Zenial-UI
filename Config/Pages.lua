local ADDON, ns = ...

local L, Schema, Themes, Config = ns.L, ns.Schema, ns.Themes, ns.Config

-- Schema pages for the settings that exist so far: general, appearance and the module list.

Schema.Page({ id = "general", order = 10, icon = "settings",
    title = L("Allgemein", "General"),
    desc = L("Größe, Bewegung und Barrierefreiheit der Oberfläche.",
        "Size, motion and accessibility of the interface.") })

Schema.Add("general", {
    { type = "header", label = L("Größe und Bildschirm", "Size and screen") },
    { type = "select", path = "general.sizeStep",
        label = L("Größe der Oberfläche", "Interface size"),
        desc = L("Skaliert alle ZENIAL-UI-Elemente gemeinsam, unabhängig von der WoW-Skalierung.",
            "Scales all ZENIAL UI elements together, independent of the WoW UI scale."),
        values = {
            { 1, L("Klein", "Small") }, { 2, L("Normal", "Normal") },
            { 3, L("Groß", "Large") }, { 4, L("Sehr groß", "Extra large") },
        } },
    { type = "select", path = "general.hudAspect",
        label = L("HUD-Breite auf Breitbild", "HUD width on wide screens"),
        desc = L("Begrenzt das HUD auf ein Seitenverhältnis, damit es auf Ultrabreitbild nicht auseinandergezogen wird.",
            "Limits the HUD to an aspect ratio so it is not stretched on ultrawide screens."),
        values = {
            { "16:9", "16:9" }, { "21:9", "21:9" },
            { "full", L("Volle Breite", "Full width") },
        } },

    { type = "header", label = L("Leistung und Bewegung", "Performance and motion") },
    { type = "select", path = "general.perfProfile",
        label = L("Leistungsprofil", "Performance profile"),
        desc = L("Legt fest, wie viele Effekte und Details die Oberfläche verwenden darf.",
            "Sets how many effects and details the interface may use."),
        values = {
            { "performance", "Performance",
                L("Keine Animationen, Schatten oder gerundete Ecken.", "No animations, shadows or rounded corners.") },
            { "balanced", "Balanced",
                L("Bewegte Balken an Spieler und Ziel, Schatten an.", "Moving bars on player and target, shadows on.") },
            { "visual", "Visual",
                L("Zusätzlich Leuchteffekte und Schadensspur an allen Frames.",
                    "Adds glow effects and damage trails on all frames.") },
        } },
    { type = "select", path = "general.animLevel",
        label = L("Animationsstufe", "Animation level"),
        desc = L("Bestimmt, wie viel Bewegung Übergänge und Hervorhebungen zeigen.",
            "Sets how much motion transitions and highlights show."),
        values = {
            { 0, L("Aus", "Off") }, { 1, L("Reduziert", "Reduced") },
            { 2, L("Standard", "Standard") }, { 3, L("Auffällig", "Prominent") },
        } },
    { type = "toggle", path = "general.reduceMotion",
        label = L("Bewegung reduzieren", "Reduce motion"),
        desc = L("Schaltet alle Animationen außer der Balkenbewegung ab.",
            "Turns off all animations except the movement of bars.") },

    { type = "header", label = L("Barrierefreiheit", "Accessibility") },
    { type = "select", path = "general.contrast",
        label = L("Kontrast", "Contrast"),
        desc = L("Hoher Kontrast nutzt hellere Schrift und Linien auf deckenden Flächen.",
            "High contrast uses brighter text and lines on opaque surfaces."),
        values = { { "standard", L("Standard", "Standard") }, { "high", L("Hoch", "High") } } },
    { type = "select", path = "general.colorVision",
        label = L("Farbsehschwäche", "Colour vision"),
        desc = L("Ersetzt Bedrohungs- und Debuff-Farben durch Paletten, die sich besser unterscheiden lassen.",
            "Replaces threat and debuff colours with palettes that are easier to tell apart."),
        values = {
            { "none", L("Keine", "None") },
            { "protan", L("Rotschwäche (Protanopie)", "Red weakness (protanopia)") },
            { "deutan", L("Grünschwäche (Deuteranopie)", "Green weakness (deuteranopia)") },
            { "tritan", L("Blauschwäche (Tritanopie)", "Blue weakness (tritanopia)") },
        } },
})

-- Appearance ---------------------------------------------------------------------------------------------------------

Schema.Page({ id = "appearance", order = 20, icon = "eye",
    title = L("Aussehen", "Appearance"),
    desc = L("Vorlagen, Formen, Flächen und Akzente aller ZENIAL-UI-Elemente.",
        "Presets, shapes, surfaces and accents of all ZENIAL UI elements.") })

local function presetValues()
    local out = {}
    local list = Themes.List()
    for i = 1, #list do
        out[i] = { list[i].id, list[i].title, list[i].desc }
    end
    return out
end

local DEFAULT_PRESET = "modern"

Schema.Add("appearance", {
    { type = "header", label = L("Vorlage", "Preset") },
    { type = "select", path = "theme.preset",
        label = L("Vorlage", "Preset"),
        desc = L("Wendet einen kompletten Stil an; die einzelnen Werte darunter lassen sich danach weiter anpassen.",
            "Applies a complete style; the individual values below can be adjusted afterwards."),
        values = presetValues,
        set = function(id)
            Themes.Apply(id)
        end,
        reset = function()
            Themes.Apply(DEFAULT_PRESET)
        end },
    { type = "text", watch = "theme.",
        text = function()
            if Themes.IsModified() then
                return L("Einzelne Werte weichen von der gewählten Vorlage ab.",
                    "Some values differ from the chosen preset.")
            end
            return L("Alle Werte entsprechen der gewählten Vorlage.", "All values match the chosen preset.")
        end },

    { type = "header", label = L("Balken", "Bars") },
    { type = "select", path = "theme.barTexture",
        label = L("Balkentextur", "Bar texture"),
        desc = L("Bestimmt das Aussehen der Füllung von Lebens- und Ressourcenbalken.",
            "Sets how the fill of health and resource bars looks."),
        values = {
            { "BarSoft", L("Weich", "Soft") }, { "BarGloss", L("Glänzend", "Glossy") },
            { "BarMatte", L("Matt", "Matte") }, { "Flat", L("Flach", "Flat") },
        } },
    { type = "slider", path = "theme.barBgDim", min = 0, max = 1, step = 0.05, format = "%.2f",
        label = L("Balkenhintergrund abdunkeln", "Darken bar background"),
        desc = L("Wie stark der Hintergrund hinter einem Balken gegenüber der Balkenfarbe abgedunkelt wird.",
            "How much the background behind a bar is darkened against the bar colour.") },
    { type = "toggle", path = "theme.classColorBars",
        label = L("Balken in Klassenfarbe", "Class-coloured bars"),
        desc = L("Färbt die Lebensbalken von Spielern nach ihrer Klasse.",
            "Colours the health bars of players by their class.") },
    { type = "slider", path = "theme.classTint", min = 0, max = 0.6, step = 0.01, format = "%.2f",
        label = L("Klassenfarben abdunkeln", "Soften class colours"),
        desc = L("Wie weit Klassen- und Reaktionsfarben auf Balken zur Flächenfarbe hin gemischt werden; Text behält seine reine Farbe.",
            "How far class and reaction colours on bars are blended toward the panel colour; text stays unchanged.") },

    { type = "header", label = L("Flächen", "Surfaces") },
    { type = "select", path = "theme.corner",
        label = L("Ecken", "Corners"),
        desc = L("Eckige Flächen sind am schnellsten; gerundete Ecken entfallen im Performance-Profil.",
            "Square panels are the fastest; rounded corners are off in the Performance profile."),
        values = {
            { 0, L("Eckig", "Square") }, { 3, L("Leicht gerundet", "Slightly rounded") },
            { 6, L("Gerundet", "Rounded") },
        } },
    { type = "toggle", path = "theme.shadow",
        label = L("Schatten", "Shadows"),
        desc = L("Zeichnet einen weichen Schatten um Flächen; im Performance-Profil immer aus.",
            "Draws a soft shadow around panels; always off in the Performance profile.") },
    { type = "slider", path = "theme.bgAlpha", min = 0, max = 1, step = 0.01, format = "%.2f",
        label = L("Deckkraft der Hintergründe", "Background opacity"),
        desc = L("Wie durchsichtig die Hintergründe von Frames sind; 1 ist vollständig deckend.",
            "How transparent frame backgrounds are; 1 is fully opaque.") },
    { type = "slider", path = "theme.borderAlpha", min = 0, max = 1, step = 0.01, format = "%.2f",
        label = L("Deckkraft der Rahmen", "Border opacity"),
        desc = L("Wie deutlich die feinen Linien um Flächen zu sehen sind.",
            "How visible the fine lines around panels are.") },
    { type = "slider", path = "theme.gap", min = 0, max = 12, step = 1, unit = "px",
        label = L("Abstand zwischen Elementen", "Spacing between elements"),
        desc = L("Der Abstand, den Frames innerhalb von Gruppen zueinander halten.",
            "The distance frames keep from each other inside groups.") },

    { type = "header", label = L("Akzent", "Accent") },
    { type = "color", path = "theme.accent", alpha = false,
        label = L("Akzentfarbe", "Accent colour"),
        desc = L("Die Farbe der Zenial-Kante, von Schaltern und Hervorhebungen.",
            "The colour of the Zenial edge, of switches and of highlights.") },
    { type = "toggle", path = "theme.edge",
        label = L("Akzentkante", "Accent edge"),
        desc = L("Zeigt die schmale Akzentlinie an der führenden Seite von Elementen.",
            "Shows the narrow accent line on the leading side of elements.") },
    { type = "slider", path = "theme.edgeWidth", min = 1, max = 4, step = 1, unit = "px",
        label = L("Breite der Akzentkante", "Accent edge width"),
        desc = L("Wie breit die Akzentlinie gezeichnet wird.", "How wide the accent line is drawn."),
        disabled = function()
            return ns.DB.Get("theme.edge") ~= true
        end },
    { type = "toggle", path = "theme.classColorEdge",
        label = L("Akzentkante in Klassenfarbe", "Class-coloured accent edge"),
        desc = L("Färbt die Akzentkante von Einheitenframes nach der Klasse statt in der Akzentfarbe.",
            "Colours the accent edge of unit frames by class instead of the accent colour.") },

    { type = "header", label = L("Text und Porträt", "Text and portrait") },
    { type = "slider", path = "theme.fontScale", min = 0.8, max = 1.4, step = 0.05, format = "%.2f",
        label = L("Schriftgröße", "Font scale"),
        desc = L("Vergrößert oder verkleinert jeden Text der Oberfläche um denselben Faktor.",
            "Enlarges or shrinks all text of the interface by the same factor.") },
    { type = "select", path = "theme.hudOutline",
        label = L("Textkontur im HUD", "HUD text outline"),
        desc = L("Die Kontur macht Schrift auf unruhigem Hintergrund besser lesbar.",
            "The outline keeps text readable on a busy background."),
        values = {
            { "none", L("Keine", "None") }, { "thin", L("Dünn", "Thin") }, { "thick", L("Dick", "Thick") },
        } },
    { type = "select", path = "theme.portrait",
        label = L("Porträtstil", "Portrait style"),
        desc = L("Legt fest, ob Einheitenframes ein Porträt zeigen.",
            "Sets whether unit frames show a portrait."),
        values = { { "none", L("Kein Porträt", "No portrait") }, { "model", L("Modellporträt", "Model portrait") } } },
})

-- Modules --------------------------------------------------------------------------------------------------------------

local GROUPS = {
    { id = "combat", title = L("Kampf", "Combat") },
    { id = "interface", title = L("Oberfläche", "Interface") },
    { id = "system", title = L("System", "System") },
}

-- Built each time the page is shown, so modules that register later appear without further work.
local function moduleControls()
    local modules = ns.Modules and ns.Modules.List() or {}
    if #modules == 0 then
        return { { type = "text",
            text = L("Es sind noch keine Module registriert. Sobald Module hinzukommen, lassen sie sich hier einzeln ein- und ausschalten.",
                "No modules are registered yet. Once modules are added, you can switch each of them on or off here.") } }
    end
    local out = {}
    for g = 1, #GROUPS do
        local first = true
        for i = 1, #modules do
            local m = modules[i]
            if m.group == GROUPS[g].id or (g == 2 and m.group ~= "combat" and m.group ~= "system") then
                if first then
                    out[#out + 1] = { type = "header", label = GROUPS[g].title }
                    first = false
                end
                out[#out + 1] = Config.ModuleDef(m)
            end
        end
    end
    return out
end

Schema.Page({ id = "modules", order = 900, icon = "grid", build = moduleControls,
    title = L("Module", "Modules"),
    desc = L("Schaltet einzelne Bereiche von ZENIAL UI ein oder aus.",
        "Switches individual parts of ZENIAL UI on or off.") })
